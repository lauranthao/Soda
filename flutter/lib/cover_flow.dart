part of 'main.dart';

// Soda Cover Flow (Android + Windows): the same spatial cover
// browser as iOS, in two modes since Soda 6.0 — the playing
// queue, and the music library (favourite albums, favourite
// playlists, recent albums). One fractional offset drives every
// cover's 3D rotation, perspective, scale, translation, opacity,
// brightness and stacking order continuously; only a window
// around the centre is built, so list size does not change the
// frame cost.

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
  /// Covers built on each side of the centre. The side covers
  /// bunch tightly (see below), so a wide window still fits
  /// the stage and the row reads as a long shelf of albums.
  static const radius = 7;

  /// Finger travel that moves the row by one cover, in cover
  /// widths. Shorter than the painted first gap, so a swipe
  /// feels like flipping rather than dragging the shelf.
  static const spacingFactor = 0.42;

  /// Painted centre of the first side cover, in cover widths.
  static const firstGap = 0.62;

  /// Extra painted spacing for each cover beyond the first:
  /// turned edge-on, side covers overlap heavily.
  static const step = 0.25;

  /// Side covers turn this far toward the centre cover.
  static const sideAngleDegrees = 66.0;

  /// Reflection height under each cover, in cover widths.
  static const reflectionRatio = 0.42;

  static CoverFlowTransform transform(double distance) {
    final a = distance.abs();
    final near = distance.clamp(-1.0, 1.0);
    // Classic shelf geometry: the first neighbour sits 0.62
    // cover widths out, every cover after it only 0.25 more,
    // so the row compresses into overlapping spines at the
    // edges instead of spreading out like a carousel.
    final x = near * firstGap + (distance - near) * step;
    final rotation = -near * sideAngleDegrees * pi / 180;
    // Side covers keep 90% of the centre size (the turn does
    // the shrinking); farther covers ease down a little more
    // so depth still reads.
    final scale = (1 - 0.10 * min(a, 1.0)) / (1 + 0.045 * max(0.0, a - 1));
    final opacity = a <= 4 ? 1 - 0.055 * a : max(0.0, 0.78 - (a - 4) * 0.26);
    return CoverFlowTransform(
      rotationRadians: rotation,
      scale: scale,
      xFactor: x,
      // One shared baseline: every cover stands on the same
      // floor line, reflections included.
      yFactor: 0,
      opacity: opacity,
      brightness: -min(0.6, 0.16 * min(a, 1.0) + 0.05 * max(0.0, a - 1)),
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

  /// Index whose painted centre is nearest a tap, in cover
  /// widths from the flow centre. The painted centres bunch
  /// up (xFactor grows slower than distance), so dividing the
  /// tap by the nominal spacing lands on the wrong cover for
  /// the outer ones; compare against the real centres instead.
  /// Returns null when the tap is in empty space beyond the
  /// outermost painted cover.
  static int? nearestIndex({
    required double offset,
    required double dxFactor,
    required int count,
  }) {
    if (count <= 0) return null;
    int? best;
    var bestGap = double.infinity;
    for (final index in visibleRange(offset, count)) {
      final gap = (transform(index - offset).xFactor - dxFactor).abs();
      if (gap < bestGap) {
        bestGap = gap;
        best = index;
      }
    }
    return bestGap <= 0.55 ? best : null;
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
  static final Map<String, Future<Color?>> _inFlight = {};

  static Color? cached(String? url) => url == null ? null : _cache[url];

  static Future<Color?> of(String? url) {
    if (url == null || url.isEmpty) return Future.value(null);
    final hit = _cache[url];
    if (hit != null) return Future.value(hit);
    // Backdrop and hero can ask for the same cover in the same
    // frame; share one fetch instead of racing duplicates.
    return _inFlight.putIfAbsent(url, () async {
      try {
        return await _load(url);
      } finally {
        _inFlight.remove(url);
      }
    });
  }

  static Future<Color?> _load(String url) async {
    try {
      final Uint8List bytes;
      if (url.startsWith('http')) {
        final response = await http.get(Uri.parse(url), headers: const {
          'User-Agent':
              'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15',
        }).timeout(const Duration(seconds: 10));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          return null;
        }
        bytes = response.bodyBytes;
      } else {
        bytes = await File(url).readAsBytes();
      }
      // Decode straight to 1x1: the codec averages the frame.
      final codec =
          await instantiateImageCodec(bytes, targetWidth: 1, targetHeight: 1);
      final frame = await codec.getNextFrame();
      final data =
          await frame.image.toByteData(format: ImageByteFormat.rawRgba);
      frame.image.dispose();
      codec.dispose();
      if (data == null || data.lengthInBytes < 3) return null;
      final colour = Color.fromARGB(
          255, data.getUint8(0), data.getUint8(1), data.getUint8(2));
      // Bounded: a long browsing session must not keep every
      // cover colour it ever saw.
      if (_cache.length >= 96) _cache.remove(_cache.keys.first);
      _cache[url] = colour;
      return colour;
    } catch (_) {
      return null;
    }
  }
}

class CoverFlowPage extends StatefulWidget {
  const CoverFlowPage({
    super.key,
    required this.store,
    required this.player,
    this.initialMode = CoverFlowMode.queue,
    this.initialCategory = CoverFlowLibraryCategory.albums,
  });

  final Store store;
  final PlayerCtl player;
  final CoverFlowMode initialMode;
  final CoverFlowLibraryCategory initialCategory;

  @override
  State<CoverFlowPage> createState() => _CoverFlowPageState();
}

class _CoverFlowPageState extends State<CoverFlowPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _settle;
  late CoverFlowMode _mode;
  late CoverFlowLibraryCategory _category;
  double _offset = 0;
  bool _dragging = false;
  bool _settlingToPlay = false;
  int _settleGeneration = 0;
  bool _playingLibraryItem = false;
  double? _scrubValue;
  double _wheelAccum = 0;
  DateTime? _wheelAt;
  double _dragStartOffset = 0;
  double _dragDistance = 0;
  double _dismissDy = 0;
  bool _dismissDragging = false;
  List<CoverFlowLibraryItem>? _libraryCache;
  final FocusNode _focus = FocusNode();

  bool get _isQueue => _mode == CoverFlowMode.queue;

  List<Song> get _songs => widget.player.queue.isNotEmpty
      ? widget.player.queue
      : (widget.player.current == null ? const [] : [widget.player.current!]);

  /// Cached: this getter is read for the count, the centre,
  /// the backdrop and every painted cover on every animation
  /// frame, and the smart category re-evaluates its rules over
  /// the whole library. Rebuild it only when the store or the
  /// shared data actually changes (see _invalidateLibrary).
  List<CoverFlowLibraryItem> get _libraryItems =>
      _libraryCache ??= soda60LibraryItems(widget.store, _category);

  void _invalidateLibrary() => _libraryCache = null;

  int get _count => _isQueue ? _songs.length : _libraryItems.length;

  int get _currentIndex {
    final current = widget.player.current;
    if (current == null) return 0;
    final index = _songs.indexWhere((s) => s.id == current.id);
    return index < 0 ? 0 : index;
  }

  int get _centreIndex {
    if (_count == 0) return 0;
    return _offset.round().clamp(0, _count - 1);
  }

  Song? get _centreSong => _songs.isEmpty ? null : _songs[_centreIndex];

  CoverFlowLibraryItem? get _centreItem =>
      _libraryItems.isEmpty ? null : _libraryItems[_centreIndex];

  String? get _centreCover =>
      _isQueue ? _centreSong?.cover : _centreItem?.cover;

  String get _positionKey => _isQueue ? 'queue' : 'library:${_category.name}';

  void _rememberPosition() {
    if (_count == 0) return;
    Soda30Data.instance.rememberCoverFlow(
      category: _isQueue ? null : _category.index,
      key: _positionKey,
      position: _centreIndex,
    );
  }

  double _rememberedOffset() {
    final saved = Soda30Data.instance.coverFlowPositions[_positionKey] ?? 0;
    if (_count == 0) return 0;
    return saved.clamp(0, _count - 1).toDouble();
  }

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    // Library mode reopens where browsing left off: same
    // category, same centre cover.
    _category = _isQueue
        ? widget.initialCategory
        : CoverFlowLibraryCategory.values[Soda30Data.instance.coverFlowCategory
            .clamp(0, CoverFlowLibraryCategory.values.length - 1)];
    _offset = _isQueue ? _currentIndex.toDouble() : _rememberedOffset();
    _settle = AnimationController.unbounded(vsync: this, value: _offset)
      ..addListener(() {
        if (!_dragging) setState(() => _offset = _settle.value);
      });
    widget.player.addListener(_syncFromPlayer);
    widget.store.addListener(_invalidateLibrary);
    Soda30Data.instance.addListener(_invalidateLibrary);
  }

  @override
  void dispose() {
    widget.player.removeListener(_syncFromPlayer);
    widget.store.removeListener(_invalidateLibrary);
    Soda30Data.instance.removeListener(_invalidateLibrary);
    _settle.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// External track changes (next/previous, auto-advance, media
  /// keys) move the queue centre to match the playing song. The
  /// library mode is browsing, so playback never yanks it away.
  void _syncFromPlayer() {
    if (!mounted || !_isQueue || _dragging || _settlingToPlay) return;
    final target = _currentIndex.toDouble();
    if (target == _offset) return;
    if ((target - _offset).abs() > 8) {
      _settle.value = target;
      setState(() => _offset = target);
    } else {
      _animateTo(target);
    }
  }

  void _animateTo(double target, {double velocityItemsPerSecond = 0}) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    // A hard flick already carries speed: land faster and
    // flatter instead of restarting from a slow ease, which
    // read as the flow braking against the finger.
    final speed = velocityItemsPerSecond.abs();
    _settle.animateTo(
      target,
      duration: reduceMotion
          ? const Duration(milliseconds: 160)
          : Duration(
              milliseconds:
                  ((320 + (target - _offset).abs() * 90) / (1 + speed * 0.35))
                      .clamp(180, 700)
                      .round()),
      curve: speed > 2 ? Curves.easeOutQuint : Curves.easeOutCubic,
    );
  }

  /// Queue mode: land on a cover and make it the playing song,
  /// so the centre and the player can never disagree.
  void _settleTo(int target, {double velocityItemsPerSecond = 0}) {
    if (target < 0 || target >= _count) return;
    _animateTo(target.toDouble(),
        velocityItemsPerSecond: velocityItemsPerSecond);
    Soda30Data.instance.rememberCoverFlow(
        category: _isQueue ? null : _category.index,
        key: _positionKey,
        position: target);
    _precacheNeighbours(target);
    if (_isQueue && target != _currentIndex) {
      // Generation guard: stepping again before the first
      // play lands must not let the first completion clear
      // the flag while the second is still in flight, or a
      // player notification yanks the centre back.
      final generation = ++_settleGeneration;
      _settlingToPlay = true;
      widget.player.playQueue(_songs, target).whenComplete(() {
        if (generation == _settleGeneration) _settlingToPlay = false;
      });
    }
  }

  void _step(int delta) {
    if (_count == 0) return;
    _settleTo((_centreIndex + delta).clamp(0, _count - 1));
  }

  void _precacheNeighbours(int centre) {
    // Only the next covers either way, decoded near painted
    // size: precaching the whole window at full resolution
    // on every centre change cost more than it saved.
    final dpr = MediaQuery.devicePixelRatioOf(context);
    for (var index = centre - 2; index <= centre + 2; index++) {
      if (index < 0 || index >= _count) continue;
      final url = _isQueue ? _songs[index].cover : _libraryItems[index].cover;
      if (url != null && url.startsWith('http')) {
        precacheImage(
          ResizeImage(NetworkImage(url),
              width: (320 * dpr).round().clamp(96, 1200)),
          context,
        ).catchError((_) {});
      }
    }
  }

  void _switchMode(CoverFlowMode mode) {
    if (mode == _mode) return;
    _rememberPosition();
    _settle.stop();
    setState(() {
      _mode = mode;
      _offset = _isQueue ? _currentIndex.toDouble() : _rememberedOffset();
      _settle.value = _offset;
    });
    _focus.requestFocus();
  }

  void _switchCategory(CoverFlowLibraryCategory category) {
    if (category == _category) return;
    _rememberPosition();
    _settle.stop();
    _invalidateLibrary();
    setState(() {
      _category = category;
      _offset = _rememberedOffset();
      _settle.value = _offset;
    });
    Soda30Data.instance.rememberCoverFlow(category: category.index);
    _focus.requestFocus();
  }

  void _openCentreItem() {
    final item = _centreItem;
    if (item == null) return;
    soda60OpenLibraryItem(context,
        store: widget.store, player: widget.player, item: item);
  }

  Future<void> _playCentreItem() async {
    final item = _centreItem;
    if (item == null || _playingLibraryItem) return;
    _playingLibraryItem = true;
    try {
      final songs = await soda60LibraryItemSongs(item);
      if (!mounted) return;
      // The user kept browsing while songs loaded: playing
      // the stale item (and flipping to the queue) would
      // override where they actually landed.
      if (_isQueue || _centreItem?.key != item.key) return;
      if (songs.isEmpty) {
        toast(context, '暂时没有拿到「${item.title}」的歌曲');
        return;
      }
      await widget.player.playQueue(songs, 0, source: 'coverflow');
      if (mounted && !_isQueue && _centreItem?.key == item.key) {
        _switchMode(CoverFlowMode.queue);
      }
    } finally {
      _playingLibraryItem = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([widget.player, widget.store]),
      builder: (context, _) {
        // Favourites can shrink under the flow (unfavourited in a
        // detail page); pull the centre back inside the list.
        if (!_dragging && _count > 0 && (_offset < 0 || _offset > _count - 1)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _dragging || _count == 0) return;
            final clamped = _offset.clamp(0.0, (_count - 1).toDouble());
            _settle.value = clamped;
            setState(() => _offset = clamped);
          });
        }
        final empty = _count == 0;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                _step(-1),
            const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
                _step(1),
            const SingleActivator(LogicalKeyboardKey.space): () =>
                _isQueue ? widget.player.toggle() : _openCentreItem(),
            const SingleActivator(LogicalKeyboardKey.enter): () =>
                _isQueue ? widget.player.toggle() : _openCentreItem(),
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.pop(context),
            const SingleActivator(LogicalKeyboardKey.home): () => _settleTo(0),
            const SingleActivator(LogicalKeyboardKey.end): () =>
                _settleTo(_count - 1),
            const SingleActivator(LogicalKeyboardKey.pageDown): () => _step(5),
            const SingleActivator(LogicalKeyboardKey.pageUp): () => _step(-5),
          },
          child: Focus(
            focusNode: _focus,
            autofocus: true,
            child: Scaffold(
              backgroundColor: Colors.black,
              body: AnimatedContainer(
                // Swipe-down-to-close follows the finger, then
                // either leaves or springs back — the sheet
                // gesture the chevron promises.
                duration: _dismissDragging
                    ? Duration.zero
                    : SodaMotion.of(context, SodaMotion.standard),
                curve: SodaMotion.enter,
                transform: Matrix4.translationValues(0, _dismissDy, 0),
                child: Opacity(
                  opacity: (1 - _dismissDy / 700).clamp(0.55, 1.0),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                          child: SodaDynamicBackdrop(
                              cover: _centreCover, dark: true)),
                      // Polished black floor: the tinted wash
                      // dies into black under the covers so the
                      // reflections sit on a stage, not a card.
                      const Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Color(0x59000000),
                                Color(0xE6000000),
                              ],
                              stops: [0.30, 0.58, 0.92],
                            ),
                          ),
                        ),
                      ),
                      SafeArea(
                        child: empty ? _empty(context) : _content(context),
                      ),
                    ],
                  ),
                ),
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
        if (!_isQueue) _categoryBar(context),
        Expanded(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(CupertinoIcons.music_note,
                      size: 44, color: Colors.white70),
                  const SizedBox(height: 12),
                  Text(
                    _isQueue ? '队列里还没有歌曲' : _category.emptyTitle,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _isQueue ? '播放任意歌曲后，队列的封面会出现在这里。' : _category.emptyMessage,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _topBar(BuildContext context) {
    Widget segment(CoverFlowMode mode, String label) {
      final selected = _mode == mode;
      return SodaPressable(
        radius: 999,
        semanticLabel: label,
        selected: selected,
        onTap: () => _switchMode(mode),
        child: AnimatedContainer(
          duration: SodaMotion.of(context, SodaMotion.fast),
          curve: SodaMotion.enter,
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color: selected ? Colors.white : Colors.transparent,
          ),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.black : Colors.white70,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Row(
        children: [
          SizedBox(
            width: 48,
            child: Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                tooltip: '关闭 Cover Flow',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(CupertinoIcons.chevron_down,
                    color: Colors.white),
                style: IconButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                  minimumSize: const Size(42, 42),
                ),
              ),
            ),
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Cover Flow',
                    style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 15)),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: Colors.white.withValues(alpha: 0.14),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      segment(CoverFlowMode.queue, '队列'),
                      segment(CoverFlowMode.library, '音乐库'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _categoryBar(BuildContext context) {
    Widget chip(CoverFlowLibraryCategory category) {
      final selected = _category == category;
      return SodaPressable(
        radius: 999,
        semanticLabel: category.label,
        selected: selected,
        onTap: () => _switchCategory(category),
        child: AnimatedContainer(
          duration: SodaMotion.of(context, SodaMotion.fast),
          curve: SodaMotion.enter,
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color:
                selected ? Colors.white : Colors.white.withValues(alpha: 0.14),
          ),
          child: Center(
            child: Text(
              category.label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: selected ? Colors.black : Colors.white70,
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      // One scrolling row: five categories never wrap into a
      // second row and squeeze the flow below. Centred while
      // they fit (a plain Row in a scroll view hugs the left),
      // scrollable once they do not.
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth - 32),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0;
                    i < CoverFlowLibraryCategory.values.length;
                    i++) ...[
                  if (i > 0) const SizedBox(width: SodaLayout.sm),
                  chip(CoverFlowLibraryCategory.values[i]),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(BuildContext context) {
    // The flow takes whatever height the fixed chrome leaves,
    // and the cover is sized from that measured space, so no
    // window height can overflow the column.
    return Column(
      children: [
        _topBar(context),
        if (!_isQueue) _categoryBar(context),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final cover = max(
                72.0,
                min(
                  min(constraints.maxWidth * 0.68,
                      (constraints.maxHeight - 8) / 1.48),
                  440.0,
                ),
              );
              return Center(
                child: _flow(context, cover, constraints.maxWidth),
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        if (_isQueue) _info(context, _centreSong!) else _libraryInfo(context),
        if (_isQueue) ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: _progress(context),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 18),
            child: _controls(context),
          ),
        ] else
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 22),
            child: _libraryActions(context),
          ),
      ],
    );
  }

  Widget _flow(BuildContext context, double cover, double width) {
    final indices = CoverFlowMath.visibleRange(_offset, _count)
      // Farthest first so the centre cover paints on top.
      ..sort((a, b) => (b - _offset).abs().compareTo((a - _offset).abs()));
    final spacing = cover * CoverFlowMath.spacingFactor;
    final centreLabel =
        _isQueue ? (_centreSong?.name ?? '') : (_centreItem?.title ?? '');
    return Semantics(
      label: 'Cover Flow，当前 $centreLabel',
      child: Listener(
        // Mouse wheel flips covers one at a time and snaps to
        // the centre (same settle as a drag release). Deltas
        // accumulate so trackpad trickles don't skip covers.
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent || _count == 0) return;
          // Vertical wheel, or a horizontal tilt wheel when
          // that is the axis the mouse reports.
          final delta = event.scrollDelta.dy != 0
              ? event.scrollDelta.dy
              : event.scrollDelta.dx;
          // Trickles from minutes ago (or the other direction)
          // must not add up into a surprise step.
          final now = DateTime.now();
          if (_wheelAt == null ||
              now.difference(_wheelAt!) > const Duration(milliseconds: 300) ||
              (delta.sign != _wheelAccum.sign && _wheelAccum != 0)) {
            _wheelAccum = 0;
          }
          _wheelAt = now;
          _wheelAccum += delta;
          if (_wheelAccum >= 60) {
            _wheelAccum = 0;
            _step(1);
          } else if (_wheelAccum <= -60) {
            _wheelAccum = 0;
            _step(-1);
          }
        },
        child: MouseRegion(
          cursor:
              _dragging ? SystemMouseCursors.grabbing : SystemMouseCursors.grab,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) => _dismissDragging = true,
            onVerticalDragUpdate: (details) {
              setState(() {
                _dismissDy = (_dismissDy + details.delta.dy).clamp(0.0, 420.0);
              });
            },
            onVerticalDragCancel: () {
              _dismissDragging = false;
              setState(() => _dismissDy = 0);
            },
            onVerticalDragEnd: (details) {
              _dismissDragging = false;
              if (_dismissDy > 110 || (details.primaryVelocity ?? 0) > 700) {
                Navigator.pop(context);
              } else {
                setState(() => _dismissDy = 0);
              }
            },
            onLongPress: () {
              HapticFeedback.mediumImpact();
              if (_isQueue) {
                _queue(context);
              } else {
                _playCentreItem();
              }
            },
            onHorizontalDragStart: (_) {
              _settle.stop();
              _dragging = true;
              _dragStartOffset = _offset;
              _dragDistance = 0;
            },
            onHorizontalDragUpdate: (details) {
              final before = _centreIndex;
              // Rubber-band the raw total once. Banding each
              // increment compounded the compression, so past
              // either end the flow stuck and the way back had
              // a dead zone.
              _dragDistance += details.delta.dx;
              setState(() {
                _offset = CoverFlowMath.rubberBanded(
                  _dragStartOffset - _dragDistance / spacing,
                  _count,
                );
              });
              if (_centreIndex != before) {
                HapticFeedback.selectionClick();
                _precacheNeighbours(_centreIndex);
              }
            },
            onHorizontalDragCancel: () {
              _dragging = false;
              _settleTo(_centreIndex);
            },
            onHorizontalDragEnd: (details) {
              _dragging = false;
              final velocity = -(details.primaryVelocity ?? 0) / spacing;
              _settleTo(
                CoverFlowMath.snapTarget(
                  offset: _offset,
                  velocityItemsPerSecond: velocity,
                  count: _count,
                ),
                velocityItemsPerSecond: velocity,
              );
            },
            onTapUp: (details) {
              final dxFactor = (details.localPosition.dx - width / 2) / cover;
              final tapped = CoverFlowMath.nearestIndex(
                  offset: _offset, dxFactor: dxFactor, count: _count);
              if (tapped == null) return;
              if (tapped == _centreIndex && (_offset - tapped).abs() < 0.08) {
                // Centre tap: queue toggles playback, library opens
                // the item's detail page.
                if (_isQueue) {
                  widget.player.toggle();
                } else {
                  _openCentreItem();
                }
              } else {
                _settleTo(tapped);
              }
            },
            child: SizedBox(
              width: width,
              height: cover * 1.48,
              child: Stack(
                alignment: Alignment.topCenter,
                clipBehavior: Clip.none,
                children: [
                  // Floor sheen under the centre cover and the
                  // horizon line the reflections fall from.
                  Positioned(
                    top: cover + 2,
                    left: width / 2 - cover * 0.85,
                    width: cover * 1.7,
                    height: cover * 0.40,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            colors: [
                              Colors.white.withValues(alpha: 0.20),
                              Colors.transparent,
                            ],
                            stops: const [0, 0.72],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    top: cover + 1,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: Container(
                        height: 1,
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                    ),
                  ),
                  for (final index in indices)
                    _coverItem(context, index, cover),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _coverItem(BuildContext context, int index, double cover) {
    final String title;
    final String subtitle;
    final String? coverUrl;
    if (_isQueue) {
      final song = _songs[index];
      title = song.name;
      subtitle = song.artist;
      coverUrl = song.cover;
    } else {
      final item = _libraryItems[index];
      title = item.title;
      subtitle = item.subtitle;
      coverUrl = item.cover;
    }
    final t = CoverFlowMath.transform(index - _offset);
    final isCentre = index == _centreIndex;
    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.45 / cover)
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
              1 + t.brightness,
              0,
              0,
              0,
              0,
              0,
              1 + t.brightness,
              0,
              0,
              0,
              0,
              0,
              1 + t.brightness,
              0,
              0,
              0,
              0,
              0,
              1,
              0,
            ]),
            // Only the centre cover is announced (as the
            // button it is); nine labelled covers in a row
            // buried the actual control for screen readers.
            child: Semantics(
              label: isCentre ? '$title，$subtitle' : null,
              button: isCentre,
              selected: isCentre,
              child: ExcludeSemantics(
                excluding: !isCentre,
                child: RepaintBoundary(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        foregroundDecoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: Colors.white
                                .withValues(alpha: isCentre ? 0.22 : 0.10),
                            width: 0.5,
                          ),
                        ),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black
                                  .withValues(alpha: isCentre ? 0.55 : 0.35),
                              blurRadius: isCentre ? 32 : 16,
                              offset: const Offset(0, 14),
                            ),
                          ],
                        ),
                        child: Cover(url: coverUrl, size: cover, radius: 6),
                      ),
                      const SizedBox(height: 2),
                      _reflection(coverUrl, cover),
                    ],
                  ),
                ),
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
  Widget _reflection(String? coverUrl, double cover) {
    return IgnorePointer(
      child: Opacity(
        opacity: 0.68,
        child: ShaderMask(
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xD9000000), Color(0x40000000), Colors.transparent],
            stops: [0, 0.45, 1],
          ).createShader(rect),
          blendMode: BlendMode.dstIn,
          // The full artwork flipped, clipped to the strip
          // under the cover: the strip then shows the cover's
          // bottom edge mirrored. Squeezing the artwork into
          // the strip first (the old layout) mirrored a
          // centre crop instead, visibly unrelated to the
          // edge above it.
          child: SizedBox(
            width: cover,
            height: cover * CoverFlowMath.reflectionRatio,
            child: Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned(
                  left: 0,
                  top: 0,
                  width: cover,
                  height: cover,
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.diagonal3Values(1, -1, 1),
                    child: Cover(url: coverUrl, size: cover, radius: 6),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _info(BuildContext context, Song song) {
    final player = widget.player;
    // While browsing away from the playing song, its quality
    // and play state do not describe the centred cover.
    final browsing = _centreIndex != _currentIndex;
    final detail = browsing
        ? [
            if (song.album.isNotEmpty) song.album,
            '${_centreIndex + 1} / $_count',
            _dragging ? '松手后播放' : '即将播放',
          ].join(' · ')
        : [
            if (song.album.isNotEmpty) song.album,
            player.activeQuality.label,
            player.playing ? '正在播放' : (player.buffering ? '加载中' : '已暂停'),
          ].join(' · ');
    return _infoText(
      context,
      key: song.id,
      title: song.name,
      subtitle: song.artist,
      detail: detail,
    );
  }

  Widget _libraryInfo(BuildContext context) {
    final item = _centreItem!;
    return _infoText(
      context,
      key: item.key,
      title: item.title,
      subtitle: item.subtitle,
      detail: '${item.badge} · ${_centreIndex + 1} / $_count',
    );
  }

  Widget _infoText(
    BuildContext context, {
    required String key,
    required String title,
    required String subtitle,
    required String detail,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        child: Column(
          key: ValueKey(key),
          children: [
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.4)),
            const SizedBox(height: 3),
            Text(subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 16)),
            const SizedBox(height: 3),
            Text(detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _libraryActions(BuildContext context) {
    Widget pill({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      required bool primary,
    }) {
      return SodaPressable(
        radius: 999,
        semanticLabel: label,
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            color:
                primary ? Colors.white : Colors.white.withValues(alpha: 0.16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon,
                  size: 16, color: primary ? Colors.black : Colors.white),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: primary ? Colors.black : Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.center,
          spacing: SodaLayout.md,
          runSpacing: SodaLayout.sm,
          children: [
            pill(
              icon: CupertinoIcons.play_fill,
              label: '播放全部',
              primary: false,
              onTap: _playCentreItem,
            ),
            pill(
              icon: CupertinoIcons.square_stack_3d_up,
              label: '打开详情',
              primary: true,
              onTap: _openCentreItem,
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Text(
          '左右滑或按方向键翻封面，点中间封面打开详情',
          style: TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    );
  }

  String _fmt(Duration d) {
    final s = d.inSeconds;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  Widget _progress(BuildContext context) {
    final player = widget.player;
    final browsing = _centreIndex != _currentIndex;
    final total = max(player.duration.inMilliseconds, 1).toDouble();
    final value = (_scrubValue ?? player.position.inMilliseconds.toDouble())
        .clamp(0.0, total);
    return Column(
      children: [
        Opacity(
          opacity: browsing ? 0.45 : 1,
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: Colors.white,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
              overlayColor: Colors.white24,
            ),
            child: Slider(
              value: value,
              max: total,
              // The bar belongs to the playing song; scrubbing
              // it while another cover is centred would seek a
              // song the page is not showing.
              onChanged:
                  browsing ? null : (v) => setState(() => _scrubValue = v),
              onChangeEnd: (v) {
                player.seek(Duration(milliseconds: v.round()));
                setState(() => _scrubValue = null);
              },
            ),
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
            size: size, color: active ? Colors.white : Colors.white70),
      );
    }

    // Six fixed-size buttons overflow a narrow window (or a
    // large text scale); shrink to fit instead of clipping.
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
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
      ),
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
          index: i,
          playing: i == _currentIndex,
          equalizerPlaying: widget.player.playing,
          onTap: () {
            Navigator.pop(context);
            _settleTo(i);
          },
        ),
      ),
    );
  }
}
