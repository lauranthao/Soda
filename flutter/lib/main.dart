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

const sodaRed = Color(0xFFD94B43);
const sodaDeep = Color(0xFFC22E38);
const sodaLight = Color(0xFFEF6368);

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
          final name = _s(item['name']).isEmpty
              ? _s(item['title'])
              : _s(item['name']);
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
    final url = Uri.parse('https://songsearch.kugou.com/song_search_v2')
        .replace(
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
    final url =
        Uri.parse(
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

  static List<LyricLine> parseLrc(String lrc, [String translation = '', String romaji = '']) {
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
          if ((t.time - line.time).abs() < 0.6) { line.romaji = t.text; break; }
        }
      }
    }
    return lines;
  }

  // --------------------------- playlist import ----------------------------

  static Future<Playlist> importPlaylist(String text) async {
    final trimmed = text.trim();
    final idMatch =
        RegExp(r'(?<![A-Za-z])id=(\d+)').firstMatch(trimmed) ??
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
        searchHistory = ((j['history'] as List?) ?? [])
            .map((e) => '$e')
            .toList();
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
        style = PlayerStyle.values.firstWhere((e) => e.name == j['style'], orElse: () => PlayerStyle.classic);
        offline = j['offline'] as bool? ?? false;
        downloadQuality = Quality.values.firstWhere((e) => e.name == j['downloadQuality'], orElse: () => Quality.lossless);
        eqPreset = j['eqPreset'] as String? ?? '原声';
        eqGains = ((j['eqGains'] as List?) ?? []).map((e) => (e as num).toDouble()).toList();
        if (eqGains.length != 5) eqGains = List.filled(5, 0.0);
        eqEnabled = j['eqEnabled'] as bool? ?? true;
        playCounts = ((j['playCounts'] as Map?) ?? {}).map((k, v) => MapEntry('$k', (v as num).toInt()));
        playedSongs = ((j['playedSongs'] as Map?) ?? {}).map((k, v) => MapEntry('$k', Song.fromJson(Map<String, dynamic>.from(v as Map))));
        downloads = _songs(j['downloads']);
        onboarded = j['onboarded'] as bool? ?? false;
        lineConfigVersion = j['lineConfigVersion'] as String? ?? '内置';
        diagnostics = ((j['diagnostics'] as List?) ?? []).map((e) => '$e').toList();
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
    _player.positionStream.listen((p) { position = p; notifyListeners(); });
    _player.durationStream.listen((d) { if (d != null) { duration = d; notifyListeners(); } });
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

  Song? get current => (index >= 0 && index < queue.length) ? queue[index] : null;

  Future<void> applyEq() async {
    try {
      await _equalizer.setEnabled(store.eqEnabled);
      final params = await _equalizer.parameters;
      final bands = params.bands;
      for (var i = 0; i < bands.length && i < store.eqGains.length; i++) {
        await bands[i].setGain(store.eqGains[i].clamp(params.minDecibels, params.maxDecibels));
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
      if (ticket == _generation) { lyricLines = lines; notifyListeners(); }
    });
    try {
      final local = store.downloads.where((s) => s.id == song.id && s.localPath != null).firstOrNull;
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
        address.startsWith('http') ? AudioSource.uri(Uri.parse(address)) : AudioSource.file(address),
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
    if (playing) { await _player.pause(); } else { await _player.play(); }
  }

  Future<void> next({bool auto = false}) async {
    if (queue.isEmpty) return;
    if (shuffle && queue.length > 1) {
      var i = index;
      while (i == index) { i = Random().nextInt(queue.length); }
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
    if (position.inSeconds > 3) { await _player.seek(Duration.zero); return; }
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
    sleepEndsAt = minutes == null ? null : DateTime.now().add(Duration(minutes: minutes));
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
      if (lyricLines[i].time <= t) { idx = i; } else { break; }
    }
    return idx;
  }

  Future<String?> downloadSong(Song song) async {
    final existing = store.downloads.where((s) => s.id == song.id && s.localPath != null).firstOrNull;
    if (existing != null && File(existing.localPath!).existsSync()) return existing.localPath;
    final address = await Api.resolve(song, store.downloadQuality);
    if (!address.startsWith('http')) return address;
    final dir = await getApplicationDocumentsDirectory();
    final folder = Directory('${dir.path}/Downloads');
    await folder.create(recursive: true);
    final safe = '${song.name} - ${song.artist}'.replaceAll(RegExp(r'[\/:*?"<>|]'), '_');
    final ext = address.toLowerCase().contains('.flac') ? 'flac' : address.toLowerCase().contains('.m4a') ? 'm4a' : 'mp3';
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
        if (total > 0) { downloadProgress = received / total; notifyListeners(); }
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
    this.radius = 28,
    this.padding,
    this.blur = 24,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final double blur;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(radius),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: dark
                  ? [
                      Colors.white.withValues(alpha: 0.16),
                      Colors.white.withValues(alpha: 0.06),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.62),
                      Colors.white.withValues(alpha: 0.34),
                    ],
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: dark ? 0.22 : 0.65),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.35 : 0.10),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}

