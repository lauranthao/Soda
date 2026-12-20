part of 'main.dart';

// ---------------------------------------------------------------------------
// Theme system: 12 built-in themes plus a custom accent/background pair.
// Every theme carries its own brightness; there is no separate dark-mode
// switch and no cover-driven background wash. Page backgrounds, cards,
// the mini player, navigation and accents all read from SodaPalette.
// ---------------------------------------------------------------------------

class SodaThemeSpec {
  const SodaThemeSpec({
    required this.id,
    required this.name,
    required this.brightness,
    required this.background,
    required this.card,
    required this.accent,
    required this.mini,
  });

  final String id;
  final String name;
  final Brightness brightness;
  final Color background;
  final Color card;
  final Color accent;

  /// Mini-player / selected-row tint.
  final Color mini;

  bool get dark => brightness == Brightness.dark;
}

const sodaCustomThemeId = 'custom';

/// Colour values sampled from the approved theme renders; keep in
/// step with the iOS build.
const sodaThemes = <SodaThemeSpec>[
  SodaThemeSpec(
    id: 'cream',
    name: '奶油汽水',
    brightness: Brightness.light,
    background: Color(0xFFF6F5F0),
    card: Color(0xFFFFFFFF),
    accent: Color(0xFFD94B43),
    mini: Color(0xFFFCE9E5),
  ),
  SodaThemeSpec(
    id: 'vinyl',
    name: '午夜黑胶',
    brightness: Brightness.dark,
    background: Color(0xFF101113),
    card: Color(0xFF1D1E22),
    accent: Color(0xFFF06A60),
    mini: Color(0xFF372523),
  ),
  SodaThemeSpec(
    id: 'sea-salt',
    name: '海盐蓝',
    brightness: Brightness.light,
    background: Color(0xFFECF4F7),
    card: Color(0xFFFFFFFF),
    accent: Color(0xFF0A96B4),
    mini: Color(0xFFDDF0F6),
  ),
  SodaThemeSpec(
    id: 'sakura',
    name: '樱花粉',
    brightness: Brightness.light,
    background: Color(0xFFFFF1F4),
    card: Color(0xFFFFFFFF),
    accent: Color(0xFFE85D75),
    mini: Color(0xFFFFE2E8),
  ),
  SodaThemeSpec(
    id: 'mint',
    name: '薄荷绿',
    brightness: Brightness.light,
    background: Color(0xFFEEF8F0),
    card: Color(0xFFFFFFFF),
    accent: Color(0xFF1AA878),
    mini: Color(0xFFD8EEE2),
  ),
  SodaThemeSpec(
    id: 'amber',
    name: '落日琥珀',
    brightness: Brightness.dark,
    background: Color(0xFF181310),
    card: Color(0xFF251E18),
    accent: Color(0xFFEE9A35),
    mini: Color(0xFF3B2B1B),
  ),
  SodaThemeSpec(
    id: 'pure-white',
    name: '纯白极简',
    brightness: Brightness.light,
    background: Color(0xFFFFFFFF),
    card: Color(0xFFF5F5F7),
    accent: Color(0xFF1C1C1E),
    mini: Color(0xFFF2F2F4),
  ),
  SodaThemeSpec(
    id: 'deep-sea',
    name: '深海夜蓝',
    brightness: Brightness.dark,
    background: Color(0xFF081325),
    card: Color(0xFF12243C),
    accent: Color(0xFF35B6F5),
    mini: Color(0xFF12233D),
  ),
  SodaThemeSpec(
    id: 'milk-tea',
    name: '奶茶棕',
    brightness: Brightness.light,
    background: Color(0xFFFAF3EB),
    card: Color(0xFFFFFFFF),
    accent: Color(0xFFB06A3B),
    mini: Color(0xFFF6EADB),
  ),
  SodaThemeSpec(
    id: 'lime',
    name: '青柠汽水',
    brightness: Brightness.light,
    background: Color(0xFFF5FCDB),
    card: Color(0xFFFFFFFF),
    accent: Color(0xFF7FC80F),
    mini: Color(0xFFF7FBE3),
  ),
  SodaThemeSpec(
    id: 'coral',
    name: '珊瑚橙',
    brightness: Brightness.light,
    background: Color(0xFFFFF2EC),
    card: Color(0xFFFFFFFF),
    accent: Color(0xFFF56F14),
    mini: Color(0xFFFFF6F0),
  ),
  SodaThemeSpec(
    id: 'graphite-gold',
    name: '石墨金',
    brightness: Brightness.dark,
    background: Color(0xFF1C1C1E),
    card: Color(0xFF2A292E),
    accent: Color(0xFFD2AA33),
    mini: Color(0xFF2A292E),
  ),
];

