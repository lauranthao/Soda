part of 'main.dart';

// --------------------------- extra pages -----------------------------------
// 听歌报告 / 已下载与本地 / 音效 / 车载模式 / 反馈与诊断 / 存储空间 /
// 帮助与隐私 / 首次引导。文案不出现任何平台名。

Widget _extraScaffold(
  BuildContext context, {
  required String title,
  required Widget child,
  List<Widget>? actions,
  String? cover,
  bool showBack = true,
}) {
  return Scaffold(
    extendBodyBehindAppBar: true,
    appBar: AppBar(
      automaticallyImplyLeading: showBack,
      backgroundColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
      actions: actions,
    ),
    body: AmbientBackground(
      cover: cover,
      child: SafeArea(child: child),
    ),
  );
}

Widget _extraSection(
  BuildContext context,
  String title,
  List<Widget> children,
) {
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

Widget _extraEmpty(String text, {IconData icon = CupertinoIcons.music_note}) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(32, 40, 32, 40),
    child: Column(
      children: [
        Icon(icon, size: 44, color: sodaRed.withValues(alpha: 0.55)),
        const SizedBox(height: 12),
        Text(text, textAlign: TextAlign.center),
      ],
    ),
  );
}

Future<bool> _extraConfirm(
  BuildContext context,
  String title,
  String body,
  String ok,
) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('取消'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: sodaRed),
          onPressed: () => Navigator.pop(dialogContext, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return result ?? false;
}

String _extraFormatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}

String _extraDurationText(Duration d) {
  final s = max(d.inSeconds, 0);
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

Future<Directory> _extraDownloadsDir() async {
  final dir = await getApplicationDocumentsDirectory();
  return Directory('${dir.path}/Downloads');
}

Future<int> _extraDirBytes(Directory dir) async {
  var total = 0;
  try {
    if (!await dir.exists()) return 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } catch (_) {
          // 单个文件读不到就跳过，不影响总占用统计。
        }
      }
    }
  } catch (_) {
    // 目录不存在或无权限时按 0 处理。
  }
  return total;
}

// ------------------------------ 听歌报告 ------------------------------------

class ReportPage extends StatelessWidget {
  const ReportPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  List<MapEntry<Song, int>> get _topSongs {
    final entries = <MapEntry<Song, int>>[];
    for (final entry in store.playCounts.entries) {
      final song = store.playedSongs[entry.key];
      if (song != null && entry.value > 0) {
        entries.add(MapEntry(song, entry.value));
      }
    }
    entries.sort((a, b) => b.value.compareTo(a.value));
    return entries.take(10).toList();
  }

  List<MapEntry<String, int>> get _topArtists {
    final counts = <String, int>{};
    for (final entry in store.playCounts.entries) {
      final song = store.playedSongs[entry.key];
      if (song == null || entry.value <= 0) continue;
      final artist = song.artist.trim().isEmpty ? '未知歌手' : song.artist.trim();
      counts[artist] = (counts[artist] ?? 0) + entry.value;
    }
    final entries = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(10).toList();
  }

  int get _totalPlays =>
      store.playCounts.values.fold<int>(0, (sum, n) => sum + n);

  String _reportText() {
    final buffer = StringBuffer()
      ..writeln('我的 Soda 听歌报告')
      ..writeln('累计播放：$_totalPlays 次')
      ..writeln('听过歌曲：${store.playedSongs.length} 首')
      ..writeln('我喜欢的音乐：${store.liked.length} 首');
    final songs = _topSongs;
    if (songs.isNotEmpty) {
      buffer.writeln('最常听的歌：');
      for (var i = 0; i < songs.length && i < 5; i++) {
        buffer.writeln(
          '${i + 1}. 《${songs[i].key.name}》— ${songs[i].key.artist}'
          '（${songs[i].value} 次）',
        );
      }
    }
    final artists = _topArtists;
    if (artists.isNotEmpty) {
      buffer.writeln('最常听的歌手：');
      for (var i = 0; i < artists.length && i < 5; i++) {
        buffer.writeln('${i + 1}. ${artists[i].key}（${artists[i].value} 次）');
      }
    }
    return buffer.toString().trim();
  }

