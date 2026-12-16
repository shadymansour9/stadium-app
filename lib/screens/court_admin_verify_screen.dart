import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/lang.dart';
import '../services/push_service.dart';
import '../services/roles.dart';
import '../widgets/design_widgets.dart';
import 'login_screen.dart';

// ==================== COURT ADMIN (one or more courts) ====================
/// The court admin's app, made for people who are not technical: a bottom
/// bar with plain-language tabs, and today's bookings first.
/// Shown to someone listed as a court admin whose email isn't verified yet.
class CourtAdminVerifyScreen extends StatefulWidget {
  /// A kids-school coach rather than a court manager (only the wording changes).
  final bool coach;
  const CourtAdminVerifyScreen({super.key, this.coach = false});
  @override State<CourtAdminVerifyScreen> createState() => _CourtAdminVerifyScreenState();
}

class _CourtAdminVerifyScreenState extends State<CourtAdminVerifyScreen> with WidgetsBindingObserver {
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // Coming back from the mail app checks again on its own.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check(quiet: true);
  }

  void _snack(String text, Color color) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), backgroundColor: color));

  Future<void> _check({bool quiet = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null || _checking) return;
    setState(() => _checking = true);
    try {
      final next = await homeScreenForUser(user);
      if (!mounted) return;
      if (next is CourtAdminVerifyScreen) {
        if (!quiet) _snack(tr('עדיין לא אומת. לחץ על הקישור במייל ונסה שוב', 'Not verified yet. Open the link in the email and try again'), colorWarning);
      } else {
        Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => next), (route) => false);
      }
    } catch (_) {
      if (mounted && !quiet) _snack(tr('לא הצלחנו לבדוק, נסה שוב', "Couldn't check, please try again"), colorError);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _resend() async {
    try {
      await FirebaseAuth.instance.currentUser?.sendEmailVerification();
      if (mounted) _snack(tr('נשלח שוב. בדוק גם בספאם', 'Sent again. Check spam too'), accentGreen);
    } catch (_) {
      if (mounted) _snack(tr('אפשר לשלוח שוב בעוד כמה דקות', 'You can resend in a few minutes'), colorWarning);
    }
  }

  @override
  Widget build(BuildContext context) {
    final email = FirebaseAuth.instance.currentUser?.email ?? '';
    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(child: Center(child: SingleChildScrollView(
        padding: const EdgeInsets.all(spaceLg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Semantics(
            identifier: 'court_admin_verify_screen',
            container: true,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Icon(Icons.mark_email_unread_outlined, color: accentGreen, size: 64),
              const SizedBox(height: spaceMd),
              Text(widget.coach ? tr('אתה מאמן בבית הספר! עוד צעד אחד', "You're a school coach! One more step") : tr('אתה מנהל מגרש! עוד צעד אחד', "You're a court manager! One more step"),
                textAlign: TextAlign.center,
                style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900)),
              const SizedBox(height: spaceSm),
              Text(tr('שלחנו מייל אימות אל:', 'We sent a verification email to:'),
                textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 14)),
              Text(email, textAlign: TextAlign.center, textDirection: TextDirection.ltr,
                style: TextStyle(color: textPrimary, fontSize: 15, fontWeight: FontWeight.w800)),
              const SizedBox(height: spaceSm),
              Text(tr('פתח את המייל (בדוק גם בספאם), לחץ על הקישור, וחזור לכאן.',
                      'Open the email (check spam too), tap the link, and come back here.'),
                textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 14, height: 1.4)),
              const SizedBox(height: spaceLg),
              appPrimaryButton(
                label: _checking ? tr('בודק...', 'Checking...') : widget.coach ? tr('אימתתי — פתח את הקבוצות שלי', "I've verified — open my groups") : tr('אימתתי — פתח את ניהול המגרש', "I've verified — open my court"),
                icon: _checking ? null : Icons.check_rounded,
                onPressed: _checking ? null : _check,
                identifier: 'court_admin_verify_check',
              ),
              const SizedBox(height: spaceSm),
              OutlinedButton.icon(
                onPressed: _resend,
                icon: Icon(Icons.refresh_rounded, color: accentGreen),
                label: Text(tr('שלח את המייל שוב', 'Send the email again'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: accentGreen.withValues(alpha: 0.5)),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                ),
              ),
              const SizedBox(height: spaceMd),
              TextButton(
                onPressed: () async {
                  await forgetPushToken();
                  await FirebaseAuth.instance.signOut();
                  if (!context.mounted) return;
                  Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const LoginScreen()), (route) => false);
                },
                child: Text(tr('התנתק', 'Sign out'), style: TextStyle(color: textSecondary)),
              ),
            ]),
          ),
        ),
      ))),
    );
  }
}
