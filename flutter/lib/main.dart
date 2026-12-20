import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------
// Soda for Android + Windows. Interface follows the iOS build: pale ambient
// wash, floating liquid-glass capsules, red accent #D94B43, no platform
// names anywhere in visible copy (lines are 线路一..七).
// ---------------------------------------------------------------------------

part 'api_extra.dart';
part 'lyrics_styles.dart';
part 'extra_pages.dart';
part 'ui30.dart';

const sodaRed = Color(0xFFD94B43);
const sodaDeep = Color(0xFFC22E38);
const sodaLight = Color(0xFFEF6368);
// iOS DesignSystem.swift tokens, mirrored 1:1 so Android and
// Windows land on the same sizes, radii and colours.
const sodaMuted = Color(0xFFD67378); // settings controls tint
const sodaAccentDark = Color(0xFFF06A60);
const sodaAccentSoft = Color(0xFFF9E5E2);
const sodaGradient = LinearGradient(
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
  colors: [sodaLight, sodaRed, sodaDeep],
);

abstract final class SodaLayout {
  static const inset = 20.0;
  static const trackArtwork = 52.0;
  static const rowHeight = trackArtwork + 16; // 68
  static const contentMaxWidth = 680.0;
  static const cardRadius = 18.0;
  static const coverRadius = 12.0;
  static const controlRadius = 10.0;
  static const sheetRadius = 22.0;
  static const heroCoverRadius = 24.0;
  static const touchTarget = 44.0;
  static const sectionSpacing = 24.0;
  // SodaSpacing scale.
  static const xs = 4.0, sm = 8.0, md = 12.0, lg = 16.0;
  static const xl = 20.0, xxl = 24.0, xxxl = 32.0;

  static double insetFor(double width) =>
      (width * 0.06).clamp(16.0, 28.0).toDouble();
  static double heroSide(double width) {
    final side = [width * 0.78, width - insetFor(width) * 2, 340.0].reduce(min);
    return max(120.0, side);
  }
}

/// iOS adaptiveContent(): full width on phones, capped at 680
/// and centred on wide (desktop / tablet) windows.
class AdaptiveContent extends StatelessWidget {
  const AdaptiveContent({
    super.key,
    required this.child,
    this.maxWidth,
    this.shrinkHeight = false,
  });
  final Widget child;
  final double? maxWidth;

  /// For bottom-anchored overlays: keep the child's own height
  /// instead of expanding to fill the stack.
  final bool shrinkHeight;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      heightFactor: shrinkHeight ? 1 : null,
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxWidth: maxWidth ?? SodaLayout.contentMaxWidth),
        child: child,
      ),
    );
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SodaApp());
}

// ------------------------------- models ------------------------------------

enum Line { one, two, three, local }

extension LineName on Line {
  String get label => switch (this) {
        Line.one => '线路一',
        Line.two => '线路二',
        Line.three => '线路三',
        Line.local => '本地',
      };
}

class Song {
  Song({
    required this.name,
    required this.artist,
    this.album = '',
    this.cover,
    this.durationMS = 0,
    required this.line,
    required this.handle,
    this.numericID,
    this.localPath,
  });

  String name;
  String artist;
  String album;
  String? cover;
  int durationMS;
  Line line;
  String handle;
  String? numericID;
  String? localPath;

  String get id => '${line.name}:$handle:$name';
  String get durationText {
    final s = max(durationMS ~/ 1000, 0);
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'artist': artist,
        'album': album,
        'cover': cover,
        'durationMS': durationMS,
        'line': line.name,
        'handle': handle,
        'numericID': numericID,
        'localPath': localPath,
      };

  factory Song.fromJson(Map<String, dynamic> j) => Song(
        name: j['name'] as String? ?? '',
        artist: j['artist'] as String? ?? '',
        album: j['album'] as String? ?? '',
        cover: j['cover'] as String?,
        durationMS: (j['durationMS'] as num?)?.toInt() ?? 0,
        line: Line.values.firstWhere(
          (e) => e.name == j['line'],
          orElse: () => Line.local,
        ),
        handle: j['handle'] as String? ?? '',
        numericID: j['numericID'] as String?,
        localPath: j['localPath'] as String?,
      );
}

