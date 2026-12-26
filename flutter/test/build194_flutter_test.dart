import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

Song cand(String name, String artist, int durationMS) => Song(
    name: name,
    artist: artist,
    durationMS: durationMS,
    line: Line.two,
    handle: 'h$name$artist');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Api.lineConfig = {};
    PlayerCtl.debugResolve = null;
    PlayerCtl.debugPlayerStage = null;
  });
  tearDown(() {
    Api.lineConfig = {};
    PlayerCtl.debugResolve = null;
    PlayerCtl.debugPlayerStage = null;
  });

  group('actual-tier race', () {
    test('low tier landing first is held for a pending higher tier',
        () async {
      final high = Completer<ResolvedStream>();
      final race = Api.raceByActualQualityForTest([
        (
          ceiling: Quality.lossless.rank,
          delay: Duration.zero,
          run: () => high.future,
        ),
        (
          ceiling: Quality.standard.rank,
          delay: Duration.zero,
          run: () async =>
              const ResolvedStream('https://x/low', 't', Quality.standard),
        ),
      ], hold: const Duration(seconds: 5));
      var done = false;
      unawaited(race.then((_) => done = true));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(done, isFalse, reason: 'low tier must not win at once');
      high.complete(
          const ResolvedStream('https://x/high', 't', Quality.lossless));
      final winner = await race;
      expect(winner.url, 'https://x/high');
      expect(winner.actualQuality, Quality.lossless);
    });

    test('held low tier releases at once when the higher tier fails',
        () async {
      final winner = await Api.raceByActualQualityForTest([
        (
          ceiling: Quality.lossless.rank,
          delay: Duration.zero,
          run: () async => throw Exception('dead'),
        ),
        (
          ceiling: Quality.high.rank,
          delay: Duration.zero,
          run: () async =>
              const ResolvedStream('https://x/mid', 't', Quality.high),
        ),
      ], hold: const Duration(seconds: 30));
      expect(winner.actualQuality, Quality.high);
    });

    test('held low tier releases after the hold window', () async {
      final winner = await Api.raceByActualQualityForTest([
        (
          ceiling: Quality.master.rank,
          delay: Duration.zero,
          run: () => Completer<ResolvedStream>().future,
        ),
        (
          ceiling: Quality.standard.rank,
          delay: Duration.zero,
          run: () async =>
              const ResolvedStream('https://x/low', 't', Quality.standard),
        ),
      ], hold: const Duration(milliseconds: 60));
      expect(winner.url, 'https://x/low');
    });

    test('actual tier below its ceiling does not beat a pending ceiling',
        () async {
      // Asked for lossless, arrived standard: judged by what
      // arrived, so the pending high attempt can still win.
      final pending = Completer<ResolvedStream>();
      final race = Api.raceByActualQualityForTest([
        (
          ceiling: Quality.lossless.rank,
          delay: Duration.zero,
          run: () async =>
              const ResolvedStream('https://x/a', 't', Quality.standard),
        ),
        (
          ceiling: Quality.high.rank,
          delay: Duration.zero,
          run: () => pending.future,
        ),
      ], hold: const Duration(seconds: 5));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      pending.complete(
          const ResolvedStream('https://x/b', 't', Quality.high));
      expect((await race).url, 'https://x/b');
    });
  });

  group('actual tier caps and master proof', () {
    test('measured rate caps the claimed tier', () {
      expect(Api.capActualQuality(Quality.lossless, 180), Quality.standard);
      expect(Api.capActualQuality(Quality.lossless, 320), Quality.high);
      expect(Api.capActualQuality(Quality.lossless, 800), Quality.lossless);
      expect(Api.capActualQuality(Quality.hires, 800), Quality.lossless);
      expect(Api.capActualQuality(Quality.hires, 3000), Quality.hires);
      expect(Api.capActualQuality(Quality.master, 3000), Quality.hires);
      expect(Api.capActualQuality(Quality.master, null), Quality.lossless);
      expect(Api.capActualQuality(Quality.high, null), Quality.high);
    });

    test('master word needs a token boundary', () {
      expect(Api.masterWordProven('母带'), isTrue);
      expect(Api.masterWordProven('超清母带'), isTrue);
      expect(Api.masterWordProven('非母带'), isFalse);
      expect(Api.masterWordProven('jymaster'), isTrue);
      expect(Api.masterWordProven('Master'), isTrue);
      expect(Api.masterWordProven('remastered'), isFalse);
      expect(Api.masterWordProven('lossless'), isFalse);
      expect(Api.masterWordProven(''), isFalse);
    });

    test('line one level follows the selected quality', () {
      expect(Api.parserLevelFor(Quality.master), 'jymaster');
      expect(Api.parserLevelFor(Quality.lossless), 'lossless');
      expect(Api.parserLevelFor(Quality.high), 'exhigh');
      expect(Api.parserLevelFor(Quality.standard), 'standard');
      Api.lineConfig = {
        'tiers': {
          'parser': {'128k': 'lossless'}
        }
      };
      expect(Api.parserLevelFor(Quality.standard), 'standard',
          reason: 'config must not raise the fetched tier');
    });
  });

  group('line config takes effect', () {
    test('parser hosts, timeouts and tolerances from config, bounded', () {
      Api.lineConfig = {
        'lists': {
          'parserHosts': ['music.example.org', 'bad host!', 'x']
        },
        'timeouts': {'parser': 9000, 'mirror': 999999},
        'matchTier1Seconds': 5,
        'matchTier2Seconds': 8,
        'matchTier3Seconds': 18,
      };
      expect(Api.parserHosts(), ['music.example.org']);
      expect(Api.configTimeout('parser', 6), const Duration(seconds: 9));
      expect(Api.configTimeout('mirror', 3), const Duration(seconds: 15));
      // Published 5/8/18 may only tighten to the 3/5/10 ceilings.
      expect(Api.matchTolerancesMS(), (3000, 5000, 10000));
      Api.lineConfig = {'matchTier1Seconds': 2};
      expect(Api.matchTolerancesMS(), (2000, 5000, 10000));
    });

    test('all search lines off reports failure without network', () async {
      Api.lineConfig = {
        'enabled': {'tx': false, 'wy': false, 'kg': false}
      };
      final (songs, allFailed) = await Api.searchTracked('anything');
      expect(songs, isEmpty);
      expect(allFailed, isTrue);
    });

    test('resolve with every line off fails in plain words', () async {
      Api.lineConfig = {
        'enabled': {'tx': false, 'cross': false}
      };
      await expectLater(
        Api.resolveDetailed(cand('歌', '歌手', 200000), Quality.high),
        throwsA(predicate((e) => '$e'.contains('已停用'))),
      );
    });
  });

  group('matching tightening', () {
    final want = cand('屋顶', '周杰伦', 319000);
    test('empty wanted artist demotes to weakest tier inside 5 s', () {
      final noArtist = cand('屋顶', '', 319000);
      expect(Api.matchTier(cand('屋顶', '周杰伦', 319000), noArtist), 3);
      expect(Api.matchTier(cand('屋顶', '周杰伦', 325000), noArtist), isNull);
    });

    test('traditional and simplified filings meet', () {
      expect(Api.matchTier(cand('屋頂', '周杰倫', 319000), want), 1);
      expect(Api.matchTier(cand('愛在西元前', '周杰倫', 240000),
          cand('爱在西元前', '周杰伦', 240000)), 1);
    });

    test('artist aliases meet both ways, lead still required', () {
      expect(Api.matchTier(cand('屋顶', 'Jay Chou', 319000), want), 1);
      expect(
          Api.matchTier(
              cand('屋顶', '周杰伦', 319000), cand('屋顶', 'Jay Chou', 319000)),
          1);
      expect(Api.matchTier(cand('屋顶', '温岚', 319000), want), isNull);
    });

    test('config alias additions merge', () {
      Api.lineConfig = {
        'aliases': {'some singer': '某歌手'}
      };
      expect(
          Api.matchTier(cand('歌', 'Some Singer', 200000),
              cand('歌', '某歌手', 200000)),
          1);
    });
  });

  group('player intent generations', () {
    late Store store;
    late PlayerCtl player;
    setUp(() {
      store = Store();
      player = PlayerCtl(store);
    });
    tearDown(() => player.dispose());

    test('pause during resolve, resume re-resolves the current song',
        () async {
      final gate = Completer<void>();
      var resolves = 0;
      final stages = <String>[];
      PlayerCtl.debugResolve = (s, _) async {
        resolves++;
        if (resolves == 1) await gate.future;
        return 'https://example.invalid/a.mp3';
      };
      PlayerCtl.debugPlayerStage = (stage, s) async => stages.add(stage);
      final a = cand('甲歌', '歌手', 200000);
      final attempt = player.playQueue([a], 0);
      await Future<void>.delayed(Duration.zero);
      await player.pauseByUser();
      gate.complete();
      await attempt;
      expect(stages, isNot(contains('play')),
          reason: 'paused attempt must not start sounding');
      expect(store.playCounts, isEmpty);
      // Resume: source was never loaded, so toggle resolves again.
      await player.toggle();
      expect(resolves, 2);
      expect(stages, contains('play'));
      expect(store.playCounts, {a.id: 1});
    });

    test('seek during resolve is applied to the loading song', () async {
      final gate = Completer<void>();
      final stages = <String>[];
      PlayerCtl.debugResolve = (s, _) async {
        await gate.future;
        return 'https://example.invalid/a.mp3';
      };
      PlayerCtl.debugPlayerStage = (stage, s) async => stages.add(stage);
      final a = cand('甲歌', '歌手', 200000);
      final attempt = player.playQueue([a], 0);
      await Future<void>.delayed(Duration.zero);
      await player.seek(const Duration(seconds: 42));
      expect(player.position, const Duration(seconds: 42));
      gate.complete();
      await attempt;
      expect(stages, contains('seek'));
      expect(player.position, const Duration(seconds: 42));
      expect(store.playCounts, {a.id: 1});
    });

    test('rapid next taps land on the last song only', () async {
      final stages = <String>[];
      PlayerCtl.debugResolve = (s, _) async {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return 'https://example.invalid/${s.handle}.mp3';
      };
      PlayerCtl.debugPlayerStage =
          (stage, s) async => stages.add('$stage:${s.name}');
      final songs = [
        cand('一', '歌手', 100000),
        cand('二', '歌手', 100000),
        cand('三', '歌手', 100000),
      ];
      final first = player.playQueue(songs, 0);
      final second = player.next();
      final third = player.next();
      await Future.wait([first, second, third]);
      expect(player.current!.name, '三');
      expect(store.playCounts.length, 1);
      expect(store.playCounts.values.single, 1);
      expect(stages.where((e) => e == 'play:三').length, 1);
      expect(stages.where((e) => e.startsWith('play:')).length, 1);
    });

    test('switch line keeps position and does not recount', () async {
      final stages = <String>[];
      PlayerCtl.debugResolve = (s, _) async =>
          'https://example.invalid/${s.handle}.mp3';
      PlayerCtl.debugPlayerStage = (stage, s) async => stages.add(stage);
      final a = cand('甲歌', '歌手', 200000);
      await player.playQueue([a], 0);
      expect(store.playCounts, {a.id: 1});
      player.position = const Duration(seconds: 30);
      await player.switchLine();
      expect(stages, contains('seek'));
      expect(player.position, const Duration(seconds: 30));
      expect(store.playCounts, {a.id: 1});
    });

    test('download record round-trips the actual tier', () {
      final song = cand('甲歌', '歌手', 200000)
        ..localPath = '/tmp/a.flac'
        ..downloadedQuality = Quality.high.name;
      final restored = Song.fromJson(song.toJson());
      expect(restored.downloadedQuality, 'high');
      final legacy = Song.fromJson(cand('乙歌', '歌手', 1).toJson()
        ..remove('downloadedQuality'));
      expect(legacy.downloadedQuality, isNull);
    });

    test('diagnostics are sanitized on write', () {
      store.logDiagnostic(
          'fail https://example.com/x?token=abc token=secret123 /home/u/a.mp3 123456789');
      final record = store.diagnostics.single;
      expect(record, isNot(contains('secret123')));
      expect(record, isNot(contains('example.com')));
      expect(record, isNot(contains('/home/u')));
      expect(record, isNot(contains('123456789')));
    });
  });
}
