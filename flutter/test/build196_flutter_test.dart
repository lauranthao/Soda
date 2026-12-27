import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('lyric offset', () {
    test('steps at 0.1s grain and clamps to -2..2', () {
      final store = Store();
      store.setLyricOffset(0.26);
      expect(store.lyricOffset, 0.3);
      store.setLyricOffset(9);
      expect(store.lyricOffset, 2.0);
      store.setLyricOffset(-9);
      expect(store.lyricOffset, -2.0);
      store.setLyricOffset(0);
      expect(store.lyricOffset, 0);
    });

    test('persists through the store snapshot', () async {
      final store = Store();
      store.setLyricOffset(-0.7);
      await store.save();
      final restored = Store();
      await restored.load();
      expect(restored.lyricOffset, -0.7);
    });

    test('shifts the lyric clock and current line, not position', () {
      final store = Store();
      final player = PlayerCtl(store);
      player.lyricLines = [
        LyricLine(0, 'a'),
        LyricLine(10, 'b'),
        LyricLine(20, 'c'),
      ];
      player.position = const Duration(seconds: 9);
      expect(player.lyricIndex, 0);
      // +2s: lyrics earlier, line b lights at 9s.
      store.setLyricOffset(2);
      expect(player.lyricPosition, const Duration(seconds: 11));
      expect(player.lyricIndex, 1);
      expect(player.position, const Duration(seconds: 9));
      // -2s: lyrics later.
      store.setLyricOffset(-2);
      player.position = const Duration(seconds: 11);
      expect(player.lyricIndex, 0);
      player.dispose();
    });
  });

  group('sleep timer', () {
    test('countdown text is mm:ss past an hour', () {
      expect(PlayerCtl.sleepCountdownText(const Duration(minutes: 90)),
          '90:00');
      expect(
          PlayerCtl.sleepCountdownText(
              const Duration(minutes: 4, seconds: 5)),
          '04:05');
      expect(PlayerCtl.sleepCountdownText(Duration.zero), '00:00');
      expect(
          PlayerCtl.sleepCountdownText(const Duration(seconds: -3)), '00:00');
    });

    test('extend adds ten minutes to a running stop', () {
      final player = PlayerCtl(Store());
      player.setSleepTimer(5);
      final before = player.sleepRemaining!;
      player.extendSleepTimer();
      final after = player.sleepRemaining!;
      expect(after - before,
          greaterThan(const Duration(minutes: 9, seconds: 50)));
      expect(after, lessThanOrEqualTo(const Duration(minutes: 15)));
      player.setSleepTimer(null);
      expect(player.sleepRemaining, isNull);
      // Extending with no timer is a no-op.
      player.extendSleepTimer();
      expect(player.sleepRemaining, isNull);
      player.dispose();
    });
  });

  group('accent contrast', () {
    test('onAccent and accentText read in every palette', () {
      for (final theme in sodaThemes) {
        for (final spec in [theme.light, theme.dark]) {
          final palette = SodaPalette(spec);
          expect(
            sodaContrastRatio(spec.accent, palette.onAccent),
            greaterThanOrEqualTo(4.5),
            reason: '${spec.id} ${spec.brightness} onAccent',
          );
          for (final ground in [spec.background, spec.card, spec.mini]) {
            expect(
              sodaContrastRatio(palette.accentText, ground),
              greaterThanOrEqualTo(4.5),
              reason: '${spec.id} ${spec.brightness} accentText',
            );
          }
        }
      }
    });

    test('best foreground picks black on light accents', () {
      expect(sodaBestForeground(const Color(0xFFA8D93A)), Colors.black);
      expect(sodaBestForeground(const Color(0xFF111111)), Colors.white);
      expect(sodaBestForeground(Colors.white), Colors.black);
    });
  });
}
