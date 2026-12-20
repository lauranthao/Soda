part of 'main.dart';

// ------------------------- player styles & lyrics --------------------------

enum PlayerStyle { classic, fullscreen, poster, turntable, glass, vinyl }

extension PlayerStyleName on PlayerStyle {
  String get label => switch (this) {
        PlayerStyle.classic => '经典',
        PlayerStyle.fullscreen => '全屏卡拉OK',
        PlayerStyle.poster => '海报',
        PlayerStyle.turntable => '唱机',
        PlayerStyle.glass => '毛玻璃',
        PlayerStyle.vinyl => '黑胶',
      };

  String get detail => switch (this) {
        PlayerStyle.classic => '左对齐歌词，当前行红色强调条',
        PlayerStyle.fullscreen => '居中大字，带当前行进度和下一句',
        PlayerStyle.poster => '非对称大字排版，带时间标记',
        PlayerStyle.turntable => '纵向时间轴，节点跟随播放',
        PlayerStyle.glass => '当前行浮在毛玻璃卡片上',
        PlayerStyle.vinyl => '轨道编号、唱片环与分隔线',
      };
}

String _lyricTimeText(double seconds) {
  final s = max(seconds.floor(), 0);
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// Six lyric layouts sharing one scroll/follow/seek behaviour:
/// auto-follow pauses for 5 seconds after a manual scroll, tapping a line
/// seeks to it, long-pressing copies or shares that line.
class LyricsView extends StatefulWidget {
  const LyricsView({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends State<LyricsView> {
  final _scroll = ScrollController();
  List<GlobalKey> _keys = [];
  bool _follow = true;
  Timer? _resumeTimer;
  int _lastIndex = -2;
  PlayerStyle? _lastStyle;
  int _lastLineCount = -1;

  @override
  void dispose() {
    _resumeTimer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  double get _scale => widget.store.lyricScale.clamp(0.5, 2.0).toDouble();

  bool _isInstrumental(List<LyricLine> lines) =>
      lines.length <= 3 &&
      lines.any((l) => l.text.contains('纯音乐') || l.text.contains('暂无歌词'));

  // ------------------------- follow / scrolling -------------------------

  void _maybeFollow(int index, PlayerStyle style, int lineCount) {
    final changed = index != _lastIndex ||
        style != _lastStyle ||
        lineCount != _lastLineCount;
    _lastIndex = index;
    _lastStyle = style;
    _lastLineCount = lineCount;
    if (!changed || !_follow || index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_follow) return;
      _scrollTo(index);
    });
  }

  void _scrollTo(int index) {
    if (!_scroll.hasClients || index < 0) return;
    final ctx = index < _keys.length ? _keys[index].currentContext : null;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.42,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );
      return;
    }
    // Far jump (seek): the target line is not built yet, so jump near it
    // first, then settle precisely on the next frame.
    final count = widget.player.lyricLines.length;
    if (count <= 1) return;
    final maxExtent = _scroll.position.maxScrollExtent;
    _scroll.jumpTo((maxExtent * index / (count - 1)).clamp(0.0, maxExtent));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || index >= _keys.length) return;
      final c = _keys[index].currentContext;
      if (c != null) {
        Scrollable.ensureVisible(
          c,
          alignment: 0.42,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  bool _onScrollNotification(ScrollNotification notification) {
    // ScrollDirection.idle is index 0; the type itself is not exported by
    // material and a part file cannot add the rendering import.
    if (notification is UserScrollNotification &&
        notification.direction.index != 0) {
      // Manual scroll: stop following until 5 seconds after it settles.
      _follow = false;
      _resumeTimer?.cancel();
    } else if (notification is ScrollEndNotification && !_follow) {
      _resumeTimer?.cancel();
      _resumeTimer = Timer(const Duration(seconds: 5), () {
        if (!mounted) return;
        _follow = true;
        _scrollTo(widget.player.lyricIndex);
      });
    }
    return false;
  }

  // ----------------------------- line actions ----------------------------

  void _seekToLine(int i) {
    _resumeTimer?.cancel();
    _follow = true;
    final lines = widget.player.lyricLines;
    if (i < 0 || i >= lines.length) return;
    widget.player.seek(Duration(milliseconds: (lines[i].time * 1000).round()));
  }

  void _lineActions(BuildContext context, int i) {
    final player = widget.player;
    if (i < 0 || i >= player.lyricLines.length) return;
    final line = player.lyricLines[i];
    final song = player.current;
    final shareText = song == null
        ? line.text
        : '${line.text}\n——《${song.name}》${song.artist}';
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(CupertinoIcons.doc_on_doc),
              title: const Text('复制这一句'),
              subtitle: Text(
                line.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                await Clipboard.setData(ClipboardData(text: line.text));
                if (!context.mounted) return;
                toast(context, '已复制这一句');
              },
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.share),
              title: const Text('分享这一句'),
              subtitle: Text(
                shareText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                Share.share(shareText);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _tappable(BuildContext context, int i, Widget child) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _seekToLine(i),
      onLongPress: () {
        HapticFeedback.selectionClick();
        _lineActions(context, i);
      },
      child: child,
    );
  }

  // ------------------------------ shared bits ----------------------------

  Color _fade(BuildContext context, int i, int current, {double base = 0.62}) {
    final scheme = Theme.of(context).colorScheme;
    if (i == current) return scheme.onSurface;
    final dist = (i - current).abs();
    final alpha = max(0.26, base - (dist - 1) * 0.08);
    return scheme.onSurface.withValues(alpha: alpha);
  }

  Widget _subLines(
    BuildContext context,
    LyricLine line, {
    required TextAlign align,
    required double size,
    required Color color,
  }) {
    final store = widget.store;
    final subs = <Widget>[];
    if (store.showTranslation && line.translation.trim().isNotEmpty) {
      subs.add(
        Text(
          line.translation,
          textAlign: align,
          style: TextStyle(fontSize: size, color: color, height: 1.35),
        ),
      );
    }
    if (store.showRomaji && line.romaji.trim().isNotEmpty) {
      subs.add(
        Text(
          line.romaji,
          textAlign: align,
          style: TextStyle(fontSize: size, color: color, height: 1.35),
        ),
      );
    }
    if (subs.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Column(
        crossAxisAlignment: align == TextAlign.center
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: subs,
      ),
    );
  }

  double _lineProgress(int i) {
    final lines = widget.player.lyricLines;
    final start = lines[i].time;
    final end = i + 1 < lines.length
        ? lines[i + 1].time
        : widget.player.duration.inMilliseconds / 1000;
    if (end <= start) return 0;
    final t = widget.player.position.inMilliseconds / 1000;
    return ((t - start) / (end - start)).clamp(0.0, 1.0).toDouble();
  }

  Widget _mainText(
    String text, {
    required double size,
    required FontWeight weight,
    required Color color,
    TextAlign align = TextAlign.left,
    double height = 1.35,
  }) {
    return AnimatedDefaultTextStyle(
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      style: TextStyle(
        fontSize: size * _scale,
        fontWeight: weight,
        color: color,
        height: height,
      ),
      child: Text(text, textAlign: align),
    );
  }

  // ------------------------------ six layouts ----------------------------

  /// 经典: left aligned, red accent bar on the current line.
  Widget _classicLine(
    BuildContext context,
    int i,
    int current,
    LyricLine line,
  ) {
    final isCurrent = i == current;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: 4,
              decoration: BoxDecoration(
                color: isCurrent ? sodaRed : Colors.transparent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _mainText(
                    line.text,
                    size: isCurrent ? 21 : 17,
                    weight: isCurrent ? FontWeight.w800 : FontWeight.w500,
                    color: _fade(context, i, current),
                  ),
                  _subLines(
                    context,
                    line,
                    align: TextAlign.left,
                    size: 13 * _scale,
                    color: scheme.onSurfaceVariant.withValues(
                      alpha: isCurrent ? 0.95 : 0.65,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 全屏卡拉OK: centred big type, progress under the current line,
  /// the next line previewed brighter with a label.
  Widget _karaokeLine(
    BuildContext context,
    int i,
    int current,
    LyricLine line,
  ) {
    final isCurrent = i == current;
    final isNext = i == current + 1;
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 8),
      child: Column(
        children: [
          if (isNext)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Text(
                '下一句',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2,
                  color: sodaRed.withValues(alpha: 0.85),
                ),
              ),
            ),
          _mainText(
            line.text,
            size: isCurrent ? 30 : (isNext ? 20 : 17),
            weight: isCurrent
                ? FontWeight.w800
                : (isNext ? FontWeight.w600 : FontWeight.w500),
            color: isNext
                ? scheme.onSurface.withValues(alpha: 0.78)
                : _fade(context, i, current, base: 0.5),
            align: TextAlign.center,
            height: 1.3,
          ),
          _subLines(
            context,
            line,
            align: TextAlign.center,
            size: (isCurrent ? 15 : 13) * _scale,
            color: scheme.onSurfaceVariant.withValues(
              alpha: isCurrent ? 0.95 : 0.6,
            ),
          ),
          if (isCurrent)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SizedBox(
                width: 200,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: _lineProgress(i),
                    minHeight: 5,
                    backgroundColor: sodaRed.withValues(alpha: 0.18),
                    valueColor: const AlwaysStoppedAnimation(sodaRed),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 海报: asymmetric big type, staggered indents, time markers.
  Widget _posterLine(BuildContext context, int i, int current, LyricLine line) {
    final isCurrent = i == current;
    final scheme = Theme.of(context).colorScheme;
    final indent = isCurrent ? 0.0 : (i % 3) * 22.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(indent, 11, 0, 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 52,
            child: Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                _lyricTimeText(line.time),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: isCurrent
                      ? sodaRed
                      : scheme.onSurfaceVariant.withValues(alpha: 0.55),
                ),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isCurrent)
                  Container(
                    width: 34,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: sodaRed,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                _mainText(
                  line.text,
                  size: isCurrent ? 32 : 19,
                  weight: isCurrent ? FontWeight.w900 : FontWeight.w600,
                  color: _fade(context, i, current, base: 0.55),
                  height: 1.25,
                ),
                _subLines(
                  context,
                  line,
                  align: TextAlign.left,
                  size: 13 * _scale,
                  color: scheme.onSurfaceVariant.withValues(
                    alpha: isCurrent ? 0.95 : 0.6,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 唱机: vertical timeline rail with a node per line.
  Widget _turntableLine(
    BuildContext context,
    int i,
    int current,
    LyricLine line,
  ) {
    final isCurrent = i == current;
    final scheme = Theme.of(context).colorScheme;
    final nodeSize = isCurrent ? 15.0 : 9.0;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 44,
            child: Padding(
              padding: const EdgeInsets.only(top: 11),
              child: Text(
                _lyricTimeText(line.time),
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isCurrent ? FontWeight.w800 : FontWeight.w500,
                  color: isCurrent
                      ? sodaRed
                      : scheme.onSurfaceVariant.withValues(alpha: 0.6),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 30,
            child: Stack(
              children: [
                Positioned.fill(
                  child: VerticalDivider(
                    width: 30,
                    thickness: 2,
                    color: scheme.outlineVariant.withValues(alpha: 0.55),
                  ),
                ),
                Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      width: nodeSize,
                      height: nodeSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isCurrent ? sodaRed : scheme.surface,
                        border: Border.all(
                          color: isCurrent
                              ? sodaRed
                              : scheme.onSurfaceVariant.withValues(alpha: 0.6),
                          width: 2,
                        ),
                        boxShadow: isCurrent
                            ? [
                                BoxShadow(
                                  color: sodaRed.withValues(alpha: 0.45),
                                  blurRadius: 10,
                                ),
                              ]
                            : null,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _mainText(
                    line.text,
                    size: isCurrent ? 21 : 17,
                    weight: isCurrent ? FontWeight.w800 : FontWeight.w500,
                    color: _fade(context, i, current),
                  ),
                  _subLines(
                    context,
                    line,
                    align: TextAlign.left,
                    size: 13 * _scale,
                    color: scheme.onSurfaceVariant.withValues(
                      alpha: isCurrent ? 0.95 : 0.65,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 毛玻璃: the current line floats on a glass card, others plain centred.
  Widget _glassLine(BuildContext context, int i, int current, LyricLine line) {
    final isCurrent = i == current;
    final scheme = Theme.of(context).colorScheme;
    final content = Column(
      children: [
        _mainText(
          line.text,
          size: isCurrent ? 22 : 17,
          weight: isCurrent ? FontWeight.w800 : FontWeight.w500,
          color: _fade(context, i, current, base: 0.55),
          align: TextAlign.center,
        ),
        _subLines(
          context,
          line,
          align: TextAlign.center,
          size: 13 * _scale,
          color: scheme.onSurfaceVariant.withValues(
            alpha: isCurrent ? 0.95 : 0.6,
          ),
        ),
      ],
    );
    if (!isCurrent) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 20),
        child: content,
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
      child: Glass(
        radius: 24,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: content,
      ),
    );
  }

  /// 黑胶: TRACK numbering, record ring, divider under every line.
  Widget _vinylLine(BuildContext context, int i, int current, LyricLine line) {
    final isCurrent = i == current;
    final scheme = Theme.of(context).colorScheme;
    final ringColor =
        isCurrent ? sodaDeep : scheme.outlineVariant.withValues(alpha: 0.8);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 58,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'TRACK',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.4,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                      ),
                    ),
                    Text(
                      (i + 1).toString().padLeft(2, '0'),
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: isCurrent
                            ? sodaRed
                            : _fade(context, i, current, base: 0.55),
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: ringColor, width: 2),
                ),
                child: Center(
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: ringColor, width: 1.5),
                    ),
                    child: Center(
                      child: Container(
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isCurrent
                              ? sodaRed
                              : scheme.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _mainText(
                      line.text,
                      size: isCurrent ? 20 : 17,
                      weight: isCurrent ? FontWeight.w800 : FontWeight.w500,
                      color: _fade(context, i, current),
                    ),
                    _subLines(
                      context,
                      line,
                      align: TextAlign.left,
                      size: 13 * _scale,
                      color: scheme.onSurfaceVariant.withValues(
                        alpha: isCurrent ? 0.95 : 0.65,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _lyricTimeText(line.time),
                style: TextStyle(
                  fontSize: 12,
                  color: isCurrent
                      ? sodaRed
                      : scheme.onSurfaceVariant.withValues(alpha: 0.6),
                ),
              ),
            ],
          ),
        ),
        Divider(
          height: 1,
          indent: 108,
          color: scheme.outlineVariant.withValues(alpha: 0.45),
        ),
      ],
    );
  }

  Widget _line(BuildContext context, int i, int current) {
    final line = widget.player.lyricLines[i];
    final child = switch (widget.store.style) {
      PlayerStyle.classic => _classicLine(context, i, current, line),
      PlayerStyle.fullscreen => _karaokeLine(context, i, current, line),
      PlayerStyle.poster => _posterLine(context, i, current, line),
      PlayerStyle.turntable => _turntableLine(context, i, current, line),
      PlayerStyle.glass => _glassLine(context, i, current, line),
      PlayerStyle.vinyl => _vinylLine(context, i, current, line),
    };
    return KeyedSubtree(key: _keys[i], child: _tappable(context, i, child));
  }

  Widget _empty(
    BuildContext context,
    Song? song, {
    required bool instrumental,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.music_note_list,
              size: 44,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 16),
            Text(
              song == null ? '还没有播放歌曲' : (instrumental ? '纯音乐，请欣赏' : '暂无歌词'),
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              song == null ? '播放一首歌，这里会显示歌词' : '${song.name} · ${song.artist}',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: scheme.onSurfaceVariant,
                height: 1.4,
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
      animation: Listenable.merge([widget.store, widget.player]),
      builder: (context, _) {
        final store = widget.store;
        final player = widget.player;
        final lines = player.lyricLines;
        if (lines.isEmpty) {
          return _empty(context, player.current, instrumental: false);
        }
        if (_isInstrumental(lines)) {
          return _empty(context, player.current, instrumental: true);
        }
        if (_keys.length != lines.length) {
          _keys = List.generate(lines.length, (_) => GlobalKey());
        }
        final current = player.lyricIndex;
        _maybeFollow(current, store.style, lines.length);
        return LayoutBuilder(
          builder: (context, constraints) {
            return NotificationListener<ScrollNotification>(
              onNotification: _onScrollNotification,
              child: ListView.builder(
                controller: _scroll,
                padding: EdgeInsets.symmetric(
                  vertical: constraints.maxHeight * 0.34,
                  horizontal: 4,
                ),
                itemCount: lines.length,
                itemBuilder: (context, i) => _line(context, i, current),
              ),
            );
          },
        );
      },
    );
  }
}

// ------------------------------ lyric poster -------------------------------

class LyricPosterPage extends StatelessWidget {
  const LyricPosterPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  LyricLine? get _currentLine {
    final lines = player.lyricLines;
    if (lines.isEmpty) return null;
    final i = player.lyricIndex;
    return lines[i >= 0 && i < lines.length ? i : 0];
  }

  String _posterText(Song song, String line) =>
      '「$line」\n——《${song.name}》· ${song.artist}\nSoda';

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([store, player]),
      builder: (context, _) {
        final song = player.current;
        final line = _currentLine;
        final lineText = line?.text ?? song?.name ?? '';
        return Scaffold(
          body: AmbientBackground(
            cover: song?.cover,
            child: SafeArea(
              child: Column(
                children: [
                  Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(CupertinoIcons.chevron_down),
                      ),
                      const Text(
                        '歌词海报',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const Spacer(),
                      if (song != null)
                        IconButton(
                          onPressed: () => store.toggleLiked(song),
                          icon: Icon(
                            store.isLiked(song)
                                ? CupertinoIcons.heart_fill
                                : CupertinoIcons.heart,
                            color: store.isLiked(song) ? sodaRed : null,
                          ),
                        ),
                    ],
                  ),
                  Expanded(
                    child: song == null
                        ? const Center(child: Text('还没有播放歌曲'))
                        : _poster(context, song, line, lineText),
                  ),
                  if (song != null) _actions(context, song, lineText),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _poster(
    BuildContext context,
    Song song,
    LyricLine? line,
    String lineText,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final scale = store.lyricScale.clamp(0.5, 2.0).toDouble();
    final coverSize = min(MediaQuery.sizeOf(context).width - 96, 340.0);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
        child: Glass(
          radius: 32,
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Cover(url: song.cover, size: coverSize, radius: 24),
              ),
              const SizedBox(height: 26),
              Text(
                lineText,
                style: TextStyle(
                  fontSize: 28 * scale,
                  fontWeight: FontWeight.w800,
                  height: 1.4,
                ),
              ),
              if (store.showTranslation &&
                  line != null &&
                  line.translation.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  line.translation,
                  style: TextStyle(
                    fontSize: 15 * scale,
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Divider(
                height: 1,
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 16),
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
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          song.album.isEmpty
                              ? song.artist
                              : '${song.artist} · ${song.album}',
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
                  const Text(
                    'Soda',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 1.2,
                      color: sodaRed,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actions(BuildContext context, Song song, String lineText) {
    final text = _posterText(song, lineText);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: text));
                if (!context.mounted) return;
                toast(context, '海报文案已复制');
              },
              icon: const Icon(CupertinoIcons.doc_on_doc, size: 18),
              label: const Text('复制海报文案'),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton.icon(
              onPressed: () => Share.share(text),
              icon: const Icon(CupertinoIcons.share, size: 18),
              label: const Text('分享'),
              style: FilledButton.styleFrom(
                backgroundColor: sodaRed,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// -------------------------------- comments ---------------------------------

class CommentsPage extends StatefulWidget {
  const CommentsPage({super.key, required this.store, required this.player});
  final Store store;
  final PlayerCtl player;

  @override
  State<CommentsPage> createState() => _CommentsPageState();
}

class _CommentsPageState extends State<CommentsPage> {
  Future<List<SongComment>>? _future;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final song = widget.player.current;
    _future = song == null
        ? Future.value(const <SongComment>[])
        : ApiExtra.comments(song);
  }

  void _retry() => setState(_load);

  @override
  Widget build(BuildContext context) {
    final song = widget.player.current;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: AmbientBackground(
        cover: song?.cover,
        child: SafeArea(
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(CupertinoIcons.chevron_down),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '评论',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (song != null)
                        Text(
                          '${song.name} · ${song.artist}',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: _retry,
                    icon: const Icon(CupertinoIcons.refresh),
                  ),
                ],
              ),
              Expanded(
                child: FutureBuilder<List<SongComment>>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CircularProgressIndicator(color: sodaRed),
                            SizedBox(height: 14),
                            Text('评论加载中'),
                          ],
                        ),
                      );
                    }
                    if (snapshot.hasError) {
                      return _message(
                        context,
                        icon: CupertinoIcons.wifi_slash,
                        title: '评论加载失败',
                        subtitle: '网络不通，或这条线路暂时拿不到评论',
                        actionLabel: '重试',
                      );
                    }
                    final comments = snapshot.data ?? const <SongComment>[];
                    if (song == null) {
                      return _message(
                        context,
                        icon: CupertinoIcons.music_note,
                        title: '还没有播放歌曲',
                        subtitle: '播放一首歌，这里会显示它的评论',
                      );
                    }
                    if (comments.isEmpty) {
                      return _message(
                        context,
                        icon: CupertinoIcons.chat_bubble_2,
                        title: '还没有评论',
                        subtitle: '这首歌暂时没有评论，刷新试试',
                        actionLabel: '刷新',
                      );
                    }
                    return ListView.separated(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                      itemCount: comments.length,
                      separatorBuilder: (context, _) => Divider(
                        height: 28,
                        indent: 56,
                        color: scheme.outlineVariant.withValues(alpha: 0.45),
                      ),
                      itemBuilder: (context, i) =>
                          _commentTile(context, comments[i]),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _message(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    String? actionLabel,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 44,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: scheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            if (actionLabel != null) ...[
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _retry,
                style: FilledButton.styleFrom(
                  backgroundColor: sodaRed,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: Text(actionLabel),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _commentTile(BuildContext context, SongComment comment) {
    final scheme = Theme.of(context).colorScheme;
    final avatar = comment.avatar ?? '';
    final initial = comment.user.trim().isEmpty
        ? '?'
        : comment.user.trim().characters.first;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 20,
          backgroundColor: sodaRed.withValues(alpha: 0.15),
          backgroundImage: avatar.isEmpty ? null : NetworkImage(avatar),
          onBackgroundImageError: avatar.isEmpty ? null : (_, __) {},
          child: avatar.isEmpty
              ? Text(
                  initial,
                  style: const TextStyle(
                    color: sodaRed,
                    fontWeight: FontWeight.w800,
                  ),
                )
              : null,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      comment.user,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (comment.timeText.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Text(
                      comment.timeText,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                comment.content,
                style: const TextStyle(fontSize: 15, height: 1.45),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(
                    comment.likedCount > 0
                        ? CupertinoIcons.heart_fill
                        : CupertinoIcons.heart,
                    size: 14,
                    color: comment.likedCount > 0
                        ? sodaRed
                        : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '${comment.likedCount}',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
