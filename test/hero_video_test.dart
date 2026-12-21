// The Home hero video: starts by itself muted and looped, the poster covers it
// until it moves and comes back when it fails, and it tries again.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

import 'package:stadium_app/home/hero_video_band.dart';
import 'package:stadium_app/widgets/design/design.dart';

class _Video extends VideoPlayerController {
  /// Thrown by [initialize]: a missing plugin or a broken file.
  final Object? broken;
  /// The browser says no to play(): reported as an error value.
  final bool blocked;
  bool looping = false, disposed = false;
  double? volume;
  _Video({this.broken, this.blocked = false}) : super.asset(kHeroVideo);

  @override
  Future<void> initialize() async {
    if (broken != null) throw broken!;
    value = value.copyWith(isInitialized: true, size: const Size(1280, 720), duration: const Duration(seconds: 5));
  }
  @override
  Future<void> setLooping(bool looping) async => this.looping = looping;
  @override
  Future<void> setVolume(double volume) async => this.volume = volume;
  @override
  Future<void> play() async =>
      value = blocked ? const VideoPlayerValue.erroneous('NotAllowedError') : value.copyWith(isPlaying: true);
  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);
  @override
  Future<void> dispose() { disposed = true; return super.dispose(); }

  void moves() => value = value.copyWith(position: const Duration(milliseconds: 100));
}

void main() {
  late List<_Video> made;
  late _Video Function() next;
  late List<String> log;
  final print = debugPrint;
  setUp(() {
    made = []; log = []; next = _Video.new;
    debugPrint = (m, {wrapWidth}) => log.add(m ?? '');
  });

  Future<void> show(WidgetTester tester, {bool reduceMotion = false, bool covered = false}) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark(),
      home: MediaQuery(
        data: MediaQueryData(size: const Size(390, 844), disableAnimations: reduceMotion),
        child: TickerMode(enabled: !covered, child: Align(alignment: Alignment.topCenter, child: HeroVideoBand(
          createVideo: () { final v = next(); made.add(v); return v; },
          child: const SizedBox()))),
      ),
    ));
    await tester.pump();
    await tester.pump();
  }
  double poster(WidgetTester tester) => tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;
  // Before the framework checks that a test left its debug hooks alone.
  void done() => debugPrint = print;

  testWidgets('plays by itself, muted and looped; the poster goes once it moves', (tester) async {
    await show(tester);
    final v = made.single;
    expect((v.value.isPlaying, v.volume, v.looping), (true, 0.0, true));
    expect(find.byType(VideoPlayer), findsOneWidget);
    expect(poster(tester), 1);
    v.moves();
    await tester.pump();
    expect(poster(tester), 0);
    expect(log, isEmpty);
    done();
  });

  testWidgets('a video that cannot load: the poster, the reason in the log, three tries', (tester) async {
    next = () => _Video(broken: UnimplementedError('init() has not been implemented.'));
    await show(tester);
    for (var i = 0; i < 30; i++) { await tester.pump(const Duration(seconds: 1)); }
    expect(made, hasLength(3));
    expect(find.byType(VideoPlayer), findsNothing);
    expect(poster(tester), 1);
    expect(log, hasLength(3));
    expect(log.first, contains('init() has not been implemented.'));
    expect(tester.takeException(), isNull);
    done();
  });

  testWidgets('a refused play() brings the poster back, then the next try plays', (tester) async {
    next = () => _Video(blocked: made.isEmpty);
    await show(tester);
    expect(log.single, contains('NotAllowedError'));
    expect(poster(tester), 1);
    expect(made.single.disposed, isTrue);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    await tester.pump();
    expect(made, hasLength(2));
    expect(made.last.value.isPlaying, isTrue);
    done();
  });

  testWidgets('pauses under another tab and in the background, not without the focus', (tester) async {
    await show(tester);
    final v = made.single;
    final app = tester.binding;
    app.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(v.value.isPlaying, isTrue);
    app.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    expect(v.value.isPlaying, isFalse);
    app.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    app.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(v.value.isPlaying, isTrue);
    await show(tester, covered: true);
    expect(v.value.isPlaying, isFalse);
    await show(tester);
    expect(v.value.isPlaying, isTrue);
    expect(made, hasLength(1));
    done();
  });

  testWidgets('stopped by the browser: it starts again', (tester) async {
    await show(tester);
    final v = made.single..moves();
    await v.pause();
    await tester.pump(const Duration(milliseconds: 500));
    expect(v.value.isPlaying, isTrue);
    expect(made, hasLength(1));
    done();
  });

  testWidgets('reduced motion: the poster, no video at all', (tester) async {
    await show(tester, reduceMotion: true);
    expect(made, isEmpty);
    expect(poster(tester), 1);
    done();
  });
}
