import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../widgets/design/design.dart';
import 'video_in_page.dart';

// ==================== HOME HERO BAND ====================
// DESIGN.md 8: the night-kick video behind the header and greeting only.
// The poster lies over the video until the video really moves, so it also
// stays when the device asks for less motion and when the video can't load or
// the browser refuses to play it (debug builds log why). Muted, looping,
// inline; it pauses when scrolled away, when the app is in the background and
// when another screen or tab covers Home (TickerMode off).

const String kHeroVideo = 'assets/videos/stadium-hero.mp4';
const String kHeroPoster = 'assets/videos/stadium-hero-poster.jpg';

/// A phone held upright: narrower than this.
const double kHeroPhoneWidth = 600;
/// Upright phones: about 40% of the screen height, within these.
const double kHeroPhoneShare = 0.4;
const double kHeroPhoneMin = 300;
const double kHeroPhoneMax = 420;
/// Tablets, desktop and phones on their side: 236, growing with the width
/// up to [kHeroMaxHeight].
const double kHeroHeight = 236;
const double kHeroMaxHeight = 260;

/// The band's height in a window [width] wide on a screen [screenHeight]
/// high: 40% of the screen on an upright phone (300 to 420), otherwise 236
/// to 260.
double heroHeightFor(double width, double screenHeight) => width < kHeroPhoneWidth
    ? (screenHeight * kHeroPhoneShare).clamp(kHeroPhoneMin, kHeroPhoneMax)
    : (width * 0.6).clamp(kHeroHeight, kHeroMaxHeight);

/// Video and poster: 16:9.
const double kHeroAspect = 16 / 9;
/// Where the kick happens, as fractions of the picture's width and height:
/// the ball, and then the kicking foot, a little right of centre and low.
const Offset kHeroAction = Offset(0.55, 0.71);
/// Where the kick goes across the band: a little off the middle, away from
/// the greeting (left in Hebrew, right in English). The ball sits just under
/// the greeting on an upright phone, so this keeps it out of its shade.
const double kHeroActionAside = 0.1;

/// The cover alignment that puts [kHeroAction] in a band of [box], as far as
/// the picture reaches: across, a little off the middle on the side away
/// from the text ([dir]); up and down, in the middle. An upright phone shows
/// the whole height and crops the sides; a wide band shows the whole width
/// and crops the sky and the near grass, keeping the whole ball in view.
Alignment heroAlignmentFor(Size box, [TextDirection dir = TextDirection.rtl]) {
  if (box.isEmpty) return Alignment.center;
  final h = math.max(box.width / kHeroAspect, box.height);
  final w = h * kHeroAspect;
  double axis(double band, double picture, double action, double at) {
    final spare = band - picture;
    if (spare > -0.5) return 0;
    final offset = (at * band - action * picture).clamp(spare, 0.0);
    return offset / spare * 2 - 1;
  }
  final across = dir == TextDirection.rtl ? 0.5 - kHeroActionAside : 0.5 + kHeroActionAside;
  return Alignment(axis(box.width, w, kHeroAction.dx, across), axis(box.height, h, kHeroAction.dy, 0.5));
}

/// Dark mode: the bottom part of the band where the video fades into bg.
const double kHeroFadeFrom = 0.8;
/// Phones and tablets with a status bar: a shade behind it, this much taller
/// than the bar and this dark at the top, so the clock and battery stay
/// readable when a floodlight passes behind them.
const double kHeroBarShadeExtra = 40;
const double kHeroBarShadeAlpha = 0.8;

/// The hero is a night scene in both themes (DESIGN.md 8): its overlays,
/// text and header buttons always use the dark palette.
const AppColors kHeroColors = AppColors.dark;

class HeroVideoBand extends StatefulWidget {
  /// The header and greeting drawn over the video.
  final Widget child;
  /// Home's scroll position: the video pauses once the band is out of view.
  final ScrollController? scroll;
  final double height;
  /// Tests: a player to use instead of the real video.
  @visibleForTesting
  final VideoPlayerController Function()? createVideo;
  const HeroVideoBand({super.key, required this.child, this.scroll, this.height = kHeroHeight, this.createVideo});