  Future<void> _share(BuildContext context) async {
    try {
      await Share.share(_reportText(), subject: '我的 Soda 听歌报告');
    } catch (_) {
      if (context.mounted) toast(context, '分享失败，请重试');
    }
  }

  Widget _stat(BuildContext context, String value, String label) {
    return Expanded(
      child: Glass(
        radius: 24,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              value,
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w800,
                color: sodaRed,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final topSongs = _topSongs;
        final topArtists = _topArtists;
        return _extraScaffold(
          context,
          title: '听歌报告',
          actions: [
            IconButton(
              icon: const Icon(CupertinoIcons.share),
              tooltip: '分享报告',
              onPressed: _totalPlays == 0 ? null : () => _share(context),
            ),
          ],
          child: ListView(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    _stat(context, '$_totalPlays 次', '累计播放'),
                    const SizedBox(width: 12),
                    _stat(context, '${store.playedSongs.length} 首', '听过歌曲'),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: Row(
                  children: [
                    _stat(context, '${store.liked.length} 首', '我喜欢的音乐'),
                    const SizedBox(width: 12),
                    _stat(context, '${store.playlists.length} 个', '我的歌单'),
                  ],
                ),
              ),
              if (_totalPlays == 0)
                _extraEmpty(
                  '还没有播放记录，先去听几首歌，\n这里就会生成你的听歌报告。',
                  icon: CupertinoIcons.chart_bar_fill,
                )
              else ...[
                _extraSection(context, '最常听的歌曲', [
                  for (var i = 0; i < topSongs.length; i++)
                    SongRow(
                      song: topSongs[i].key,
                      playing: player.current?.id == topSongs[i].key.id,
                      trailing: Text(
                        '${topSongs[i].value} 次',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      onTap: () => player.playQueue([
                        for (final entry in topSongs) entry.key,
                      ], i),
                    ),
                ]),
                _extraSection(context, '最常听的歌手', [
                  for (var i = 0; i < topArtists.length; i++)
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 2,
                      ),
                      leading: CircleAvatar(
                        radius: 20,
                        backgroundColor: sodaRed.withValues(alpha: 0.14),
                        child: Text(
                          '${i + 1}',
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            color: sodaRed,
                          ),
                        ),
                      ),
                      title: Text(
                        topArtists[i].key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      trailing: Text(
                        '${topArtists[i].value} 次',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      onTap: () {
                        final songs = [
                          for (final entry in topSongs)
                            if ((entry.key.artist.trim().isEmpty
                                    ? '未知歌手'
                                    : entry.key.artist.trim()) ==
                                topArtists[i].key)
                              entry.key,
                        ];
                        if (songs.isNotEmpty) player.playQueue(songs, 0);
                      },
                    ),
                ]),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: sodaRed,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    onPressed: () => _share(context),
                    icon: const Icon(CupertinoIcons.share),
                    label: const Text('分享报告'),
                  ),
                ),
              ],
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }
}

// ---------------------------- 已下载 / 本地 ---------------------------------

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  int? _bytes;
  bool _importing = false;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  void initState() {
    super.initState();
    _refreshSize();
  }

  Future<void> _refreshSize() async {
    final bytes = await _extraDirBytes(await _extraDownloadsDir());
    if (mounted) setState(() => _bytes = bytes);
  }

  String _songSizeText(Song song) {
    final path = song.localPath;
    if (path == null) return '';
    final file = File(path);
    if (!file.existsSync()) return '文件缺失';
    return _extraFormatBytes(file.lengthSync());
  }

