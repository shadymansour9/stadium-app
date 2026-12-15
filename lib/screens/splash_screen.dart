import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../theme/colors.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/roles.dart';
import '../widgets/app_logo.dart';
import 'login_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with TickerProviderStateMixin {
  late final AnimationController _fadeController;
  late final AnimationController _spacingController;
  late final Animation<double> _fadeAnim;
  late final Animation<double> _spacingAnim;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    );
    _spacingController = AnimationController(
      duration: const Duration(milliseconds: 1800),
      vsync: this,
    );
    _fadeAnim = CurvedAnimation(parent: _fadeController, curve: Curves.easeIn);
    _spacingAnim = Tween<double>(begin: 2, end: 10).animate(
      CurvedAnimation(parent: _spacingController, curve: Curves.easeOutCubic),
    );
    _fadeController.forward();
    _spacingController.forward();

    Future.delayed(const Duration(milliseconds: 2500), _goNext);
  }

  Future<void> _goNext() async {
    if (!mounted) return;
    var user = FirebaseAuth.instance.currentUser;
    // A parent opening the school link sees the groups right away, as a guest;
    // signing up asks for an account.
    if (user == null && ((pendingSchoolVenueId ?? '').isNotEmpty || (pendingCourtId ?? '').isNotEmpty || (pendingGameCode ?? '').isNotEmpty)) {
      try {
        user = (await FirebaseAuth.instance.signInAnonymously()).user;
        await loadCatalog();
      } catch (_) {/* falls back to the login screen */}
      if (!mounted) return;
    }
    final Widget next = user == null ? const LoginScreen() : await homeScreenForUser(user);
    if (!mounted) return;
    final nav = Navigator.of(context);
    nav.pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 600),
        pageBuilder: (_, __, ___) => next,
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    if (user != null) openPendingJoin(nav);
  }

  @override
  void dispose() {
    _fadeController.dispose();
    _spacingController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      body: Center(
        child: FadeTransition(
          opacity: _fadeAnim,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const AppLogo(size: 110, radius: 26),
              const SizedBox(height: 24),
              AnimatedBuilder(
                animation: _spacingAnim,
                builder: (_, __) => Text(
                  'STADIUM',
                  style: TextStyle(
                    color: textPrimary,
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                    letterSpacing: _spacingAnim.value,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                tr('הזמן את המשחק שלך', 'BOOK YOUR GAME'),
                style: TextStyle(color: accentGreen, fontSize: 12, letterSpacing: isHebrew ? 0 : 4),
              ),
              const SizedBox(height: 40),
              SizedBox(
                width: 24, height: 24,
                child: CircularProgressIndicator(color: accentGreen, strokeWidth: 2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