  @override
  State<HeroVideoBand> createState() => _HeroVideoBandState();
}

class _HeroVideoBandState extends State<HeroVideoBand> with WidgetsBindingObserver {
  /// After this many failures in a row the poster stays.
  static const _maxFailures = 3;
  static const _retryAfter = Duration(seconds: 2);

  VideoPlayerController? _video;
  /// Loaded: in the page, under the poster.
  bool _ready = false;
  /// Past its first moment: the poster can go.
  bool _started = false;
  int _failures = 0;
  Timer? _retry;
  Timer? _again;
  bool _reduceMotion = false;
  bool _onScreen = true;
  bool _foreground = true;
  bool _active = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.scroll?.addListener(_onScroll);
  }

  @override
  void didUpdateWidget(HeroVideoBand old) {
    super.didUpdateWidget(old);
    if (old.scroll != widget.scroll) {
      old.scroll?.removeListener(_onScroll);
      widget.scroll?.addListener(_onScroll);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _active = TickerMode.of(context);
    _sync();
  }

  Future<void> _load() async {
    final v = widget.createVideo?.call()
        ?? VideoPlayerController.asset(kHeroVideo, videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    _video = v;
    v.addListener(_onVideo);
    try {
      await v.setVolume(0); // muted: required for autoplay on the web
      await v.initialize();
      await v.setLooping(true);
      await v.setVolume(0);
    } catch (e) {
      _fail(v, 'loading', e);
      return;
    }
    if (!mounted || _video != v) return;
    setState(() => _ready = true);
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) _sync(); });
  }

  /// The player reports a refused play() or a broken file here, not as an
  /// exception of the call.
  void _onVideo() {
    final v = _video;
    if (v == null || !mounted) return;
    if (v.value.hasError) {
      _fail(v, _ready ? 'playing' : 'loading', v.value.errorDescription);
    } else if (!_started && _ready && v.value.position > Duration.zero) {
      setState(() { _started = true; _failures = 0; });
    } else if (_started && !v.value.isPlaying) {
      // Paused by us, or stopped by the browser: then it starts again.
      _syncIn(const Duration(milliseconds: 500));
    }
  }

  /// Back to the poster; tries again a little later, a few times.
  void _fail(VideoPlayerController v, String stage, Object? error) {
    if (_video != v) return;
    _failures++;
    if (kDebugMode) debugPrint('Hero video failed while $stage ($_failures/$_maxFailures): $error');
    v.removeListener(_onVideo);
    _video = null;
    // Not in the middle of the player's own notification.
    scheduleMicrotask(v.dispose);
    if (!mounted) return;
    setState(() { _ready = false; _started = false; });
    _retry?.cancel();
    if (_failures < _maxFailures) _retry = Timer(_retryAfter, _sync);
  }

  void _onScroll() {
    final s = widget.scroll;
    if (s == null || !s.hasClients) return;
    final on = s.offset < widget.height;
    if (on != _onScreen) {
      _onScreen = on;
      _sync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // "inactive" is still on screen: a browser window without the focus.
    _foreground = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    _sync();
  }

  void _syncIn(Duration wait) {
    _again?.cancel();
    _again = Timer(wait, _sync);
  }

  void _sync() {
    final play = !_reduceMotion && _onScreen && _foreground && _active;
    final v = _video;
    if (v == null) {
      if (play && _failures < _maxFailures && !(_retry?.isActive ?? false)) _load();
      return;
    }
    if (!_ready) return;
    if (play && !v.value.isPlaying) {
      // Just built, or back from another tab: not in the page yet.
      if (!videoInPage()) {
        _syncIn(const Duration(milliseconds: 50));
        return;
      }
      v.play().catchError((Object e) => _fail(v, 'playing', e));
    } else if (!play && v.value.isPlaying) {
      v.pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.scroll?.removeListener(_onScroll);
    _retry?.cancel();
    _again?.cancel();
    _video?.removeListener(_onVideo);
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = kHeroColors.bg;
    final light = context.isLight;
    final bar = MediaQuery.paddingOf(context).top;
    final v = _video;
    return Semantics(
      identifier: 'home_hero',
      container: true,
      // Dark mode: the band fades into bg at the very bottom. Light mode: a
      // dark band with rounded bottom corners, ending above the cards (no
      // fade into the light bg).
      child: ClipRRect(
        borderRadius: light ? const BorderRadius.vertical(bottom: Radius.circular(AppRadius.lg)) : BorderRadius.zero,
        child: SizedBox(
          height: widget.height,
          child: LayoutBuilder(builder: (context, box) {
            // On the kick and the ball, for this band's shape.
            final focus = heroAlignmentFor(Size(box.maxWidth, widget.height), Directionality.of(context));
            return Stack(fit: StackFit.expand, children: [
              ColoredBox(color: bg),
              if (v != null && _ready && !_reduceMotion)
                ClipRect(child: FittedBox(
                  fit: BoxFit.cover,
                  alignment: focus,
                  child: SizedBox(width: v.value.size.width, height: v.value.size.height, child: VideoPlayer(v)),
                )),
              ExcludeSemantics(child: AnimatedOpacity(
                opacity: _started && !_reduceMotion ? 0 : 1,
                duration: _reduceMotion ? Duration.zero : AppMotion.normal,
                curve: AppMotion.curve,
                child: Image.asset(kHeroPoster, fit: BoxFit.cover, alignment: focus, gaplessPlayback: true),
              )),
              // The video stays clear: the only shade over it is behind the
              // text (HeroScrim, in the child), behind the status bar, and, in
              // dark mode, a short fade into bg at the bottom.
              if (bar > 0)
                Positioned(top: 0, left: 0, right: 0, height: bar + kHeroBarShadeExtra, child: DecoratedBox(
                  key: const Key('hero_bar_shade'),
                  decoration: BoxDecoration(gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [bg.withValues(alpha: kHeroBarShadeAlpha), bg.withValues(alpha: 0)],
                  )),
                )),
              if (!light)
                DecoratedBox(key: const Key('hero_fade'), decoration: BoxDecoration(gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [bg.withValues(alpha: 0), bg],
                  stops: const [kHeroFadeFrom, 1],
                ))),
              widget.child,
            ]);
          }),
        ),
      ),
    );
  }
}