  Future<void> _delete(Song song) async {
    final ok = await _extraConfirm(
      context,
      '删除这首歌？',
      '《${song.name}》会从已下载里移除，本地文件也会一起删掉。',
      '删除',
    );
    if (!ok || !mounted) return;
    final path = song.localPath;
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {
        if (mounted) toast(context, '文件正在使用，删除失败');
        return;
      }
    }
    store.downloads.removeWhere((s) => s.id == song.id);
    await store.save();
    await _refreshSize();
    if (mounted) toast(context, '已删除');
  }

  Future<void> _import() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: true,
      );
      if (result == null) return;
      final folder = await _extraDownloadsDir();
      await folder.create(recursive: true);
      final added = <Song>[];
      for (final picked in result.files) {
        final path = picked.path;
        if (path == null) continue;
        final source = File(path);
        if (!await source.exists()) continue;
        final dot = picked.name.lastIndexOf('.');
        final base = dot > 0 ? picked.name.substring(0, dot) : picked.name;
        final ext = dot > 0 ? picked.name.substring(dot) : '';
        var dest = File('${folder.path}/${picked.name}');
        var suffix = 1;
        while (await dest.exists()) {
          suffix++;
          dest = File('${folder.path}/$base ($suffix)$ext');
        }
        await source.copy(dest.path);
        var title = base.trim();
        var artist = '本地导入';
        final parts = title.split(' - ');
        if (parts.length >= 2 && parts.first.trim().isNotEmpty) {
          artist = parts.first.trim();
          title = parts.sublist(1).join(' - ').trim();
        }
        if (title.isEmpty) title = '本地歌曲';
        added.add(
          Song(
            name: title,
            artist: artist,
            line: Line.local,
            handle: dest.path,
            localPath: dest.path,
          ),
        );
      }
      if (added.isEmpty) {
        if (mounted) toast(context, '没有导入成功');
        return;
      }
      for (final song in added) {
        store.downloads.removeWhere((s) => s.id == song.id);
      }
      store.downloads.insertAll(0, added);
      await store.save();
      await _refreshSize();
      if (mounted) toast(context, '已导入 ${added.length} 首本地音频');
    } catch (_) {
      store.logDiagnostic('导入本地音频失败');
      if (mounted) toast(context, '导入失败，请重试');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _play(int index) {
    final song = store.downloads[index];
    final path = song.localPath;
    if (song.line == Line.local && (path == null || !File(path).existsSync())) {
      toast(context, '文件已不存在');
      return;
    }
    player.playQueue(List.of(store.downloads), index);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final downloads = store.downloads;
        return _extraScaffold(
          context,
          title: '已下载 / 本地',
          child: ListView(
            children: [
              _extraSection(context, '离线', [
                SwitchListTile(
                  secondary: const Icon(
                    CupertinoIcons.arrow_down_circle_fill,
                    color: sodaRed,
                  ),
                  title: const Text('离线模式'),
                  subtitle: const Text('开启后只播放已下载和本地歌曲'),
                  activeColor: sodaRed,
                  value: store.offline,
                  onChanged: (value) {
                    store.offline = value;
                    store.save();
                  },
                ),
                ListTile(
                  leading: const Icon(
                    CupertinoIcons.folder_fill,
                    color: sodaRed,
                  ),
                  title: Text('已下载 ${downloads.length} 首'),
                  subtitle: Text(
                    _bytes == null
                        ? '存储占用计算中…'
                        : '存储占用 ${_extraFormatBytes(_bytes!)}',
                  ),
                ),
              ]),
              if (player.downloadProgress >= 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  child: Glass(
                    radius: 24,
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '正在下载… ${(player.downloadProgress * 100).round()}%',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 10),
                        LinearProgressIndicator(
                          value: player.downloadProgress.clamp(0.0, 1.0),
                          color: sodaRed,
                          backgroundColor: sodaRed.withValues(alpha: 0.16),
                        ),
                      ],
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: sodaRed,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _importing ? null : _import,
                  icon: _importing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(CupertinoIcons.folder_fill),
                  label: Text(_importing ? '正在导入…' : '导入本地音频'),
                ),
              ),
              if (downloads.isEmpty)
                _extraEmpty(
                  '还没有已下载的歌曲。\n播放时点下载，或导入本机音频到这里。',
                  icon: CupertinoIcons.arrow_down_circle_fill,
                )
              else
                _extraSection(context, '歌曲', [
                  for (var i = 0; i < downloads.length; i++)
                    SongRow(
                      song: downloads[i],
                      playing: player.current?.id == downloads[i].id,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _songSizeText(downloads[i]),
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(
                                context,
                              ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(CupertinoIcons.trash, size: 20),
                            tooltip: '删除',
                            onPressed: () => _delete(downloads[i]),
                          ),
                        ],
                      ),
                      onTap: () => _play(i),
                    ),
                ]),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }
}

// --------------------------------- 音效 -------------------------------------

