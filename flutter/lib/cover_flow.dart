part of 'main.dart';

// Soda Cover Flow (Android + Windows): the same spatial cover
// browser as iOS. One fractional offset drives every cover's 3D
// rotation, perspective, scale, translation, opacity, brightness
// and stacking order continuously; only a window around the
// centre is built, so queue size does not change the frame cost.

class CoverFlowTransform {
  const CoverFlowTransform({
    required this.rotationRadians,
    required this.scale,
    required this.xFactor,
    required this.yFactor,
    required this.opacity,
    required this.brightness,
  });

  final double rotationRadians;
  final double scale;

  /// Horizontal centre displacement, in cover widths.
  final double xFactor;

  /// Vertical displacement, in cover widths.
  final double yFactor;
  final double opacity;

  /// -1...0 darkening for side covers.
  final double brightness;
}

abstract final class CoverFlowMath {
  /// Covers built on each side of the centre.
  static const radius = 4;

  /// Centre-to-centre spacing at distance one, in cover widths.
  static const spacingFactor = 0.82;

  static CoverFlowTransform transform(double distance) {
    final a = distance.abs();
    final sign = distance < 0 ? -1.0 : 1.0;
    // Far covers compress toward the centre line: the classic
    // spatial bunching at the edges of the flow.
    final x = sign * spacingFactor * pow(a, 0.86);
    final rotation = -distance.clamp(-1.15, 1.15) * 52 * pi / 180;
    final scale = 1 / (1 + 0.17 * a);
    final opacity = a <= 3 ? 1 - 0.08 * a : max(0.0, 0.76 - (a - 3) * 0.5);
    return CoverFlowTransform(
      rotationRadians: rotation,
      scale: scale,
      xFactor: x,
      yFactor: 0.012 * min(a, 3.0),
      opacity: opacity,
      brightness: -0.13 * min(a, 3.0),
    );
  }

  /// Where a released drag lands: velocity carries the inertia,
  /// damped so a hard flick crosses several covers without
  /// flying to the end of the queue.
  static int snapTarget({
    required double offset,
    required double velocityItemsPerSecond,
    required int count,
  }) {
    if (count <= 0) return 0;
    final projected = offset + velocityItemsPerSecond * 0.22;
    return projected.round().clamp(0, count - 1);
  }

  /// Indices worth building for a fractional centre offset.
  static List<int> visibleRange(double offset, int count) {
    if (count <= 0) return const [];
    final centre = offset.round();
    final lo = max(0, centre - radius);
    final hi = min(count - 1, centre + radius);
    if (lo > hi) return const [];
    return [for (var i = lo; i <= hi; i++) i];
  }

  /// Soft clamp while dragging past either end.
  static double rubberBanded(double raw, int count) {
    if (count <= 0) return 0;
    final last = (count - 1).toDouble();
    if (raw < 0) return raw * 0.35;
    if (raw > last) return last + (raw - last) * 0.35;
    return raw;
  }
}

/// Average cover colour for the dynamic backdrop, cached per
/// cover URL so swiping back and forth never refetches it.
abstract final class CoverFlowColour {
  static final Map<String, Color> _cache = {};

  static Color? cached(String? url) => url == null ? null : _cache[url];

  static Future<Color?> of(String? url) async {
    if (url == null || url.isEmpty) return null;
    final hit = _cache[url];
    if (hit != null) return hit;
    try {
      final Uint8List bytes;
      if (url.startsWith('http')) {
        final response = await http
            .get(Uri.parse(url), headers: const {
              'User-Agent':
                  'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15',
            })
            .timeout(const Duration(seconds: 10));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return null;
        }
        bytes = response.bodyBytes;
      } else {
        bytes = await File(url).readAsBytes();
      }
      // Decode straight to 1x1: the codec averages the frame.
      final codec = await instantiateImageCodec(bytes,
          targetWidth: 1, targetHeight: 1);
      final frame = await codec.getNextFrame();
      final data =
          await frame.image.toByteData(format: ImageByteFormat.rawRgba);
      frame.image.dispose();
      codec.dispose();
      if (data == null || data.lengthInBytes < 3) return null;
      final colour = Color.fromARGB(
          255, data.getUint8(0), data.getUint8(1), data.getUint8(2));
      _cache[url] = colour;
      return colour;
    } catch (_) {
      return null;
    }
  }
}

class CoverFlowPage extends StatefulWidget {
  const CoverFlowPage({super.key, required this.store, required this.player});

  final Store store;
  final PlayerCtl player;

