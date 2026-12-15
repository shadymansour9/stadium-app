import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/auth_service.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../services/roles.dart';
import '../widgets/app_logo.dart';
import '../widgets/design_widgets.dart';
import '../widgets/privacy_link.dart';
import 'register_screen.dart';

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
  bool _obscurePass = true;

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
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Dialog(
          backgroundColor: cardColor,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(spaceLg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 64, height: 64,
                      decoration: BoxDecoration(
                        color: accentGreen.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(Icons.lock_reset_rounded, color: accentGreen, size: 32),
                    ),
                  ),
                  const SizedBox(height: spaceMd),
                  Text(
                    tr('שיחזור סיסמה', 'Reset Password'),
                    style: TextStyle(
                      color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    tr('הזן את האימייל שלך ונשלח לך קישור איפוס',
                       'Enter your email and we\'ll send you a reset link'),
                    style: TextStyle(color: textSecondary, fontSize: 12, fontWeight: FontWeight.w500),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: spaceXs),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: colorWarning.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(radiusSm),
                      border: Border.all(color: colorWarning.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.warning_amber_rounded, color: colorWarning, size: 14),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            tr('לא רואה? בדוק בספאם', 'Not in inbox? Check SPAM'),
                            style: TextStyle(color: colorWarning, fontSize: 10, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: spaceLg),
                  TextField(
                    controller: emailCtrl,
                    keyboardType: TextInputType.emailAddress,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                    decoration: InputDecoration(
                      labelText: tr('אימייל', 'Email'),
                      prefixIcon: Icon(Icons.email_outlined, color: textSecondary, size: 20),
                      labelStyle: TextStyle(color: textSecondary, fontSize: 13),
                      filled: true,
                      fillColor: cardColor,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(radiusMd),
                        borderSide: BorderSide(color: borderColor),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(radiusMd),
                        borderSide: BorderSide(color: borderColor),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(radiusMd),
                        borderSide: BorderSide(color: accentGreen, width: 2),
                      ),
                    ),
                  ),
                  const SizedBox(height: spaceLg),
                  Row(children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: borderColor),
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                        ),
                        child: Text(
                          tr('ביטול', 'Cancel'),
                          style: TextStyle(color: textSecondary, fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: spaceSm),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: sending ? null : () async {
                          final email = emailCtrl.text.trim();
                          if (email.isEmpty) return;
                          setS(() => sending = true);
                          try {
                            await FirebaseAuth.instance.sendPasswordResetEmail(email: email);
                            if (ctx.mounted) {
                              Navigator.pop(ctx);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(tr('נשלח אימייל איפוס ל-$email • בדוק גם בספאם',
                                                    'Reset email sent to $email • Check SPAM too')),
                                  backgroundColor: accentGreen,
                                  duration: const Duration(seconds: 5),
                                ),
                              );
                            }
                          } on FirebaseAuthException catch (e) {
                            setS(() => sending = false);
                            String msg = tr('שגיאה - בדוק את האימייל', 'Error - check email');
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
                        },
                        icon: sending
                            ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: bgColor))
                            : const Icon(Icons.send_rounded, size: 18),
                        label: Text(
                          sending ? tr('שולח...', 'Sending...') : tr('שלח קישור', 'Send Link'),
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accentGreen,
                          foregroundColor: bgColor, iconColor: bgColor,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                          elevation: 0,
                        ),
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final isMobile = width < 700;

    return Scaffold(
      backgroundColor: bgColor,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: isMobile ? spaceMd : spaceXl,
              vertical: spaceLg,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: AppLogo(size: 84, radius: 20, glow: true),
                    ),
                    const SizedBox(height: spaceLg),
                    Text(
                      'STADIUM',
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 32,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 4,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: spaceXs),
                    Text(
                      tr('מזמינים מגרש בכמה לחיצות', 'Book a court in a few taps'),
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: spaceXl),

                    Container(
                      padding: const EdgeInsets.all(spaceLg),
                      decoration: BoxDecoration(
                        color: cardColor,
                        borderRadius: BorderRadius.circular(radiusXl),
                        border: Border.all(color: borderColor),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            tr('כניסה לחשבון', 'Sign In'),
                            style: TextStyle(
                              color: textPrimary,
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            tr('הזן את פרטיך כדי להמשיך', 'Enter your credentials to continue'),
                            style: TextStyle(
                              color: textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: spaceLg),
                          appTextField(
                            controller: _emailCtrl,
                            label: tr('אימייל', 'Email'),
                            icon: Icons.email_outlined,
                            keyboardType: TextInputType.emailAddress,
                            validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                            identifier: 'login_email_field',
                            // Enter moves on to the password.
                            textInputAction: TextInputAction.next,
                          ),
                          const SizedBox(height: spaceMd),
                          Semantics(
                            identifier: 'login_password_field',
                            container: true,
                            child: TextFormField(
                              controller: _passCtrl,
                              obscureText: _obscurePass,
                              textDirection: TextDirection.ltr,
                              // Enter = "התחבר".
                              textInputAction: TextInputAction.go,
                              onFieldSubmitted: (_) { if (!_loading) _login(); },
                              style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                              validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                              decoration: InputDecoration(
                                labelText: tr('סיסמה', 'Password'),
                                prefixIcon: Icon(Icons.lock_outline, color: textSecondary, size: 20),
                                suffixIcon: IconButton(
                                  onPressed: () => setState(() => _obscurePass = !_obscurePass),
                                  icon: Icon(
                                    _obscurePass ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                                    color: textSecondary, size: 20,
                                  ),
                                ),
                                labelStyle: TextStyle(color: textSecondary, fontSize: 13),
                                filled: true,
                                fillColor: cardColor,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(radiusMd),
                                  borderSide: BorderSide(color: borderColor),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(radiusMd),
                                  borderSide: BorderSide(color: borderColor),
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(radiusMd),
                                  borderSide: BorderSide(color: accentGreen, width: 2),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: spaceLg),
                          appPrimaryButton(
                            label: _loading ? tr('מתחבר...', 'Signing in...') : tr('התחבר', 'Sign In'),
                            icon: _loading ? null : Icons.login,
                            onPressed: _loading ? null : _login,
                            identifier: 'login_submit_button',
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: spaceMd),

                    Row(children: [
                      Expanded(child: Divider(color: borderColor)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: spaceSm),
                        child: Text(tr('או', 'or'), style: TextStyle(color: textSecondary, fontSize: 12)),
                      ),
                      Expanded(child: Divider(color: borderColor)),
                    ]),
                    const SizedBox(height: spaceMd),
                    Semantics(
                      identifier: 'login_google_button',
                      button: true,
                      container: true,
                      child: OutlinedButton(
                        onPressed: _loading ? null : () => signInWithGoogle(context),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: cardColor,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          side: BorderSide(color: borderColor),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                        ),
                        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          const Text('G', style: TextStyle(color: Color(0xFF4285F4), fontSize: 18, fontWeight: FontWeight.w900)),
                          const SizedBox(width: 10),
                          Text(tr('המשך עם Google', 'Continue with Google'),
                            style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w800)),
                        ]),
                      ),
                    ),
                    const SizedBox(height: spaceSm),

                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        onPressed: () => _showForgotPasswordDialog(),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          minimumSize: const Size(50, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          tr('שכחתי סיסמה?', 'Forgot password?'),
                          style: TextStyle(
                            color: accentGreen,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: spaceXs),

                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          tr('אין לך חשבון? ', "Don't have an account? "),
                          style: TextStyle(color: textSecondary, fontSize: 13),
                        ),
                        InkWell(
                          onTap: () {
                            navigateTo(context, const RegisterScreen(),);
                          },
                          child: Text(
                            tr('הירשם', 'Register'),
                            style: TextStyle(
                              color: accentGreen,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: spaceSm),
                    Center(
                      child: Semantics(
                        identifier: 'login_guest_button',
                        button: true,
                        container: true,
                        child: TextButton.icon(
                          onPressed: _loading ? null : () => continueAsGuest(context),
                          icon: Icon(Icons.visibility_outlined, size: 16, color: textSecondary),
                          label: Text(tr('המשך כאורח — רק לצפייה', 'Continue as guest — view only'),
                            style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ),
                    Center(child: privacyLink(context)),

                    const SizedBox(height: spaceLg),

                    Center(
                      child: Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                      InkWell(
                        onTap: () => toggleAppLanguage(context),
                        borderRadius: BorderRadius.circular(radiusSm),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(radiusSm),
                            border: Border.all(color: borderColor),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.language, color: textSecondary, size: 14),
                              const SizedBox(width: 6),
                              Text(
                                isHebrew ? 'English' : 'עברית',
                                style: TextStyle(
                                  color: textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: toggleAppTheme,
                        borderRadius: BorderRadius.circular(radiusSm),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(radiusSm),
                            border: Border.all(color: borderColor),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(isLightMode ? Icons.dark_mode_outlined : Icons.light_mode_outlined, color: textSecondary, size: 14),
                              const SizedBox(width: 6),
                              Text(
                                isLightMode ? tr('מצב כהה', 'Dark mode') : tr('מצב בהיר', 'Light mode'),
                                style: TextStyle(color: textPrimary, fontSize: 12, fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      ),
                      ]),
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
}