const _extraEqPresets = <String, List<double>>{
  '原声': [0, 0, 0, 0, 0],
  '低音增强': [7, 5, 2, 0, 1],
  '人声': [-2, -1, 3, 4, 2],
  '明亮': [0, 0, 2, 4, 6],
  '流行': [4, 2, -1, 2, 4],
  '古典': [5, 3, -1, 2, 4],
  '摇滚': [6, 3, -1, 2, 5],
  '爵士': [4, 2, 1, 2, 3],
  '电子': [6, 4, 0, 3, 5],
};

const _extraEqBandLabels = ['60 Hz', '230 Hz', '910 Hz', '3.6 kHz', '14 kHz'];

class EqPage extends StatefulWidget {
  const EqPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<EqPage> createState() => _EqPageState();
}

class _EqPageState extends State<EqPage> {
  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  void _applyPreset(String name, List<double> gains) {
    setState(() {
      store.eqPreset = name;
      store.eqGains = List.of(gains);
    });
    store.save();
    player.applyEq();
  }

  String _gainText(double gain) {
    if (gain == 0) return '0 dB';
    final sign = gain > 0 ? '+' : '';
    return '$sign${gain.toStringAsFixed(1)} dB';
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '音效',
      child: ListView(
        children: [
          _extraSection(context, '均衡器', [
            SwitchListTile(
              secondary: const Icon(CupertinoIcons.waveform, color: sodaRed),
              title: const Text('均衡器'),
              subtitle: Text('当前预设：${store.eqPreset}'),
              activeColor: sodaRed,
              value: store.eqEnabled,
              onChanged: (value) {
                setState(() => store.eqEnabled = value);
                store.save();
                player.applyEq();
              },
            ),
          ]),
          _extraSection(context, '预设', [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  for (final entry in _extraEqPresets.entries)
                    ChoiceChip(
                      label: Text(entry.key),
                      selected: store.eqPreset == entry.key,
                      selectedColor: sodaRed.withValues(alpha: 0.16),
                      labelStyle: TextStyle(
                        fontWeight: FontWeight.w700,
                        color: store.eqPreset == entry.key ? sodaRed : null,
                      ),
                      side: BorderSide(
                        color: store.eqPreset == entry.key
                            ? sodaRed
                            : Theme.of(context).colorScheme.outlineVariant,
                      ),
                      onSelected: store.eqEnabled
                          ? (_) => _applyPreset(entry.key, entry.value)
                          : null,
                    ),
                ],
              ),
            ),
          ]),
          _extraSection(context, '五段增益', [
            for (var i = 0; i < 5; i++)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 64,
                      child: Text(
                        _extraEqBandLabels[i],
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Expanded(
                      child: Slider(
                        value: store.eqGains[i].clamp(-12.0, 12.0).toDouble(),
                        min: -12,
                        max: 12,
                        divisions: 48,
                        activeColor: sodaRed,
                        inactiveColor: sodaRed.withValues(alpha: 0.20),
                        label: _gainText(store.eqGains[i]),
                        onChanged: store.eqEnabled
                            ? (value) => setState(() {
                                store.eqGains[i] = value;
                                store.eqPreset = '自定义';
                              })
                            : null,
                        onChangeEnd: store.eqEnabled
                            ? (_) {
                                store.save();
                                player.applyEq();
                              }
                            : null,
                      ),
                    ),
                    SizedBox(
                      width: 64,
                      child: Text(
                        _gainText(store.eqGains[i]),
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontSize: 13,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: store.eqEnabled
                        ? () => _applyPreset('原声', _extraEqPresets['原声']!)
                        : null,
                    icon: const Icon(CupertinoIcons.arrow_counterclockwise),
                    label: const Text('恢复原声'),
                  ),
                ],
              ),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 16, 22, 0),
            child: Text(
              '增益会保存在本机。当前播放器不支持均衡器时'
              '（例如 Windows 播放器），增益已保存，'
              '换到支持的设备会自动生效。',
              style: TextStyle(
                fontSize: 13,
                height: 1.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

// ------------------------------ 车载模式 ------------------------------------

class CarPage extends StatelessWidget {
  const CarPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  Widget _bigButton(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
    bool primary = false,
  }) {
    final size = primary ? 104.0 : 80.0;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      iconSize: primary ? 52 : 40,
      style: IconButton.styleFrom(
        backgroundColor: primary
            ? sodaRed
            : Theme.of(context).colorScheme.surface.withValues(alpha: 0.55),
        foregroundColor: primary
            ? Colors.white
            : Theme.of(context).colorScheme.onSurface,
        fixedSize: Size(size, size),
        shape: const CircleBorder(),
      ),
      icon: Icon(icon),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final song = player.current;
        final width = MediaQuery.sizeOf(context).width;
        final coverSize = min(width * 0.66, 340.0);
        final total = player.duration;
        final progress = total.inMilliseconds <= 0
            ? 0.0
            : (player.position.inMilliseconds / total.inMilliseconds)
                  .clamp(0.0, 1.0)
                  .toDouble();
        return _extraScaffold(
          context,
          title: '车载模式',
          cover: song?.cover,
          actions: [
            IconButton(
              icon: const Icon(CupertinoIcons.xmark),
              tooltip: '退出车载模式',
              onPressed: () => Navigator.pop(context),
            ),
          ],
          child: song == null
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _extraEmpty(
                      '还没有正在播放的歌曲。\n先选一首歌，再进入车载模式。',
                      icon: CupertinoIcons.music_note,
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: sodaRed),
                      onPressed: () => Navigator.pop(context),
                      child: const Text('返回'),
                    ),
                  ],
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
                  child: Column(
                    children: [
                      Cover(url: song.cover, size: coverSize, radius: 28),
                      const SizedBox(height: 24),
                      Text(
                        song.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 19,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 24),
                      LinearProgressIndicator(
                        value: progress,
                        minHeight: 6,
                        borderRadius: BorderRadius.circular(3),
                        color: sodaRed,
                        backgroundColor: sodaRed.withValues(alpha: 0.18),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _extraDurationText(player.position),
                            style: const TextStyle(fontSize: 15),
                          ),
                          Text(
                            _extraDurationText(total),
                            style: const TextStyle(fontSize: 15),
                          ),
                        ],
                      ),
                      const SizedBox(height: 28),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _bigButton(
                            context,
                            icon: CupertinoIcons.backward_fill,
                            tooltip: '上一首',
                            onPressed: () => player.previous(),
                          ),
                          const SizedBox(width: 28),
                          _bigButton(
                            context,
                            icon: player.playing
                                ? CupertinoIcons.pause_fill
                                : CupertinoIcons.play_fill,
                            tooltip: player.playing ? '暂停' : '播放',
                            onPressed: () => player.toggle(),
                            primary: true,
                          ),
                          const SizedBox(width: 28),
                          _bigButton(
                            context,
                            icon: CupertinoIcons.forward_fill,
                            tooltip: '下一首',
                            onPressed: () => player.next(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 28),
                      TextButton.icon(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(CupertinoIcons.xmark),
                        label: const Text(
                          '退出车载模式',
                          style: TextStyle(fontSize: 17),
                        ),
                      ),
                    ],
                  ),
                ),
        );
      },
    );
  }
}

