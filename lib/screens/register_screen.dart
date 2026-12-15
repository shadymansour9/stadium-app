import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/city_field.dart';
import '../widgets/design_widgets.dart';
import '../widgets/privacy_link.dart';
import 'player_shell.dart';

// ==================== REGISTER ====================
class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _pass2Ctrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _formKey = GlobalKey<FormState>();
  bool _loading = false;
  bool _obscurePass = true;
  bool _obscurePass2 = true;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _pass2Ctrl.dispose();
    _cityCtrl.dispose();
    super.dispose();
  }

  Future<void> _register() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _loading = true);
    try {
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text,
      );
      await cred.user?.updateDisplayName(cleanPersonName(_nameCtrl.text));
      await FirebaseFirestore.instance.collection('users').doc(cred.user!.uid).set({
        'name': cleanPersonName(_nameCtrl.text),
        'phone': _phoneCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'city': _cityCtrl.text.trim(),
        'emailVerified': false,
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      await cred.user?.sendEmailVerification();
      await cred.user?.reload();

      if (mounted) {
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => Dialog(
            backgroundColor: cardColor,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusXl)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Padding(
                padding: const EdgeInsets.all(spaceLg),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 72, height: 72,
                      decoration: BoxDecoration(
                        color: accentGreen.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(Icons.mark_email_read_rounded, color: accentGreen, size: 40),
                    ),
                    const SizedBox(height: spaceMd),
                    Text(
                      tr('נרשמת בהצלחה!', 'Successfully registered!'),
                      style: TextStyle(
                        color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: spaceXs),
                    Text(
                      tr('שלחנו אימייל אימות ל-${_emailCtrl.text.trim()}\nאנא בדוק את תיבת הדואר שלך',
                         'We sent a verification email to ${_emailCtrl.text.trim()}\nPlease check your inbox'),
                      style: TextStyle(color: textSecondary, fontSize: 13, fontWeight: FontWeight.w500),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: spaceSm),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: colorWarning.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(radiusSm),
                        border: Border.all(color: colorWarning.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.warning_amber_rounded, color: colorWarning, size: 16),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              tr('לא רואה? בדוק בתיקיית הספאם',
                                 "Don't see it? Check your SPAM folder"),
                              style: TextStyle(color: colorWarning, fontSize: 11, fontWeight: FontWeight.w700),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: spaceLg),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () {
                          // Close the dialog and navigate to the main player
                          // screen in one shot. We use the parent State's
                          // context (not the dialog's `ctx`) for navigation
                          // so the new route replaces RegisterScreen, not
                          // the dialog route.
                          Navigator.pop(ctx);
                          if (mounted) {
                            final nav = Navigator.of(context);
                            nav.pushAndRemoveUntil(
                              MaterialPageRoute(builder: (_) => const PlayerShell()),
                              (route) => false,
                            );
                            openPendingJoin(nav);
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accentGreen,
                          foregroundColor: bgColor, iconColor: bgColor,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
                          elevation: 0,
                        ),
                        child: Text(
                          tr('המשך', 'Continue'),
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      }
    } on FirebaseAuthException catch (e) {
      if (mounted) {
        String msg = e.message ?? 'Registration failed';
        if (e.code == 'email-already-in-use') {
          msg = tr('האימייל כבר רשום במערכת', 'Email already registered');
        } else if (e.code == 'weak-password') {
          msg = tr('סיסמה חלשה - מינימום 6 תווים', 'Weak password - min 6 chars');
        } else if (e.code == 'invalid-email') {
          msg = tr('אימייל לא תקין', 'Invalid email');
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), backgroundColor: colorError),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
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
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: InkWell(
                        onTap: () => Navigator.pop(context),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          width: 40, height: 40,
                          decoration: BoxDecoration(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: borderColor),
                          ),
                          child: Icon(
                            Icons.arrow_back,
                            color: textPrimary, size: 18,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: spaceLg),
                    Center(
                      child: Container(
                        width: 64, height: 64,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [accentGreen, accentGreen.withValues(alpha: 0.7)],
                          ),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Icon(Icons.person_add_alt_1_rounded, color: bgColor, size: 32),
                      ),
                    ),
                    const SizedBox(height: spaceMd),
                    Text(
                      tr('יצירת חשבון', 'Create Account'),
                      style: TextStyle(
                        color: textPrimary,
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr('הצטרף ל-STADIUM וקבל גישה למתחמים', 'Join STADIUM and access venues'),
                      style: TextStyle(
                        color: textSecondary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: spaceLg),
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
                          appTextField(
                            controller: _nameCtrl,
                            label: tr('שם מלא', 'Full Name'),
                            icon: Icons.person_outline,
                            validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                          ),
                          const SizedBox(height: spaceMd),
                          appTextField(
                            controller: _phoneCtrl,
                            label: tr('טלפון', 'Phone'),
                            icon: Icons.phone_outlined,
                            keyboardType: TextInputType.phone,
                            validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                          ),
                          const SizedBox(height: spaceMd),
                          CityField(
                            controller: _cityCtrl,
                            label: tr('עיר', 'City'),
                            identifier: 'register_city',
                          ),
                          const SizedBox(height: spaceMd),
                          appTextField(
                            controller: _emailCtrl,
                            label: tr('אימייל', 'Email'),
                            icon: Icons.email_outlined,
                            keyboardType: TextInputType.emailAddress,
                            validator: (v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null,
                          ),
                          const SizedBox(height: spaceMd),
                          TextFormField(
                            controller: _passCtrl,
                            obscureText: _obscurePass,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                            validator: (v) {
                              if (v == null || v.isEmpty) return tr('שדה חובה', 'Required');
                              if (v.length < 6) return tr('מינימום 6 תווים', 'Min 6 characters');
                              return null;
                            },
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
                          const SizedBox(height: spaceMd),
                          TextFormField(
                            controller: _pass2Ctrl,
                            obscureText: _obscurePass2,
                            textDirection: TextDirection.ltr,
                            style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
                            validator: (v) {
                              if (v == null || v.isEmpty) return tr('שדה חובה', 'Required');
                              if (v != _passCtrl.text) return tr('הסיסמאות לא תואמות', 'Passwords do not match');
                              return null;
                            },
                            decoration: InputDecoration(
                              labelText: tr('אימות סיסמה', 'Confirm Password'),
                              prefixIcon: Icon(Icons.lock_outline, color: textSecondary, size: 20),
                              suffixIcon: IconButton(
                                onPressed: () => setState(() => _obscurePass2 = !_obscurePass2),
                                icon: Icon(
                                  _obscurePass2 ? Icons.visibility_outlined : Icons.visibility_off_outlined,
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
                              errorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(radiusMd),
                                borderSide: BorderSide(color: colorError),
                              ),
                            ),
                          ),
                          const SizedBox(height: spaceLg),
                          appPrimaryButton(
                            label: _loading ? tr('יוצר חשבון...', 'Creating...') : tr('צור חשבון', 'Create Account'),
                            icon: _loading ? null : Icons.person_add_alt_1,
                            onPressed: _loading ? null : _register,
                          ),
                          const SizedBox(height: spaceXs),
                          Text(tr('ביצירת חשבון אתה מסכים למדיניות הפרטיות', 'By creating an account you agree to the privacy policy'),
                            textAlign: TextAlign.center, style: TextStyle(color: textTertiary, fontSize: 11)),
                          Center(child: privacyLink(context)),
                        ],
                      ),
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