class AmbientBackground extends StatelessWidget {
  const AmbientBackground({super.key, required this.child, this.cover});
  final Widget child;
  final String? cover;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(
          color: dark ? const Color(0xFF101112) : const Color(0xFFF6F5F2),
        ),
        if (cover != null)
          Opacity(
            opacity: dark ? 0.35 : 0.30,
            child: Image.network(
              cover!,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: dark
                    ? [
                        Colors.black.withValues(alpha: 0.25),
                        Colors.black.withValues(alpha: 0.55),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.35),
                        Colors.white.withValues(alpha: 0.72),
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
  const Cover({super.key, this.url, this.size = 52, this.radius = 12});
  final String? url;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          gradient: LinearGradient(colors: [sodaLight, sodaDeep]),
        ),
        child: url == null
            ? Icon(
                CupertinoIcons.music_note,
                color: Colors.white,
                size: size * 0.45,
              )
            : Image.network(
                url!,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Icon(
                  CupertinoIcons.music_note,
                  color: Colors.white,
                  size: size * 0.45,
                ),
              ),
      ),
    );
  }
}

class SongRow extends StatelessWidget {
  const SongRow({
    super.key,
    required this.song,
    required this.onTap,
    this.playing = false,
    this.trailing,
  });
  final Song song;
  final VoidCallback onTap;
  final bool playing;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Cover(url: song.cover),
      title: Text(
        song.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w600,
          color: playing ? sodaRed : scheme.onSurface,
        ),
      ),
      subtitle: Text(
        '${song.artist}${song.album.isEmpty ? '' : ' · ${song.album}'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
      ),
      trailing:
          trailing ??
          Text(
            song.durationText,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
      onTap: onTap,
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
    final scheme = ColorScheme.fromSeed(
      seedColor: sodaRed,
      brightness: brightness,
      surface: dark ? const Color(0xFF1A1C1F) : Colors.white,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: dark
          ? const Color(0xFF101112)
          : const Color(0xFFF6F5F2),
      fontFamilyFallback: const ['Microsoft YaHei UI', 'PingFang SC'],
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

  @override
  Widget build(BuildContext context) {
    if (!widget.store.onboarded) {
      return OnboardingPage(onDone: () {
        widget.store.onboarded = true;
        widget.store.save();
        setState(() {});
      });
    }
    final pages = [
      RoamPage(store: widget.store, player: widget.player),
      SearchPage(store: widget.store, player: widget.player),
      LibraryPage(store: widget.store, player: widget.player),
      SettingsPage(store: widget.store, player: widget.player),
    ];
    return AnimatedBuilder(
      animation: widget.player,
      builder: (context, _) {
        return Scaffold(
          body: AmbientBackground(
            cover: widget.player.current?.cover,
            child: Stack(
              children: [
                Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.only(
                      bottom: widget.player.current == null ? 96 : 168,
                    ),
                    child: IndexedStack(index: tab, children: pages),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 14,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.player.current != null) ...[
                        MiniPlayer(store: widget.store, player: widget.player),
                        const SizedBox(height: 10),
                      ],
                      Glass(
                        radius: 999,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _navItem(0, CupertinoIcons.compass, '漫游'),
                            _navItem(1, CupertinoIcons.search, '搜索'),
                            _navItem(2, CupertinoIcons.music_albums, '资料库'),
                            _navItem(3, CupertinoIcons.gear, '设置'),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _navItem(int i, IconData icon, String label) {
    final selected = tab == i;
    final color = selected
        ? sodaRed
        : Theme.of(context).colorScheme.onSurfaceVariant;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => setState(() => tab = i),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          color: selected
              ? sodaRed.withValues(alpha: 0.14)
              : Colors.transparent,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 23, color: color),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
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

class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  Widget build(BuildContext context) {
    final song = player.current!;
    final total = player.duration.inMilliseconds;
    final progress = total <= 0
        ? 0.0
        : (player.position.inMilliseconds / total).clamp(0.0, 1.0);
    return Glass(
      radius: 999,
      padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => PlayerPage(store: store, player: player),
          ),
        ),
        child: Row(
          children: [
            Cover(url: song.cover, size: 46, radius: 999),
            const SizedBox(width: 12),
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
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 3,
                      color: sodaRed,
                      backgroundColor: sodaRed.withValues(alpha: 0.18),
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: player.previous,
              icon: const Icon(CupertinoIcons.backward_fill, size: 22),
            ),
            IconButton(
              onPressed: player.toggle,
              icon: Icon(
                player.buffering
                    ? CupertinoIcons.hourglass
                    : player.playing
                    ? CupertinoIcons.pause_fill
                    : CupertinoIcons.play_fill,
                size: 28,
              ),
            ),
            IconButton(
              onPressed: () => player.next(),
              icon: const Icon(CupertinoIcons.forward_fill, size: 22),
            ),
          ],
        ),
      ),
    );
  }
}

// -------------------------------- pages ------------------------------------

class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 56, 20, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800),
          ),
          if (subtitle != null)
            Text(
              subtitle!,
              style: TextStyle(
                fontSize: 14,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    );
  }
}

class RoamPage extends StatefulWidget {
  const RoamPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;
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

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final hour = DateTime.now().hour;
        final greeting = hour < 6
            ? '夜深了'
            : hour < 12
            ? '早上好'
            : hour < 18
            ? '下午好'
            : '晚上好';
        return ListView(
          children: [
            PageHeader(title: greeting, subtitle: '想听什么，搜一下就有'),
            if (player.current != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Glass(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Cover(url: player.current!.cover, size: 64, radius: 16),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '继续播放',
                              style: TextStyle(
                                fontSize: 12,
                                color: sodaRed,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              player.current!.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              player.current!.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      IconButton.filled(
                        style: IconButton.styleFrom(backgroundColor: sodaRed),
                        onPressed: player.toggle,
                        icon: Icon(
                          player.playing
                              ? CupertinoIcons.pause_fill
                              : CupertinoIcons.play_fill,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (store.recent.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 24, 20, 8),
                child: Text(
                  '最近播放',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                ),
              ),
              SizedBox(
                height: 150,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: min(store.recent.length, 12),
                  separatorBuilder: (_, __) => const SizedBox(width: 12),
                  itemBuilder: (context, i) {
                    final song = store.recent[i];
                    return InkWell(
                      onTap: () => player.playQueue(store.recent, i),
                      child: SizedBox(
                        width: 104,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Cover(url: song.cover, size: 104, radius: 18),
                            const SizedBox(height: 6),
                            Text(
                              song.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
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
            if (roamSongs.isNotEmpty) ...[
              Padding(padding: const EdgeInsets.fromLTRB(20, 16, 12, 4), child: Row(children: [const Text('为你漫游', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)), const Spacer(), TextButton.icon(onPressed: _loadRoam, icon: const Icon(CupertinoIcons.refresh, size: 16), label: const Text('换一批'))])),
              for (var i = 0; i < min(roamSongs.length, 10); i++)
                SongRow(song: roamSongs[i], playing: player.current?.id == roamSongs[i].id, onTap: () => player.playQueue(roamSongs, i)),
            ],
            if (store.liked.isNotEmpty) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                child: Text(
                  '我喜欢的音乐',
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                ),
              ),
              for (var i = 0; i < min(store.liked.length, 10); i++)
                SongRow(
                  song: store.liked[i],
                  playing: player.current?.id == store.liked[i].id,
                  onTap: () => player.playQueue(store.liked, i),
                ),
            ],
            if (store.recent.isEmpty && store.liked.isEmpty)
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 40, 20, 0),
                child: Glass(
                  padding: EdgeInsets.all(24),
                  child: Column(
                    children: [
                      Icon(
                        CupertinoIcons.music_note_2,
                        size: 44,
                        color: sodaRed,
                      ),
                      SizedBox(height: 12),
                      Text(
                        '还没有播放记录',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text('去搜索里找一首歌，播放后会出现在这里'),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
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
  List<Song> results = [];
  SearchBundle? bundle;
  String category = '歌曲';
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

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const PageHeader(title: '搜索'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Glass(
            radius: 999,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: TextField(
              controller: controller,
              textInputAction: TextInputAction.search,
              decoration: const InputDecoration(
                hintText: '歌曲、歌手、专辑',
                prefixIcon: Icon(CupertinoIcons.search),
                border: InputBorder.none,
              ),
              onChanged: (value) {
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
        const SizedBox(height: 12),
        Expanded(
          child: loading
              ? const Center(child: CircularProgressIndicator(color: sodaRed))
              : results.isNotEmpty
              ? Column(children: [
                  SingleChildScrollView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 16), child: Row(children: [
                    for (final c in ['歌曲', '歌手', '专辑', '歌单'])
                      Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(c), selected: category == c, selectedColor: sodaRed.withValues(alpha: 0.18), onSelected: (_) => setState(() => category = c))),
                  ])),
                  const SizedBox(height: 8),
                  Expanded(child: category == '歌手'
                      ? ListView(children: [for (final a in bundle?.artists ?? <ArtistItem>[]) ListTile(leading: Cover(url: a.cover, radius: 999), title: Text(a.name), trailing: const Icon(CupertinoIcons.chevron_right), onTap: () async { final songs = await ApiExtra.artistSongs(a); if (context.mounted) Navigator.of(context).push(MaterialPageRoute(builder: (_) => SongListPage(title: a.name, songs: songs, store: widget.store, player: widget.player))); })])
                      : category == '专辑'
                      ? ListView(children: [for (final a in bundle?.albums ?? <AlbumItem>[]) ListTile(leading: Cover(url: a.cover), title: Text(a.name), subtitle: Text(a.artist), trailing: const Icon(CupertinoIcons.chevron_right), onTap: () async { final songs = await ApiExtra.albumSongs(a); if (context.mounted) Navigator.of(context).push(MaterialPageRoute(builder: (_) => SongListPage(title: a.name, songs: songs, store: widget.store, player: widget.player))); })])
                      : category == '歌单'
                      ? ListView(children: [for (final a in bundle?.playlists ?? <PlaylistItem>[]) ListTile(leading: Cover(url: a.cover), title: Text(a.name), subtitle: Text('${a.count} 首'), trailing: const Icon(CupertinoIcons.chevron_right), onTap: () async { final songs = await ApiExtra.playlistSongs(a); if (context.mounted) Navigator.of(context).push(MaterialPageRoute(builder: (_) => SongListPage(title: a.name, songs: songs, store: widget.store, player: widget.player))); })])
                      : ListView.builder(
                  itemCount: results.length,
                  itemBuilder: (context, i) => SongRow(
                    song: results[i],
                    playing: widget.player.current?.id == results[i].id,
                    onTap: () => widget.player.playQueue(results, i),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          results[i].line.label,
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            widget.store.isLiked(results[i])
                                ? CupertinoIcons.heart_fill
                                : CupertinoIcons.heart,
                            color: widget.store.isLiked(results[i])
                                ? sodaRed
                                : null,
                            size: 20,
                          ),
                          onPressed: () => setState(
                            () => widget.store.toggleLiked(results[i]),
                          ),
                        ),
                      ],
                    ),
                  ),
                      )),
                ])
              : ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  children: [
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: Center(child: Text(error!)),
                      ),
                    if (widget.store.searchHistory.isNotEmpty) ...[
                      Row(
                        children: [
                          const Text(
                            '搜索历史',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: () => setState(() {
                              widget.store.searchHistory = [];
                              widget.store.save();
                            }),
                            child: const Text('清空'),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final word in widget.store.searchHistory)
                            ActionChip(
                              label: Text(word),
                              onPressed: () {
                                controller.text = word;
                                runSearch(word);
                              },
                            ),
                        ],
                      ),
                      const SizedBox(height: 20),
                    ],
                    if (hot.isNotEmpty) ...[
                      const Text(
                        '热门搜索',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final word in hot)
                            ActionChip(
                              avatar: const Icon(
                                CupertinoIcons.flame_fill,
                                size: 16,
                                color: sodaRed,
                              ),
                              label: Text(word),
                              onPressed: () {
                                controller.text = word;
                                runSearch(word);
                              },
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
        ),
      ],
    );
  }
}

class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        return ListView(
          children: [
            const PageHeader(title: '资料库'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  _quick(
                    context,
                    CupertinoIcons.heart_fill,
                    '我喜欢',
                    '${store.liked.length} 首',
                    () {
                      _openList(context, '我喜欢的音乐', store.liked);
                    },
                  ),
                  const SizedBox(width: 10),
                  _quick(
                    context,
                    CupertinoIcons.clock_fill,
                    '最近',
                    '${store.recent.length} 首',
                    () {
                      _openList(context, '最近播放', store.recent);
                    },
                  ),
                  const SizedBox(width: 10),
                  _quick(context, CupertinoIcons.arrow_down_circle_fill, '已下载', '${store.downloads.length} 首', () {
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => DownloadsPage(store: store, player: player)));
                  }),
                  const SizedBox(width: 10),
                  _quick(context, CupertinoIcons.chart_bar_fill, '报告', '听歌报告', () {
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReportPage(store: store, player: player)));
                  }),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(children: [
                Expanded(child: FilledButton.icon(style: FilledButton.styleFrom(backgroundColor: sodaRed), onPressed: () => _import(context), icon: const Icon(CupertinoIcons.link), label: const Text('导入歌单'))),
                const SizedBox(width: 10),
                Expanded(child: OutlinedButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DownloadsPage(store: store, player: player))), icon: const Icon(CupertinoIcons.folder), label: const Text('导入本地音频'))),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 26, 12, 4),
              child: Row(
                children: [
                  const Text(
                    '我的歌单',
                    style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => _create(context),
                    icon: const Icon(
                      CupertinoIcons.plus_circle_fill,
                      color: sodaRed,
                      size: 28,
                    ),
                  ),
                ],
              ),
            ),
            if (store.playlists.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Glass(
                  padding: EdgeInsets.all(22),
                  child: Text('还没有歌单，点右上角新建，或者导入一个歌单链接'),
                ),
              ),
            for (final playlist in store.playlists)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 6,
                ),
                leading: Cover(
                  url: playlist.songs.isEmpty
                      ? null
                      : playlist.songs.first.cover,
                  size: 56,
                  radius: 14,
                ),
                title: Text(
                  playlist.name,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                subtitle: Text('${playlist.songs.length} 首'),
                trailing: IconButton(
                  icon: const Icon(CupertinoIcons.trash, size: 20),
                  onPressed: () {
                    store.playlists.remove(playlist);
                    store.save();
                  },
                ),
                onTap: () => _openList(
                  context,
                  playlist.name,
                  playlist.songs,
                  playlist: playlist,
                ),
              ),
            if (store.saveError != null)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  store.saveError!,
                  style: const TextStyle(color: sodaRed),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _quick(
    BuildContext context,
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) {
    return Expanded(
      child: Glass(
        radius: 22,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              children: [
                Icon(icon, color: sodaRed, size: 28),
                const SizedBox(height: 8),
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AmbientBackground(
        cover: songs.isEmpty ? null : songs.first.cover,
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              backgroundColor: Colors.transparent,
              pinned: true,
              title: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Row(
                  children: [
                    Cover(
                      url: songs.isEmpty ? null : songs.first.cover,
                      size: 96,
                      radius: 20,
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text('${songs.length} 首'),
                          const SizedBox(height: 10),
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: sodaRed,
                            ),
                            onPressed: songs.isEmpty
                                ? null
                                : () => player.playQueue(songs, 0),
                            icon: const Icon(CupertinoIcons.play_fill),
                            label: const Text('播放全部'),
                          ),
                          Wrap(spacing: 8, children: [
                            TextButton.icon(onPressed: songs.isEmpty ? null : () { player.shuffle = true; player.playQueue(songs, 0); }, icon: const Icon(CupertinoIcons.shuffle, size: 18), label: const Text('随机播放')),
                            TextButton.icon(onPressed: songs.isEmpty ? null : () async { var done = 0; for (final song in songs) { try { await player.downloadSong(song); done++; } catch (_) {} } if (context.mounted) toast(context, '已下载 $done 首'); }, icon: const Icon(CupertinoIcons.arrow_down_circle, size: 18), label: const Text('批量下载')),
                            TextButton.icon(onPressed: songs.isEmpty ? null : () { store.playlists.insert(0, Playlist(id: '${DateTime.now().millisecondsSinceEpoch}', name: title, songs: List.of(songs))); store.save(); toast(context, '已收藏到我的歌单'); }, icon: const Icon(CupertinoIcons.heart, size: 18), label: const Text('收藏')),
                          ]),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (songs.isEmpty)
              const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: Text('这里还没有歌曲')),
                ),
              )
            else
              SliverList.builder(
                itemCount: songs.length,
                itemBuilder: (context, i) => SongRow(
                  song: songs[i],
                  playing: player.current?.id == songs[i].id,
                  onTap: () => player.playQueue(songs, i),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 40)),
          ],
        ),
      ),
    );
  }
}

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        return ListView(
          children: [
            const PageHeader(title: '设置'),
            _group(context, '播放', [
              ListTile(
                leading: const Icon(CupertinoIcons.waveform, color: sodaRed),
                title: const Text('音质'),
                subtitle: Text(store.quality.detail),
                trailing: DropdownButton<Quality>(
                  value: store.quality,
                  underline: const SizedBox.shrink(),
                  items: [
                    for (final q in Quality.values)
                      DropdownMenuItem(value: q, child: Text(q.label)),
                  ],
                  onChanged: (q) {
                    if (q == null) return;
                    store.quality = q;
                    store.save();
                  },
                ),
              ),
              SwitchListTile(
                secondary: const Icon(
                  CupertinoIcons.text_quote,
                  color: sodaRed,
                ),
                title: const Text('歌词翻译'),
                value: store.showTranslation,

                onChanged: (v) {
                  store.showTranslation = v;
                  store.save();
                },
              ),
              SwitchListTile(secondary: const Icon(CupertinoIcons.textformat, color: sodaRed), title: const Text('罗马音'), value: store.showRomaji, onChanged: (v) { store.showRomaji = v; store.save(); }),
              ListTile(leading: const Icon(CupertinoIcons.textformat_size, color: sodaRed), title: const Text('歌词字号'), subtitle: Slider(value: store.lyricScale, min: 0.8, max: 1.6, activeColor: sodaRed, onChanged: (v) { store.lyricScale = v; store.save(); }), trailing: Text('${(store.lyricScale * 100).round()}%')),
              ListTile(leading: const Icon(CupertinoIcons.moon_zzz, color: sodaRed), title: const Text('睡眠定时'), subtitle: Text(player.sleepEndsAt == null ? (player.sleepAfterSong ? '播完这首停' : '未开启') : '到点自动暂停'), trailing: PopupMenuButton<int>(onSelected: (m) => player.setSleepTimer(m == 0 ? null : m, afterSong: m == -1), itemBuilder: (_) => const [PopupMenuItem(value: 15, child: Text('15 分钟')), PopupMenuItem(value: 30, child: Text('30 分钟')), PopupMenuItem(value: 60, child: Text('60 分钟')), PopupMenuItem(value: -1, child: Text('播完这首停')), PopupMenuItem(value: 0, child: Text('取消定时'))])),
              ListTile(leading: const Icon(CupertinoIcons.slider_horizontal_3, color: sodaRed), title: const Text('音效'), subtitle: Text(store.eqPreset), trailing: const Icon(CupertinoIcons.chevron_right), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => EqPage(store: store, player: player)))),
            ]),
            _group(context, '播放器样式', [
              Padding(padding: const EdgeInsets.all(12), child: GridView.count(crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(), mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 0.82, children: [
                for (final v in PlayerStyle.values)
                  InkWell(borderRadius: BorderRadius.circular(18), onTap: () { store.style = v; store.save(); }, child: Container(decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: const LinearGradient(colors: [sodaLight, sodaDeep]), border: Border.all(color: store.style == v ? sodaRed : Colors.transparent, width: 3)), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [const Icon(CupertinoIcons.music_note, color: Colors.white, size: 30), const SizedBox(height: 8), Text(v.label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700))]))),
              ])),
            ]),
            _group(context, '外观', [
              ListTile(
                leading: const Icon(CupertinoIcons.moon_fill, color: sodaRed),
                title: const Text('深色模式'),
                trailing: DropdownButton<ThemeMode>(
                  value: store.themeMode,
                  underline: const SizedBox.shrink(),
                  items: const [
                    DropdownMenuItem(
                      value: ThemeMode.system,
                      child: Text('跟随系统'),
                    ),
                    DropdownMenuItem(value: ThemeMode.light, child: Text('浅色')),
                    DropdownMenuItem(value: ThemeMode.dark, child: Text('深色')),
                  ],
                  onChanged: (mode) {
                    if (mode == null) return;
                    store.themeMode = mode;
                    store.save();
                  },
                ),
              ),
              ListTile(
                leading: const Icon(CupertinoIcons.drop_fill, color: sodaRed),
                title: const Text('环境色'),
                subtitle: Slider(
                  value: store.ambient,
                  activeColor: sodaRed,
                  onChanged: (v) {
                    store.ambient = v;
                    store.save();
                  },
                ),
              ),
            ]),
            _group(context, '资料库', [
              ListTile(
                leading: const Icon(CupertinoIcons.heart_fill, color: sodaRed),
                title: const Text('我喜欢的音乐'),
                trailing: Text('${store.liked.length} 首'),
              ),
              ListTile(
                leading: const Icon(
                  CupertinoIcons.music_albums_fill,
                  color: sodaRed,
                ),
                title: const Text('我的歌单'),
                trailing: Text('${store.playlists.length} 个'),
              ),
            ]),
            _group(context, '通用', [
              SwitchListTile(secondary: const Icon(CupertinoIcons.wifi_slash, color: sodaRed), title: const Text('离线模式'), subtitle: const Text('断网也能听，只播已下载'), value: store.offline, onChanged: (v) { store.offline = v; store.save(); }),
              ListTile(leading: const Icon(CupertinoIcons.arrow_down_circle, color: sodaRed), title: const Text('下载音质'), trailing: DropdownButton<Quality>(value: store.downloadQuality, underline: const SizedBox.shrink(), items: [for (final q in Quality.values) DropdownMenuItem(value: q, child: Text(q.label))], onChanged: (q) { if (q != null) { store.downloadQuality = q; store.save(); } })),
              ListTile(leading: const Icon(CupertinoIcons.car_detailed, color: sodaRed), title: const Text('车载模式'), trailing: const Icon(CupertinoIcons.chevron_right), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CarPage(store: store, player: player)))),
              ListTile(leading: const Icon(CupertinoIcons.chart_bar_fill, color: sodaRed), title: const Text('听歌报告'), trailing: const Icon(CupertinoIcons.chevron_right), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReportPage(store: store, player: player)))),
            ]),
            _group(context, '解析服务', [
              ListTile(leading: const Icon(CupertinoIcons.arrow_2_circlepath, color: sodaRed), title: const Text('更新线路配置'), subtitle: Text('配置版本 ${store.lineConfigVersion}'), trailing: const Icon(CupertinoIcons.chevron_right), onTap: () async { try { final v = await ApiExtra.updateLineConfig(); store.lineConfigVersion = v; store.save(); if (context.mounted) toast(context, '线路配置已更新 $v'); } catch (_) { if (context.mounted) toast(context, '更新失败，稍后再试'); } }),
              ListTile(leading: const Icon(CupertinoIcons.waveform_path, color: sodaRed), title: const Text('一键换线'), subtitle: const Text('当前歌播不了时换条线路播'), onTap: () { final c = player.current; if (c != null) player.playQueue(player.queue, player.index); }),
            ]),
            _group(context, '数据', [
              ListTile(leading: const Icon(CupertinoIcons.square_arrow_up, color: sodaRed), title: const Text('导出歌单数据'), onTap: () => _exportBackup(context)),
              ListTile(leading: const Icon(CupertinoIcons.square_arrow_down, color: sodaRed), title: const Text('导入歌单数据'), onTap: () => _importBackup(context)),
              ListTile(leading: const Icon(CupertinoIcons.folder_fill, color: sodaRed), title: const Text('存储空间'), trailing: const Icon(CupertinoIcons.chevron_right), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => StoragePage(store: store, player: player)))),
              ListTile(leading: const Icon(CupertinoIcons.doc_text_search, color: sodaRed), title: const Text('反馈与诊断'), trailing: const Icon(CupertinoIcons.chevron_right), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => DiagnosticsPage(store: store, player: player)))),
              ListTile(leading: const Icon(CupertinoIcons.question_circle, color: sodaRed), title: const Text('帮助与隐私'), trailing: const Icon(CupertinoIcons.chevron_right), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => HelpPage(store: store, player: player)))),
            ]),
            _group(context, '关于', [
              const ListTile(
                leading: Icon(CupertinoIcons.info_circle_fill, color: sodaRed),
                title: Text('Soda'),
                subtitle: Text('版本 0.1.0 · 发行人 HAo Studio'),
              ),
              const ListTile(
                leading: Icon(CupertinoIcons.globe, color: sodaRed),
                title: Text('官网'),
                subtitle: Text('lauranthao.github.io/Soda'),
              ),
              ListTile(leading: const Icon(CupertinoIcons.arrow_down_circle_fill, color: sodaRed), title: const Text('检查更新'), onTap: () async { final tag = await ApiExtra.checkUpdate(); if (context.mounted) toast(context, tag == null ? '检查失败，稍后再试' : '最新发行版 $tag'); }),
            ]),
            const SizedBox(height: 24),
          ],
        );
      },
    );
  }

  Future<void> _exportBackup(BuildContext context) async {
    final data = jsonEncode({'liked': store.liked.map((s) => s.toJson()).toList(), 'recent': store.recent.map((s) => s.toJson()).toList(), 'playlists': store.playlists.map((p) => p.toJson()).toList(), 'playCounts': store.playCounts});
    await Share.share(data, subject: 'Soda歌单备份');
  }
  Future<void> _importBackup(BuildContext context) async {
    final result = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = result?.files.single.path;
    if (path == null) return;
    try {
      final j = Map<String, dynamic>.from(jsonDecode(await File(path).readAsString()) as Map);
      List<Song> songs(dynamic v) => ((v as List?) ?? []).map((e) => Song.fromJson(Map<String, dynamic>.from(e as Map))).toList();
      for (final song in songs(j['liked'])) { if (!store.liked.any((s) => s.id == song.id)) store.liked.add(song); }
      for (final raw in (j['playlists'] as List?) ?? []) {
        final pl = Playlist.fromJson(Map<String, dynamic>.from(raw as Map));
        final existing = store.playlists.where((p) => p.name == pl.name).firstOrNull;
        if (existing == null) { store.playlists.add(pl); } else { for (final song in pl.songs) { if (!existing.songs.any((s) => s.id == song.id)) existing.songs.add(song); } }
      }
      store.save();
      if (context.mounted) toast(context, '导入完成，已合并去重');
    } catch (_) {
      if (context.mounted) toast(context, '这个文件不是 Soda 的歌单备份，导入不了');
    }
  }
  Widget _group(BuildContext context, String title, List<Widget> children) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 6, bottom: 8),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Glass(radius: 24, child: Column(children: children)),
        ],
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
        final total = player.duration.inMilliseconds;
        final progress = total <= 0
            ? 0.0
            : (player.position.inMilliseconds / total).clamp(0.0, 1.0);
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
        return Scaffold(
          body: AmbientBackground(
            cover: song.cover,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  children: [
                    Row(
                      children: [
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(CupertinoIcons.chevron_down),
                        ),
                        const Spacer(),
                        Text(
                          song.line.label,
                          style: TextStyle(
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          onPressed: () => _menu(context),
                          icon: const Icon(CupertinoIcons.ellipsis),
                        ),
                      ],
                    ),
                    Expanded(
                      child: showLyrics
                          ? LyricsView(store: widget.store, player: player)
                          : Center(
                              child: GestureDetector(
                                onTap: () => setState(() => showLyrics = true),
                                child: Cover(
                                  url: song.cover,
                                  size: min(
                                    MediaQuery.sizeOf(context).width - 72,
                                    420,
                                  ),
                                  radius: 28,
                                ),
                              ),
                            ),
                    ),
                    const SizedBox(height: 18),
                    Row(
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
                                  fontSize: 24,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                song.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => widget.store.toggleLiked(song),
                          icon: Icon(
                            widget.store.isLiked(song)
                                ? CupertinoIcons.heart_fill
                                : CupertinoIcons.heart,
                            color: widget.store.isLiked(song) ? sodaRed : null,
                            size: 28,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 7,
                        ),
                        activeTrackColor: sodaRed,
                        inactiveTrackColor: sodaRed.withValues(alpha: 0.20),
                        thumbColor: sodaRed,
                      ),
                      child: Slider(
                        value: progress,
                        onChanged: total <= 0
                            ? null
                            : (v) => player.seek(
                                Duration(milliseconds: (v * total).round()),
                              ),
                      ),
                    ),
                    Row(
                      children: [
                        Text(
                          _fmt(player.position),
                          style: const TextStyle(fontSize: 12),
                        ),
                        const Spacer(),
                        if (player.error != null)
                          Text(
                            player.error!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: sodaRed,
                            ),
                          ),
                        const Spacer(),
                        Text(
                          '-${_fmt(player.duration - player.position)}',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          onPressed: () =>
                              setState(() => player.shuffle = !player.shuffle),
                          icon: Icon(
                            CupertinoIcons.shuffle,
                            color: player.shuffle ? sodaRed : null,
                          ),
                        ),
                        IconButton(
                          onPressed: player.previous,
                          icon: const Icon(
                            CupertinoIcons.backward_fill,
                            size: 38,
                          ),
                        ),
                        Glass(
                          radius: 999,
                          child: IconButton(
                            iconSize: 46,
                            padding: const EdgeInsets.all(14),
                            onPressed: player.toggle,
                            icon: Icon(
                              player.buffering
                                  ? CupertinoIcons.hourglass
                                  : player.playing
                                  ? CupertinoIcons.pause_fill
                                  : CupertinoIcons.play_fill,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: () => player.next(),
                          icon: const Icon(
                            CupertinoIcons.forward_fill,
                            size: 38,
                          ),
                        ),
                        IconButton(
                          onPressed: () => setState(() {
                            player.repeat = switch (player.repeat) {
                              RepeatMode.off => RepeatMode.all,
                              RepeatMode.all => RepeatMode.one,
                              RepeatMode.one => RepeatMode.off,
                            };
                          }),
                          icon: Icon(
                            player.repeat == RepeatMode.one
                                ? CupertinoIcons.repeat_1
                                : CupertinoIcons.repeat,
                            color: player.repeat == RepeatMode.off
                                ? null
                                : sodaRed,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Glass(
                      radius: 999,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          IconButton(
                            tooltip: '歌词',
                            onPressed: () =>
                                setState(() => showLyrics = !showLyrics),
                            icon: Icon(
                              CupertinoIcons.text_quote,
                              color: showLyrics ? sodaRed : null,
                            ),
                          ),
                          _qualityButton(context),
                          IconButton(
                            tooltip: '下载',
                            onPressed: () async {
                              try {
                                final path = await player.downloadCurrent();
                                if (context.mounted && path != null) {
                                  toast(context, '已下载到本地');
                                }
                              } catch (e) {
                                if (context.mounted) toast(context, '$e');
                              }
                            },
                            icon: Icon(player.downloadProgress >= 0 ? CupertinoIcons.hourglass : CupertinoIcons.arrow_down_circle),
                          ),
                          IconButton(
                            tooltip: '评论',
                            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CommentsPage(store: widget.store, player: player))),
                            icon: const Icon(CupertinoIcons.chat_bubble_text),
                          ),
                          PopupMenuButton<PlayerStyle>(
                            tooltip: '播放器样式',
                            initialValue: widget.store.style,
                            onSelected: (v) { widget.store.style = v; widget.store.save(); setState(() => showLyrics = true); },
                            itemBuilder: (context) => [for (final v in PlayerStyle.values) PopupMenuItem(value: v, child: Text(v.label))],
                            icon: const Icon(CupertinoIcons.square_stack_3d_up),
                          ),
                          IconButton(
                            tooltip: '播放列表',
                            onPressed: () => _queue(context),
                            icon: const Icon(CupertinoIcons.list_bullet),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 22),
                  ],
                ),
              ),
            ),
          ),
        );
      },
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
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(CupertinoIcons.waveform, size: 20),
            const SizedBox(width: 4),
            Text(
              widget.store.quality.label,
              style: const TextStyle(fontWeight: FontWeight.w700),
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
      builder: (context) => StatefulBuilder(builder: (context, setSheet) => ReorderableListView.builder(
        itemCount: player.queue.length,
        onReorder: (a, b) { player.moveInQueue(a, b > a ? b - 1 : b); setSheet(() {}); },
        itemBuilder: (context, i) => SongRow(
          key: ValueKey('q$i-${player.queue[i].id}'),
          song: player.queue[i],
          playing: i == player.index,
          trailing: IconButton(icon: const Icon(CupertinoIcons.minus_circle, size: 20), onPressed: () { player.removeFromQueue(i); setSheet(() {}); }),
          onTap: () { Navigator.pop(context); player.playQueue(player.queue, i); },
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
              onTap: () { Navigator.pop(context); _addToPlaylist(context, song); },
            ),
            ListTile(leading: const Icon(CupertinoIcons.chat_bubble_text), title: const Text('歌曲评论'), onTap: () { Navigator.pop(context); Navigator.of(context).push(MaterialPageRoute(builder: (_) => CommentsPage(store: widget.store, player: widget.player))); }),
            ListTile(leading: const Icon(CupertinoIcons.photo), title: const Text('歌词海报'), onTap: () { Navigator.pop(context); Navigator.of(context).push(MaterialPageRoute(builder: (_) => LyricPosterPage(store: widget.store, player: widget.player))); }),
            ListTile(leading: const Icon(CupertinoIcons.slider_horizontal_3), title: const Text('音效'), onTap: () { Navigator.pop(context); Navigator.of(context).push(MaterialPageRoute(builder: (_) => EqPage(store: widget.store, player: widget.player))); }),
            ListTile(leading: const Icon(CupertinoIcons.car_detailed), title: const Text('车载模式'), onTap: () { Navigator.pop(context); Navigator.of(context).push(MaterialPageRoute(builder: (_) => CarPage(store: widget.store, player: widget.player))); }),
            ListTile(leading: const Icon(CupertinoIcons.moon_zzz), title: const Text('睡眠定时'), onTap: () { Navigator.pop(context); _sleep(context); }),
            ListTile(leading: const Icon(CupertinoIcons.gauge), title: const Text('播放速度'), onTap: () { Navigator.pop(context); _speed(context); }),
            ListTile(leading: const Icon(CupertinoIcons.speaker_2), title: const Text('音量'), onTap: () { Navigator.pop(context); _volume(context); }),
            ListTile(leading: const Icon(CupertinoIcons.share), title: const Text('分享歌曲'), onTap: () { Navigator.pop(context); Share.share('${song.name} - ${song.artist}'); }),
            ListTile(leading: const Icon(CupertinoIcons.doc_on_clipboard), title: const Text('复制歌词'), onTap: () { Navigator.pop(context); Clipboard.setData(ClipboardData(text: widget.player.lyricLines.map((l) => l.text).join('\n'))); toast(context, '已复制'); }),
          ],
        ),
      ),
    );
  }

  void _sleep(BuildContext context) {
    showModalBottomSheet<void>(context: context, showDragHandle: true, builder: (context) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
      for (final m in [15, 30, 60]) ListTile(title: Text('$m 分钟'), onTap: () { widget.player.setSleepTimer(m); Navigator.pop(context); toast(context, '睡眠定时 $m 分钟'); }),
      ListTile(title: const Text('播完这首停'), onTap: () { widget.player.setSleepTimer(null, afterSong: true); Navigator.pop(context); }),
      ListTile(title: const Text('取消定时'), onTap: () { widget.player.setSleepTimer(null); Navigator.pop(context); }),
    ])));
  }
  void _speed(BuildContext context) {
    showModalBottomSheet<void>(context: context, showDragHandle: true, builder: (context) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
      for (final v in [0.75, 1.0, 1.25, 1.5, 2.0]) ListTile(title: Text('${v}x'), trailing: widget.player.speed == v ? const Icon(CupertinoIcons.checkmark, color: sodaRed) : null, onTap: () { widget.player.setSpeed(v); Navigator.pop(context); }),
    ])));
  }
  void _volume(BuildContext context) {
    showModalBottomSheet<void>(context: context, showDragHandle: true, builder: (context) => StatefulBuilder(builder: (context, setSheet) => SafeArea(child: Padding(padding: const EdgeInsets.all(24), child: Row(children: [const Icon(CupertinoIcons.speaker_1), Expanded(child: Slider(value: widget.player.volume, activeColor: sodaRed, onChanged: (v) { widget.player.setVolume(v); setSheet(() {}); })), const Icon(CupertinoIcons.speaker_3)])))));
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