class Playlist {
  Playlist({required this.id, required this.name, List<Song>? songs})
      : songs = songs ?? [];
  String id;
  String name;
  List<Song> songs;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'songs': songs.map((s) => s.toJson()).toList(),
      };

  factory Playlist.fromJson(Map<String, dynamic> j) => Playlist(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        songs: ((j['songs'] as List?) ?? [])
            .map((e) => Song.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

class LyricLine {
  LyricLine(this.time, this.text, [this.translation = '', this.romaji = '']);
  final double time;
  final String text;
  String translation;
  String romaji;
}

enum Quality { master, hires, lossless, high, standard }

extension QualityName on Quality {
  String get label => switch (this) {
        Quality.master => '母带',
        Quality.hires => 'Hi-Res',
        Quality.lossless => '无损',
        Quality.high => '高音质',
        Quality.standard => '标准',
      };
  String get detail => switch (this) {
        Quality.master => '超清母带',
        Quality.hires => 'FLAC 24bit',
        Quality.lossless => 'FLAC 无损',
        Quality.high => '320k',
        Quality.standard => '128k',
      };
  bool get isLossless =>
      this == Quality.master ||
      this == Quality.hires ||
      this == Quality.lossless;
}

// -------------------------------- API --------------------------------------

class Api {
  static const _wyHeaders = {'Referer': 'https://music.163.com/'};
  static const _txHeaders = {'Referer': 'https://y.qq.com/'};

  static Future<dynamic> _json(
    Uri url, {
    Map<String, String>? headers,
    String method = 'GET',
    Object? body,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final req = http.Request(method, url);
    if (headers != null) req.headers.addAll(headers);
    if (body != null) req.body = body is String ? body : jsonEncode(body);
    final res = await http.Client().send(req).timeout(timeout);
    final text = await res.stream.bytesToString();
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    return jsonDecode(text);
  }

  static String _s(dynamic v) => v == null ? '' : '$v';
  static int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
  static List<dynamic> _l(dynamic v) => v is List ? v : const [];
  static Map<String, dynamic> _m(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : const {};

  /// Unified search: three lines in parallel, line two first (same
  /// order as the iOS build), duplicates removed.
  static Future<List<Song>> search(String keyword) async {
    final results = await Future.wait([
      _qq(keyword).catchError((_) => <Song>[]),
      _netease(keyword).catchError((_) => <Song>[]),
      _kugou(keyword).catchError((_) => <Song>[]),
    ]);
    final seen = <String>{};
    final out = <Song>[];
    for (final group in results) {
      for (final song in group) {
        if (seen.add(song.id)) out.add(song);
      }
    }
    return out;
  }

  static Future<List<Song>> _netease(String keyword) async {
    final url = Uri.parse('https://music.163.com/api/cloudsearch/pc').replace(
      queryParameters: {
        's': keyword,
        'type': '1',
        'offset': '0',
        'limit': '30',
      },
    );
    final json = _m(await _json(url, headers: _wyHeaders));
    return _l(_m(json['result'])['songs'])
        .map((raw) {
          final item = _m(raw);
          final album = _m(item['album'] ?? item['al']);
          final artists = _l(
            item['artists'] ?? item['ar'],
          ).map((a) => _s(_m(a)['name'])).join(' / ');
          final pic = _s(album['picUrl']);
          return Song(
            name: _s(item['name']),
            artist: artists,
            album: _s(album['name']),
            cover: pic.isEmpty ? null : pic,
            durationMS: _i(item['duration'] ?? item['dt']),
            line: Line.one,
            handle: _s(item['id']),
          );
        })
        .where((s) => s.handle.isNotEmpty && s.name.isNotEmpty)
        .toList();
  }

  static Future<List<Song>> _qq(String keyword) async {
    final payload = {
      'comm': {
        'ct': 11,
        'cv': '1003006',
        'v': '1003006',
        'tmeAppID': 'qqmusiclight',
        'nettype': 'NETWORK_WIFI',
        'udid': '0',
        'uid': '0',
      },
      'req_0': {
        'module': 'music.search.SearchCgiService',
        'method': 'DoSearchForQQMusicLite',
        'param': {
          'search_id': '${100000000000000000 + Random().nextInt(899999999)}',
          'remoteplace': 'search.android.keyboard',
          'query': keyword,
          'search_type': 7,
          'num_per_page': 30,
          'page_num': 1,
          'highlight': 0,
          'nqc_flag': 0,
          'page_id': 1,
          'grp': 1,
        },
      },
    };
    final json = _m(
      await _json(
        Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'),
        method: 'POST',
        body: payload,
        headers: const {
          'Content-Type': 'application/json',
          'User-Agent': 'okhttp/3.14.9',
          'Referer': 'https://y.qq.com/',
          'Cookie': 'tmeLoginType=-1',
        },
      ),
    );
    final list = _l(_m(_m(_m(json['req_0'])['data'])['body'])['item_song']);
    return list
        .map((raw) {
          final item = _m(raw);
          final album = _m(item['album']);
          final albumMid = _s(album['mid']);
          final name =
              _s(item['name']).isEmpty ? _s(item['title']) : _s(item['name']);
          return Song(
            name: name,
            artist: _l(
              item['singer'],
            ).map((a) => _s(_m(a)['name'])).join(' / '),
            album: _s(album['name']),
            cover: albumMid.isEmpty
                ? null
                : 'https://y.gtimg.cn/music/photo_new/T002R500x500M000$albumMid.jpg',
            durationMS: _i(item['interval']) * 1000,
            line: Line.two,
            handle: _s(item['mid']),
            numericID: _s(item['id']),
          );
        })
        .where((s) => s.handle.isNotEmpty && s.name.isNotEmpty)
        .toList();
  }

  static Future<List<Song>> _kugou(String keyword) async {
    final url =
        Uri.parse('https://songsearch.kugou.com/song_search_v2').replace(
      queryParameters: {'keyword': keyword, 'page': '1', 'pagesize': '30'},
    );
    final json = _m(await _json(url));
    return _l(_m(json['data'])['lists'])
        .map((raw) {
          final item = _m(raw);
          final cover = _s(item['Image']).replaceAll('{size}', '400');
          return Song(
            name: _s(item['SongName']),
            artist: _s(item['SingerName']),
            album: _s(item['AlbumName']),
            cover: cover.isEmpty ? null : cover,
            durationMS: _i(item['Duration']) * 1000,
            line: Line.three,
            handle: _s(item['FileHash']),
          );
        })
        .where((s) => s.handle.isNotEmpty && s.name.isNotEmpty)
        .toList();
  }

  static Future<List<String>> hotSearch() async {
    try {
      final json = _m(
        await _json(
          Uri.parse('https://music.163.com/api/search/hot'),
          headers: _wyHeaders,
          timeout: const Duration(seconds: 5),
        ),
      );
      return _l(_m(json['result'])['hots'])
          .map((e) => _s(_m(e)['first']))
          .where((e) => e.isNotEmpty)
          .take(10)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  // ------------------------------ resolve --------------------------------

  /// First playable address wins; lossless tiers try the parser line
  /// first, normal tiers the mirror first (same policy as iOS).
  static Future<String> resolve(Song song, Quality quality) async {
    if (song.localPath != null && File(song.localPath!).existsSync()) {
      return song.localPath!;
    }
    switch (song.line) {
      case Line.one:
        return _resolveWy(song.handle, quality);
      case Line.two:
        return _resolveQq(song, quality);
      case Line.three:
        return _parser(
          'kg',
          song.handle,
          quality == Quality.master ? 'jymaster' : 'lossless',
        );
      case Line.local:
        throw Exception('本地文件不存在');
    }
  }

  static Future<String> _resolveWy(String id, Quality quality) async {
    final attempts = quality.isLossless
        ? [
            () => _parser(
                  'wy',
                  id,
                  quality == Quality.master ? 'jymaster' : 'lossless',
                ),
            () => _mirrorWy(id),
          ]
        : [() => _mirrorWy(id), () => _parser('wy', id, 'lossless')];
    Object? last;
    for (final attempt in attempts) {
      try {
        return await attempt();
      } catch (e) {
        last = e;
      }
    }
    throw Exception('换条线路播：$last');
  }

  static Future<String> _mirrorWy(String id) async {
    final url = Uri.parse('https://music-api.gdstudio.xyz/api.php').replace(
      queryParameters: {
        'types': 'url',
        'source': 'netease',
        'id': id,
        'br': '320',
      },
    );
    final json = _m(
      await _json(url, timeout: const Duration(milliseconds: 4500)),
    );
    final address = _s(json['url']);
    if (address.isEmpty || _i(json['br']) <= 0) {
      throw Exception('解析线路没有给出播放地址');
    }
    return address.replaceFirst('http://', 'https://');
  }

  static Future<String> _parser(
    String platform,
    String id,
    String level,
  ) async {
    const hosts = ['music.haitangw.cc', 'musicapi.haitangw.net'];
    final path = platform == 'kg' ? 'kg_song_kw.php' : 'wy_song_kw.php';
    Object? last;
    for (final host in hosts) {
      try {
        final url = Uri.parse(
          'https://$host/music/$path',
        ).replace(queryParameters: {'type': 'json', 'id': id, 'level': level});
        final json = _m(await _json(url, timeout: const Duration(seconds: 4)));
        final data = _m(json['data']);
        final address = _s(data['url']);
        if (_i(json['code']) != 200 || address.isEmpty) {
          throw Exception('解析线路没有给出播放地址');
        }
        return address.replaceFirst('http://', 'https://');
      } catch (e) {
        last = e;
      }
    }
    throw Exception('$last');
  }

  static Future<String> _resolveQq(Song song, Quality quality) async {
    const ladder = {
      Quality.master: ['14', '10', '8', '6'],
      Quality.hires: ['14', '10', '8', '6'],
      Quality.lossless: ['10', '8', '6'],
      Quality.high: ['8', '6'],
      Quality.standard: ['6'],
    };
    final id = (song.numericID != null && song.numericID!.isNotEmpty)
        ? song.numericID!
        : song.handle;
    Object? last;
    for (final tier in ladder[quality]!) {
      try {
        final url = Uri.parse(
          'https://api.vkeys.cn/music/tencent/song/link',
        ).replace(queryParameters: {'id': id, 'quality': tier});
        final json = _m(
          await _json(
            url,
            headers: const {'User-Agent': 'Mozilla/5.0'},
            timeout: const Duration(seconds: 9),
          ),
        );
        final address = _s(_m(json['data'])['url']);
        if (address.isEmpty) throw Exception('解析线路没有给出播放地址');
        return address.replaceFirst('http://', 'https://');
      } catch (e) {
        last = e;
      }
    }
    throw Exception('换条线路播：$last');
  }

  // ------------------------------ lyrics ---------------------------------

  static Future<List<LyricLine>> lyrics(Song song) async {
    try {
      if (song.line == Line.one) return await _wyLyrics(song.handle);
      if (song.line == Line.two) return await _qqLyrics(song.handle);
      // Other lines: same-song lookup on line one, tight match only.
      final found = await _netease('${song.name} ${song.artist}');
      for (final candidate in found) {
        if (candidate.name == song.name &&
            (candidate.durationMS - song.durationMS).abs() <= 5000) {
          return await _wyLyrics(candidate.handle);
        }
      }
    } catch (_) {}
    return const [];
  }

  static Future<List<LyricLine>> _wyLyrics(String id) async {
    final url = Uri.parse('https://music.163.com/api/song/lyric/v1').replace(
      queryParameters: {
        'id': id,
        'cp': 'false',
        'lv': '0',
        'kv': '0',
        'tv': '0',
        'rv': '0',
        'yv': '0',
        'ytv': '0',
        'yrv': '0',
      },
    );
    final json = _m(
      await _json(
        url,
        headers: _wyHeaders,
        timeout: const Duration(seconds: 8),
      ),
    );
    final lrc = _s(_m(json['lrc'])['lyric']);
    var trans = _s(_m(json['ytlrc'])['lyric']);
    if (trans.isEmpty) trans = _s(_m(json['tlyric'])['lyric']);
    return parseLrc(lrc, trans, _s(_m(json['romalrc'])['lyric']));
  }

  static Future<List<LyricLine>> _qqLyrics(String mid) async {
    final url = Uri.parse(
      'https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg',
    ).replace(
      queryParameters: {
        'songmid': mid,
        'format': 'json',
        'nobase64': '1',
        'g_tk': '5381',
      },
    );
    final json = _m(
      await _json(
        url,
        headers: _txHeaders,
        timeout: const Duration(seconds: 8),
      ),
    );
    return parseLrc(_s(json['lyric']), _s(json['trans']));
  }

  static List<LyricLine> parseLrc(String lrc,
      [String translation = '', String romaji = '']) {
    final stamp = RegExp(r'\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]');
    List<LyricLine> parse(String body) {
      final out = <LyricLine>[];
      for (final row in body.split('\n')) {
        final matches = stamp.allMatches(row).toList();
        if (matches.isEmpty) continue;
        final text = row.replaceAll(stamp, '').trim();
        if (text.isEmpty) continue;
        for (final m in matches) {
          final min = int.parse(m.group(1)!);
          final sec = int.parse(m.group(2)!);
          final frac = m.group(3) ?? '0';
          final ms = int.parse(frac.padRight(3, '0').substring(0, 3));
          out.add(LyricLine(min * 60 + sec + ms / 1000, text));
        }
      }
      out.sort((a, b) => a.time.compareTo(b.time));
      return out;
    }

    final lines = parse(lrc);
    if (translation.isNotEmpty) {
      final trans = parse(translation);
      for (final line in lines) {
        for (final t in trans) {
          if ((t.time - line.time).abs() < 0.6) {
            line.translation = t.text;
            break;
          }
        }
      }
    }
    if (romaji.isNotEmpty) {
      final roma = parse(romaji);
      for (final line in lines) {
        for (final t in roma) {
          if ((t.time - line.time).abs() < 0.6) {
            line.romaji = t.text;
            break;
          }
        }
      }
    }
    return lines;
  }

  // --------------------------- playlist import ----------------------------

  static Future<Playlist> importPlaylist(String text) async {
    final trimmed = text.trim();
    final idMatch = RegExp(r'(?<![A-Za-z])id=(\d+)').firstMatch(trimmed) ??
        RegExp(r'playlist/(\d+)').firstMatch(trimmed);
    if (trimmed.contains('music.163.com') && idMatch != null) {
      final url = Uri.parse(
        'https://music.163.com/api/v6/playlist/detail',
      ).replace(queryParameters: {'id': idMatch.group(1)!});
      final json = _m(
        await _json(
          url,
          headers: _wyHeaders,
          timeout: const Duration(seconds: 8),
        ),
      );
      final playlist = _m(json['playlist']);
      final songs = _l(playlist['tracks'])
          .map((raw) {
            final item = _m(raw);
            final album = _m(item['al']);
            final pic = _s(album['picUrl']);
            return Song(
              name: _s(item['name']),
              artist: _l(item['ar']).map((a) => _s(_m(a)['name'])).join(' / '),
              album: _s(album['name']),
              cover: pic.isEmpty ? null : pic,
              durationMS: _i(item['dt']),
              line: Line.one,
              handle: _s(item['id']),
            );
          })
          .where((s) => s.handle.isNotEmpty)
          .toList();
      return Playlist(
        id: '${DateTime.now().millisecondsSinceEpoch}',
        name: _s(playlist['name']).isEmpty ? '导入歌单' : _s(playlist['name']),
        songs: songs,
      );
    }
    throw Exception('没找到歌单 ID，换个链接试试');
  }
}

// ------------------------------- store -------------------------------------

class Store extends ChangeNotifier {
  List<Song> liked = [];
  List<Song> recent = [];
  List<Playlist> playlists = [];
  List<String> searchHistory = [];
  Quality quality = Quality.master;
  ThemeMode themeMode = ThemeMode.system;
  double ambient = 0.35;
  bool showTranslation = true;
  bool showRomaji = false;
  double lyricScale = 1.0;
  PlayerStyle style = PlayerStyle.classic;
  bool offline = false;
  Quality downloadQuality = Quality.lossless;
  String eqPreset = '原声';
  List<double> eqGains = List.filled(5, 0.0);
  bool eqEnabled = true;
  Map<String, int> playCounts = {};
  Map<String, Song> playedSongs = {};
  List<Song> downloads = [];
  bool onboarded = false;
  String lineConfigVersion = '内置';
  List<String> diagnostics = [];
  String? saveError;

  static const _key = 'soda.library.v1';

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        final j = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        liked = _songs(j['liked']);
        recent = _songs(j['recent']);
        playlists = ((j['playlists'] as List?) ?? [])
            .map((e) => Playlist.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();
        searchHistory =
            ((j['history'] as List?) ?? []).map((e) => '$e').toList();
        quality = Quality.values.firstWhere(
          (e) => e.name == j['quality'],
          orElse: () => Quality.master,
        );
        themeMode = ThemeMode.values.firstWhere(
          (e) => e.name == j['theme'],
          orElse: () => ThemeMode.system,
        );
        ambient = (j['ambient'] as num?)?.toDouble() ?? 0.35;
        showTranslation = j['translation'] as bool? ?? true;
        showRomaji = j['romaji'] as bool? ?? false;
        lyricScale = (j['lyricScale'] as num?)?.toDouble() ?? 1.0;
        style = PlayerStyle.values.firstWhere((e) => e.name == j['style'],
            orElse: () => PlayerStyle.classic);
        offline = j['offline'] as bool? ?? false;
        downloadQuality = Quality.values.firstWhere(
            (e) => e.name == j['downloadQuality'],
            orElse: () => Quality.lossless);
        eqPreset = j['eqPreset'] as String? ?? '原声';
        eqGains = ((j['eqGains'] as List?) ?? [])
            .map((e) => (e as num).toDouble())
            .toList();
        if (eqGains.length != 5) eqGains = List.filled(5, 0.0);
        eqEnabled = j['eqEnabled'] as bool? ?? true;
        playCounts = ((j['playCounts'] as Map?) ?? {})
            .map((k, v) => MapEntry('$k', (v as num).toInt()));
        playedSongs = ((j['playedSongs'] as Map?) ?? {}).map((k, v) =>
            MapEntry('$k', Song.fromJson(Map<String, dynamic>.from(v as Map))));
        downloads = _songs(j['downloads']);
        onboarded = j['onboarded'] as bool? ?? false;
        lineConfigVersion = j['lineConfigVersion'] as String? ?? '内置';
        diagnostics =
            ((j['diagnostics'] as List?) ?? []).map((e) => '$e').toList();
      } catch (_) {
        // Corrupt local data must not block startup; start clean.
      }
    }
    notifyListeners();
  }

  List<Song> _songs(dynamic v) => ((v as List?) ?? [])
      .map((e) => Song.fromJson(Map<String, dynamic>.from(e as Map)))
      .toList();

  Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key,
        jsonEncode({
          'liked': liked.map((s) => s.toJson()).toList(),
          'recent': recent.map((s) => s.toJson()).toList(),
          'playlists': playlists.map((p) => p.toJson()).toList(),
          'history': searchHistory,
          'quality': quality.name,
          'theme': themeMode.name,
          'ambient': ambient,
          'translation': showTranslation,
          'romaji': showRomaji,
          'lyricScale': lyricScale,
          'style': style.name,
          'offline': offline,
          'downloadQuality': downloadQuality.name,
          'eqPreset': eqPreset,
          'eqGains': eqGains,
          'eqEnabled': eqEnabled,
          'playCounts': playCounts,
          'playedSongs': playedSongs.map((k, v) => MapEntry(k, v.toJson())),
          'downloads': downloads.map((s) => s.toJson()).toList(),
          'onboarded': onboarded,
          'lineConfigVersion': lineConfigVersion,
          'diagnostics': diagnostics,
        }),
      );
      saveError = null;
    } catch (e) {
      saveError = '资料库保存失败：$e';
    }
    notifyListeners();
  }

  bool isLiked(Song song) => liked.any((s) => s.id == song.id);

  void toggleLiked(Song song) {
    if (isLiked(song)) {
      liked.removeWhere((s) => s.id == song.id);
    } else {
      liked.insert(0, song);
    }
    save();
  }

  void recordPlay(Song song) {
    playCounts[song.id] = (playCounts[song.id] ?? 0) + 1;
    playedSongs[song.id] = song;
    addRecent(song);
  }

  void logDiagnostic(String message) {
    diagnostics.insert(0, '${DateTime.now()} $message');
    if (diagnostics.length > 50) diagnostics = diagnostics.sublist(0, 50);
    save();
  }

  void addRecent(Song song) {
    recent.removeWhere((s) => s.id == song.id);
    recent.insert(0, song);
    if (recent.length > 100) recent = recent.sublist(0, 100);
    save();
  }

  void addHistory(String keyword) {
    searchHistory.remove(keyword);
    searchHistory.insert(0, keyword);
    if (searchHistory.length > 20) {
      searchHistory = searchHistory.sublist(0, 20);
    }
    save();
  }
}

// ------------------------------- player ------------------------------------

enum RepeatMode { off, all, one }

class PlayerCtl extends ChangeNotifier {
  PlayerCtl(this.store) {
    _equalizer = AndroidEqualizer();
    _player = AudioPlayer(
      audioPipeline: AudioPipeline(androidAudioEffects: [_equalizer]),
    );
    _player.positionStream.listen((p) {
      position = p;
      notifyListeners();
    });
    _player.durationStream.listen((d) {
      if (d != null) {
        duration = d;
        notifyListeners();
      }
    });
    _player.playerStateStream.listen((state) {
      playing = state.playing;
      buffering = state.processingState == ProcessingState.loading ||
          state.processingState == ProcessingState.buffering;
      if (state.processingState == ProcessingState.completed) _onCompleted();
      notifyListeners();
    });
    applyEq();
  }

  final Store store;
  late final AudioPlayer _player;
  late final AndroidEqualizer _equalizer;
  List<Song> queue = [];
  int index = -1;
  bool playing = false;
  bool buffering = false;
  bool shuffle = false;
  RepeatMode repeat = RepeatMode.all;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  List<LyricLine> lyricLines = [];
  String? error;
  double volume = 1.0;
  double speed = 1.0;
  Timer? _sleepTimer;
  DateTime? sleepEndsAt;
  bool sleepAfterSong = false;
  double downloadProgress = -1;
  int _generation = 0;

  Song? get current =>
      (index >= 0 && index < queue.length) ? queue[index] : null;

  Future<void> applyEq() async {
    try {
      await _equalizer.setEnabled(store.eqEnabled);
      final params = await _equalizer.parameters;
      final bands = params.bands;
      for (var i = 0; i < bands.length && i < store.eqGains.length; i++) {
        await bands[i].setGain(
            store.eqGains[i].clamp(params.minDecibels, params.maxDecibels));
      }
    } catch (_) {
      // Windows player has no equalizer effect; gains stay saved.
    }
  }

  Future<void> playQueue(List<Song> songs, int start) async {
    queue = List.of(songs);
    await _playAt(start);
  }

  Future<void> _playAt(int i) async {
    if (i < 0 || i >= queue.length) return;
    index = i;
    final song = queue[i];
    final ticket = ++_generation;
    error = null;
    lyricLines = [];
    position = Duration.zero;
    duration = Duration(milliseconds: song.durationMS);
    notifyListeners();
    store.recordPlay(song);
    Api.lyrics(song).then((lines) {
      if (ticket == _generation) {
        lyricLines = lines;
        notifyListeners();
      }
    });
    try {
      final local = store.downloads
          .where((s) => s.id == song.id && s.localPath != null)
          .firstOrNull;
      String address;
      if (local != null && File(local.localPath!).existsSync()) {
        address = local.localPath!;
      } else if (store.offline) {
        throw Exception('离线模式，只显示已下载');
      } else {
        address = await Api.resolve(song, store.quality);
      }
      if (ticket != _generation) return;
      buffering = true;
      notifyListeners();
      await _player.setAudioSource(
        address.startsWith('http')
            ? AudioSource.uri(Uri.parse(address))
            : AudioSource.file(address),
      );
      await _player.setVolume(volume);
      await _player.setSpeed(speed);
      await _player.play();
    } catch (e) {
      if (ticket != _generation) return;
      error = store.offline ? '离线模式，这首还没下载' : '这首歌暂时播不了，换条线路播';
      store.logDiagnostic('播放失败 ${song.name}');
      notifyListeners();
    }
  }

  void _onCompleted() {
    if (sleepAfterSong) {
      sleepAfterSong = false;
      _player.pause();
      notifyListeners();
      return;
    }
    if (repeat == RepeatMode.one) {
      _player.seek(Duration.zero);
      _player.play();
    } else {
      next(auto: true);
    }
  }

  Future<void> toggle() async {
    if (current == null) return;
    if (playing) {
      await _player.pause();
    } else {
      await _player.play();
    }
  }

  Future<void> next({bool auto = false}) async {
    if (queue.isEmpty) return;
    if (shuffle && queue.length > 1) {
      var i = index;
      while (i == index) {
        i = Random().nextInt(queue.length);
      }
      await _playAt(i);
      return;
    }
    if (index + 1 < queue.length) {
      await _playAt(index + 1);
    } else if (repeat == RepeatMode.all || !auto) {
      await _playAt(0);
    }
  }

  Future<void> previous() async {
    if (queue.isEmpty) return;
    if (position.inSeconds > 3) {
      await _player.seek(Duration.zero);
      return;
    }
    await _playAt(index - 1 < 0 ? queue.length - 1 : index - 1);
  }

  Future<void> seek(Duration target) => _player.seek(target);

  Future<void> setVolume(double v) async {
    volume = v.clamp(0.0, 1.0);
    await _player.setVolume(volume);
    notifyListeners();
  }

  Future<void> setSpeed(double v) async {
    speed = v;
    await _player.setSpeed(v);
    notifyListeners();
  }

  void setSleepTimer(int? minutes, {bool afterSong = false}) {
    _sleepTimer?.cancel();
    sleepAfterSong = afterSong;
    sleepEndsAt =
        minutes == null ? null : DateTime.now().add(Duration(minutes: minutes));
    if (minutes != null) {
      _sleepTimer = Timer(Duration(minutes: minutes), () {
        _player.pause();
        sleepEndsAt = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  void removeFromQueue(int i) {
    if (i < 0 || i >= queue.length) return;
    queue.removeAt(i);
    if (i < index) index--;
    notifyListeners();
  }

  void moveInQueue(int from, int to) {
    if (from < 0 || from >= queue.length) return;
    final song = queue.removeAt(from);
    queue.insert(to.clamp(0, queue.length), song);
    notifyListeners();
  }

  int get lyricIndex {
    var idx = -1;
    final t = position.inMilliseconds / 1000;
    for (var i = 0; i < lyricLines.length; i++) {
      if (lyricLines[i].time <= t) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }

  Future<String?> downloadSong(Song song) async {
    final existing = store.downloads
        .where((s) => s.id == song.id && s.localPath != null)
        .firstOrNull;
    if (existing != null && File(existing.localPath!).existsSync()) {
      return existing.localPath;
    }
    final address = await Api.resolve(song, store.downloadQuality);
    if (!address.startsWith('http')) return address;
    final dir = await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/Downloads');
    await folder.create(recursive: true);
    final safe =
        '${song.name} - ${song.artist}'.replaceAll(RegExp(r'[\/:*?"<>|]'), '_');
    final ext = address.toLowerCase().contains('.flac')
        ? 'flac'
        : address.toLowerCase().contains('.m4a')
            ? 'm4a'
            : 'mp3';
    final file = File('${folder.path}/$safe.$ext');
    downloadProgress = 0;
    notifyListeners();
    try {
      final client = http.Client();
      final res = await client.send(http.Request('GET', Uri.parse(address)));
      if (res.statusCode != 200) throw Exception('下载失败');
      final total = res.contentLength ?? 0;
      var received = 0;
      final sink = file.openWrite();
      await for (final chunk in res.stream) {
        received += chunk.length;
        sink.add(chunk);
        if (total > 0) {
          downloadProgress = received / total;
          notifyListeners();
        }
      }
      await sink.close();
      client.close();
    } finally {
      downloadProgress = -1;
      notifyListeners();
    }
    final saved = Song.fromJson(song.toJson())..localPath = file.path;
    store.downloads.removeWhere((s) => s.id == song.id);
    store.downloads.insert(0, saved);
    store.save();
    return file.path;
  }

  Future<String?> downloadCurrent() async {
    final song = current;
    if (song == null) return null;
    return downloadSong(song);
  }
}

// ---------------------------- glass design ---------------------------------

/// Liquid-glass surface: backdrop blur, translucent fill, bright top
/// edge and a soft shadow, matching the iOS floating capsules.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.radius = SodaLayout.cardRadius,
    this.padding,
    this.blur = 24,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final double blur;

  @override
  Widget build(BuildContext context) {
    // UI 3.0: floating chrome uses the deep-glass surface. A zero blur
    // keeps the layered fill and shadow without a backdrop filter.
    return SodaSurface(
      radius: radius,
      padding: padding,
      blur: blur > 0,
      child: child,
    );
  }
}

class AmbientBackground extends StatelessWidget {
  const AmbientBackground({
    super.key,
    required this.child,
    this.cover,
    this.intensity = 0.35,
  });
  final Widget child;
  final String? cover;

  /// iOS ambient intensity: 0.35 by default, 0 turns the wash off.
  final double intensity;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final strength = intensity.clamp(0.0, 1.0).toDouble();
    return Stack(
      fit: StackFit.expand,
      children: [
        // The blurred wash repaints on its own layer, never with content.
        RepaintBoundary(
          child: Container(
            color: dark ? const Color(0xFF101112) : const Color(0xFFF6F5F2),
          ),
        ),
        if (cover != null && strength > 0.01)
          Opacity(
            // iOS wash tops out at 0.18 light / 0.26 dark at full
            // intensity; the raw cover needs a veil on top, so the
            // cover itself runs a little stronger underneath it.
            opacity: (dark ? 0.55 : 0.45) * strength,
            child: Image.network(
              cover!,
              fit: BoxFit.cover,
              // The wash is blurred to nothing; decode it small.
              cacheWidth: 320,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        if (cover != null && strength > 0.01)
          BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: dark
                      ? [
                          Colors.black.withValues(alpha: 0.30),
                          Colors.black.withValues(alpha: 0.58),
                        ]
                      : [
                          Colors.white.withValues(alpha: 0.48),
                          Colors.white.withValues(alpha: 0.80),
                        ],
                ),
              ),
            ),
          ),
        child,
      ],
    );
  }
}

class Cover extends StatelessWidget {
  const Cover({super.key, this.url, this.size = 52, this.radius});
  final String? url;
  final double size;

  /// Null follows iOS CoverView: 10 up to 60pt, 18 above it.
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final r = radius ?? (size > 60 ? 18.0 : 10.0);
    final shape = BorderRadius.circular(r);
    final placeholder = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            sodaLight.withValues(alpha: 0.35),
            sodaDeep.withValues(alpha: 0.45),
          ],
        ),
      ),
      child: Icon(
        CupertinoIcons.music_note,
        color: Colors.white.withValues(alpha: 0.85),
        size: size * 0.4,
      ),
    );
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.14),
            blurRadius: size > 60 ? 14 : 5,
            offset: Offset(0, size > 60 ? 8 : 2),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        child: Stack(
          fit: StackFit.expand,
          children: [
            placeholder,
            if (url != null)
              AnimatedSwitcher(
                duration: SodaMotion.of(context, SodaMotion.standard),
                child: Image.network(
                  url!,
                  key: ValueKey(url),
                  fit: BoxFit.cover,
                  cacheWidth: (size * 3).round().clamp(96, 1200),
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: shape,
                border: Border.all(
                  color: Colors.black.withValues(alpha: 0.07),
                  width: 0.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// iOS SongRow: 52 artwork, 12 spacing, body-medium title,
/// footnote artist, caption2 duration, 68 min height, playing
/// row on a pale accent gradient (radius 14) with a waveform.
class SongRow extends StatelessWidget {
  const SongRow({
    super.key,
    required this.song,
    required this.onTap,
    this.playing = false,
    this.trailing,
    this.liked,
    this.onLike,
    this.outerInset = 10,
  });
  final Song song;
  final VoidCallback onTap;
  final bool playing;
  final Widget? trailing;

  /// When [onLike] is set the row shows the iOS heart button
  /// (36x44) after the duration, like the iOS row.
  final bool? liked;
  final VoidCallback? onLike;

  /// Horizontal padding outside the playing highlight; rows
  /// already inside a card pass 0.
  final double outerInset;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = dark ? sodaAccentDark : sodaRed;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: outerInset),
      child: SodaPressable(
        radius: 14,
        onTap: onTap,
        semanticLabel: '${song.name}，${song.artist}',
        child: Container(
          constraints: const BoxConstraints(minHeight: SodaLayout.rowHeight),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: playing
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: LinearGradient(
                    colors: [
                      sodaRed.withValues(alpha: 0.11),
                      sodaRed.withValues(alpha: 0.04),
                    ],
                  ),
                  border: Border.all(
                    color: sodaRed.withValues(alpha: 0.18),
                    width: 0.5,
                  ),
                )
              : null,
          child: Row(
            children: [
              Cover(url: song.cover, size: SodaLayout.trackArtwork),
              const SizedBox(width: SodaLayout.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      song.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.2,
                        color: playing ? accent : scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: SodaLayout.sm),
              if (trailing != null)
                trailing!
              else if (playing)
                SodaEqualizer(color: accent)
              else
                Text(
                  song.durationText,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                ),
              if (onLike != null)
                SizedBox(
                  width: 36,
                  height: SodaLayout.touchTarget,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    onPressed: onLike,
                    icon: Icon(
                      liked == true
                          ? CupertinoIcons.heart_fill
                          : CupertinoIcons.heart,
                      size: 19,
                      color: liked == true ? accent : scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// iOS SodaSectionHeader: title2 bold, footnote subtitle.
class SectionHeader extends StatelessWidget {
  const SectionHeader(
      {super.key, required this.title, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.4,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// iOS SodaQuickAction: 38 icon tile radius 10, headline title,
/// caption detail, count top-right, min height 112, padding 16,
/// card radius 18.
class QuickAction extends StatelessWidget {
  const QuickAction({
    super.key,
    required this.title,
    required this.detail,
    required this.icon,
    required this.onTap,
    this.count,
    this.emphasized = false,
  });
  final String title;
  final String detail;
  final IconData icon;
  final VoidCallback onTap;
  final int? count;
  final bool emphasized;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    return SodaPressable(
      radius: SodaLayout.cardRadius,
      onTap: onTap,
      semanticLabel: title,
      child: SodaSurface(
        hoverLift: true,
        accented: emphasized,
        child: Container(
          constraints: const BoxConstraints(minHeight: 112),
          padding: const EdgeInsets.all(SodaLayout.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      borderRadius:
                          BorderRadius.circular(SodaLayout.controlRadius),
                      gradient: emphasized ? sodaGradient : null,
                      color: emphasized
                          ? null
                          : sodaAccentSoft.withValues(
                              alpha: dark ? 0.22 : 0.75),
                    ),
                    child: Icon(
                      icon,
                      size: 18,
                      color: emphasized
                          ? Colors.white
                          : (dark ? sodaAccentDark : sodaRed),
                    ),
                  ),
                  const Spacer(),
                  if (count != null)
                    Text(
                      '$count',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: SodaLayout.md),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// iOS SodaChip: capsule, 44 min height, gradient when selected.
class SodaChip extends StatelessWidget {
  const SodaChip({
    super.key,
    required this.title,
    required this.onTap,
    this.icon,
    this.selected = false,
  });
  final String title;
  final VoidCallback onTap;
  final IconData? icon;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = selected ? Colors.white : scheme.onSurface;
    return SodaPressable(
      radius: 999,
      onTap: onTap,
      semanticLabel: title,
      selected: selected,
      child: AnimatedContainer(
        duration: SodaMotion.of(context, SodaMotion.fast),
        curve: SodaMotion.enter,
        constraints: const BoxConstraints(minHeight: SodaLayout.touchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: selected ? sodaGradient : null,
          color: selected ? null : scheme.surface.withValues(alpha: 0.9),
          border: Border.all(
            color: selected ? Colors.transparent : scheme.outline,
            width: 0.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13, color: fg),
              const SizedBox(width: 6),
            ],
            Text(
              title,
              maxLines: 1,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// iOS SodaResultCard: 58 artwork radius 14 (or circle), padding
/// 12, card radius 18, badge capsule, chevron.
class ResultCard extends StatelessWidget {
  const ResultCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.cover,
    this.circular = false,
    this.badge,
  });
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final String? cover;
  final bool circular;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          SodaLayout.inset, 0, SodaLayout.inset, SodaLayout.sm),
      child: SodaPressable(
        radius: SodaLayout.cardRadius,
        onTap: onTap,
        semanticLabel: '$title，$subtitle',
        child: SodaSurface(
          hoverLift: true,
          child: Container(
            padding: const EdgeInsets.all(SodaLayout.md),
            child: Row(
              children: [
                Cover(
                  url: cover,
                  size: 58,
                  radius: circular ? 999 : 14,
                ),
                const SizedBox(width: SodaLayout.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: SodaLayout.sm),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      color:
                          sodaAccentSoft.withValues(alpha: dark ? 0.25 : 0.8),
                    ),
                    child: Text(
                      badge!,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: dark ? sodaAccentDark : sodaRed,
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 4),
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 13,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// iOS SodaEmptyState: accent icon, headline, subheadline
/// message, 24 padding.
class SodaEmptyState extends StatelessWidget {
  const SodaEmptyState({
    super.key,
    required this.title,
    required this.icon,
    this.message,
  });
  final String title;
  final IconData icon;
  final String? message;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.all(SodaLayout.xxl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 24, color: dark ? sodaAccentDark : sodaRed),
          const SizedBox(height: SodaLayout.md),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (message != null) ...[
            const SizedBox(height: SodaLayout.md),
            Text(
              message!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// iOS PlayShuffleActions: two 54pt capsules, gradient play,
/// material shuffle, spacing 12.
class PlayShuffleActions extends StatelessWidget {
  const PlayShuffleActions({
    super.key,
    required this.songs,
    required this.player,
  });
  final List<Song> songs;
  final PlayerCtl player;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    Widget capsule({
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
      required bool primary,
    }) {
      return Expanded(
        child: SodaPressable(
          radius: 999,
          onTap: onTap,
          semanticLabel: label,
          child: Container(
            height: 54,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              gradient: primary ? sodaGradient : null,
              color: primary ? null : scheme.surface.withValues(alpha: 0.88),
              border: Border.all(
                color: primary
                    ? Colors.white.withValues(alpha: 0.28)
                    : scheme.outline,
                width: 0.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: primary
                      ? sodaRed.withValues(alpha: 0.22)
                      : Colors.black.withValues(alpha: 0.10),
                  blurRadius: primary ? 10 : 8,
                  offset: Offset(0, primary ? 4 : 3),
                ),
              ],
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 17,
                    color: primary
                        ? Colors.white
                        : (dark ? sodaAccentDark : sodaRed)),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                    color: primary
                        ? Colors.white
                        : (dark ? sodaAccentDark : sodaRed),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        capsule(
          icon: CupertinoIcons.play_fill,
          label: '播放',
          primary: true,
          onTap: songs.isEmpty
              ? null
              : () {
                  player.shuffle = false;
                  player.playQueue(songs, 0);
                },
        ),
        const SizedBox(width: SodaLayout.md),
        capsule(
          icon: CupertinoIcons.shuffle,
          label: '随机播放',
          primary: false,
          onTap: songs.isEmpty
              ? null
              : () {
                  player.shuffle = true;
                  player.playQueue(songs, Random().nextInt(songs.length));
                },
        ),
      ],
    );
  }
}

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
  );
}

// --------------------------------- app -------------------------------------

class SodaApp extends StatefulWidget {
  const SodaApp({super.key});
  @override
  State<SodaApp> createState() => _SodaAppState();
}

class _SodaAppState extends State<SodaApp> {
  final store = Store();
  late final player = PlayerCtl(store);

  @override
  void initState() {
    super.initState();
    store.load();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        return MaterialApp(
          title: 'Soda',
          debugShowCheckedModeBanner: false,
          themeMode: store.themeMode,
          theme: _theme(Brightness.light),
          darkTheme: _theme(Brightness.dark),
          home: Shell(store: store, player: player),
        );
      },
    );
  }

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    // SodaTheme values from the iOS design system.
    final scheme = ColorScheme.fromSeed(
      seedColor: sodaRed,
      brightness: brightness,
    ).copyWith(
      primary: dark ? sodaAccentDark : sodaRed,
      primaryContainer: sodaAccentSoft,
      surface: dark ? const Color(0xFF1A1C1F) : Colors.white,
      onSurface: dark ? const Color(0xFFF5F5F2) : const Color(0xFF191A1C),
      onSurfaceVariant:
          dark ? const Color(0xFFA5A8AE) : const Color(0xFF777A80),
      outline: dark ? const Color(0xFF303337) : const Color(0xFFE6E4DF),
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      // UI 3.0: one type ramp everywhere, visible keyboard focus,
      // quiet hover, deep-glass sheets and snackbars.
      textTheme: TextTheme(
        displaySmall: SodaType.largeTitle(scheme.onSurface),
        titleLarge: SodaType.title(scheme.onSurface),
        titleMedium: SodaType.headline(scheme.onSurface),
        bodyLarge: SodaType.body(scheme.onSurface),
        bodyMedium: SodaType.body(scheme.onSurface),
        bodySmall: SodaType.footnote(scheme.onSurfaceVariant),
        labelSmall: SodaType.caption(scheme.onSurfaceVariant),
      ),
      focusColor: sodaRed.withValues(alpha: 0.16),
      hoverColor: scheme.onSurface.withValues(alpha: 0.045),
      highlightColor: sodaRed.withValues(alpha: 0.08),
      splashColor: sodaRed.withValues(alpha: 0.10),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.windows: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
        },
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: dark ? const Color(0xFF1E2023) : Colors.white,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(SodaLayout.sheetRadius),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor:
            dark ? const Color(0xFF2A2C30) : const Color(0xFF232428),
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(
          scheme.onSurface.withValues(alpha: 0.28),
        ),
        radius: const Radius.circular(999),
        thickness: WidgetStateProperty.all(5),
      ),
      scaffoldBackgroundColor:
          dark ? const Color(0xFF101112) : const Color(0xFFF6F5F2),
      fontFamilyFallback: const ['Microsoft YaHei UI', 'PingFang SC'],
      // Settings controls take the muted accent, as on iOS.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? Colors.white : null,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? sodaMuted : null,
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: sodaMuted,
        thumbColor: sodaMuted,
        inactiveTrackColor: scheme.outline,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.onSurface.withValues(alpha: 0.08),
        thickness: 0.5,
        space: 0.5,
      ),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int tab = 0;
  bool queueOpen = false;

  void _select(int i) => setState(() => tab = i);

  @override
  Widget build(BuildContext context) {
    if (!widget.store.onboarded) {
      return OnboardingPage(onDone: () {
        widget.store.onboarded = true;
        widget.store.save();
        setState(() {});
      });
    }
    // iOS tab order: search, roam, library, settings.
    final pages = [
      SearchPage(store: widget.store, player: widget.player),
      RoamPage(
        store: widget.store,
        player: widget.player,
        onSearch: () => _select(0),
        onLibrary: () => _select(2),
      ),
      LibraryPage(store: widget.store, player: widget.player),
      SettingsPage(store: widget.store, player: widget.player),
    ];
    return AnimatedBuilder(
      animation: widget.player,
      builder: (context, _) {
        final player = widget.player;
        return CallbackShortcuts(
          // Desktop keyboard: Ctrl+K search, Ctrl+1..4 tabs, media keys.
          // Plain keys are left alone so text fields keep working.
          bindings: {
            const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
                _select(0),
            for (var i = 0; i < 4; i++)
              SingleActivator(
                [
                  LogicalKeyboardKey.digit1,
                  LogicalKeyboardKey.digit2,
                  LogicalKeyboardKey.digit3,
                  LogicalKeyboardKey.digit4,
                ][i],
                control: true,
              ): () => _select(i),
            const SingleActivator(LogicalKeyboardKey.mediaPlayPause):
                player.toggle,
            const SingleActivator(LogicalKeyboardKey.mediaTrackNext): () =>
                player.next(),
            const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious):
                player.previous,
          },
          child: Focus(
            autofocus: true,
            child: PopScope(
              // Android back: leave the queue / return to search first,
              // only exit the app from the search tab.
              canPop: tab == 0 && !queueOpen,
              onPopInvokedWithResult: (didPop, _) {
                if (didPop) return;
                if (queueOpen) {
                  setState(() => queueOpen = false);
                } else if (tab != 0) {
                  _select(0);
                }
              },
              child: Scaffold(
                body: AmbientBackground(
                  cover: player.current?.cover,
                  intensity: widget.store.ambient,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final layout =
                          SodaBreakpoints.layoutFor(constraints.maxWidth);
                      final sideNav = SodaBreakpoints.usesSideNav(layout);
                      final showQueue = sideNav && queueOpen;
                      final content = _contentColumn(
                        context,
                        pages: pages,
                        layout: layout,
                        sideNav: sideNav,
                      );
                      if (!sideNav) return content;
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(
                            width: SodaBreakpoints.sideNavWidth,
                            child: SafeArea(
                              right: false,
                              child: SodaSideNav(
                                tab: tab,
                                onSelect: _select,
                                queueOpen: queueOpen,
                                queueCount: player.queue.length,
                                onToggleQueue: () =>
                                    setState(() => queueOpen = !queueOpen),
                              ),
                            ),
                          ),
                          Expanded(child: content),
                          AnimatedContainer(
                            duration:
                                SodaMotion.of(context, SodaMotion.standard),
                            curve: SodaMotion.enter,
                            width:
                                showQueue ? SodaBreakpoints.queuePanelWidth : 0,
                            child: showQueue
                                ? SafeArea(
                                    left: false,
                                    child: SodaQueuePanel(
                                      songs: player.queue,
                                      currentIndex: player.index,
                                      playing: player.playing,
                                      onTapSong: (i) =>
                                          player.playQueue(player.queue, i),
                                      onRemove: player.removeFromQueue,
                                      onClose: () =>
                                          setState(() => queueOpen = false),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _contentColumn(
    BuildContext context, {
    required List<Widget> pages,
    required SodaShellLayout layout,
    required bool sideNav,
  }) {
    final player = widget.player;
    final hasSong = player.current != null;
    // Bottom chrome height: capsule (+ mini player) on compact,
    // mini player alone when the side nav carries navigation.
    final bottomInset =
        sideNav ? (hasSong ? 84.0 : 16.0) : (hasSong ? 148.0 : 84.0);
    return Stack(
      children: [
        Positioned.fill(
          child: Padding(
            padding: EdgeInsets.only(bottom: bottomInset),
            child: AdaptiveContent(
              maxWidth: SodaBreakpoints.contentMaxWidth(layout),
              child: SafeArea(
                bottom: false,
                child: IndexedStack(
                  index: tab,
                  children: [
                    for (var i = 0; i < pages.length; i++)
                      AnimatedOpacity(
                        opacity: tab == i ? 1 : 0,
                        duration: SodaMotion.of(context, SodaMotion.fast),
                        curve: SodaMotion.enter,
                        child: pages[i],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 12,
          child: AdaptiveContent(
            shrinkHeight: true,
            maxWidth: SodaBreakpoints.contentMaxWidth(layout),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasSong) ...[
                    MiniPlayer(store: widget.store, player: player),
                    if (!sideNav) const SizedBox(height: SodaLayout.sm),
                  ],
                  if (!sideNav)
                    Glass(
                      radius: 999,
                      padding: const EdgeInsets.symmetric(
                        horizontal: SodaLayout.sm,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          for (var i = 0; i < sodaNavDestinations.length; i++)
                            _navItem(i),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _navItem(int i) {
    final destination = sodaNavDestinations[i];
    final selected = tab == i;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final color = selected
        ? (dark ? sodaAccentDark : sodaRed)
        : Theme.of(context).colorScheme.onSurfaceVariant;
    return SodaPressable(
      radius: 999,
      onTap: () => _select(i),
      semanticLabel: destination.label,
      selected: selected,
      child: AnimatedContainer(
        duration: SodaMotion.of(context, SodaMotion.fast),
        curve: SodaMotion.enter,
        constraints: const BoxConstraints(minWidth: 64),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: selected
              ? LinearGradient(
                  colors: [
                    sodaRed.withValues(alpha: 0.16),
                    sodaRed.withValues(alpha: 0.07),
                  ],
                )
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedScale(
              scale: selected ? 1.08 : 1,
              duration: SodaMotion.of(context, SodaMotion.fast),
              curve: SodaMotion.enter,
              child: Icon(destination.icon, size: 22, color: color),
            ),
            const SizedBox(height: 2),
            Text(
              destination.label,
              style: TextStyle(
                fontSize: 10,
                color: color,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// iOS MiniPlayer bar: 30 artwork radius 9, title 12 semibold,
/// artist caption2, 44pt controls (prev/next 15 secondary, play
/// 16 on a pale circle), progress line inset along the bottom.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  Widget build(BuildContext context) {
    final song = player.current!;
    final scheme = Theme.of(context).colorScheme;
    final total = player.duration.inMilliseconds;
    final progress = total <= 0
        ? 0.0
        : (player.position.inMilliseconds / total).clamp(0.0, 1.0);
    void open() => Navigator.of(context).push(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => PlayerPage(store: store, player: player),
          ),
        );
    Widget control(IconData icon, double size, VoidCallback onPressed,
        {bool circled = false, Color? color, String? label}) {
      return SodaRoundIconButton(
        icon: icon,
        size: size,
        filled: circled,
        color: color,
        semanticLabel: label,
        onTap: onPressed,
      );
    }

    return Glass(
      radius: 999,
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 6, 9),
            child: Row(
              children: [
                Expanded(
                  child: SodaPressable(
                    radius: 999,
                    onTap: open,
                    semanticLabel: '打开播放页：${song.name}',
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Cover(url: song.cover, size: 30, radius: 9),
                        const SizedBox(width: SodaLayout.sm),
                        if (player.playing) ...[
                          const SodaEqualizer(),
                          const SizedBox(width: SodaLayout.sm),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                song.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                player.buffering ? '加载中…' : song.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: SodaLayout.xs),
                control(CupertinoIcons.backward_fill, 15, player.previous,
                    color: scheme.onSurfaceVariant, label: '上一首'),
                control(
                  player.buffering
                      ? CupertinoIcons.hourglass
                      : player.playing
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                  16,
                  player.toggle,
                  circled: true,
                  label: player.playing ? '暂停' : '播放',
                ),
                control(CupertinoIcons.forward_fill, 15, () => player.next(),
                    color: scheme.onSurfaceVariant, label: '下一首'),
              ],
            ),
          ),
          Positioned(
            left: 14,
            right: 14,
            bottom: 3,
            child: SodaProgressLine(progress: progress),
          ),
        ],
      ),
    );
  }
}

// -------------------------------- pages ------------------------------------

/// iOS SodaPageHeader: caption-bold tracked eyebrow in accent,
/// largeTitle bold (-0.8), subheadline secondary subtitle.
/// Pages sit at the 20 inset with 8 top spacing, as on iOS.
class PageHeader extends StatelessWidget {
  const PageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.eyebrow,
    this.trailing,
  });
  final String title;
  final String? subtitle;
  final String? eyebrow;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return FadeSlideIn(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            SodaLayout.inset, SodaLayout.sm, SodaLayout.inset, 0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (eyebrow != null) ...[
                    Text(
                      eyebrow!.toUpperCase(),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.6,
                        color: dark ? sodaAccentDark : sodaRed,
                      ),
                    ),
                    const SizedBox(height: SodaLayout.xs),
                  ],
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 34,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.8,
                      height: 1.12,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: SodaLayout.xs),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      style: TextStyle(
                        fontSize: 15,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      ),
    );
  }
}

class RoamPage extends StatefulWidget {
  const RoamPage({
    super.key,
    required this.store,
    required this.player,
    this.onSearch,
    this.onLibrary,
  });
  final Store store;
  final PlayerCtl player;
  final VoidCallback? onSearch;
  final VoidCallback? onLibrary;
  @override
  State<RoamPage> createState() => _RoamPageState();
}

class _RoamPageState extends State<RoamPage> {
  List<Song> roamSongs = [];
  Store get store => widget.store;
  PlayerCtl get player => widget.player;
  @override
  void initState() {
    super.initState();
    _loadRoam();
  }

  Future<void> _loadRoam() async {
    final songs = await ApiExtra.roam();
    if (mounted) setState(() => roamSongs = songs);
  }

  // iOS RoamView: inset 20, section spacing 24, top spacing 8.
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final hour = DateTime.now().hour;
        final greeting = hour >= 5 && hour < 11
            ? '早上好'
            : hour >= 11 && hour < 14
                ? '中午好'
                : hour >= 14 && hour < 18
                    ? '下午好'
                    : '晚上好';
        final hasHistory = store.recent.isNotEmpty || store.liked.isNotEmpty;
        final continueSong = player.current ??
            (store.recent.isEmpty ? null : store.recent.first);
        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            PageHeader(
              eyebrow: 'Soda · Roam',
              title: greeting,
              subtitle: hasHistory ? '从你常听的歌出发，继续往下听。' : '先播几首，Soda 会逐渐整理你的漫游。',
            ),
            const SizedBox(height: SodaLayout.xxl),
            _searchEntry(context),
            if (continueSong != null) ...[
              const SizedBox(height: SodaLayout.xxl),
              _continueCard(context, continueSong),
            ],
            if (store.recent.isNotEmpty) ...[
              const SizedBox(height: SodaLayout.xxl),
              _recentSection(context),
            ],
            const SizedBox(height: SodaLayout.xxl),
            _recommendationSection(context, hasHistory),
            const SizedBox(height: SodaLayout.xxl),
            _quickSection(context),
            if (store.liked.isNotEmpty) ...[
              const SizedBox(height: SodaLayout.xxl),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
                child: SectionHeader(
                  title: '我喜欢的音乐',
                  subtitle: '共 ${store.liked.length} 首',
                ),
              ),
              const SizedBox(height: SodaLayout.md),
              for (var i = 0; i < min(store.liked.length, 10); i++)
                SongRow(
                  song: store.liked[i],
                  playing: player.current?.id == store.liked[i].id,
                  onTap: () => player.playQueue(store.liked, i),
                ),
            ],
            const SizedBox(height: SodaLayout.xxl),
          ],
        );
      },
    );
  }

  Widget _searchEntry(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
      child: Material(
        color: scheme.surface.withValues(alpha: 0.88),
        borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
          onTap: widget.onSearch,
          child: Container(
            padding: const EdgeInsets.all(SodaLayout.lg),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
              border: Border.all(
                color: scheme.onSurface.withValues(alpha: 0.07),
                width: 0.5,
              ),
            ),
            child: Row(
              children: [
                Icon(CupertinoIcons.search,
                    size: 18, color: dark ? sodaAccentDark : sodaRed),
                const SizedBox(width: SodaLayout.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '想听什么？',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '歌曲、歌手、专辑、歌单',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  CupertinoIcons.arrow_up_right,
                  size: 12,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _continueCard(BuildContext context, Song song) {
    final scheme = Theme.of(context).colorScheme;
    final isCurrent = player.current?.id == song.id;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: player.current == null ? '继续播放' : '正在播放',
            subtitle: '接着刚才的音乐',
          ),
          const SizedBox(height: SodaLayout.md),
          Container(
            padding: const EdgeInsets.all(SodaLayout.lg),
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(SodaLayout.heroCoverRadius),
              border: Border.all(
                color: scheme.onSurface.withValues(alpha: 0.07),
                width: 0.5,
              ),
            ),
            child: Row(
              children: [
                Cover(url: song.cover, size: 76),
                const SizedBox(width: SodaLayout.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: SodaLayout.xs),
                      Text(
                        song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (song.album.isNotEmpty) ...[
                        const SizedBox(height: SodaLayout.xs),
                        Text(
                          song.album,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color:
                                scheme.onSurfaceVariant.withValues(alpha: 0.75),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: SodaLayout.md),
                Material(
                  color: Colors.transparent,
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () {
                      if (isCurrent) {
                        player.toggle();
                      } else {
                        player.playQueue(
                            store.recent.isEmpty ? [song] : store.recent,
                            store.recent.indexOf(song).clamp(0, 1 << 30));
                      }
                    },
                    child: Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: sodaGradient,
                        boxShadow: [
                          BoxShadow(
                            color: sodaRed.withValues(alpha: 0.28),
                            blurRadius: 12,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Icon(
                        isCurrent && player.playing
                            ? CupertinoIcons.pause_fill
                            : CupertinoIcons.play_fill,
                        size: 20,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _recentSection(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: SodaLayout.inset),
          child: SectionHeader(title: '最近播放', subtitle: '点封面直接播放'),
        ),
        const SizedBox(height: SodaLayout.md),
        SizedBox(
          height: 118 + SodaLayout.sm + 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
            itemCount: min(store.recent.length, 12),
            separatorBuilder: (_, __) => const SizedBox(width: SodaLayout.md),
            itemBuilder: (context, i) {
              final song = store.recent[i];
              return InkWell(
                borderRadius: BorderRadius.circular(18),
                onTap: () => player.playQueue(store.recent, i),
                child: SizedBox(
                  width: 118,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Cover(url: song.cover, size: 118),
                      const SizedBox(height: SodaLayout.sm),
                      Text(
                        song.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _recommendationSection(BuildContext context, bool hasHistory) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: '为你漫游',
            subtitle: '按你平时播放的歌推荐',
            trailing: roamSongs.isEmpty
                ? null
                : SodaChip(
                    title: '换一批',
                    icon: CupertinoIcons.arrow_2_circlepath,
                    selected: true,
                    onTap: _loadRoam,
                  ),
          ),
          const SizedBox(height: SodaLayout.md),
          if (roamSongs.isEmpty) ...[
            SodaEmptyState(
              title: hasHistory ? '暂时没有新推荐' : '先播放几首歌',
              icon: CupertinoIcons.dot_radiowaves_left_right,
              message: hasHistory ? '换一批再试一次。' : '有播放记录后，这里会出现更合口味的推荐。',
            ),
            SodaChip(
              title: hasHistory ? '换一批' : '去搜索',
              icon: hasHistory
                  ? CupertinoIcons.arrow_2_circlepath
                  : CupertinoIcons.search,
              selected: true,
              onTap: hasHistory ? _loadRoam : (widget.onSearch ?? () {}),
            ),
          ] else ...[
            PlayShuffleActions(songs: roamSongs, player: player),
            const SizedBox(height: SodaLayout.md),
            for (var i = 0; i < min(roamSongs.length, 10); i++) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: SodaLayout.xs),
                decoration: BoxDecoration(
                  color: scheme.onSurface.withValues(alpha: 0.025),
                  borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
                ),
                child: SongRow(
                  outerInset: 0,
                  song: roamSongs[i],
                  playing: player.current?.id == roamSongs[i].id,
                  onTap: () => player.playQueue(roamSongs, i),
                ),
              ),
              if (i < min(roamSongs.length, 10) - 1)
                const SizedBox(height: SodaLayout.sm),
            ],
          ],
        ],
      ),
    );
  }

  Widget _quickSection(BuildContext context) {
    void go() => widget.onLibrary?.call();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(title: '快捷入口', subtitle: '收藏、歌单和离线音乐'),
          const SizedBox(height: SodaLayout.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: QuickAction(
                  title: '我喜欢',
                  detail: '收藏的歌曲',
                  icon: CupertinoIcons.heart_fill,
                  count: store.liked.length,
                  emphasized: true,
                  onTap: go,
                ),
              ),
              const SizedBox(width: SodaLayout.md),
              Expanded(
                child: QuickAction(
                  title: '我的歌单',
                  detail: '整理你的收藏',
                  icon: CupertinoIcons.music_note_list,
                  count: store.playlists.length,
                  onTap: go,
                ),
              ),
            ],
          ),
          const SizedBox(height: SodaLayout.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: QuickAction(
                  title: '已下载',
                  detail: '断网也能听',
                  icon: CupertinoIcons.arrow_down_circle_fill,
                  count: store.downloads.length,
                  onTap: go,
                ),
              ),
              const SizedBox(width: SodaLayout.md),
              Expanded(
                child: QuickAction(
                  title: '听歌报告',
                  detail: '看看最近听了什么',
                  icon: CupertinoIcons.chart_bar_fill,
                  onTap: go,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final controller = TextEditingController();
  bool searchFocused = false;
  List<Song> results = [];
  SearchBundle? bundle;
  String category = '单曲';
  List<String> hot = [];
  bool loading = false;
  String? error;
  Timer? debounce;
  int generation = 0;

  @override
  void initState() {
    super.initState();
    Api.hotSearch().then((v) {
      if (mounted) setState(() => hot = v);
    });
  }

  @override
  void dispose() {
    debounce?.cancel();
    controller.dispose();
    super.dispose();
  }

  Future<void> runSearch(String keyword) async {
    final word = keyword.trim();
    if (word.isEmpty) {
      setState(() {
        results = [];
        error = null;
        loading = false;
      });
      return;
    }
    final ticket = ++generation;
    setState(() {
      loading = true;
      error = null;
    });
    widget.store.addHistory(word);
    try {
      final foundBundle = await ApiExtra.searchAll(word);
      final found = foundBundle.songs;
      if (!mounted || ticket != generation) return;
      setState(() {
        results = found;
        bundle = foundBundle;
        loading = false;
        if (found.isEmpty) error = '没有找到，换个关键词试试';
      });
    } catch (_) {
      if (!mounted || ticket != generation) return;
      setState(() {
        loading = false;
        error = '搜索失败，检查网络后重试';
      });
    }
  }

  // iOS SearchView: page header, system search field, category
  // chips, history chips, ranked hot list, result cards.
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = dark ? sodaAccentDark : sodaRed;
    final searched = results.isNotEmpty || bundle != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        PageHeader(
          eyebrow: 'Soda · Search',
          title: '搜索',
          subtitle: searched ? '结果按单曲、歌手、专辑和歌单整理。' : '输入歌名或歌手，马上开听。',
        ),
        const SizedBox(height: SodaLayout.md),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
          child: AnimatedContainer(
            duration: SodaMotion.of(context, SodaMotion.fast),
            curve: SodaMotion.enter,
            height: 48,
            decoration: BoxDecoration(
              color: scheme.surface.withValues(alpha: dark ? 0.10 : 0.72),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: searchFocused
                    ? accent.withValues(alpha: 0.65)
                    : scheme.onSurface.withValues(alpha: 0.08),
                width: searchFocused ? 1.5 : 0.5,
              ),
              boxShadow: searchFocused
                  ? [
                      BoxShadow(
                        color: sodaRed.withValues(alpha: 0.16),
                        blurRadius: 16,
                        offset: const Offset(0, 5),
                      ),
                    ]
                  : null,
            ),
            child: Focus(
              onFocusChange: (value) => setState(() => searchFocused = value),
              child: TextField(
                controller: controller,
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 17),
                decoration: InputDecoration(
                  hintText: '搜索歌曲、歌手、专辑、歌单',
                  hintStyle: TextStyle(
                    fontSize: 17,
                    color: scheme.onSurfaceVariant,
                  ),
                  prefixIcon: Icon(
                    CupertinoIcons.search,
                    size: 17,
                    color: scheme.onSurfaceVariant,
                  ),
                  suffixIcon: controller.text.isEmpty
                      ? null
                      : IconButton(
                          icon: Icon(
                            CupertinoIcons.xmark_circle_fill,
                            size: 17,
                            color:
                                scheme.onSurfaceVariant.withValues(alpha: 0.7),
                          ),
                          onPressed: () {
                            controller.clear();
                            setState(() {
                              results = [];
                              bundle = null;
                              error = null;
                            });
                          },
                        ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 9),
                ),
                onChanged: (value) {
                  setState(() {});
                  debounce?.cancel();
                  debounce = Timer(
                    const Duration(milliseconds: 450),
                    () => runSearch(value),
                  );
                },
                onSubmitted: runSearch,
              ),
            ),
          ),
        ),
        const SizedBox(height: SodaLayout.md),
        Expanded(
          child: loading && results.isEmpty
              ? const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SodaEqualizer(),
                      SizedBox(height: SodaLayout.md),
                      Text('搜索中'),
                    ],
                  ),
                )
              : results.isNotEmpty || bundle != null
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                              horizontal: SodaLayout.inset),
                          child: Row(
                            children: [
                              for (final c in ['单曲', '歌手', '专辑', '歌单'])
                                Padding(
                                  padding: const EdgeInsets.only(
                                      right: SodaLayout.sm),
                                  child: SodaChip(
                                    title: c,
                                    selected: category == c,
                                    onTap: () => setState(() => category = c),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: SodaLayout.sm),
                        Expanded(child: _results(context)),
                      ],
                    )
                  : _discover(context, scheme, accent),
        ),
      ],
    );
  }

  Widget _results(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    switch (category) {
      case '歌手':
        final artists = bundle?.artists ?? <ArtistItem>[];
        if (artists.isEmpty) {
          return const SodaEmptyState(
            title: '没搜到歌手',
            icon: CupertinoIcons.person_circle,
            message: '换个名字或去掉版本后缀再试。',
          );
        }
        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            for (final a in artists)
              ResultCard(
                title: a.name,
                subtitle: '歌手',
                cover: a.cover,
                circular: true,
                badge: '歌手',
                onTap: () async {
                  final songs = await ApiExtra.artistSongs(a);
                  if (context.mounted) {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => SongListPage(
                            title: a.name,
                            songs: songs,
                            store: widget.store,
                            player: widget.player)));
                  }
                },
              ),
          ],
        );
      case '专辑':
        final albums = bundle?.albums ?? <AlbumItem>[];
        if (albums.isEmpty) {
          return const SodaEmptyState(
            title: '没搜到专辑',
            icon: CupertinoIcons.square_stack,
            message: '换个专辑名再试。',
          );
        }
        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            for (final a in albums)
              ResultCard(
                title: a.name,
                subtitle: a.artist,
                cover: a.cover,
                badge: '专辑',
                onTap: () async {
                  final songs = await ApiExtra.albumSongs(a);
                  if (context.mounted) {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => SongListPage(
                            title: a.name,
                            songs: songs,
                            store: widget.store,
                            player: widget.player)));
                  }
                },
              ),
          ],
        );
      case '歌单':
        final playlists = bundle?.playlists ?? <PlaylistItem>[];
        if (playlists.isEmpty) {
          return const SodaEmptyState(
            title: '没搜到歌单',
            icon: CupertinoIcons.music_note_list,
            message: '换个关键词再试。',
          );
        }
        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            for (final a in playlists)
              ResultCard(
                title: a.name,
                subtitle: '${a.count} 首',
                cover: a.cover,
                badge: '歌单',
                onTap: () async {
                  final songs = await ApiExtra.playlistSongs(a);
                  if (context.mounted) {
                    Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => SongListPage(
                            title: a.name,
                            songs: songs,
                            store: widget.store,
                            player: widget.player)));
                  }
                },
              ),
          ],
        );
      default:
        if (results.isEmpty) {
          return const SodaEmptyState(
            title: '没搜到歌曲',
            icon: CupertinoIcons.search,
            message: '检查关键词，或去掉 Live、伴奏等后缀。',
          );
        }
        return ListView.builder(
          itemCount: results.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(
                    SodaLayout.inset, SodaLayout.xs, SodaLayout.inset, 0),
                child: Text(
                  loading ? '正在更新结果' : '已显示 ${results.length} 首',
                  style: TextStyle(
                    fontSize: 12,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              );
            }
            final song = results[i - 1];
            return SongRow(
              song: song,
              playing: widget.player.current?.id == song.id,
              liked: widget.store.isLiked(song),
              onLike: () => setState(() => widget.store.toggleLiked(song)),
              onTap: () => widget.player.playQueue(results, i - 1),
            );
          },
        );
    }
  }

  Widget _discover(BuildContext context, ColorScheme scheme, Color accent) {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
      children: [
        if (error != null)
          SodaEmptyState(
            title: error!,
            icon: CupertinoIcons.search,
            message: '换个关键词试试。',
          ),
        if (widget.store.searchHistory.isNotEmpty) ...[
          SectionHeader(
            title: '搜索历史',
            subtitle: '点词条直接搜索',
            trailing: TextButton(
              onPressed: () => setState(() {
                widget.store.searchHistory = [];
                widget.store.save();
              }),
              child: Text(
                '清空',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
            ),
          ),
          const SizedBox(height: SodaLayout.md),
          Wrap(
            spacing: SodaLayout.sm,
            runSpacing: SodaLayout.sm,
            children: [
              for (final word in widget.store.searchHistory)
                Container(
                  constraints:
                      const BoxConstraints(minHeight: SodaLayout.touchTarget),
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: scheme.outline, width: 0.5),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          controller.text = word;
                          runSearch(word);
                        },
                        child: Padding(
                          padding: const EdgeInsets.only(
                              left: 14, top: 12, bottom: 12),
                          child: Text(
                            word,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 32,
                        height: SodaLayout.touchTarget,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            CupertinoIcons.xmark,
                            size: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                          onPressed: () => setState(() {
                            widget.store.searchHistory.remove(word);
                            widget.store.save();
                          }),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: SodaLayout.xxl),
        ],
        if (hot.isNotEmpty) ...[
          const SectionHeader(title: '热门搜索', subtitle: '大家最近在听什么'),
          const SizedBox(height: SodaLayout.sm),
          for (var i = 0; i < min(hot.length, 20); i++)
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                controller.text = hot[i];
                runSearch(hot[i]);
              },
              child: Container(
                constraints:
                    const BoxConstraints(minHeight: SodaLayout.touchTarget),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: Text(
                        '${i + 1}',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: i < 3 ? accent : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: SodaLayout.md),
                    Expanded(
                      child: Text(
                        hot[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 17),
                      ),
                    ),
                    if (i < 3)
                      Icon(CupertinoIcons.flame_fill, size: 12, color: accent),
                  ],
                ),
              ),
            ),
        ] else if (error == null) ...[
          const SectionHeader(title: '热门搜索', subtitle: '正在整理'),
          const SizedBox(height: SodaLayout.md),
          Row(
            children: [
              const SizedBox(
                width: 18,
                height: 18,
                child:
                    CircularProgressIndicator(strokeWidth: 2, color: sodaRed),
              ),
              const SizedBox(width: 10),
              Text(
                '加载热门搜索',
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ],
        const SizedBox(height: SodaLayout.xxl),
      ],
    );
  }
}

class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  // iOS LibraryView: page header, 2x2 quick-action grid,
  // playlist rows, then the add-music section.
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            const PageHeader(
              eyebrow: 'Soda · Library',
              title: '资料库',
              subtitle: '喜欢、歌单、下载和本地音乐都在这里。',
            ),
            const SizedBox(height: SodaLayout.lg),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
              child: Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: QuickAction(
                          title: '我喜欢的音乐',
                          detail: '点亮的歌曲',
                          icon: CupertinoIcons.heart_fill,
                          count: store.liked.length,
                          emphasized: true,
                          onTap: () =>
                              _openList(context, '我喜欢的音乐', store.liked),
                        ),
                      ),
                      const SizedBox(width: SodaLayout.md),
                      Expanded(
                        child: QuickAction(
                          title: '最近播放',
                          detail: '刚刚听过',
                          icon: CupertinoIcons.clock_fill,
                          count: store.recent.length,
                          onTap: () => _openList(context, '最近播放', store.recent),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: SodaLayout.md),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: QuickAction(
                          title: '已下载 / 本地',
                          detail: '断网也能听',
                          icon: CupertinoIcons.arrow_down_circle_fill,
                          count: store.downloads.length,
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => DownloadsPage(
                                      store: store, player: player))),
                        ),
                      ),
                      const SizedBox(width: SodaLayout.md),
                      Expanded(
                        child: QuickAction(
                          title: '听歌报告',
                          detail: '你的听歌足迹',
                          icon: CupertinoIcons.chart_bar_fill,
                          onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => ReportPage(
                                      store: store, player: player))),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: SodaLayout.xxl),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
              child: SectionHeader(
                title: '我的歌单',
                subtitle: store.playlists.isEmpty
                    ? '从这里开始整理'
                    : '共 ${store.playlists.length} 个',
              ),
            ),
            const SizedBox(height: SodaLayout.sm),
            if (store.playlists.isEmpty)
              const SodaEmptyState(
                title: '还没有歌单',
                icon: CupertinoIcons.music_note_list,
                message: '新建一个，或导入现成歌单。',
              ),
            for (final playlist in store.playlists)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => _openList(
                      context,
                      playlist.name,
                      playlist.songs,
                      playlist: playlist,
                    ),
                    child: Container(
                      constraints:
                          const BoxConstraints(minHeight: SodaLayout.rowHeight),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 2),
                      child: Row(
                        children: [
                          Cover(
                            url: playlist.songs.isEmpty
                                ? null
                                : playlist.songs.first.cover,
                            size: SodaLayout.trackArtwork,
                          ),
                          const SizedBox(width: SodaLayout.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  playlist.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 17),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${playlist.songs.length} 首',
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            CupertinoIcons.chevron_right,
                            size: 13,
                            color:
                                scheme.onSurfaceVariant.withValues(alpha: 0.7),
                          ),
                          SizedBox(
                            width: 36,
                            height: SodaLayout.touchTarget,
                            child: IconButton(
                              padding: EdgeInsets.zero,
                              icon: Icon(
                                CupertinoIcons.trash,
                                size: 18,
                                color: scheme.onSurfaceVariant,
                              ),
                              onPressed: () {
                                store.playlists.remove(playlist);
                                store.save();
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: SodaLayout.xxl),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SodaLayout.inset),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(title: '添加音乐', subtitle: '新建、导入或添加本地文件'),
                  const SizedBox(height: SodaLayout.md),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: () => _create(context),
                      child: Container(
                        height: 52,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          gradient: sodaGradient,
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(CupertinoIcons.plus,
                                size: 17, color: Colors.white),
                            SizedBox(width: 6),
                            Text(
                              '新建歌单',
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: SodaLayout.sm),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, SodaLayout.touchTarget),
                            foregroundColor: scheme.onSurface,
                            side: BorderSide(color: scheme.outline, width: 0.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                  SodaLayout.controlRadius),
                            ),
                          ),
                          onPressed: () => _import(context),
                          icon: const Icon(CupertinoIcons.link, size: 17),
                          label: const Text('导入歌单'),
                        ),
                      ),
                      const SizedBox(width: SodaLayout.sm),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, SodaLayout.touchTarget),
                            foregroundColor: scheme.onSurface,
                            side: BorderSide(color: scheme.outline, width: 0.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                  SodaLayout.controlRadius),
                            ),
                          ),
                          onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                  builder: (_) => DownloadsPage(
                                      store: store, player: player))),
                          icon: const Icon(CupertinoIcons.folder, size: 17),
                          label: const Text('本地音频'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: SodaLayout.sm),
                  Text(
                    '删除歌单只移除列表，不会删除已下载的本地文件。',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (store.saveError != null)
              Padding(
                padding: const EdgeInsets.all(SodaLayout.inset),
                child: Text(
                  store.saveError!,
                  style: const TextStyle(color: sodaRed),
                ),
              ),
            const SizedBox(height: SodaLayout.xxl),
          ],
        );
      },
    );
  }

  void _openList(
    BuildContext context,
    String title,
    List<Song> songs, {
    Playlist? playlist,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SongListPage(
          title: title,
          songs: songs,
          store: store,
          player: player,
        ),
      ),
    );
  }

  Future<void> _create(BuildContext context) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建歌单'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '歌单名'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    store.playlists.add(
      Playlist(id: '${DateTime.now().millisecondsSinceEpoch}', name: name),
    );
    store.save();
  }

  Future<void> _import(BuildContext context) async {
    final controller = TextEditingController();
    final link = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('导入歌单'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '粘贴歌单链接或歌曲文本'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    if (link == null || link.isEmpty || !context.mounted) return;
    try {
      final playlist = await ApiExtra.importAny(link);
      store.playlists.insert(0, playlist);
      store.save();
      if (context.mounted) {
        toast(context, '已导入「${playlist.name}」${playlist.songs.length} 首');
      }
    } catch (e) {
      if (context.mounted) toast(context, '$e');
    }
  }
}

