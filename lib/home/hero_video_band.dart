import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../widgets/design/design.dart';

// ==================== HOME HERO BAND ====================
// DESIGN.md 8: the night-kick video behind the header and greeting only.
// The poster shows until the video is ready, when the device asks for less
// motion, and if the browser refuses to play. Muted, looping, inline; it
// pauses when scrolled away, when the app is in the background and when
// another screen or tab covers Home (TickerMode off).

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
  const HeroVideoBand({super.key, required this.child, this.scroll, this.height = kHeroHeight});

  @override
  State<HeroVideoBand> createState() => _HeroVideoBandState();
}

class _HeroVideoBandState extends State<HeroVideoBand> with WidgetsBindingObserver {
  VideoPlayerController? _video;
  bool _ready = false;
  bool _failed = false;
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
    if (!_reduceMotion && _video == null && !_failed) _load();
    _sync();
  }

  Future<void> _load() async {
    final v = VideoPlayerController.asset(kHeroVideo, videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true));
    _video = v;
    try {
      await v.setVolume(0); // muted: required for autoplay on the web
      await v.initialize();
      await v.setLooping(true);
      await v.setVolume(0);
      if (!mounted) return;
      setState(() => _ready = true);
      _sync();
    } catch (_) {
      // No video (unsupported platform, test, blocked): the poster stays.
      if (mounted) setState(() => _failed = true);
    }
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
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    final v = _video;
    if (v == null || !_ready) return;
    final play = !_reduceMotion && _onScreen && _foreground && _active && !_failed;
    if (play && !v.value.isPlaying) {
      v.play().catchError((Object _) {
        if (mounted) setState(() => _failed = true);
      });
    } else if (!play && v.value.isPlaying) {
      v.pause();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.scroll?.removeListener(_onScroll);
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = kHeroColors.bg;
    final light = context.isLight;
    final v = _video;
    final showVideo = v != null && _ready && !_failed && !_reduceMotion;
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
            ExcludeSemantics(child: Image.asset(kHeroPoster, fit: BoxFit.cover, alignment: kHeroFocus, gaplessPlayback: true)),
            if (showVideo)
              ClipRect(child: FittedBox(
                fit: BoxFit.cover,
                alignment: kHeroFocus,
                child: SizedBox(width: v.value.size.width, height: v.value.size.height, child: VideoPlayer(v)),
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