// ---------------------------- 反馈与诊断 ------------------------------------

String _extraDesensitize(String text) {
  var out = text;
  out = out.replaceAll(RegExp(r'https?://\S+'), '[链接]');
  out = out.replaceAll(RegExp(r'[\w.+-]+@[\w-]+\.[\w.]+'), '[邮箱]');
  out = out.replaceAll(
    RegExp(r'(?:[A-Za-z]:\\|/)(?:[^\s/\\]+[\\/])+[^\s]*'),
    '[路径]',
  );
  out = out.replaceAll(RegExp(r'\b\d{7,}\b'), '[数字]');
  return out;
}

class DiagnosticsPage extends StatelessWidget {
  const DiagnosticsPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  Future<void> _copy(BuildContext context) async {
    await Clipboard.setData(
      ClipboardData(text: _extraDesensitize(store.diagnostics.join('\n'))),
    );
    if (context.mounted) toast(context, '已复制脱敏记录');
  }

  Future<void> _clear(BuildContext context) async {
    final ok = await _extraConfirm(
      context,
      '清空诊断记录？',
      '清空后不能恢复，不影响你的歌单和下载。',
      '清空',
    );
    if (!ok) return;
    store.diagnostics.clear();
    await store.save();
    if (context.mounted) toast(context, '已清空');
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        final records = store.diagnostics;
        return _extraScaffold(
          context,
          title: '反馈与诊断',
          child: ListView(
            children: [
              _extraSection(context, '概览', [
                const ListTile(
                  leading: Icon(
                    CupertinoIcons.info_circle_fill,
                    color: sodaRed,
                  ),
                  title: Text('Soda'),
                  subtitle: Text('版本 0.1.0'),
                ),
                ListTile(
                  leading: const Icon(CupertinoIcons.waveform, color: sodaRed),
                  title: const Text('线路配置'),
                  subtitle: Text(store.lineConfigVersion),
                ),
                if (store.saveError != null)
                  ListTile(
                    leading: const Icon(
                      CupertinoIcons.exclamationmark_triangle_fill,
                      color: sodaRed,
                    ),
                    title: const Text('保存提醒'),
                    subtitle: Text(store.saveError!),
                  ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 0),
                child: Text(
                  '这里记录播放失败等问题的简要信息，只保存在本机。'
                  '复制时会自动去掉链接、文件路径等隐私内容，'
                  '可以放心发给我们排查。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: sodaRed,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: records.isEmpty
                            ? null
                            : () => _copy(context),
                        icon: const Icon(CupertinoIcons.doc_on_clipboard_fill),
                        label: const Text('复制脱敏记录'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: records.isEmpty
                            ? null
                            : () => _clear(context),
                        icon: const Icon(CupertinoIcons.trash),
                        label: const Text('清空记录'),
                      ),
                    ),
                  ],
                ),
              ),
              if (records.isEmpty)
                _extraEmpty(
                  '暂无诊断记录，播放一切正常。',
                  icon: CupertinoIcons.checkmark_circle_fill,
                )
              else
                _extraSection(context, '记录（${records.length} 条）', [
                  for (var i = 0; i < records.length; i++) ...[
                    if (i > 0)
                      const Divider(height: 1, indent: 16, endIndent: 16),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                      child: SelectableText(
                        records[i],
                        style: const TextStyle(fontSize: 13, height: 1.45),
                      ),
                    ),
                  ],
                ]),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }
}

// ------------------------------ 存储空间 ------------------------------------

Future<List<Directory>> _extraCacheDirs() async {
  final dirs = <Directory>[];
  final seen = <String>{};
  try {
    final temp = await getTemporaryDirectory();
    if (seen.add(temp.path)) dirs.add(temp);
  } catch (_) {
    // 拿不到临时目录就跳过。
  }
  try {
    final cache = await getApplicationCacheDirectory();
    if (seen.add(cache.path)) dirs.add(cache);
  } catch (_) {
    // 拿不到缓存目录就跳过。
  }
  return dirs;
}

class StoragePage extends StatefulWidget {
  const StoragePage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  int? _downloadBytes;
  int? _cacheBytes;
  bool _clearing = false;