  @override
  State<CoverFlowPage> createState() => _CoverFlowPageState();
}

class _CoverFlowPageState extends State<CoverFlowPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _settle;
  double _offset = 0;
  bool _dragging = false;
  bool _settlingToPlay = false;
  double? _scrubValue;
  Color? _backdropColour;
  String? _colourSongId;
  final FocusNode _focus = FocusNode();

  List<Song> get _songs => widget.player.queue.isNotEmpty
      ? widget.player.queue
      : (widget.player.current == null
          ? const []
          : [widget.player.current!]);

  int get _currentIndex {
    final current = widget.player.current;
    if (current == null) return 0;
    final index = _songs.indexWhere((s) => s.id == current.id);
    return index < 0 ? 0 : index;
  }

  int get _centreIndex {
    if (_songs.isEmpty) return 0;
    return _offset.round().clamp(0, _songs.length - 1);
  }

  Song? get _centreSong =>
      _songs.isEmpty ? null : _songs[_centreIndex];

  @override
  void initState() {
    super.initState();
    _offset = _currentIndex.toDouble();
    _settle = AnimationController.unbounded(vsync: this, value: _offset)
      ..addListener(() {
        if (!_dragging) setState(() => _offset = _settle.value);
      });
    widget.player.addListener(_syncFromPlayer);
    _loadBackdropColour();
  }

  @override
  void dispose() {
    widget.player.removeListener(_syncFromPlayer);
    _settle.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// External track changes (next/previous, auto-advance, media
  /// keys) move the centre to match the playing song.
  void _syncFromPlayer() {
    if (!mounted || _dragging || _settlingToPlay) return;
    final target = _currentIndex.toDouble();
    if (target == _offset) return;
    if ((target - _offset).abs() > 8) {
      _settle.value = target;
      setState(() => _offset = target);
    } else {
      _animateTo(target);
    }
    _loadBackdropColour();
  }

  void _animateTo(double target) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _settle.animateTo(
      target,
      duration: reduceMotion
          ? const Duration(milliseconds: 160)
          : Duration(
              milliseconds: (320 + (target - _offset).abs() * 90)
                  .clamp(320, 700)
                  .round()),
      curve: Curves.easeOutCubic,
    );
  }

  /// Land on a cover and make it the playing song, so the centre
  /// and the player can never disagree.
  void _settleTo(int target) {
    if (target < 0 || target >= _songs.length) return;
    _animateTo(target.toDouble());
    if (target != _currentIndex) {
      _settlingToPlay = true;
      widget.player.playQueue(_songs, target).whenComplete(() {
        _settlingToPlay = false;
        _loadBackdropColour();
      });
    }
  }

  void _step(int delta) {
    if (_songs.isEmpty) return;
    _settleTo((_centreIndex + delta).clamp(0, _songs.length - 1));
  }

  Future<void> _loadBackdropColour() async {
    final song = _centreSong;
    if (song == null || song.id == _colourSongId) return;
    _colourSongId = song.id;
    final cached = CoverFlowColour.cached(song.cover);
    if (cached != null) {
      if (mounted) setState(() => _backdropColour = cached);
      return;
    }
    final colour = await CoverFlowColour.of(song.cover);
    if (!mounted || colour == null || _centreSong?.id != song.id) return;
    setState(() => _backdropColour = colour);
    // Warm the neighbours so a flick never lands on a placeholder.
    for (final index in CoverFlowMath.visibleRange(_offset, _songs.length)) {
      final url = _songs[index].cover;
      if (url != null && url.startsWith('http')) {
        precacheImage(NetworkImage(url), context).catchError((_) {});
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.player, widget.store]),
      builder: (context, _) {
        final song = _centreSong;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _step(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _step(1),
            const SingleActivator(LogicalKeyboardKey.space):
                widget.player.toggle,
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.pop(context),
          },
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            child: Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: [
                  _backdrop(context, song),
                  SafeArea(
                    child: song == null
                        ? _empty(context)
                        : _content(context, song),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _empty(BuildContext context) {
    return Column(
      children: [
        _topBar(context),
        const Expanded(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(CupertinoIcons.music_note,
                    size: 44, color: Colors.white70),
                SizedBox(height: 12),
                Text('队列里还没有歌曲',
                    style: TextStyle(color: Colors.white70)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _backdrop(BuildContext context, Song? song) {
    final base = _backdropColour ?? context.sodaAccent;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 450),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                base.withValues(alpha: 0.85),
                base.withValues(alpha: 0.45),
                Colors.black.withValues(alpha: 0.92),
              ],
            ),
          ),
        ),
        if (song?.cover != null)
          AnimatedSwitcher(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 450),
            child: ImageFiltered(
              key: ValueKey(song!.cover),
              imageFilter: ImageFilter.blur(sigmaX: 60, sigmaY: 60),
              child: Opacity(
                opacity: 0.5,
                child: Transform.scale(
                  scale: 1.25,
                  child: Image.network(
                    song.cover!,
                    fit: BoxFit.cover,
                    cacheWidth: 320,
                    errorBuilder: (_, __, ___) => const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              colors: [Colors.transparent, Color(0x73000000)],
              stops: [0.45, 1],
            ),
          ),
        ),
      ],
    );
  }

  Widget _topBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          IconButton(
            tooltip: '关闭 Cover Flow',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(CupertinoIcons.chevron_down,
                color: Colors.white),
            style: IconButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.14),
            ),
          ),
          const Spacer(),
          const Text('Cover Flow',
              style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 15)),
          const Spacer(),
          const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _content(BuildContext context, Song song) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cover = max(
          96.0,
          min(
            min(constraints.maxWidth * 0.58,
                (constraints.maxHeight - 300) / 1.42),
            320.0,
          ),
        );
        return Column(
          children: [
            _topBar(context),
            const Spacer(),
            _flow(context, cover, constraints.maxWidth),
            const SizedBox(height: 10),
            _info(context, song),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: _progress(context),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 18),
              child: _controls(context),
            ),
          ],
        );
      },
    );
  }

  Widget _flow(BuildContext context, double cover, double width) {
    final indices = CoverFlowMath.visibleRange(_offset, _songs.length)
      // Farthest first so the centre cover paints on top.
      ..sort((a, b) =>
          (b - _offset).abs().compareTo((a - _offset).abs()));
    final spacing = cover * CoverFlowMath.spacingFactor;
    return Semantics(
      label: 'Cover Flow，当前 ${_centreSong?.name ?? ''}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) {
          _settle.stop();
          _dragging = true;
        },
        onHorizontalDragUpdate: (details) {
          final before = _centreIndex;
          setState(() {
            _offset = CoverFlowMath.rubberBanded(
              _offset - details.delta.dx / spacing,
              _songs.length,
            );
          });
          if (_centreIndex != before) {
            HapticFeedback.selectionClick();
            _loadBackdropColour();
          }
        },
        onHorizontalDragCancel: () {
          _dragging = false;
          _settleTo(_centreIndex);
        },
        onHorizontalDragEnd: (details) {
          _dragging = false;
          final velocity =
              -(details.primaryVelocity ?? 0) / spacing;
          _settleTo(CoverFlowMath.snapTarget(
            offset: _offset,
            velocityItemsPerSecond: velocity,
            count: _songs.length,
          ));
        },
        onTapUp: (details) {
          final dx = (details.localPosition.dx - width / 2) / spacing;
          final tapped =
              (_offset + dx).round().clamp(0, _songs.length - 1);
          if (tapped == _centreIndex && _offset == tapped.toDouble()) {
            widget.player.toggle();
          } else {
            _settleTo(tapped);
          }
        },
        child: SizedBox(
          width: width,
          height: cover * 1.42,
          child: Stack(
            alignment: Alignment.topCenter,
            clipBehavior: Clip.none,
            children: [
              for (final index in indices)
                _coverItem(context, _songs[index], index, cover),
            ],
          ),
        ),
      ),
    );
  }

  Widget _coverItem(
      BuildContext context, Song song, int index, double cover) {
    final t = CoverFlowMath.transform(index - _offset);
    final isCentre = index == _centreIndex;
    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.0012)
      ..rotateY(t.rotationRadians)
      ..scaleByDouble(t.scale, t.scale, 1, 1);
    return Transform.translate(
      offset: Offset(t.xFactor * cover, t.yFactor * cover),
      child: Opacity(
        opacity: t.opacity,
        child: Transform(
          alignment: Alignment.center,
          transform: matrix,
          child: ColorFiltered(
            colorFilter: ColorFilter.matrix([
              1 + t.brightness, 0, 0, 0, 0,
              0, 1 + t.brightness, 0, 0, 0,
              0, 0, 1 + t.brightness, 0, 0,
              0, 0, 0, 1, 0,
            ]),
            child: Semantics(
              label: '${song.name}，${song.artist}',
              selected: isCentre,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black
                              .withValues(alpha: isCentre ? 0.45 : 0.3),
                          blurRadius: isCentre ? 24 : 12,
                          offset: const Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Cover(url: song.cover, size: cover, radius: 10),
                  ),
                  const SizedBox(height: 6),
                  _reflection(song, cover),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The reflection is the same artwork flipped under a fading
  /// mask inside the cover's own 3D transform, so side covers
  /// reflect in their own perspective instead of pasted flat.
  Widget _reflection(Song song, double cover) {
    return IgnorePointer(
      child: Opacity(
        opacity: 0.5,
        child: ShaderMask(
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x8C000000), Colors.transparent],
          ).createShader(rect),
          blendMode: BlendMode.dstIn,
          child: SizedBox(
            width: cover,
            height: cover * 0.34,
            child: ClipRect(
              child: Transform(
                alignment: Alignment.center,
                transform: Matrix4.diagonal3Values(1, -1, 1),
                child: Cover(url: song.cover, size: cover, radius: 10),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _info(BuildContext context, Song song) {
    final player = widget.player;
    final detail = [
      if (song.album.isNotEmpty) song.album,
      player.activeQuality.label,
      player.playing ? '正在播放' : (player.buffering ? '加载中' : '已暂停'),
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        child: Column(
          key: ValueKey(song.id),
          children: [
            Text(song.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(song.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white70, fontSize: 15)),
            const SizedBox(height: 3),
            Text(detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white54, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  String _fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Widget _progress(BuildContext context) {
    final player = widget.player;
    final total = max(player.duration.inMilliseconds, 1).toDouble();
    final value = (_scrubValue ?? player.position.inMilliseconds.toDouble())
        .clamp(0.0, total);
    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: Colors.white,
            inactiveTrackColor: Colors.white24,
            thumbColor: Colors.white,
            overlayColor: Colors.white24,
          ),
          child: Slider(
            value: value,
            max: total,
            onChanged: (v) => setState(() => _scrubValue = v),
            onChangeEnd: (v) {
              player.seek(Duration(milliseconds: v.round()));
              setState(() => _scrubValue = null);
            },
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(_fmt(Duration(milliseconds: value.round())),
                style: const TextStyle(color: Colors.white60, fontSize: 11)),
            Text(_fmt(player.duration),
                style: const TextStyle(color: Colors.white60, fontSize: 11)),
          ],
        ),
      ],
    );
  }

  Widget _controls(BuildContext context) {
    final player = widget.player;
    Widget button(IconData icon, String tooltip, VoidCallback onPressed,
        {bool active = false, double size = 20}) {
      return IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon,
            size: size,
            color: active ? Colors.white : Colors.white70),
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        button(
CupertinoIcons.shuffle,
          '随机播放',
          () => setState(() => player.shuffle = !player.shuffle),
          active: player.shuffle,
        ),
        const SizedBox(width: 10),
        button(CupertinoIcons.backward_fill, '上一首', player.previous,
            size: 26),
        const SizedBox(width: 10),
        IconButton(
          tooltip: player.playing ? '暂停' : '播放',
          onPressed: player.toggle,
          icon: Icon(
            player.playing
                ? CupertinoIcons.pause_fill
                : CupertinoIcons.play_fill,
            size: 30,
            color: Colors.black,
          ),
          style: IconButton.styleFrom(
            backgroundColor: Colors.white,
            fixedSize: const Size(64, 64),
            shadowColor: Colors.black54,
            elevation: 8,
          ),
        ),
        const SizedBox(width: 10),
        button(CupertinoIcons.forward_fill, '下一首', () => player.next(),
            size: 26),
        const SizedBox(width: 10),
        button(
          player.repeat == RepeatMode.one
              ? CupertinoIcons.repeat_1
              : CupertinoIcons.repeat,
          '循环',
          () => setState(() {
            player.repeat = switch (player.repeat) {
              RepeatMode.all => RepeatMode.one,
              RepeatMode.one => RepeatMode.off,
              RepeatMode.off => RepeatMode.all,
            };
          }),
          active: player.repeat != RepeatMode.off,
        ),
        const SizedBox(width: 10),
        button(CupertinoIcons.list_bullet, '播放列表', () => _queue(context)),
      ],
    );
  }

  void _queue(BuildContext context) {
    final songs = _songs;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => ListView.builder(
        itemCount: songs.length,
        itemBuilder: (context, i) => SongRow(
          key: ValueKey('cf-q$i-${songs[i].id}'),
          song: songs[i],
          playing: i == _currentIndex,
          onTap: () {
            Navigator.pop(context);
            _settleTo(i);
          },
        ),
      ),
    );
  }
}
