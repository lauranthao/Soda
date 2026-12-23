part of 'main.dart';

// Share deep links, same payload format as the iOS build:
// base64url JSON in the path. The link lands on the site
// share page (card + open-in-app + download); the app link
// soda://share/d/<data> opens the matching page here.

class SodaSharePayload {
  SodaSharePayload({
    required this.kind,
    required this.title,
    required this.subtitle,
    this.cover,
    this.fields = const {},
  });

  final String kind; // song / artist / album / playlist / mine
  final String title;
  final String subtitle;
  final String? cover;
  final Map<String, dynamic> fields;

  // Not github.io: WeChat blocks that domain outright.
  // Not statically or jsDelivr either: they serve .html
  // as text/plain, so the page opened as raw source.
  // githack would not open from the mainland and
  // WeChat blocks workers.dev too, so WeChat sharing
  // rides a copy code the app reads off the clipboard;
  // the link stays for outside WeChat.
  static const siteBase =
      'https://hao-music-source.hao030610.workers.dev/share';
  static const backupBase =
      'https://raw.githack.com/lauranthao/Soda/main/docs/share.html';

  String get encoded {
    final dict = <String, dynamic>{
      't': kind,
      'title': title,
      'sub': subtitle,
      if (cover != null && cover!.isNotEmpty && !cover!.startsWith('/'))
        'cover': cover,
      ...fields,
    };
    return base64UrlEncode(utf8.encode(jsonEncode(dict)))
        .replaceAll('=', '');
  }

  String get webUrl => '$siteBase?d=$encoded&v=171';
  String get backupUrl => '$backupBase?d=$encoded&v=171';
  // No web link in the shared text: every free shared
  // domain tried is blocked by WeChat, unreachable from
  // the mainland, or served as raw source, and the link
  // is what the recipient taps into the blocked page.
  // The copy code is the share; a tappable app link
  // needs an owned domain with a Universal Link.
  String get text => '${subtitle.isEmpty ? title : '$title · $subtitle'}\n'
      '复制整段文字，打开 Soda 就能听\n'
      'SODA口令：$encoded';

  static int lineCode(Line line) => switch (line) {
        Line.one => 1,
        Line.two => 2,
        Line.three => 3,
        Line.local => 0,
      };

  static Line lineFromCode(int code) => switch (code) {
        1 => Line.one,
        2 => Line.two,
        3 => Line.three,
        _ => Line.local,
      };

  static Map<String, dynamic> songFields(Song song) => {
        'line': lineCode(song.line),
        'handle': song.handle,
        'artist': song.artist,
        'album': song.album,
        'dur': song.durationMS,
        if (song.numericID != null) 'nid': song.numericID,
      };

  static SodaSharePayload song(Song song) => SodaSharePayload(
        kind: 'song',
        title: song.name,
        subtitle: song.artist,
        cover: song.cover,
        fields: songFields(song),
      );

  static SodaSharePayload artist(ArtistItem artist) => SodaSharePayload(
        kind: 'artist',
        title: artist.name,
        subtitle: '歌手',
        cover: artist.cover,
        fields: {'id': artist.id},
      );

  static SodaSharePayload album(AlbumItem album) => SodaSharePayload(
        kind: 'album',
        title: album.name,
        subtitle: album.artist.isEmpty ? '专辑' : album.artist,
        cover: album.cover,
        fields: {'id': album.id, 'artist': album.artist},
      );

  static SodaSharePayload playlist(PlaylistItem item) => SodaSharePayload(
        kind: 'playlist',
        title: item.name,
        subtitle: '歌单',
        cover: item.cover,
        fields: {'id': item.id},
      );

  /// A playlist owned on this phone has no server id, so
  /// the songs travel inside the link itself (capped so
  /// the link stays pasteable).
  static SodaSharePayload ownPlaylist(String name, List<Song> songs) {
    final rows = songs.take(100).map((song) => {
          ...songFields(song),
          'title': song.name,
          'sub': song.artist,
          if (song.cover != null && !song.cover!.startsWith('/'))
            'cover': song.cover,
        }).toList();
    return SodaSharePayload(
      kind: 'mine',
      title: name,
      subtitle: '歌单 · ${songs.length} 首',
      cover: songs.isEmpty ? null : songs.first.cover,
      fields: {'songs': rows},
    );
  }
}

