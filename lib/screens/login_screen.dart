import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/auth_service.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/roles.dart';
import '../widgets/app_logo.dart';
import '../widgets/privacy_link.dart';
import 'register_screen.dart';
import '../widgets/design/design.dart';

// ==================== LOGIN ====================
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _loading = false;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _loading = true);
    try {
      await signOutUser();
      try {
        await FirebaseFirestore.instance.clearPersistence();
      } catch (_) {
        // clearPersistence throws if Firestore is still running; safe to ignore.
      }
      final email = _emailCtrl.text.trim();
      final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email,
        password: _passCtrl.text,
      );
      final Widget next = await homeScreenForUser(cred.user!);
      if (!mounted) return;
      final nav = Navigator.of(context);
      nav.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => next),
        (route) => false,
      );
      openPendingJoin(nav);
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Semantics(
              identifier: 'login_error_message',
              child: Text(errorMessageFor(e)),
            ),
            backgroundColor: colorError,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showForgotPasswordDialog() async {
    final emailCtrl = TextEditingController(text: _emailCtrl.text.trim());
    bool sending = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setS) {
        Future<void> send() async {
          final email = emailCtrl.text.trim();
          if (email.isEmpty) return;
          setS(() => sending = true);
          try {
            await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
            if (ctx.mounted) {
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(tr('נשלח אימייל איפוס ל-$email. בדוק גם בספאם',
                                    'Reset email sent to $email. Check spam too')),
                  duration: const Duration(seconds: 5),
                ),
              );
            }
          } on FirebaseAuthException catch (e) {
            setS(() => sending = false);
            String msg = tr('שגיאה. בדוק את האימייל', 'Error. Check the email');
            if (e.code == 'user-not-found') {
              msg = tr('משתמש לא נמצא', 'User not found');
            } else if (e.code == 'invalid-email') {
              msg = tr('אימייל לא תקין', 'Invalid email');
            }
            if (ctx.mounted) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                SnackBar(content: Text(msg), backgroundColor: colorError),
              );
            }
          }
        }

        return AlertDialog(
          title: Text(tr('שיחזור סיסמה', 'Reset password')),
          content: SizedBox(width: 400, child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('הזן את האימייל שלך ונשלח לך קישור איפוס. לא רואה אותו? בדוק בספאם.',
                   "Enter your email and we'll send you a reset link. Not in the inbox? Check spam."),
                style: uiText.body.copyWith(color: textSecondary),
              ),
              const SizedBox(height: AppSpace.s20),
              AppTextField(
                controller: emailCtrl,
                label: tr('אימייל', 'Email'),
                prefixIcon: Icons.email_outlined,
                keyboardType: TextInputType.emailAddress,
                onSubmitted: (_) { if (!sending) send(); },
              ),
              const SizedBox(height: AppSpace.s24),
              PrimaryButton(label: tr('שלח קישור', 'Send link'), loading: sending, onPressed: send),
              const SizedBox(height: AppSpace.s8),
              GhostButton(label: tr('ביטול', 'Cancel'), onPressed: () => Navigator.pop(ctx)),
            ],
          )),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen, vertical: AppSpace.s32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: AppLogo(size: 84, radius: 20, glow: true)),
                    const SizedBox(height: AppSpace.s20),
                    Text('STADIUM', style: t.display, textAlign: TextAlign.center),
                    const SizedBox(height: AppSpace.s4),
                    Text(
                      tr('מזמינים מגרש בכמה לחיצות', 'Book a court in a few taps'),
                      style: t.body.copyWith(color: context.colors.textSecondary),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: AppSpace.section),
                    AppTextField(
                      controller: _emailCtrl,
                      label: tr('אימייל', 'Email'),
                      prefixIcon: Icons.email_outlined,
                      keyboardType: TextInputType.emailAddress,
                      validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                      semanticsId: 'login_email_field',
                      // Enter moves on to the password.
                      textInputAction: TextInputAction.next,
                    ),
                    const SizedBox(height: AppSpace.s16),
                    AppPasswordField(
                      controller: _passCtrl,
                      label: tr('סיסמה', 'Password'),
                      // Enter = "התחבר".
                      textInputAction: TextInputAction.go,
                      onSubmitted: (_) { if (!_loading) _login(); },
                      validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                      semanticsId: 'login_password_field',
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: GhostButton(label: tr('שכחתי סיסמה?', 'Forgot password?'), onPressed: _showForgotPasswordDialog),
                    ),
                    const SizedBox(height: AppSpace.s8),
                    PrimaryButton(
                      label: tr('התחבר', 'Sign in'),
                      loading: _loading,
                      onPressed: _login,
                      semanticsId: 'login_submit_button',
                    ),
                    const SizedBox(height: AppSpace.s20),
                    Row(children: [
                      const Expanded(child: Divider()),
                      Padding(
                        padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.s12),
                        child: Text(tr('או', 'or'), style: t.label),
                      ),
                      const Expanded(child: Divider()),
                    ]),
                    const SizedBox(height: AppSpace.s20),
                    BrandButton(
                      brand: Brand.google,
                      label: tr('המשך עם Google', 'Continue with Google'),
                      onPressed: _loading ? null : () => signInWithGoogle(context),
                      semanticsId: 'login_google_button',
                    ),
                    if (offersAppleSignIn) ...[
                      const SizedBox(height: AppSpace.item),
                      BrandButton(
                        brand: Brand.apple,
                        label: tr('המשך עם Apple', 'Continue with Apple'),
                        onPressed: _loading ? null : () => signInWithApple(context),
                        semanticsId: 'login_apple_button',
                      ),
                    ],
                    const SizedBox(height: AppSpace.item),
                    SecondaryButton(
                      label: tr('המשך כאורח, רק לצפייה', 'Continue as guest, view only'),
                      icon: Icons.visibility_outlined,
                      onPressed: _loading ? null : () => continueAsGuest(context),
                      semanticsId: 'login_guest_button',
                    ),
                    const SizedBox(height: AppSpace.s16),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(tr('אין לך חשבון?', "Don't have an account?"), style: t.label),
                        GhostButton(label: tr('הירשם', 'Register'), onPressed: () => navigateTo(context, const RegisterScreen())),
                      ],
                    ),
                    const SizedBox(height: AppSpace.s16),
                    const Divider(),
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: AppSpace.s8,
                      children: [
                        _quiet(Icons.language_rounded, isHebrew ? 'English' : 'עברית', () => toggleAppLanguage(context)),
                        _quiet(isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                          isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'), toggleAppTheme),
                        privacyLink(context),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Language and theme: small and muted, under the sign-in choices.
  Widget _quiet(IconData icon, String label, VoidCallback onTap) => TextButton.icon(
    onPressed: onTap,
    icon: Icon(icon, size: 18, color: context.colors.textSecondary),
    label: Text(label, style: context.text.label),
  );
}