SodaThemeSpec sodaThemeById(String? id) => sodaThemes.firstWhere(
      (t) => t.id == id,
      orElse: () => sodaThemes.first,
    );

/// Builds a full spec from the user's two picked colours. Brightness
/// follows the background luminance; card and mini tints are derived
/// so text stays readable on any background the user chooses.
SodaThemeSpec sodaCustomSpec(Color accent, Color background) {
  final dark = background.computeLuminance() < 0.35;
  return SodaThemeSpec(
    id: sodaCustomThemeId,
    name: '自定义',
    brightness: dark ? Brightness.dark : Brightness.light,
    background: background,
    card: Color.lerp(
        background, dark ? Colors.white : Colors.white, dark ? 0.10 : 0.72)!,
    accent: accent,
    mini: Color.lerp(background, accent, dark ? 0.28 : 0.16)!,
  );
}

Color _shiftLightness(Color color, double delta) {
  final hsl = HSLColor.fromColor(color);
  return hsl
      .withLightness((hsl.lightness + delta).clamp(0.0, 1.0).toDouble())
      .toColor();
}

/// The active theme, exposed through ThemeData so every page, the
/// player, lyrics, mini bar and navigation share one palette.
class SodaPalette extends ThemeExtension<SodaPalette> {
  const SodaPalette(this.spec);

  final SodaThemeSpec spec;

  Color get accent => spec.accent;
  Color get background => spec.background;
  Color get card => spec.card;
  Color get mini => spec.mini;
  bool get dark => spec.dark;

  Color get accentLight => _shiftLightness(spec.accent, 0.10);
  Color get accentDeep => _shiftLightness(spec.accent, -0.09);

  /// Pale accent wash for selected rows and chips.
  Color get accentSoft => spec.mini;

  /// Desaturated accent for switches and sliders.
  Color get accentMuted {
    final hsl = HSLColor.fromColor(spec.accent);
    return hsl
        .withSaturation((hsl.saturation * 0.55).clamp(0.0, 1.0).toDouble())
        .withLightness((hsl.lightness + 0.07).clamp(0.0, 1.0).toDouble())
        .toColor();
  }

  LinearGradient get accentGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [accentLight, spec.accent, accentDeep],
      );

  @override
  SodaPalette copyWith({SodaThemeSpec? spec}) => SodaPalette(spec ?? this.spec);

  @override
  SodaPalette lerp(ThemeExtension<SodaPalette>? other, double t) {
    if (other is! SodaPalette) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return SodaPalette(SodaThemeSpec(
      id: t < 0.5 ? spec.id : other.spec.id,
      name: t < 0.5 ? spec.name : other.spec.name,
      brightness: t < 0.5 ? spec.brightness : other.spec.brightness,
      background: mix(spec.background, other.spec.background),
      card: mix(spec.card, other.spec.card),
      accent: mix(spec.accent, other.spec.accent),
      mini: mix(spec.mini, other.spec.mini),
    ));
  }
}

extension SodaPaletteContext on BuildContext {
  SodaPalette get sodaPalette =>
      Theme.of(this).extension<SodaPalette>() ??
      const SodaPalette(SodaThemeSpec(
        id: 'cream',
        name: '奶油汽水',
        brightness: Brightness.light,
        background: Color(0xFFF6F5F0),
        card: Color(0xFFFFFFFF),
        accent: sodaRed,
        mini: Color(0xFFFCE9E5),
      ));