/// The line under the greeting: textPrimary at 80%. The dark textSecondary
/// is too dim on the video now that it is no longer darkened all over.
final Color kHeroSubtitle = kHeroColors.textPrimary.withValues(alpha: 0.8);

/// How dark the shade is right behind the greeting (dark bg at this alpha);
/// it thins out to nothing around it.
const double kHeroScrimAlpha = 0.6;

/// A soft dark oval behind [child] (the greeting and its line), reaching
/// [spread] beyond it, so white text stays readable on the bright moments of
/// the video (floodlights, legs) while the rest of the video stays clear.
class HeroScrim extends StatelessWidget {
  final Widget child;
  final EdgeInsets spread;
  const HeroScrim({super.key, required this.child, this.spread = const EdgeInsets.symmetric(horizontal: 56, vertical: 32)});

  @override
  Widget build(BuildContext context) {
    final bg = kHeroColors.bg;
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(
        left: -spread.left, right: -spread.right, top: -spread.top, bottom: -spread.bottom,
        child: IgnorePointer(child: DecoratedBox(
          key: const Key('hero_scrim'),
          decoration: BoxDecoration(gradient: RadialGradient(
            radius: 0.5,
            colors: [bg.withValues(alpha: kHeroScrimAlpha), bg.withValues(alpha: kHeroScrimAlpha), bg.withValues(alpha: 0)],
            stops: const [0, 0.7, 1],
            transform: const _Oval(),
          )),
        )),
      ),
      child,
    ]);
  }
}

/// Stretches a radial gradient (a circle across the box's short side) into
/// an oval that fills its box.
class _Oval extends GradientTransform {
  const _Oval();

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) {
    if (bounds.isEmpty) return Matrix4.identity();
    final short = math.min(bounds.width, bounds.height);
    final sx = bounds.width / short, sy = bounds.height / short;
    final c = bounds.center;
    return Matrix4.diagonal3Values(sx, sy, 1)..setTranslationRaw(c.dx * (1 - sx), c.dy * (1 - sy), 0);
  }
}
