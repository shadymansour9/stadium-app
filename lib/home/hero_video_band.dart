import 'dart:async';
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
/// Slightly right of centre (the ball), a little above the middle.
const Alignment kHeroFocus = Alignment(0.2, 0.1);
/// Phones; wider screens grow it a little, up to [kHeroMaxHeight].
const double kHeroHeight = 236;
const double kHeroMaxHeight = 260;

/// The band's height for a screen [width]: 236 on phones, at most 260.
double heroHeightFor(double width) => (width * 0.6).clamp(kHeroHeight, kHeroMaxHeight);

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
    final v = _video;
    return Semantics(
      identifier: 'home_hero',
      container: true,
      // Dark mode: the band fades into bg. Light mode: a dark band with
      // rounded bottom corners, ending above the cards (no fade into the
      // light bg).
      child: ClipRRect(
        borderRadius: light ? const BorderRadius.vertical(bottom: Radius.circular(AppRadius.lg)) : BorderRadius.zero,
        child: SizedBox(
          height: widget.height,
          child: Stack(fit: StackFit.expand, children: [
            ColoredBox(color: bg),
            if (v != null && _ready && !_reduceMotion)
              ClipRect(child: FittedBox(
                fit: BoxFit.cover,
                alignment: kHeroFocus,
                child: SizedBox(width: v.value.size.width, height: v.value.size.height, child: VideoPlayer(v)),
              )),
            ExcludeSemantics(child: AnimatedOpacity(
              opacity: _started && !_reduceMotion ? 0 : 1,
              duration: _reduceMotion ? Duration.zero : AppMotion.normal,
              curve: AppMotion.curve,
              child: Image.asset(kHeroPoster, fit: BoxFit.cover, alignment: kHeroFocus, gaplessPlayback: true),
            )),
            // DESIGN.md 8: top -> bottom, fully (dark) bg at the bottom.
            DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [bg.withValues(alpha: 0.7), bg.withValues(alpha: 0.25), bg.withValues(alpha: 0.6), bg],
              stops: const [0, 0.4, 0.75, 1],
            ))),
            // Darker behind the greeting (the start side), clear by 70%.
            DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(
              begin: AlignmentDirectional.centerStart,
              end: AlignmentDirectional.centerEnd,
              colors: [bg.withValues(alpha: 0.75), bg.withValues(alpha: 0)],
              stops: const [0, 0.7],
            ))),
            widget.child,
          ]),
        ),
      ),
    );
  }
}