class SongListPage extends StatelessWidget {
  const SongListPage({
    super.key,
    required this.title,
    required this.songs,
    required this.store,
    required this.player,
  });
  final String title;
  final List<Song> songs;
  final Store store;
  final PlayerCtl player;

  // iOS SongListView + DetailHero: centred artwork (max 340,
  // radius 24), title2 title, metadata capsule, play/shuffle
  // capsules, then the song section.
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: AmbientBackground(
        cover: songs.isEmpty ? null : songs.first.cover,
        intensity: store.ambient,
        child: SafeArea(
          bottom: false,
          child: AdaptiveContent(
            child: CustomScrollView(
              slivers: [
                SliverAppBar(
                  backgroundColor: Colors.transparent,
                  pinned: true,
                  title: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(SodaLayout.inset,
                        SodaLayout.xl, SodaLayout.inset, SodaLayout.xl),
                    child: Column(
                      children: [
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final side = SodaLayout.heroSide(
                                constraints.maxWidth + SodaLayout.inset * 2);
                            return Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                    SodaLayout.heroCoverRadius),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.20),
                                    blurRadius: 20,
                                    offset: const Offset(0, 12),
                                  ),
                                ],
                              ),
                              child: Cover(
                                url: songs.isEmpty ? null : songs.first.cover,
                                size: side,
                                radius: SodaLayout.heroCoverRadius,
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: SodaLayout.xxl),
                        Text(
                          title,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: SodaLayout.md),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            color: scheme.onSurface.withValues(alpha: 0.06),
                            border: Border.all(
                              color: scheme.onSurface.withValues(alpha: 0.08),
                              width: 0.5,
                            ),
                          ),
                          child: Text(
                            '${songs.length} 首歌曲',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.2,
                              fontFeatures: const [
                                FontFeature.tabularFigures()
                              ],
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(height: SodaLayout.lg),
                        PlayShuffleActions(songs: songs, player: player),
                        const SizedBox(height: SodaLayout.md),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SodaChip(
                              title: '批量下载',
                              icon: CupertinoIcons.arrow_down_circle,
                              onTap: songs.isEmpty
                                  ? () {}
                                  : () async {
                                      var done = 0;
                                      for (final song in songs) {
                                        try {
                                          await player.downloadSong(song);
                                          done++;
                                        } catch (_) {}
                                      }
                                      if (context.mounted) {
                                        toast(context, '已下载 $done 首');
                                      }
                                    },
                            ),
                            const SizedBox(width: SodaLayout.sm),
                            SodaChip(
                              title: '收藏',
                              icon: CupertinoIcons.heart,
                              onTap: songs.isEmpty
                                  ? () {}
                                  : () {
                                      store.playlists.insert(
                                          0,
                                          Playlist(
                                              id: '${DateTime.now().millisecondsSinceEpoch}',
                                              name: title,
                                              songs: List.of(songs)));
                                      store.save();
                                      toast(context, '已收藏到我的歌单');
                                    },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (songs.isEmpty)
                  const SliverToBoxAdapter(
                    child: SodaEmptyState(
                      title: '还没有歌曲',
                      icon: CupertinoIcons.music_note,
                      message: '收藏或添加歌曲后会出现在这里。',
                    ),
                  )
                else ...[
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(SodaLayout.inset,
                          SodaLayout.md, SodaLayout.inset, SodaLayout.sm),
                      child: SectionHeader(
                        title: '歌曲',
                        subtitle: '共 ${songs.length} 首，点一首直接播放',
                      ),
                    ),
                  ),
                  SliverList.builder(
                    itemCount: songs.length,
                    itemBuilder: (context, i) => SongRow(
                      song: songs[i],
                      playing: player.current?.id == songs[i].id,
                      onTap: () => player.playQueue(songs, i),
                    ),
                  ),
                ],
                const SliverToBoxAdapter(
                    child: SizedBox(height: SodaLayout.xxxl)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  /// iOS starts with 音质 / 播放 / 外观 expanded.
  final expanded = <String>{'音质', '播放', '外观'};

  // iOS SettingsView: inset-grouped form cards, each a
  // disclosure section with a 28pt gradient icon tile, muted
  // accent on controls.
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        Widget valueText(String text) => Text(
              text,
              style: TextStyle(fontSize: 17, color: scheme.onSurfaceVariant),
            );
        Widget chevron() => Icon(
              CupertinoIcons.chevron_right,
              size: 13,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
            );
        DropdownButton<Quality> qualityPicker(
            Quality value, ValueChanged<Quality> onChanged) {
          return DropdownButton<Quality>(
            value: value,
            underline: const SizedBox.shrink(),
            style: TextStyle(fontSize: 17, color: scheme.onSurfaceVariant),
            items: [
              for (final q in Quality.values)
                DropdownMenuItem(value: q, child: Text(q.label)),
            ],
            onChanged: (q) {
              if (q != null) onChanged(q);
            },
          );
        }

        return ListView(
          padding: const EdgeInsets.only(top: SodaLayout.sm),
          children: [
            const PageHeader(
              eyebrow: 'Soda · Settings',
              title: '设置',
              subtitle: '音质、播放、外观和数据都在这里。',
            ),
            const SizedBox(height: SodaLayout.lg),
            SodaTwoColumn(children: [
              _group(context, '音质', CupertinoIcons.waveform, [
                ListTile(
                  title: const Text('播放音质'),
                  subtitle: Text(store.quality.detail),
                  trailing: qualityPicker(store.quality, (q) {
                    store.quality = q;
                    store.save();
                  }),
                ),
                ListTile(
                  title: const Text('下载音质'),
                  trailing: qualityPicker(store.downloadQuality, (q) {
                    store.downloadQuality = q;
                    store.save();
                  }),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    '这首歌拿不到所选音质时自动降到能播的档，不会把低档冒充高档。',
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              ]),
              _group(context, '播放', CupertinoIcons.play_circle_fill, [
                SwitchListTile(
                  title: const Text('歌词翻译'),
                  value: store.showTranslation,
                  onChanged: (v) {
                    store.showTranslation = v;
                    store.save();
                  },
                ),
                SwitchListTile(
                  title: const Text('歌词罗马音'),
                  value: store.showRomaji,
                  onChanged: (v) {
                    store.showRomaji = v;
                    store.save();
                  },
                ),
                ListTile(
                  title: const Text('睡眠定时'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      valueText(player.sleepEndsAt == null
                          ? (player.sleepAfterSong ? '播完这首停' : '关')
                          : '到点自动暂停'),
                      PopupMenuButton<int>(
                        onSelected: (m) => player.setSleepTimer(
                            m == 0 ? null : m,
                            afterSong: m == -1),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 15, child: Text('15 分钟')),
                          PopupMenuItem(value: 30, child: Text('30 分钟')),
                          PopupMenuItem(value: 60, child: Text('60 分钟')),
                          PopupMenuItem(value: -1, child: Text('播完这首停')),
                          PopupMenuItem(value: 0, child: Text('取消定时')),
                        ],
                      ),
                    ],
                  ),
                ),
                ListTile(
                  title: const Text('音效'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [valueText(store.eqPreset), chevron()],
                  ),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => EqPage(store: store, player: player))),
                ),
              ]),
              _group(context, '外观', CupertinoIcons.paintbrush_fill, [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('播放器样式', style: TextStyle(fontSize: 17)),
                      const SizedBox(height: 10),
                      GridView.count(
                        crossAxisCount: 3,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        childAspectRatio: 1.05,
                        children: [
                          for (final v in PlayerStyle.values)
                            InkWell(
                              borderRadius:
                                  BorderRadius.circular(SodaLayout.cardRadius),
                              onTap: () {
                                store.style = v;
                                store.save();
                              },
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(
                                      SodaLayout.cardRadius),
                                  color: store.style == v
                                      ? sodaAccentSoft.withValues(alpha: 0.7)
                                      : scheme.onSurface
                                          .withValues(alpha: 0.04),
                                  border: Border.all(
                                    color: store.style == v
                                        ? sodaRed
                                        : scheme.onSurface
                                            .withValues(alpha: 0.08),
                                    width: store.style == v ? 1.5 : 0.5,
                                  ),
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Container(
                                      height: 44,
                                      margin: const EdgeInsets.symmetric(
                                          horizontal: 10),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(12),
                                        gradient: sodaGradient,
                                      ),
                                      child: const Icon(
                                        CupertinoIcons.music_note,
                                        color: Colors.white,
                                        size: 20,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      v.label,
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: store.style == v
                                            ? FontWeight.w700
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                ListTile(
                  title: const Text('深色模式'),
                  trailing: DropdownButton<ThemeMode>(
                    value: store.themeMode,
                    underline: const SizedBox.shrink(),
                    style:
                        TextStyle(fontSize: 17, color: scheme.onSurfaceVariant),
                    items: const [
                      DropdownMenuItem(
                          value: ThemeMode.system, child: Text('跟随系统')),
                      DropdownMenuItem(
                          value: ThemeMode.light, child: Text('浅色')),
                      DropdownMenuItem(
                          value: ThemeMode.dark, child: Text('深色')),
                    ],
                    onChanged: (mode) {
                      if (mode == null) return;
                      store.themeMode = mode;
                      store.save();
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('环境色强度', style: TextStyle(fontSize: 17)),
                          const Spacer(),
                          valueText(store.ambient < 0.01
                              ? '关'
                              : '${(store.ambient * 100).round()}%'),
                        ],
                      ),
                      Row(
                        children: [
                          Text('关',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant)),
                          Expanded(
                            child: Slider(
                              value: store.ambient,
                              divisions: 20,
                              onChanged: (v) {
                                store.ambient = v;
                                store.save();
                              },
                            ),
                          ),
                          Text('强',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant)),
                        ],
                      ),
                      Text(
                        '整页淡色渐变跟着正在播放歌曲的封面变色，拉到最左关闭。',
                        style: TextStyle(
                            fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text('歌词字号', style: TextStyle(fontSize: 17)),
                          const Spacer(),
                          valueText('${(store.lyricScale * 100).round()}%'),
                        ],
                      ),
                      Row(
                        children: [
                          Text('小',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant)),
                          Expanded(
                            child: Slider(
                              value: store.lyricScale,
                              min: 0.8,
                              max: 1.6,
                              divisions: 16,
                              onChanged: (v) {
                                store.lyricScale = v;
                                store.save();
                              },
                            ),
                          ),
                          Text('大',
                              style: TextStyle(
                                  fontSize: 12,
                                  color: scheme.onSurfaceVariant)),
                        ],
                      ),
                      Text(
                        '歌词预览这一行',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: 20 * store.lyricScale,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ]),
              _group(context, '解析服务',
                  CupertinoIcons.antenna_radiowaves_left_right, [
                ListTile(
                  title: const Text('更新线路配置'),
                  trailing: chevron(),
                  onTap: () async {
                    try {
                      final v = await ApiExtra.updateLineConfig();
                      store.lineConfigVersion = v;
                      store.save();
                      if (context.mounted) toast(context, '线路配置已更新 $v');
                    } catch (_) {
                      if (context.mounted) toast(context, '更新失败，稍后再试');
                    }
                  },
                ),
                ListTile(
                  title: Text('配置版本',
                      style: TextStyle(color: scheme.onSurfaceVariant)),
                  trailing: valueText('v${store.lineConfigVersion}'),
                ),
                ListTile(
                  title: const Text('一键换线'),
                  subtitle: const Text('当前歌播不了时换条线路播'),
                  onTap: () {
                    final c = player.current;
                    if (c != null) {
                      player.playQueue(player.queue, player.index);
                    }
                  },
                ),
              ]),
              _group(context, '通用', CupertinoIcons.gear_alt_fill, [
                ListTile(
                  title: const Text('存储空间'),
                  trailing: chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          StoragePage(store: store, player: player))),
                ),
                ListTile(
                  title: const Text('车载模式'),
                  trailing: chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => CarPage(store: store, player: player))),
                ),
                SwitchListTile(
                  title: const Text('离线模式'),
                  subtitle: const Text('断网也能听，只播已下载'),
                  value: store.offline,
                  onChanged: (v) {
                    store.offline = v;
                    store.save();
                  },
                ),
                ListTile(
                  title: const Text('听歌报告'),
                  trailing: chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          ReportPage(store: store, player: player))),
                ),
                ListTile(
                  title: const Text('我喜欢的音乐'),
                  trailing: valueText('${store.liked.length} 首'),
                ),
                ListTile(
                  title: const Text('我的歌单'),
                  trailing: valueText('${store.playlists.length} 个'),
                ),
                ListTile(
                  title: const Text('导出歌单数据'),
                  onTap: () => _exportBackup(context),
                ),
                ListTile(
                  title: const Text('导入歌单数据'),
                  onTap: () => _importBackup(context),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    '导出包含我喜欢、本地歌单、最近播放和听歌记录，存成文件换手机也不丢。导入是合并去重，不覆盖现有数据。',
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              ]),
              _group(context, '帮助与隐私', CupertinoIcons.question_circle_fill, [
                ListTile(
                  title: const Text('反馈与诊断'),
                  trailing: chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          DiagnosticsPage(store: store, player: player))),
                ),
                ListTile(
                  title: const Text('帮助与隐私'),
                  trailing: chevron(),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => HelpPage(store: store, player: player))),
                ),
              ]),
              _group(context, '关于', CupertinoIcons.info_circle_fill, [
                ListTile(
                  title: const Text('Soda'),
                  trailing: valueText('0.1.0'),
                ),
                ListTile(
                  title: const Text('发行人'),
                  trailing: valueText('HAo Studio'),
                ),
                ListTile(
                  title: const Text('官网'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 180),
                        child: Text(
                          'lauranthao.github.io/Soda',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 15, color: scheme.onSurfaceVariant),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(CupertinoIcons.arrow_up_right,
                          size: 12, color: scheme.onSurfaceVariant),
                    ],
                  ),
                ),
                ListTile(
                  title: const Text('检查更新'),
                  onTap: () async {
                    final tag = await ApiExtra.checkUpdate();
                    if (context.mounted) {
                      toast(context, tag == null ? '检查失败，稍后再试' : '最新发行版 $tag');
                    }
                  },
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    '无登录，歌单和喜欢都存在本机。',
                    style:
                        TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                  ),
                ),
              ]),
            ]),
            const SizedBox(height: SodaLayout.xxl),
          ],
        );
      },
    );
  }

  Future<void> _exportBackup(BuildContext context) async {
    final data = jsonEncode({
      'liked': store.liked.map((s) => s.toJson()).toList(),
      'recent': store.recent.map((s) => s.toJson()).toList(),
      'playlists': store.playlists.map((p) => p.toJson()).toList(),
      'playCounts': store.playCounts
    });
    await Share.share(data, subject: 'Soda歌单备份');
  }

  Future<void> _importBackup(BuildContext context) async {
    final result = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = result?.files.single.path;
    if (path == null) return;
    try {
      final j = Map<String, dynamic>.from(
          jsonDecode(await File(path).readAsString()) as Map);
      List<Song> songs(dynamic v) => ((v as List?) ?? [])
          .map((e) => Song.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      for (final song in songs(j['liked'])) {
        if (!store.liked.any((s) => s.id == song.id)) store.liked.add(song);
      }
      for (final raw in (j['playlists'] as List?) ?? []) {
        final pl = Playlist.fromJson(Map<String, dynamic>.from(raw as Map));
        final existing =
            store.playlists.where((p) => p.name == pl.name).firstOrNull;
        if (existing == null) {
          store.playlists.add(pl);
        } else {
          for (final song in pl.songs) {
            if (!existing.songs.any((s) => s.id == song.id)) {
              existing.songs.add(song);
            }
          }
        }
      }
      store.save();
      if (context.mounted) toast(context, '导入完成，已合并去重');
    } catch (_) {
      if (context.mounted) toast(context, '这个文件不是 Soda 的歌单备份，导入不了');
    }
  }

  Widget _group(BuildContext context, String title, IconData icon,
      List<Widget> children) {
    final scheme = Theme.of(context).colorScheme;
    final open = expanded.contains(title);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          SodaLayout.inset, 0, SodaLayout.inset, SodaLayout.lg),
      child: SodaSurface(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
          child: Column(
            children: [
              SodaPressable(
                radius: SodaLayout.cardRadius,
                semanticLabel: title,
                selected: open,
                onTap: () => setState(() {
                  if (open) {
                    expanded.remove(title);
                  } else {
                    expanded.add(title);
                  }
                }),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                      horizontal: SodaLayout.lg, vertical: 12),
                  child: Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          gradient: const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [sodaLight, sodaMuted],
                          ),
                        ),
                        child: Icon(icon, size: 14, color: Colors.white),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      AnimatedRotation(
                        turns: open ? 0.25 : 0,
                        duration: SodaMotion.of(context, SodaMotion.standard),
                        child: Icon(
                          CupertinoIcons.chevron_right,
                          size: 13,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              AnimatedCrossFade(
                firstChild: const SizedBox(width: double.infinity),
                secondChild: Theme(
                  data: Theme.of(context).copyWith(
                    listTileTheme: ListTileThemeData(
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: SodaLayout.lg),
                      minTileHeight: SodaLayout.touchTarget,
                      titleTextStyle: TextStyle(
                        fontSize: 17,
                        color: scheme.onSurface,
                      ),
                      subtitleTextStyle: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < children.length; i++) ...[
                        Divider(
                          height: 0.5,
                          indent: SodaLayout.lg,
                          color: scheme.onSurface.withValues(alpha: 0.08),
                        ),
                        children[i],
                      ],
                    ],
                  ),
                ),
                crossFadeState:
                    open ? CrossFadeState.showSecond : CrossFadeState.showFirst,
                duration: SodaMotion.of(context, SodaMotion.standard),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------ player page --------------------------------

class PlayerPage extends StatefulWidget {
  const PlayerPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  bool showLyrics = false;
  bool scrubHover = false;
  final lyricScroll = ScrollController();
  int lastLyricIndex = -1;

  @override
  void dispose() {
    lyricScroll.dispose();
    super.dispose();
  }

  String _fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  // iOS PlayerView shell metrics: inset 16-24 by width,
  // controls capped at 420, cover radius 12, title3 title,
  // scrubber / transport 82 / volume 32 / utility 50 rhythm.
  // Wide windows use the iOS landscape two-column shape:
  // artwork + quality pill left, title and controls right.
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.player, widget.store]),
      builder: (context, _) {
        final player = widget.player;
        final song = player.current;
        if (song == null) {
          return const Scaffold(body: Center(child: Text('还没有播放歌曲')));
        }
        if (showLyrics && player.lyricIndex != lastLyricIndex) {
          lastLyricIndex = player.lyricIndex;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!lyricScroll.hasClients || lastLyricIndex < 0) return;
            final target = (lastLyricIndex * 64.0 - 180).clamp(
              0.0,
              lyricScroll.position.maxScrollExtent,
            );
            lyricScroll.animateTo(
              target,
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeOut,
            );
          });
        }
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.pop(context),
            const SingleActivator(LogicalKeyboardKey.mediaPlayPause):
                player.toggle,
            const SingleActivator(LogicalKeyboardKey.mediaTrackNext): () =>
                player.next(),
            const SingleActivator(LogicalKeyboardKey.mediaTrackPrevious):
                player.previous,
          },
          child: Focus(
            autofocus: true,
            child: Scaffold(
              body: AmbientBackground(
                cover: song.cover,
                intensity: widget.store.ambient,
                child: SafeArea(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 900 ||
                          (constraints.maxWidth > constraints.maxHeight &&
                              constraints.maxWidth >= 700);
                      return wide
                          ? _widePage(context, song, constraints)
                          : _portraitPage(context, song, constraints);
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _portraitPage(
      BuildContext context, Song song, BoxConstraints constraints) {
    final inset = SodaLayout.insetFor(constraints.maxWidth);
    final width = min(constraints.maxWidth - inset * 2, 960.0);
    final controlsWidth = min(width - 16, 420.0);
    final topPadding =
        (constraints.maxHeight * 0.038).clamp(10.0, 34.0).toDouble();
    final bottomPadding =
        (constraints.maxHeight * 0.02).clamp(8.0, 20.0).toDouble();
    return Center(
      child: SizedBox(
        width: width,
        child: Padding(
          padding: EdgeInsets.only(top: topPadding, bottom: bottomPadding),
          child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragEnd: (details) {
                  // Touch: flick the top bar down to close the player.
                  if ((details.primaryVelocity ?? 0) > 320) {
                    Navigator.pop(context);
                  }
                },
                child: Row(
                  children: [
                    SodaRoundIconButton(
                      icon: CupertinoIcons.chevron_down,
                      size: 22,
                      semanticLabel: '关闭播放页',
                      onTap: () => Navigator.pop(context),
                    ),
                    const Spacer(),
                    Container(
                      width: 40,
                      height: 5,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.22),
                      ),
                    ),
                    const Spacer(),
                    const SizedBox(width: SodaLayout.touchTarget),
                  ],
                ),
              ),
              Expanded(
                child: AnimatedSwitcher(
                  duration: SodaMotion.of(context, SodaMotion.standard),
                  switchInCurve: SodaMotion.enter,
                  switchOutCurve: SodaMotion.exit,
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.02),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: showLyrics
                      ? Center(
                          key: const ValueKey('lyrics'),
                          child: SizedBox(
                            width: controlsWidth,
                            child: ClipRect(
                              child: LyricsView(
                                  store: widget.store, player: widget.player),
                            ),
                          ),
                        )
                      : Center(
                          key: const ValueKey('artwork'),
                          child: GestureDetector(
                            onTap: () =>
                                setState(() => showLyrics = !showLyrics),
                            child: LayoutBuilder(
                              builder: (context, box) {
                                final side = min(
                                    width,
                                    box.maxHeight.isFinite
                                        ? box.maxHeight
                                        : width);
                                return _artwork(song, side);
                              },
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 12),
              Center(
                child: SizedBox(
                  width: controlsWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _titleRow(context, song),
                      const SizedBox(height: 14),
                      _scrubber(context),
                      const SizedBox(height: 24),
                      _transport(context),
                      const SizedBox(height: 36),
                      _volumeRow(context),
                      const SizedBox(height: SodaLayout.xs),
                      _utilityBar(context),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _widePage(
      BuildContext context, Song song, BoxConstraints constraints) {
    final side = max(
        120.0, min(constraints.maxHeight - 160, constraints.maxWidth * 0.40));
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1100),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: side,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: SodaLayout.touchTarget,
                        height: SodaLayout.touchTarget,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          onPressed: () => Navigator.pop(context),
                          icon:
                              const Icon(CupertinoIcons.chevron_down, size: 22),
                        ),
                      ),
                    ),
                    const SizedBox(height: SodaLayout.md),
                    GestureDetector(
                      onTap: () => setState(() => showLyrics = !showLyrics),
                      child: _artwork(song, side),
                    ),
                    const SizedBox(height: SodaLayout.md),
                    _qualityButton(context),
                  ],
                ),
              ),
              const SizedBox(width: SodaLayout.xxl),
              Expanded(
                child: Column(
                  children: [
                    _titleRow(context, song),
                    Expanded(
                      child: showLyrics
                          ? LyricsView(
                              store: widget.store, player: widget.player)
                          : const SizedBox.expand(),
                    ),
                    _scrubber(context),
                    const SizedBox(height: 24),
                    _transport(context),
                    const SizedBox(height: 36),
                    _volumeRow(context),
                    const SizedBox(height: SodaLayout.xs),
                    _utilityBar(context, includeQuality: false),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _artwork(Song song, double side) {
    final playing = widget.player.playing;
    return AnimatedScale(
      // Paused artwork settles back a touch; reduced motion snaps.
      scale: playing ? 1 : 0.955,
      duration: SodaMotion.of(context, SodaMotion.slow),
      curve: SodaMotion.emphasized,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(SodaLayout.coverRadius),
          boxShadow: [
            BoxShadow(
              color: sodaRed.withValues(alpha: playing ? 0.28 : 0.12),
              blurRadius: 44,
              offset: const Offset(0, 18),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.22),
              blurRadius: 24,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Cover(
          url: song.cover,
          size: side,
          radius: SodaLayout.coverRadius,
        ),
      ),
    );
  }

  Widget _titleRow(BuildContext context, Song song) {
    final scheme = Theme.of(context).colorScheme;
    Widget iconButton(IconData icon, VoidCallback onPressed, {Color? color}) {
      return SizedBox(
        width: SodaLayout.touchTarget,
        height: SodaLayout.touchTarget,
        child: IconButton(
          padding: EdgeInsets.zero,
          onPressed: onPressed,
          icon: Icon(icon, size: 20, color: color ?? scheme.onSurface),
        ),
      );
    }

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                song.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                song.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: SodaLayout.sm),
        iconButton(CupertinoIcons.text_badge_plus,
            () => _addToPlaylist(context, song)),
        iconButton(
          widget.store.isLiked(song)
              ? CupertinoIcons.star_fill
              : CupertinoIcons.star,
          () => widget.store.toggleLiked(song),
        ),
        iconButton(CupertinoIcons.ellipsis, () => _menu(context)),
      ],
    );
  }

  Widget _scrubber(BuildContext context) {
    final player = widget.player;
    final scheme = Theme.of(context).colorScheme;
    final total = player.duration.inMilliseconds;
    final progress = total <= 0
        ? 0.0
        : (player.position.inMilliseconds / total).clamp(0.0, 1.0);
    final timeStyle = TextStyle(
      fontSize: 11,
      fontFeatures: const [FontFeature.tabularFigures()],
      color: scheme.onSurfaceVariant,
    );
    return Column(
      children: [
        MouseRegion(
          onEnter: (_) => setState(() => scrubHover = true),
          onExit: (_) => setState(() => scrubHover = false),
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: scrubHover ? 9 : 7,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              thumbShape:
                  RoundSliderThumbShape(enabledThumbRadius: scrubHover ? 9 : 7),
              activeTrackColor: scheme.onSurface,
              inactiveTrackColor: scheme.onSurface.withValues(alpha: 0.18),
              thumbColor: scheme.onSurface,
            ),
            child: Slider(
              value: progress,
              onChanged: total <= 0
                  ? null
                  : (v) =>
                      player.seek(Duration(milliseconds: (v * total).round())),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Row(
          children: [
            Text(_fmt(player.position), style: timeStyle),
            const Spacer(),
            if (player.error != null)
              Flexible(
                child: Text(
                  player.error!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: sodaRed),
                ),
              ),
            const Spacer(),
            Text('-${_fmt(player.duration - player.position)}',
                style: timeStyle),
          ],
        ),
      ],
    );
  }

  Widget _transport(BuildContext context) {
    final player = widget.player;
    final scheme = Theme.of(context).colorScheme;
    Widget slot(Widget child) =>
        Expanded(child: SizedBox(height: 82, child: child));
    Widget button(IconData icon, double size, VoidCallback onPressed,
        {bool active = false, String? label}) {
      return Center(
        child: SodaPressable(
          radius: 999,
          onTap: onPressed,
          semanticLabel: label,
          selected: active,
          child: AnimatedContainer(
            duration: SodaMotion.of(context, SodaMotion.fast),
            curve: SodaMotion.enter,
            width: SodaLayout.touchTarget + 8,
            height: SodaLayout.touchTarget + 8,
            decoration: active
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    color: sodaRed.withValues(alpha: 0.12),
                  )
                : null,
            child: Icon(
              icon,
              size: size,
              color: active ? sodaRed : scheme.onSurface,
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        slot(button(
          CupertinoIcons.shuffle,
          17,
          () => setState(() => player.shuffle = !player.shuffle),
          active: player.shuffle,
          label: '随机播放',
        )),
        slot(button(CupertinoIcons.backward_fill, 28, player.previous,
            label: '上一首')),
        slot(Center(
          child: SodaPressable(
            radius: 999,
            onTap: player.toggle,
            semanticLabel: player.playing ? '暂停' : '播放',
            child: Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: sodaGradient,
                boxShadow: [
                  BoxShadow(
                    color: sodaRed.withValues(alpha: 0.38),
                    blurRadius: 22,
                    offset: const Offset(0, 9),
                  ),
                ],
              ),
              child: AnimatedSwitcher(
                duration: SodaMotion.of(context, SodaMotion.fast),
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: FadeTransition(opacity: animation, child: child),
                ),
                child: Icon(
                  player.buffering
                      ? CupertinoIcons.hourglass
                      : player.playing
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                  key: ValueKey('${player.buffering}-${player.playing}'),
                  size: 30,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        )),
        slot(button(CupertinoIcons.forward_fill, 28, () => player.next(),
            label: '下一首')),
        slot(button(
          player.repeat == RepeatMode.one
              ? CupertinoIcons.repeat_1
              : CupertinoIcons.repeat,
          17,
          () => setState(() {
            player.repeat = switch (player.repeat) {
              RepeatMode.off => RepeatMode.all,
              RepeatMode.all => RepeatMode.one,
              RepeatMode.one => RepeatMode.off,
            };
          }),
          active: player.repeat != RepeatMode.off,
          label: '循环播放',
        )),
      ],
    );
  }

  Widget _volumeRow(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 32,
      child: Row(
        children: [
          Icon(CupertinoIcons.speaker_fill,
              size: 13, color: scheme.onSurfaceVariant),
          const SizedBox(width: SodaLayout.md),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 5,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
                activeTrackColor: scheme.onSurface.withValues(alpha: 0.55),
                inactiveTrackColor: scheme.onSurface.withValues(alpha: 0.15),
                thumbColor: scheme.onSurface,
              ),
              child: Slider(
                value: widget.player.volume.clamp(0.0, 1.0).toDouble(),
                onChanged: (v) => widget.player.setVolume(v),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _utilityBar(BuildContext context, {bool includeQuality = true}) {
    final player = widget.player;
    final scheme = Theme.of(context).colorScheme;
    Widget utility(IconData icon, String tooltip, VoidCallback onPressed,
        {bool selected = false}) {
      return Tooltip(
        message: tooltip,
        child: SodaPressable(
          radius: 999,
          onTap: onPressed,
          semanticLabel: tooltip,
          selected: selected,
          child: AnimatedContainer(
            duration: SodaMotion.of(context, SodaMotion.fast),
            curve: SodaMotion.enter,
            width: SodaLayout.touchTarget,
            height: SodaLayout.touchTarget,
            decoration: selected
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    color: sodaRed.withValues(alpha: 0.12),
                  )
                : null,
            child: Icon(
              icon,
              size: 20,
              color: selected ? sodaRed : scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: 50,
      child: Row(
        children: [
          if (includeQuality) _qualityButton(context),
          const Spacer(),
          utility(
            player.downloadProgress >= 0
                ? CupertinoIcons.hourglass
                : CupertinoIcons.arrow_down_circle,
            '下载',
            () async {
              try {
                final path = await player.downloadCurrent();
                if (context.mounted && path != null) {
                  toast(context, '已下载到本地');
                }
              } catch (e) {
                if (context.mounted) toast(context, '$e');
              }
            },
          ),
          const SizedBox(width: SodaLayout.xs),
          PopupMenuButton<PlayerStyle>(
            tooltip: '播放器样式',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(
              minWidth: SodaLayout.touchTarget,
              minHeight: SodaLayout.touchTarget,
            ),
            initialValue: widget.store.style,
            onSelected: (v) {
              widget.store.style = v;
              widget.store.save();
              setState(() => showLyrics = true);
            },
            itemBuilder: (context) => [
              for (final v in PlayerStyle.values)
                PopupMenuItem(value: v, child: Text(v.label))
            ],
            icon: Icon(CupertinoIcons.square_stack_3d_up,
                size: 20, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(width: SodaLayout.xs),
          utility(
            CupertinoIcons.chat_bubble_text,
            '评论',
            () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) =>
                    CommentsPage(store: widget.store, player: player))),
          ),
          const SizedBox(width: SodaLayout.xs),
          utility(CupertinoIcons.list_bullet, '播放列表', () => _queue(context)),
          const SizedBox(width: SodaLayout.xs),
          utility(
            CupertinoIcons.text_quote,
            '歌词',
            () => setState(() => showLyrics = !showLyrics),
            selected: showLyrics,
          ),
        ],
      ),
    );
  }

  Widget _qualityButton(BuildContext context) {
    return PopupMenuButton<Quality>(
      tooltip: '音质',
      initialValue: widget.store.quality,
      onSelected: (q) {
        widget.store.quality = q;
        widget.store.save();
        toast(context, '音质已切换为${q.label}，下一首生效');
      },
      itemBuilder: (context) => [
        for (final q in Quality.values)
          PopupMenuItem(
            value: q,
            child: Row(
              children: [
                Text(q.label),
                const SizedBox(width: 8),
                Text(
                  q.detail,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
                if (q == widget.store.quality) ...[
                  const Spacer(),
                  const Icon(
                    CupertinoIcons.checkmark,
                    size: 16,
                    color: sodaRed,
                  ),
                ],
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: Theme.of(context).colorScheme.surface.withValues(alpha: 0.55),
          border: Border.all(
            color:
                Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.18),
            width: 0.6,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(CupertinoIcons.waveform, size: 11),
            const SizedBox(width: 5),
            Text(
              widget.store.quality.label,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _queue(BuildContext context) {
    final player = widget.player;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
          builder: (context, setSheet) => ReorderableListView.builder(
                itemCount: player.queue.length,
                onReorder: (a, b) {
                  player.moveInQueue(a, b > a ? b - 1 : b);
                  setSheet(() {});
                },
                itemBuilder: (context, i) => SongRow(
                  key: ValueKey('q$i-${player.queue[i].id}'),
                  song: player.queue[i],
                  playing: i == player.index,
                  trailing: IconButton(
                      icon: const Icon(CupertinoIcons.minus_circle, size: 20),
                      onPressed: () {
                        player.removeFromQueue(i);
                        setSheet(() {});
                      }),
                  onTap: () {
                    Navigator.pop(context);
                    player.playQueue(player.queue, i);
                  },
                ),
              )),
    );
  }

  void _menu(BuildContext context) {
    final song = widget.player.current!;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(CupertinoIcons.heart),
              title: Text(widget.store.isLiked(song) ? '取消喜欢' : '我喜欢'),
              onTap: () {
                widget.store.toggleLiked(song);
                Navigator.pop(context);
              },
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.plus_circle),
              title: const Text('加入歌单'),
              onTap: () {
                Navigator.pop(context);
                _addToPlaylist(context, song);
              },
            ),
            ListTile(
                leading: const Icon(CupertinoIcons.chat_bubble_text),
                title: const Text('歌曲评论'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => CommentsPage(
                          store: widget.store, player: widget.player)));
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.photo),
                title: const Text('歌词海报'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => LyricPosterPage(
                          store: widget.store, player: widget.player)));
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.slider_horizontal_3),
                title: const Text('音效'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          EqPage(store: widget.store, player: widget.player)));
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.car_detailed),
                title: const Text('车载模式'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          CarPage(store: widget.store, player: widget.player)));
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.moon_zzz),
                title: const Text('睡眠定时'),
                onTap: () {
                  Navigator.pop(context);
                  _sleep(context);
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.gauge),
                title: const Text('播放速度'),
                onTap: () {
                  Navigator.pop(context);
                  _speed(context);
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.speaker_2),
                title: const Text('音量'),
                onTap: () {
                  Navigator.pop(context);
                  _volume(context);
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.share),
                title: const Text('分享歌曲'),
                onTap: () {
                  Navigator.pop(context);
                  Share.share('${song.name} - ${song.artist}');
                }),
            ListTile(
                leading: const Icon(CupertinoIcons.doc_on_clipboard),
                title: const Text('复制歌词'),
                onTap: () {
                  Navigator.pop(context);
                  Clipboard.setData(ClipboardData(
                      text: widget.player.lyricLines
                          .map((l) => l.text)
                          .join('\n')));
                  toast(context, '已复制');
                }),
          ],
        ),
      ),
    );
  }

  void _sleep(BuildContext context) {
    showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final m in [15, 30, 60])
                ListTile(
                    title: Text('$m 分钟'),
                    onTap: () {
                      widget.player.setSleepTimer(m);
                      Navigator.pop(context);
                      toast(context, '睡眠定时 $m 分钟');
                    }),
              ListTile(
                  title: const Text('播完这首停'),
                  onTap: () {
                    widget.player.setSleepTimer(null, afterSong: true);
                    Navigator.pop(context);
                  }),
              ListTile(
                  title: const Text('取消定时'),
                  onTap: () {
                    widget.player.setSleepTimer(null);
                    Navigator.pop(context);
                  }),
            ])));
  }

  void _speed(BuildContext context) {
    showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final v in [0.75, 1.0, 1.25, 1.5, 2.0])
                ListTile(
                    title: Text('${v}x'),
                    trailing: widget.player.speed == v
                        ? const Icon(CupertinoIcons.checkmark, color: sodaRed)
                        : null,
                    onTap: () {
                      widget.player.setSpeed(v);
                      Navigator.pop(context);
                    }),
            ])));
  }

  void _volume(BuildContext context) {
    showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => StatefulBuilder(
            builder: (context, setSheet) => SafeArea(
                child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Row(children: [
                      const Icon(CupertinoIcons.speaker_1),
                      Expanded(
                          child: Slider(
                              value: widget.player.volume,
                              activeColor: sodaRed,
                              onChanged: (v) {
                                widget.player.setVolume(v);
                                setSheet(() {});
                              })),
                      const Icon(CupertinoIcons.speaker_3)
                    ])))));
  }

  void _addToPlaylist(BuildContext context, Song song) {
    if (widget.store.playlists.isEmpty) {
      toast(context, '先去资料库新建一个歌单');
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView(
        shrinkWrap: true,
        children: [
          for (final playlist in widget.store.playlists)
            ListTile(
              title: Text(playlist.name),
              subtitle: Text('${playlist.songs.length} 首'),
              onTap: () {
                if (!playlist.songs.any((s) => s.id == song.id)) {
                  playlist.songs.add(song);
                  widget.store.save();
                }
                Navigator.pop(context);
                toast(context, '已加入「${playlist.name}」');
              },
            ),
        ],
      ),
    );
  }
}
