import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

Song song(String handle, {String name = '同名歌', String artist = '歌手'}) =>
    Song(name: name, artist: artist, line: Line.one, handle: handle);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late Store store;
  late PlayerCtl player;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    dir = await Directory.systemTemp.createTemp('soda-download-test');
    store = Store();
    player = PlayerCtl(store);
    PlayerCtl.debugDownloadsDirectory = dir;
  });

  tearDown(() async {
    player.dispose();
    PlayerCtl.debugResolve = null;
    PlayerCtl.debugPlayerStage = null;
    PlayerCtl.debugDownloadsDirectory = null;
    Api.debugClientFactory = null;
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  testWidgets('cleared player shows a clear way back to Soda',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PlayerPage(store: store, player: player),
                ),
              ),
              child: const Text('打开播放器'),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('打开播放器'));
    await tester.pumpAndSettle();
    expect(find.text('暂时没有正在播放的歌曲'), findsOneWidget);
    expect(find.text('返回 Soda'), findsOneWidget);

    await tester.tap(find.text('返回 Soda'));
    await tester.pumpAndSettle();
    expect(find.text('打开播放器'), findsOneWidget);
  });

  group('play generation guard and counting', () {
    // Blocks song A at [blockStage] ('resolve' or a player stage),
    // lets song B run to completion, then releases A. A must not
    // run any later stage and must not be counted.
    Future<void> staleAt(String blockStage) async {
      final a = song('a', name: '甲歌');
      final b = song('b', name: '乙歌');
      final gate = Completer<void>();
      final stages = <String>[];
      PlayerCtl.debugResolve = (s, _) async {
        stages.add('resolve:${s.handle}');
        if (s.handle == 'a' && blockStage == 'resolve') await gate.future;
        return 'https://example.invalid/${s.handle}.mp3';
      };
      PlayerCtl.debugPlayerStage = (stage, s) async {
        stages.add('$stage:${s.handle}');
        if (s.handle == 'a' && stage == blockStage) await gate.future;
      };

      final attemptA = player.playQueue([a, b], 0);
      // Let A reach the blocked stage.
      await Future<void>.delayed(Duration.zero);
      await player.playQueue([a, b], 1);
      expect(store.playCounts, {b.id: 1}, reason: blockStage);
      gate.complete();
      await attemptA;

      final aStages = stages.where((e) => e.endsWith(':a')).toList();
      const order = [
        'resolve',
        'setAudioSource',
        'setVolume',
        'setSpeed',
        'play'
      ];
      expect(
        aStages,
        order.take(order.indexOf(blockStage) + 1).map((e) => '$e:a').toList(),
        reason: blockStage,
      );
      expect(store.playCounts, {b.id: 1}, reason: blockStage);
      expect(player.current!.handle, 'b');
      expect(player.error, isNull);
    }

    for (final stage in [
      'resolve',
      'setAudioSource',
      'setVolume',
      'setSpeed',
      'play',
    ]) {
      test('superseded at $stage runs nothing later, counts nothing',
          () => staleAt(stage));
    }

    test('counts only after play starts, once per start', () async {
      final a = song('a');
      final gate = Completer<void>();
      PlayerCtl.debugResolve = (s, _) async => 'https://example.invalid/a.mp3';
      PlayerCtl.debugPlayerStage = (stage, s) async {
        if (stage == 'play') await gate.future;
      };
      final attempt = player.playQueue([a], 0);
      await Future<void>.delayed(Duration.zero);
      expect(store.playCounts, isEmpty);
      expect(store.recent, isEmpty);
      gate.complete();
      await attempt;
      expect(store.playCounts, {a.id: 1});
      expect(store.recent.single.id, a.id);

      // Starting the same song again is a new play.
      PlayerCtl.debugPlayerStage = (stage, s) async {};
      await player.playQueue([a], 0);
      expect(store.playCounts, {a.id: 2});
    });

    test('failed attempt counts nothing and reports the error', () async {
      final a = song('a');
      PlayerCtl.debugResolve = (s, _) async => 'https://example.invalid/a.mp3';
      PlayerCtl.debugPlayerStage = (stage, s) async {
        if (stage == 'setAudioSource') throw Exception('boom');
      };
      await player.playQueue([a], 0);
      expect(store.playCounts, isEmpty);
      expect(player.error, isNotNull);
      expect(player.buffering, isFalse);
    });

    test('dispose cancels listeners and is idempotent', () async {
      var notices = 0;
      player.addListener(() => notices++);
      player.queue = [song('a')];
      player.index = 0;
      player.dispose();
      // No notification (and no throw) after dispose.
      player.removeFromQueue(0);
      player.dispose();
      expect(notices, 0);
    });
  });

  group('downloadSong', () {
    void serve(Map<String, List<int>> bodies, {int status = 200}) {
      Api.debugClientFactory = () => MockClient.streaming((request, _) async {
            final body = bodies[request.url.path];
            if (body == null || status != 200) {
              return http.StreamedResponse(
                  Stream.value(utf8.encode('no')), status);
            }
            return http.StreamedResponse(Stream.value(body), 200,
                contentLength: body.length);
          });
      PlayerCtl.debugResolve =
          (s, _) async => 'https://example.invalid/${s.handle}.flac?x=.mp3';
    }

    Future<List<String>> dirNames() async =>
        (await dir.list().toList()).map((e) => e.path.split('/').last).toList();

    test('same title and artist get distinct files and records', () async {
      serve({
        '/a.flac': [1, 2, 3],
        '/b.flac': [4, 5],
      });
      final a = song('a');
      final b = song('b');
      expect(PlayerCtl.downloadFileName(a, 'flac'),
          isNot(PlayerCtl.downloadFileName(b, 'flac')));

      final pathA = await player.downloadSong(a);
      final pathB = await player.downloadSong(b);
      expect(pathA, isNot(pathB));
      expect(pathA, endsWith('.flac'));
      expect(await File(pathA!).readAsBytes(), [1, 2, 3]);
      expect(await File(pathB!).readAsBytes(), [4, 5]);
      expect(store.downloads.map((s) => s.localPath).toSet(), {pathA, pathB});
      // No temp residue.
      expect((await dirNames()).where((n) => n.contains('.part-')), isEmpty);
    });

    test('failure leaves no file, no temp, no record, others intact', () async {
      // A legacy record whose file a same-title download used to
      // overwrite, then delete on failure.
      final kept = File('${dir.path}/同名歌 - 歌手.flac');
      await kept.writeAsBytes([9, 9, 9]);
      store.downloads = [
        song('kept')..localPath = kept.path,
      ];
      serve({}, status: 500);

      await expectLater(
          player.downloadSong(song('a')), throwsA(isA<ApiException>()));
      expect(await kept.readAsBytes(), [9, 9, 9]);
      expect(store.downloads.single.handle, 'kept');
      expect(await dirNames(), ['同名歌 - 歌手.flac']);
      expect(player.downloadProgress, -1);
    });

    test('mid-stream failure cleans the temp file', () async {
      Api.debugClientFactory = () => MockClient.streaming((_, __) async {
            Stream<List<int>> body() async* {
              yield [1, 2];
              throw const SocketException('dropped');
            }

            return http.StreamedResponse(body(), 200, contentLength: 10);
          });
      PlayerCtl.debugResolve = (s, _) async => 'https://example.invalid/a.flac';
      await expectLater(
          player.downloadSong(song('a')), throwsA(isA<ApiException>()));
      expect(store.downloads, isEmpty);
      expect(await dirNames(), isEmpty);
    });

    test('stale temp residue is cleaned, unrelated files kept', () async {
      await File('${dir.path}/.soda-old.mp3.part-0-123').writeAsBytes([1]);
      await File('${dir.path}/keep.txt').writeAsBytes([2]);
      serve({
        '/a.flac': [1],
      });
      await player.downloadSong(song('a'));
      final names = await dirNames();
      expect(names, contains('keep.txt'));
      expect(names.where((n) => n.contains('.part-')), isEmpty);
    });

    test('existing finished file is never overwritten', () async {
      final a = song('a');
      final orphan =
          File('${dir.path}/${PlayerCtl.downloadFileName(a, 'flac')}');
      await orphan.writeAsBytes([7, 7]);
      serve({
        '/a.flac': [1, 2, 3],
      });
      final path = await player.downloadSong(a);
      expect(path, isNot(orphan.path));
      expect(await orphan.readAsBytes(), [7, 7]);
      expect(await File(path!).readAsBytes(), [1, 2, 3]);
      expect(store.downloads.single.localPath, path);
    });

    test('record with a missing file is replaced, or dropped on failure',
        () async {
      final a = song('a');
      store.downloads = [song('a')..localPath = '${dir.path}/gone.flac'];
      serve({
        '/a.flac': [5],
      });
      final path = await player.downloadSong(a);
      expect(store.downloads.single.localPath, path);
      expect(await File(path!).exists(), isTrue);

      // Now the file vanishes and the retry fails: the record
      // must not keep claiming a download that is not there.
      await File(path).delete();
      serve({}, status: 500);
      await expectLater(player.downloadSong(a), throwsA(isA<ApiException>()));
      expect(store.downloads, isEmpty);
    });

    test('concurrent taps for one song share one request', () async {
      var requests = 0;
      Api.debugClientFactory = () => MockClient.streaming((_, __) async {
            requests++;
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return http.StreamedResponse(Stream.value([1]), 200,
                contentLength: 1);
          });
      PlayerCtl.debugResolve = (s, _) async => 'https://example.invalid/a.flac';
      final results = await Future.wait([
        player.downloadSong(song('a')),
        player.downloadSong(song('a')),
      ]);
      expect(requests, 1);
      expect(results[0], results[1]);
      expect(store.downloads.length, 1);
    });

    test('already-downloaded song returns its file without a request',
        () async {
      serve({
        '/a.flac': [1],
      });
      final first = await player.downloadSong(song('a'));
      Api.debugClientFactory =
          () => MockClient((_) async => throw StateError('no request'));
      expect(await player.downloadSong(song('a')), first);
    });
  });

  group('download deletion and legacy sharing', () {
    test('deleting one of two records sharing a file keeps the file', () async {
      final shared = File('${dir.path}/shared.flac');
      await shared.writeAsBytes([1, 2]);
      store.downloads = [
        song('a')..localPath = shared.path,
        song('b')..localPath = shared.path,
      ];
      expect(await store.deleteDownload(song('a')), isTrue);
      expect(await shared.exists(), isTrue);
      expect(store.downloads.single.handle, 'b');

      expect(await store.deleteDownload(song('b')), isTrue);
      expect(await shared.exists(), isFalse);
      expect(store.downloads, isEmpty);
    });

    test('load gives legacy shared records their own files', () async {
      final shared = File('${dir.path}/同名歌 - 歌手.flac');
      await shared.writeAsBytes([3, 4, 5]);
      Map<String, dynamic> entry(String handle) => {
            'name': '同名歌',
            'artist': '歌手',
            'line': 'one',
            'handle': handle,
            'localPath': shared.path,
          };
      SharedPreferences.setMockInitialValues({
        'soda.library.v1': jsonEncode({
          'version': 2,
          'downloads': [entry('a'), entry('b'), entry('a')],
        }),
      });
      final loaded = Store();
      await loaded.load();
      expect(loaded.downloads.length, 2);
      final paths = loaded.downloads.map((s) => s.localPath!).toSet();
      expect(paths.length, 2);
      for (final path in paths) {
        expect(await File(path).readAsBytes(), [3, 4, 5]);
      }
      // Deleting one now cannot hurt the other.
      await loaded.deleteDownload(loaded.downloads.first);
      expect(await File(loaded.downloads.single.localPath!).exists(), isTrue);
    });
  });

  group('same-song fallback matching', () {
    Song cand(String name, String artist, int durationMS) => Song(
          name: name,
          artist: artist,
          durationMS: durationMS,
          line: Line.two,
          handle: 'x',
        );

    test('decorated title and featuring artist still match', () {
      final want = Song(
        name: '屋顶',
        artist: '周杰伦 feat. 温岚',
        durationMS: 319000,
        line: Line.one,
        handle: '1',
      );
      expect(Api.sameRecording(cand('屋顶 (feat. 温岚)', '周杰伦 / 温岚', 321000), want),
          isTrue);
      expect(Api.splitArtists('周杰伦 feat. 温岚'), ['周杰伦', '温岚']);
    });

    test('cross verification needs a second catalog or exact album', () {
      final want = Song(
        name: '歌',
        artist: '歌手',
        album: '原专辑',
        durationMS: 200000,
        line: Line.one,
        handle: '1',
      );
      Song entry(Line line, String handle,
              {String album = '', int durationMS = 200000}) =>
          Song(
            name: '歌',
            artist: '歌手',
            album: album,
            durationMS: durationMS,
            line: line,
            handle: handle,
          );
      // One catalog alone, no album evidence: unconfirmed.
      expect(
          Api.crossVerified(
              [(song: entry(Line.two, '2'), tier: 1, diff: 0)], want),
          isEmpty);
      // Two catalogs agreeing confirm each other.
      expect(
          Api.crossVerified([
            (song: entry(Line.two, '2'), tier: 1, diff: 0),
            (song: entry(Line.three, '3', durationMS: 201000), tier: 1, diff: 1000),
          ], want)
              .length,
          2);
      // Exact named album at tier 1 confirms alone.
      expect(
          Api.crossVerified([
            (song: entry(Line.two, '2', album: '原专辑'), tier: 1, diff: 0)
          ], want)
              .length,
          1);
    });

    test('live take and far duration never substitute', () {
      final want = Song(
        name: '屋顶',
        artist: '周杰伦',
        durationMS: 319000,
        line: Line.one,
        handle: '1',
      );
      expect(
          Api.sameRecording(cand('屋顶 (Live)', '周杰伦', 319000), want), isFalse);
      expect(Api.sameRecording(cand('屋顶', '周杰伦', 340000), want), isFalse);
      expect(Api.sameRecording(cand('屋顶', '别人', 319000), want), isFalse);
      // The old 18 s window is gone: 15 s apart is a
      // different cut now, 10 s is the tier 3 ceiling.
      expect(Api.sameRecording(cand('屋顶', '周杰伦', 334000), want), isFalse);
      expect(Api.sameRecording(cand('屋顶', '周杰伦', 329000), want), isFalse);
      // "Alive" is not a live take.
      expect(Api.versionMarkers('Alive'), isEmpty);
      expect(Api.versionMarkers('Alive (Live)'), {'live'});
    });

    test('match tiers are 1 / 2 / 2 seconds, unknown earns none', () {
      final want = Song(
        name: '屋顶',
        artist: '周杰伦',
        durationMS: 319000,
        line: Line.one,
        handle: '1',
      );
      expect(Api.matchTier(cand('屋顶', '周杰伦', 319000), want), 1);
      expect(Api.matchTier(cand('屋顶', '周杰伦', 320000), want), 1);
      expect(Api.matchTier(cand('屋顶', '周杰伦', 320001), want), 2);
      expect(Api.matchTier(cand('屋顶', '周杰伦', 321000), want), 2);
      expect(Api.matchTier(cand('屋顶', '周杰伦', 321001), want), isNull);
      // A duet never stands in for the solo take.
      expect(Api.matchTier(cand('屋顶', '周杰伦 / 温岚', 319000), want),
          isNull);
      // Unknown length on either side: no tier, no match.
      expect(Api.matchTier(cand('屋顶', '周杰伦', 0), want), isNull);
      expect(Api.sameRecording(cand('屋顶', '周杰伦', 0), want), isFalse);
      final unknownWant = Song(
        name: '屋顶',
        artist: '周杰伦',
        durationMS: 0,
        line: Line.one,
        handle: '1',
      );
      expect(
          Api.matchTier(cand('屋顶', '周杰伦', 319000), unknownWant), isNull);
      expect(Api.sameRecording(cand('屋顶', '周杰伦', 319000), unknownWant),
          isFalse);
    });

    test('lead singer must meet on both sides', () {
      Song wantOf(String artist) => Song(
            name: '屋顶',
            artist: artist,
            durationMS: 319000,
            line: Line.one,
            handle: '1',
          );
      // Duet filed in the other order still meets.
      expect(
          Api.sameRecording(
              cand('屋顶', '温岚 / 周杰伦', 319000), wantOf('周杰伦 / 温岚')),
          isTrue);
      // Candidate credited only to the featured singer does
      // not stand in for the lead.
      expect(
          Api.sameRecording(
              cand('屋顶', '温岚', 319000), wantOf('周杰伦 feat. 温岚')),
          isFalse);
      expect(Api.sameRecording(cand('屋顶', '温岚', 319000), wantOf('周杰伦')),
          isFalse);
      // "A feat. B" meets a plain "A", and plain meets feat.
      expect(
          Api.sameRecording(
              cand('屋顶', '周杰伦 feat. 温岚', 319000), wantOf('周杰伦')),
          isTrue);
      expect(
          Api.sameRecording(
              cand('屋顶', '周杰伦', 319000), wantOf('周杰伦 feat. 温岚')),
          isTrue);
      // A third name replacing the lead never meets.
      expect(
          Api.sameRecording(
              cand('屋顶', '温岚 / 别人', 319000), wantOf('周杰伦 / 温岚')),
          isFalse);
    });

    test('only decoration brackets are stripped from titles', () {
      String clean(String name) => Api.cleanTitleForTest(name, '周杰伦');
      expect(clean('屋顶 (feat. 温岚)'), '屋顶');
      expect(clean('屋顶 (Official Audio)'), '屋顶');
      expect(clean('屋顶 [Remastered 2011]'), '屋顶');
      expect(clean('屋顶 (Lyric Video)'), '屋顶');
      expect(clean('屋顶 (MV) (HD) (4K)'), '屋顶');
      // Distinguishing brackets stay.
      expect(clean('屋顶 (Part 2)'), '屋顶 (Part 2)');
      expect(clean('屋顶 (上)'), '屋顶 (上)');
      expect(clean('屋顶 (2011)'), '屋顶 (2011)');
      expect(clean('屋顶 (主题曲)'), '屋顶 (主题曲)');
      expect(clean('屋顶 (完整版)'), '屋顶 (完整版)');
      // The full-version suffix is not stripped either.
      expect(clean('屋顶 完整版'), '屋顶 完整版');
      expect(clean('屋顶 歌词版'), '屋顶');

      final want = Song(
        name: '屋顶',
        artist: '周杰伦',
        durationMS: 319000,
        line: Line.one,
        handle: '1',
      );
      expect(Api.sameRecording(cand('屋顶 (Part 2)', '周杰伦', 319000), want),
          isFalse);
      expect(Api.sameRecording(cand('屋顶 (完整版)', '周杰伦', 319000), want),
          isFalse);
      expect(
          Api.sameRecording(cand('屋顶 完整版', '周杰伦', 319000), want), isFalse);
      expect(
          Api.sameRecording(
              cand('屋顶 (Official Audio)', '周杰伦', 319000), want),
          isTrue);
      final part2 = Song(
        name: '屋顶 (Part 2)',
        artist: '周杰伦',
        durationMS: 319000,
        line: Line.one,
        handle: '1',
      );
      expect(Api.sameRecording(cand('屋顶 (Part 2)', '周杰伦', 319000), part2),
          isTrue);
      expect(Api.sameRecording(cand('屋顶 (Part 1)', '周杰伦', 319000), part2),
          isFalse);
    });

    test('version markers cover the tightened table, zh = en', () {
      expect(Api.versionMarkers('歌 (Radio Edit)'),
          containsAll(<String>{'radio', 'edit'}));
      expect(Api.versionMarkers('歌 (电台版)'), {'radio'});
      expect(Api.versionMarkers('歌 (完整版)'), {'full-version'});
      expect(Api.versionMarkers('歌 (Full Version)'), {'full-version'});
      expect(Api.versionMarkers('歌 (专辑版)'), {'album-version'});
      expect(Api.versionMarkers('歌 (Album Version)'), {'album-version'});
      expect(Api.versionMarkers('歌 (单曲版)'), {'single-version'});
      expect(Api.versionMarkers('歌 (原版)'), {'original-version'});
      expect(Api.versionMarkers('歌 (Original Version)'), {'original-version'});
      expect(Api.versionMarkers('歌 (对唱版)'), {'duet'});
      expect(Api.versionMarkers('歌 (主题曲)'), {'主题曲'});
      expect(Api.versionMarkers('歌 (插曲)'), {'插曲'});
      expect(Api.versionMarkers('歌 (片尾曲)'), {'片尾曲'});
      expect(Api.versionMarkers('歌 (Unplugged)'), {'acoustic'});
      expect(Api.versionMarkers('歌 (不插电)'), {'acoustic'});
      expect(Api.versionMarkers('歌 (Stripped)'), {'stripped'});
      expect(Api.versionMarkers('歌 (Explicit)'), {'explicit'});
      expect(Api.versionMarkers('歌 (Clean Version)'), {'clean-version'});
      expect(Api.versionMarkers('歌 (lofi)'), {'lofi'});
      expect(Api.versionMarkers('歌 (Lo-Fi)'), {'lofi'});
      expect(Api.versionMarkers('歌 (8D)'), {'8d'});
      expect(Api.versionMarkers('歌 (Slowed + Reverb)'), {'slowed-reverb'});
      expect(Api.versionMarkers('歌 (Slowed)'), {'slowed'});

      // A marker mismatch never substitutes, same length or not.
      final want = Song(
        name: '屋顶',
        artist: '周杰伦',
        durationMS: 319000,
        line: Line.one,
        handle: '1',
      );
      for (final name in [
        '屋顶 (电台版)',
        '屋顶 (专辑版)',
        '屋顶 (主题曲)',
        '屋顶 (Explicit)',
        '屋顶 (8D)',
        '屋顶 (Slowed + Reverb)',
      ]) {
        expect(Api.sameRecording(cand(name, '周杰伦', 319000), want), isFalse,
            reason: name);
      }
    });

    test('race by match tier holds weak matches for an exact one', () async {
      ResolvedStream stream(String url) =>
          ResolvedStream(url, 'test', Quality.high);
      // Default hold windows.
      expect(Api.tier2Hold, const Duration(milliseconds: 1500));
      expect(Api.tier3Hold, const Duration(milliseconds: 2500));

      // Tier 3 lands first, tier 1 lands inside the hold:
      // the exact match wins.
      final exactWins = await Api.raceByMatchTierForTest(
        [
          (tier: 3, run: () async => stream('weak')),
          (
            tier: 1,
            run: () => Future<ResolvedStream>.delayed(
                const Duration(milliseconds: 30), () => stream('exact')),
          ),
        ],
        tier3Hold: const Duration(milliseconds: 300),
      );
      expect(exactWins.url, 'exact');

      // Tier 2 lands first, tier 1 fails: the held match is
      // released without waiting out the whole window.
      final watch = Stopwatch()..start();
      final heldReleased = await Api.raceByMatchTierForTest(
        [
          (tier: 2, run: () async => stream('held')),
          (
            tier: 1,
            run: () => Future<ResolvedStream>.delayed(
                const Duration(milliseconds: 20),
                () => throw StateError('no address')),
          ),
        ],
        tier2Hold: const Duration(seconds: 5),
      );
      expect(heldReleased.url, 'held');
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));

      // Tier 1 lands first: it wins at once, weak or not.
      final exactFirst = await Api.raceByMatchTierForTest(
        [
          (tier: 1, run: () async => stream('exact')),
          (
            tier: 3,
            run: () => Future<ResolvedStream>.delayed(
                const Duration(milliseconds: 30), () => stream('weak')),
          ),
        ],
        tier3Hold: const Duration(milliseconds: 300),
      );
      expect(exactFirst.url, 'exact');

      // Hold expires with the exact match still pending:
      // the held weak match is what plays.
      final holdExpires = await Api.raceByMatchTierForTest(
        [
          (tier: 3, run: () async => stream('weak')),
          (
            tier: 1,
            run: () => Future<ResolvedStream>.delayed(
                const Duration(milliseconds: 400), () => stream('exact')),
          ),
        ],
        tier3Hold: const Duration(milliseconds: 60),
      );
      expect(holdExpires.url, 'weak');

      // A better weak match replaces a held weaker one.
      final betterWeak = await Api.raceByMatchTierForTest(
        [
          (tier: 3, run: () async => stream('tier3')),
          (
            tier: 2,
            run: () => Future<ResolvedStream>.delayed(
                const Duration(milliseconds: 20), () => stream('tier2')),
          ),
          (
            tier: 1,
            run: () => Future<ResolvedStream>.delayed(
                const Duration(milliseconds: 40),
                () => throw StateError('no address')),
          ),
        ],
        tier2Hold: const Duration(milliseconds: 300),
        tier3Hold: const Duration(milliseconds: 300),
      );
      expect(betterWeak.url, 'tier2');

      // Everything fails: the error surfaces.
      await expectLater(
        Api.raceByMatchTierForTest([
          (tier: 2, run: () async => throw StateError('no address')),
        ]),
        throwsStateError,
      );
    });

    test('preview ratio and duration parsing', () {
      expect(
          Api.isPreview(
              bytes: 30 * 40000, expectedDurationMS: 240000, declaredKbps: 320),
          isTrue);
      expect(
          Api.isPreview(
              bytes: 240 * 8000, expectedDurationMS: 240000, declaredKbps: 64),
          isFalse);
      expect(Api.parseDurationMS('5分19秒'), 319000);
      expect(Api.parseDurationMS('05:19'), 319000);
      expect(Api.parseDurationMS('319'), 319000);
      // KuWo lossless stub / KuGou 48 kbps hq are intercepted.
      expect(
          Api.belowLevelFloor(
              bytes: 1.62 * 1024 * 1024,
              expectedDurationMS: 240000,
              level: 'lossless'),
          isTrue);
      expect(
          Api.belowLevelFloor(
              bytes: 240 * 6000, expectedDurationMS: 240000, level: 'hq'),
          isTrue);
      expect(
          Api.belowLevelFloor(
              bytes: 30000000, expectedDurationMS: 240000, level: 'lossless'),
          isFalse);
    });
  });

  group('smart audio engine', () {
    test('ladder, recovery tier, stall and prefetch policy', () {
      expect(SmartAudioEngine.qualityLadder(Quality.lossless),
          [Quality.lossless, Quality.high, Quality.standard]);
      expect(
          SmartAudioEngine.recoveryQuality(Quality.master, 1), Quality.master);
      expect(SmartAudioEngine.recoveryQuality(Quality.master, 2), Quality.high);
      expect(SmartAudioEngine.recoveryQuality(Quality.master, 3),
          Quality.standard);
      expect(SmartAudioEngine.fallbackLadder(Quality.master),
          [Quality.master, Quality.high, Quality.standard]);
      expect(SmartAudioEngine.fallbackLadder(Quality.lossless),
          [Quality.lossless, Quality.high, Quality.standard]);
      expect(SmartAudioEngine.stallRecoverAfter(1),
          lessThan(SmartAudioEngine.stallRecoverAfter(0)));
      expect(
          SmartAudioEngine.shouldPrefetch(
              remaining: const Duration(seconds: 60),
              bufferedAhead: const Duration(seconds: 20),
              quality: Quality.lossless),
          isTrue);
      expect(
          SmartAudioEngine.shouldPrefetch(
              remaining: const Duration(seconds: 60),
              bufferedAhead: const Duration(seconds: 5),
              quality: Quality.lossless),
          isFalse);
    });

    test('resolve falls down the ladder until a tier plays', () async {
      final tried = <Quality>[];
      PlayerCtl.debugResolve = (s, q) async {
        tried.add(q);
        if (q.index < Quality.high.index) throw StateError('no address');
        return 'https://example.invalid/a.mp3';
      };
      PlayerCtl.debugPlayerStage = (stage, s) async {};
      await player.playQueue([song('a')], 0);
      // Deduplicated ladder: master/Hi-Res/lossless are the
      // same request, so it runs once, then 320k.
      expect(tried, [Quality.master, Quality.high]);
      expect(player.activeQuality, Quality.high);
      expect(player.error, isNull);
      expect(store.playCounts.values.single, 1);
    });
  });
}