  Store get store => widget.store;
  PlayerCtl get player => widget.player;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final downloadBytes = await _extraDirBytes(await _extraDownloadsDir());
    var cacheBytes = 0;
    for (final dir in await _extraCacheDirs()) {
      cacheBytes += await _extraDirBytes(dir);
    }
    if (!mounted) return;
    setState(() {
      _downloadBytes = downloadBytes;
      _cacheBytes = cacheBytes;
    });
  }

  Future<void> _clearCache() async {
    if (_clearing) return;
    final ok = await _extraConfirm(
      context,
      '清理缓存？',
      '会删除临时缓存文件，已下载和导入的歌曲不会受影响。',
      '清理',
    );
    if (!ok || !mounted) return;
    setState(() => _clearing = true);
    var freed = 0;
    for (final dir in await _extraCacheDirs()) {
      try {
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(followLinks: false)) {
          // 双保险：下载目录里的文件永远不删。
          if (entity.path.contains('/Downloads/') ||
              entity.path.contains(r'\Downloads\')) {
            continue;
          }
          try {
            if (entity is File) {
              freed += await entity.length();
            } else if (entity is Directory) {
              freed += await _extraDirBytes(entity);
            }
            await entity.delete(recursive: true);
          } catch (_) {
            // 正在使用的缓存文件删不掉就跳过。
          }
        }
      } catch (_) {
        // 某个缓存目录读不了就跳过，不影响其他目录。
      }
    }
    await _refresh();
    if (!mounted) return;
    setState(() => _clearing = false);
    toast(
      context,
      freed > 0 ? '已清理 ${_extraFormatBytes(freed)} 缓存' : '没有可清理的缓存',
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: store,
      builder: (context, _) {
        return _extraScaffold(
          context,
          title: '存储空间',
          actions: [
            IconButton(
              icon: const Icon(CupertinoIcons.arrow_clockwise),
              tooltip: '刷新',
              onPressed: _refresh,
            ),
          ],
          child: ListView(
            children: [
              _extraSection(context, '已下载', [
                ListTile(
                  leading: const Icon(
                    CupertinoIcons.arrow_down_circle_fill,
                    color: sodaRed,
                  ),
                  title: Text('已下载 ${store.downloads.length} 首'),
                  subtitle: Text(
                    _downloadBytes == null
                        ? '占用计算中…'
                        : '下载占用 ${_extraFormatBytes(_downloadBytes!)}',
                  ),
                  trailing: const Icon(CupertinoIcons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          DownloadsPage(store: store, player: player),
                    ),
                  ).then((_) => _refresh()),
                ),
              ]),
              _extraSection(context, '缓存', [
                ListTile(
                  leading: const Icon(
                    CupertinoIcons.folder_fill,
                    color: sodaRed,
                  ),
                  title: const Text('临时缓存'),
                  subtitle: Text(
                    _cacheBytes == null
                        ? '占用计算中…'
                        : '缓存占用 ${_extraFormatBytes(_cacheBytes!)}',
                  ),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: sodaRed,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _clearing ? null : _clearCache,
                  icon: _clearing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(CupertinoIcons.trash),
                  label: Text(_clearing ? '正在清理…' : '清理缓存'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 16, 22, 0),
                child: Text(
                  '清理缓存只删临时文件，不会删已下载和导入的歌曲。'
                  '想释放更多空间，可以在「已下载 / 本地」里删除不需要的歌。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 32),
            ],
          ),
        );
      },
    );
  }
}

// ----------------------------- 帮助与隐私 -----------------------------------

class HelpPage extends StatelessWidget {
  const HelpPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  Widget _row(BuildContext context, IconData icon, String title, String body) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: Icon(icon, color: sodaRed),
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(body, style: const TextStyle(height: 1.5)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return _extraScaffold(
      context,
      title: '帮助与隐私',
      child: ListView(
        children: [
          _extraSection(context, '怎么用', [
            _row(
              context,
              CupertinoIcons.search,
              '搜歌与播放',
              '在搜索里输入歌名或歌手，点一首歌就会开始播放。'
                  '播放页可以切换音质，拿不到所选档位时会自动降到能播的最高档。',
            ),
            _row(
              context,
              CupertinoIcons.heart_fill,
              '喜欢与歌单',
              '点爱心把歌收进「我喜欢的音乐」，也可以建自己的歌单慢慢整理。',
            ),
            _row(
              context,
              CupertinoIcons.arrow_down_circle_fill,
              '下载与离线',
              '把喜欢的歌下载下来，在「已下载 / 本地」里打开离线模式，'
                  '没网也能听。删除已下载歌曲时，本地文件会一起删掉。',
            ),
            _row(
              context,
              CupertinoIcons.folder_fill,
              '导入本地音频',
              '在「已下载 / 本地」里点「导入本地音频」，'
                  '选好本机文件就会复制进来，之后离线也能播。',
            ),
            _row(
              context,
              CupertinoIcons.waveform,
              '音效',
              '在「音效」里选预设或自己调五段增益。'
                  '当前播放器不支持均衡器时增益会先保存，换到支持的设备自动生效。',
            ),
            _row(
              context,
              CupertinoIcons.chart_bar_fill,
              '听歌报告',
              '听得越多，报告越准。最常听的歌曲和歌手都在「听歌报告」里，'
                  '点任意一首就能播放，也可以把报告分享出去。',
            ),
          ]),
          _extraSection(context, '播不了怎么办', [
            _row(
              context,
              CupertinoIcons.arrow_clockwise,
              '先换一首或重试',
              '个别歌曲暂时播不了时，先换一首歌，或稍等一会儿再点回来。',
            ),
            _row(
              context,
              CupertinoIcons.waveform,
              '更新线路配置',
              '如果很多歌都播不了，去设置里点「更新线路配置」，'
                  '更新完成后再试，通常就能恢复。',
            ),
            _row(
              context,
              CupertinoIcons.arrow_down_circle_fill,
              '检查离线模式',
              '离线模式开启时，没下载的歌播不了。'
                  '关掉离线模式，或先把歌下载下来再听。',
            ),
            _row(
              context,
              CupertinoIcons.doc_text_fill,
              '反馈问题',
              '还是不行的话，去「反馈与诊断」复制一份脱敏记录发给我们，'
                  '里面不含你的隐私，能帮我们更快定位问题。',
            ),
          ]),
          _extraSection(context, '隐私', [
            _row(
              context,
              CupertinoIcons.lock_fill,
              '资料保存在本机',
              '我喜欢的音乐、歌单、播放记录、下载和设置都保存在你的设备上。'
                  '搜索和播放需要联网，但你的资料库不会被上传。',
            ),
            _row(
              context,
              CupertinoIcons.person_fill,
              '不需要账号密码',
              'Soda 不要求你注册或登录，也不会向你要任何账号的密码。',
            ),
            _row(
              context,
              CupertinoIcons.doc_text_fill,
              '诊断记录',
              '诊断记录只保存在本机，复制时会自动去掉链接、'
                  '文件路径等隐私内容。不想留着随时可以清空。',
            ),
            _row(
              context,
              CupertinoIcons.share,
              '分享由你决定',
              '听歌报告只有在你主动点分享时才会发出去，'
                  '不点分享，什么都不会离开你的设备。',
            ),
          ]),
          const SizedBox(height: 32),
        ],
      ),
    );
  }
}

// ------------------------------ 首次引导 ------------------------------------

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _controller = PageController();
  int _page = 0;

  static const _pages = <(IconData, String, String)>[
    (
      CupertinoIcons.music_note,
      '欢迎使用 Soda',
      '搜歌、听歌、收藏，都在一个干净的播放器里。\n打开就能听，不用注册。',
    ),
    (
      CupertinoIcons.arrow_down_circle_fill,
      '下载与离线',
      '把喜欢的歌下载下来，没网也能听。\n也可以导入本机音频，和下载的歌放在一起。',
    ),
    (CupertinoIcons.lock_fill, '你的资料只在你的设备上', '喜欢、歌单和播放记录都保存在本机，\n听歌报告也只属于你。'),
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    if (_page >= _pages.length - 1) {
      widget.onDone();
      return;
    }
    _controller.nextPage(
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLast = _page == _pages.length - 1;
    return _extraScaffold(
      context,
      title: '',
      showBack: false,
      actions: [
        if (!isLast)
          TextButton(
            onPressed: widget.onDone,
            child: const Text('跳过', style: TextStyle(fontSize: 16)),
          ),
      ],
      child: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _controller,
              itemCount: _pages.length,
              onPageChanged: (index) => setState(() => _page = index),
              itemBuilder: (context, index) {
                final (icon, title, body) = _pages[index];
                return Padding(
                  padding: const EdgeInsets.fromLTRB(32, 24, 32, 24),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 132,
                        height: 132,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [sodaLight, sodaDeep],
                          ),
                        ),
                        child: Icon(icon, size: 60, color: Colors.white),
                      ),
                      const SizedBox(height: 36),
                      Text(
                        title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        body,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.6,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < _pages.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 240),
                  margin: const EdgeInsets.symmetric(horizontal: 4),
                  width: i == _page ? 22 : 8,
                  height: 8,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: i == _page
                        ? sodaRed
                        : sodaRed.withValues(alpha: 0.25),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 28),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
            child: Row(
              children: [
                if (_page > 0)
                  TextButton(
                    onPressed: () => _controller.previousPage(
                      duration: const Duration(milliseconds: 320),
                      curve: Curves.easeOutCubic,
                    ),
                    child: const Text('上一步', style: TextStyle(fontSize: 16)),
                  )
                else
                  const SizedBox(width: 72),
                const Spacer(),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: sodaRed,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 34,
                      vertical: 15,
                    ),
                  ),
                  onPressed: _next,
                  child: Text(
                    isLast ? '开始听歌' : '下一步',
                    style: const TextStyle(fontSize: 17),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