  Color get sodaAccent => sodaPalette.accent;
  Color get sodaAccentLight => sodaPalette.accentLight;
  Color get sodaAccentDeep => sodaPalette.accentDeep;
  Color get sodaAccentSoft => sodaPalette.accentSoft;
  Color get sodaAccentMuted => sodaPalette.accentMuted;
  LinearGradient get sodaAccentGradient => sodaPalette.accentGradient;
}

/// Fixed theme background for every page. The background never
/// follows the playing cover.
class SodaBackground extends StatelessWidget {
  const SodaBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Material (not ColoredBox) so ListTiles keep their ink splashes.
    return Material(
      color: context.sodaPalette.background,
      child: child,
    );
  }
}

// ------------------------- settings: theme grid ----------------------------

class SodaThemeGrid extends StatelessWidget {
  const SodaThemeGrid({super.key, required this.store});
  final Store store;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('主题', style: TextStyle(fontSize: 17)),
            const Spacer(),
            Text(
              store.themeSpec.name,
              style: TextStyle(fontSize: 17, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 0.92,
          children: [
            for (final spec in sodaThemes)
              _ThemeTile(
                spec: spec,
                selected: store.themeId == spec.id,
                onTap: () => store.setTheme(spec.id),
              ),
            _CustomThemeTile(
              spec: store.customSpec,
              selected: store.themeId == sodaCustomThemeId,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CustomThemePage(store: store),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ThemeTile extends StatelessWidget {
  const _ThemeTile({
    required this.spec,
    required this.selected,
    required this.onTap,
  });
  final SodaThemeSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final onBg = spec.dark ? Colors.white : const Color(0xFF191A1C);
    return Semantics(
      button: true,
      selected: selected,
      label: spec.name,
      child: InkWell(
        borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: spec.background,
            borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
            border: Border.all(
              color: selected ? spec.accent : onBg.withValues(alpha: 0.10),
              width: selected ? 2 : 0.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 34,
                decoration: BoxDecoration(
                  color: spec.card,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 8),
                    Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: spec.accent,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        CupertinoIcons.play_fill,
                        size: 9,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: onBg.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Container(
                height: 12,
                decoration: BoxDecoration(
                  color: spec.mini,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      spec.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: onBg,
                      ),
                    ),
                  ),
                  if (selected)
                    Icon(CupertinoIcons.checkmark_circle_fill,
                        size: 16, color: spec.accent),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CustomThemeTile extends StatelessWidget {
  const _CustomThemeTile({
    required this.spec,
    required this.selected,
    required this.onTap,
  });
  final SodaThemeSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final onBg = spec.dark ? Colors.white : const Color(0xFF191A1C);
    return Semantics(
      button: true,
      selected: selected,
      label: '自定义主题',
      child: InkWell(
        borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: spec.background,
            borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
            border: Border.all(
              color: selected ? spec.accent : onBg.withValues(alpha: 0.10),
              width: selected ? 2 : 0.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 34,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [
                      Color(0xFFD94B43),
                      Color(0xFFF56F14),
                      Color(0xFF7FC80F),
                      Color(0xFF0A96B4),
                      Color(0xFF7B61C9),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Center(
                  child: Icon(CupertinoIcons.paintbrush_fill,
                      size: 16, color: Colors.white),
                ),
              ),
              const SizedBox(height: 6),
              Container(
                height: 12,
                decoration: BoxDecoration(
                  color: spec.mini,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '自定义',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: onBg,
                      ),
                    ),
                  ),
                  Icon(CupertinoIcons.chevron_right,
                      size: 13, color: onBg.withValues(alpha: 0.6)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------ settings: custom colours -------------------------

const _customSwatches = <Color>[
  Color(0xFFD94B43),
  Color(0xFFF06A60),
  Color(0xFFF56F14),
  Color(0xFFEE9A35),
  Color(0xFFD2AA33),
  Color(0xFF7FC80F),
  Color(0xFF1AA878),
  Color(0xFF0A96B4),
  Color(0xFF35B6F5),
  Color(0xFF3B6FD4),
  Color(0xFF7B61C9),
  Color(0xFFE85D75),
  Color(0xFFB06A3B),
  Color(0xFF1C1C1E),
  Color(0xFF5A5A5E),
  Color(0xFFFFFFFF),
  Color(0xFFF6F5F0),
  Color(0xFFECF4F7),
  Color(0xFFFFF1F4),
  Color(0xFFEEF8F0),
  Color(0xFFFFF2EC),
  Color(0xFF101113),
  Color(0xFF081325),
  Color(0xFF181310),
];

String _hexOf(Color color) =>
    '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

class CustomThemePage extends StatefulWidget {
  const CustomThemePage({super.key, required this.store});
  final Store store;

  @override
  State<CustomThemePage> createState() => _CustomThemePageState();
}

class _CustomThemePageState extends State<CustomThemePage> {
  // 0 = accent, 1 = background.
  int _target = 0;
  late Color _accent;
  late Color _background;

  @override
  void initState() {
    super.initState();
    final spec = widget.store.themeSpec;
    _accent = spec.accent;
    _background = spec.background;
  }

  Color get _current => _target == 0 ? _accent : _background;

  void _apply({bool persist = false}) {
    widget.store.setCustomColors(_accent, _background, persist: persist);
  }

  void _setCurrent(Color color, {bool persist = false}) {
    setState(() {
      if (_target == 0) {
        _accent = color;
      } else {
        _background = color;
      }
    });
    _apply(persist: persist);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hsv = HSVColor.fromColor(_current);
    Widget sliderRow(
      String label,
      double value,
      double max,
      ValueChanged<double> onChanged,
    ) {
      return Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(label,
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          ),
          Expanded(
            child: Slider(
              value: value.clamp(0.0, max).toDouble(),
              max: max,
              onChanged: onChanged,
              onChangeEnd: (_) => _apply(persist: true),
            ),
          ),
          SizedBox(
            width: 44,
            child: Text(
              max > 1 ? '${value.round()}°' : '${(value * 100).round()}%',
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('自定义主题'),
        backgroundColor: Colors.transparent,
        elevation: 0,
      ),
      body: SodaBackground(
        child: SafeArea(
          child: AdaptiveContent(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                  SodaLayout.inset, 8, SodaLayout.inset, 32),
              children: [
                // Live preview in the colours being picked.
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _background,
                    borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
                    border: Border.all(
                      color: scheme.onSurface.withValues(alpha: 0.08),
                      width: 0.5,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'SODA',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: _accent,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '漫游',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: _background.computeLuminance() < 0.35
                              ? Colors.white
                              : const Color(0xFF191A1C),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: Color.lerp(_background, _accent, 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: _accent,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(CupertinoIcons.play_fill,
                                  size: 11, color: Colors.white),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Container(
                                height: 7,
                                decoration: BoxDecoration(
                                  color: (_background.computeLuminance() < 0.35
                                          ? Colors.white
                                          : const Color(0xFF191A1C))
                                      .withValues(alpha: 0.35),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('强调色')),
                    ButtonSegment(value: 1, label: Text('背景色')),
                  ],
                  selected: {_target},
                  onSelectionChanged: (s) => setState(() => _target = s.first),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: _current,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: scheme.onSurface.withValues(alpha: 0.12),
                          width: 0.5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(_hexOf(_current),
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w600)),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final color in _customSwatches)
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => _setCurrent(color, persist: true),
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _current.toARGB32() == color.toARGB32()
                                  ? scheme.onSurface
                                  : scheme.onSurface.withValues(alpha: 0.12),
                              width: _current.toARGB32() == color.toARGB32()
                                  ? 2
                                  : 0.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                sliderRow('色相', hsv.hue, 360, (v) {
                  _setCurrent(hsv.withHue(v).toColor());
                }),
                sliderRow('饱和', hsv.saturation, 1, (v) {
                  _setCurrent(hsv.withSaturation(v).toColor());
                }),
                sliderRow('明度', hsv.value, 1, (v) {
                  _setCurrent(hsv.withValue(v).toColor());
                }),
                const SizedBox(height: 8),
                Text(
                  '选好立刻生效，关掉应用也会记住。背景偏深时自动用深色文字，偏浅时用浅色文字。',
                  style:
                      TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
