import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:soda/main.dart';

const longName = '这是一首名字特别特别长的歌曲用来测试标题滚动效果啊啊啊啊啊啊啊啊';
const titleStyle = TextStyle(
  fontSize: 20,
  fontWeight: FontWeight.w600,
  letterSpacing: -0.3,
);

Widget harness({
  String text = longName,
  bool active = true,
  bool reducedMotion = false,
  bool tickerOn = true,
  VoidCallback? onLongPress,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 200,
          child: MediaQuery(
            data: MediaQueryData(disableAnimations: reducedMotion),
            child: TickerMode(
              enabled: tickerOn,
              child: SodaScrollingTitle(
                text: text,
                style: titleStyle,
                active: active,
                onLongPress: onLongPress,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

double titleDx(WidgetTester tester) {
  final transform = tester.widget<Transform>(find.descendant(
    of: find.byType(SodaScrollingTitle),
    matching: find.byType(Transform),
  ));
  return transform.transform.getTranslation().x;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('offsetAt phases', () {
    // text 800 in a 200 viewport: overflow 600, travel 848.
    double at(Duration elapsed) => SodaScrollingTitle.offsetAt(elapsed,
        textWidth: 800, viewportWidth: 200);

    test('fits means never scrolls', () {
      expect(
          SodaScrollingTitle.offsetAt(const Duration(seconds: 30),
              textWidth: 180, viewportWidth: 200),
          0);
    });

    test('holds at the head, scrolls at 35px/s, holds at the tail', () {
      expect(at(Duration.zero), 0);
      expect(at(const Duration(milliseconds: 1399)), 0);
      // 1s into the scroll phase: 35px.
      expect(at(const Duration(milliseconds: 2400)), closeTo(35, 0.01));
      // Tail reached after 600 / 35 s of scrolling.
      final tailAt =
          SodaScrollingTitle.startPause + const Duration(milliseconds: 17143);
      expect(at(tailAt), closeTo(600, 0.1));
      // Still holding at the tail just before the end pause ends.
      expect(
          at(tailAt + const Duration(milliseconds: 1100)), closeTo(600, 0.1));
      // Then the gap scrolls by and the loop wraps to the head.
      final cycle =
          SodaScrollingTitle.cycleDuration(textWidth: 800, viewportWidth: 200);
      expect(at(cycle - const Duration(milliseconds: 100)), greaterThan(600));
      expect(at(cycle), 0);
      expect(at(cycle + const Duration(seconds: 1)), 0);
    });
  });

  group('SodaScrollingTitle widget', () {
    testWidgets('short title stays a single static text', (tester) async {
      await tester.pumpWidget(harness(text: '短歌'));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('短歌'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(SodaScrollingTitle),
              matching: find.byType(Transform)),
          findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('overflowing title holds, then scrolls left slowly',
        (tester) async {
      await tester.pumpWidget(harness());
      await tester.pump();
      // Two copies for the seamless loop.
      expect(find.text(longName), findsNWidgets(2));
      await tester.pump(const Duration(seconds: 1));
      expect(titleDx(tester), 0); // still in the start pause
      await tester.pump(const Duration(seconds: 1));
      // 0.6s of scrolling at 35px/s.
      expect(titleDx(tester), closeTo(-21, 3));
      await tester.pump(const Duration(seconds: 2));
      expect(titleDx(tester), closeTo(-91, 3));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('reduced motion keeps the static ellipsised title',
        (tester) async {
      await tester.pumpWidget(harness(reducedMotion: true));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text(longName), findsOneWidget);
      final text = tester.widget<Text>(find.text(longName));
      expect(text.overflow, TextOverflow.ellipsis);
      expect(
          find.descendant(
              of: find.byType(SodaScrollingTitle),
              matching: find.byType(Transform)),
          findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('paused playback freezes and resumes the title',
        (tester) async {
      await tester.pumpWidget(harness(active: false));
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
      expect(titleDx(tester), 0);

      await tester.pumpWidget(harness());
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      final moving = titleDx(tester);
      expect(moving, lessThan(-10));

      await tester.pumpWidget(harness(active: false));
      await tester.pump();
      final frozen = titleDx(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(titleDx(tester), frozen);

      await tester.pumpWidget(harness());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(titleDx(tester), lessThan(frozen - 10));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('covered page (TickerMode off) freezes the title',
        (tester) async {
      await tester.pumpWidget(harness());
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(titleDx(tester), lessThan(-10));

      await tester.pumpWidget(harness(tickerOn: false));
      await tester.pump();
      final frozen = titleDx(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(titleDx(tester), frozen);

      await tester.pumpWidget(harness());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(titleDx(tester), lessThan(frozen - 10));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('backgrounding the app freezes the title', (tester) async {
      await tester.pumpWidget(harness());
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(titleDx(tester), lessThan(-10));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      final frozen = titleDx(tester);
      await tester.pump(const Duration(seconds: 3));
      expect(titleDx(tester), frozen);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      expect(titleDx(tester), lessThan(frozen - 10));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('new song restarts from the head', (tester) async {
      await tester.pumpWidget(harness());
      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      expect(titleDx(tester), lessThan(-30));

      const other = '另一首同样特别特别长的歌曲名字用来验证切歌后从头开始滚动啊啊啊';
      await tester.pumpWidget(harness(text: other));
      await tester.pump();
      expect(titleDx(tester), 0);
      await tester.pump(const Duration(seconds: 1));
      expect(titleDx(tester), 0); // start pause again
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('long press still fires over the scrolling title',
        (tester) async {
      var presses = 0;
      await tester.pumpWidget(harness(onLongPress: () => presses++));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.longPress(find.byType(SodaScrollingTitle));
      await tester.pump();
      expect(presses, 1);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('semantics announce the full name exactly once',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(harness());
      await tester.pump();
      expect(find.bySemanticsLabel(longName), findsOneWidget);
      semantics.dispose();
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('player page integration', () {
    testWidgets(
        'long song name scrolls, artist stays put, long press '
        'opens song info', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = Store()
        ..offline = true
        ..onboarded = true;
      final player = PlayerCtl(store);
      PlayerCtl.debugResolve =
          (s, _) async => 'https://example.invalid/${s.handle}.mp3';
      PlayerCtl.debugPlayerStage = (_, __) async {};
      addTearDown(() {
        PlayerCtl.debugResolve = null;
        PlayerCtl.debugPlayerStage = null;
      });

      final song = Song(
        name: longName,
        artist: '歌手甲',
        durationMS: 180000,
        line: Line.one,
        handle: 'long1',
      );
      await player.playQueue([song], 0);
      await tester.pumpWidget(
          MaterialApp(home: PlayerPage(store: store, player: player)));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(SodaScrollingTitle), findsOneWidget);
      // Scrolling branch: two visual copies of the name, one artist.
      expect(find.text(longName), findsNWidgets(2));
      expect(find.text('歌手甲'), findsOneWidget);

      await tester.longPress(find.byType(SodaScrollingTitle));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('复制歌名'), findsOneWidget);
      expect(find.text('复制全部'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      player.dispose();
    });
  });
}