/// Share with the cover picture attached, so WeChat and
/// friends get an image plus the link, never bare words.
/// Falls back to text-only when the cover cannot load.
Future<void> shareSodaPayload(SodaSharePayload payload) async {
  // Remember our own code so returning to Soda after
  // sharing does not open our own share back at us.
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString('soda.shareLastShared', payload.encoded);
  final cover = payload.cover;
  if (cover != null && cover.startsWith('http')) {
    try {
      final response = await http
          .get(Uri.parse(cover.replaceFirst('http:', 'https:')))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        final dir = await getTemporaryDirectory();
        final file = File('${dir.path}/soda-share-cover.jpg');
        await file.writeAsBytes(response.bodyBytes);
        await Share.shareXFiles(
          [XFile(file.path, mimeType: 'image/jpeg')],
          text: payload.text,
          subject: payload.title,
        );
        return;
      }
    } catch (_) {
      // Fall through to text + link.
    }
  }
  await Share.share(payload.text, subject: payload.title);
}

/// Extracts the copy code from shared text copied out
/// of WeChat, where the link itself is blocked.
String? sodaShareCodeFromText(String text) {
  final match =
      RegExp(r'SODA口令[:：]\s*([A-Za-z0-9\-_]+)').firstMatch(text);
  return match?.group(1);
}

/// Parse an incoming deep link route (/share/d/<data>) into
/// the page it should open, or null when it is not ours.
Widget? sodaDeepLinkPage(
  String routeName, {
  required Store store,
  required PlayerCtl player,
}) {
  final match = RegExp(r'^/share/d/([A-Za-z0-9\-_]+)').firstMatch(routeName);
  if (match == null) return null;
  var encoded = match.group(1)!;
  while (encoded.length % 4 != 0) {
    encoded += '=';
  }
  Map<String, dynamic> dict;
  try {
    dict = Map<String, dynamic>.from(
        jsonDecode(utf8.decode(base64Url.decode(encoded))) as Map);
  } catch (_) {
    return null;
  }
  final title = dict['title'] as String? ?? '';
  final cover = dict['cover'] as String?;
  Song songFrom(Map<String, dynamic> fields) => Song(
        name: fields['title'] as String? ?? title,
        artist: fields['artist'] as String? ??
            fields['sub'] as String? ??
            '',
        album: fields['album'] as String? ?? '',
        cover: fields['cover'] as String? ?? cover,
        durationMS: (fields['dur'] as num?)?.toInt() ?? 0,
        line: SodaSharePayload.lineFromCode(
            (fields['line'] as num?)?.toInt() ?? 0),
        handle: fields['handle'] as String? ?? '',
        numericID: fields['nid'] as String?,
      );
  switch (dict['t']) {
    case 'song':
      final song = songFrom(dict);
      if (song.handle.isEmpty || song.line == Line.local) return null;
      return _SharedSongPage(store: store, player: player, song: song);
    case 'artist':
      final id = dict['id'] as String? ?? '';
      if (id.isEmpty) return null;
      return SodaDetailPage.artist(
        store: store,
        player: player,
        artist: ArtistItem(id: id, name: title, cover: cover, line: Line.one),
      );
    case 'album':
      final id = dict['id'] as String? ?? '';
      if (id.isEmpty) return null;
      return SodaDetailPage.album(
        store: store,
        player: player,
        album: AlbumItem(
          id: id,
          name: title,
          artist: dict['artist'] as String? ?? '',
          cover: cover,
          line: Line.one,
        ),
      );
    case 'playlist':
      final id = dict['id'] as String? ?? '';
      if (id.isEmpty) return null;
      return SodaDetailPage.playlist(
        store: store,
        player: player,
        item: PlaylistItem(id: id, name: title, cover: cover, line: Line.one),
      );
    case 'mine':
      final rows = (dict['songs'] as List? ?? [])
          .map((e) => songFrom(Map<String, dynamic>.from(e as Map)))
          .where((s) => s.handle.isNotEmpty && s.line != Line.local)
          .toList();
      if (rows.isEmpty) return null;
      return SodaDetailPage(
        store: store,
        player: player,
        title: title,
        subtitle: '分享的歌单 · ${rows.length} 首',
        cover: cover ?? rows.first.cover,
        kind: SodaDetailKind.collection,
        initialSongs: rows,
      );
    default:
      return null;
  }
}

/// A shared song opened from a link: start it and show the
/// shell underneath (the mini player carries it from here).
class _SharedSongPage extends StatefulWidget {
  const _SharedSongPage({
    required this.store,
    required this.player,
    required this.song,
  });
  final Store store;
  final PlayerCtl player;
  final Song song;
  @override
  State<_SharedSongPage> createState() => _SharedSongPageState();
}

class _SharedSongPageState extends State<_SharedSongPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.player.playQueue([widget.song], 0, source: 'share');
    });
  }

  @override
  Widget build(BuildContext context) {
    return Shell(store: widget.store, player: widget.player);
  }
}
