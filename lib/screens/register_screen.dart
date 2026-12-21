import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/city_field.dart';
import '../widgets/privacy_link.dart';
import 'player_shell.dart';
import '../widgets/design/design.dart';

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
          builder: (ctx) => AlertDialog(
            content: SizedBox(width: 400, child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(Icons.mark_email_read_outlined, color: accentGreen, size: 48),
                const SizedBox(height: AppSpace.s16),
                Text(tr('נרשמת בהצלחה!', "You're signed up!"), style: uiText.h1, textAlign: TextAlign.center),
                const SizedBox(height: AppSpace.s8),
                Text(
                  tr('שלחנו אימייל אימות ל-${_emailCtrl.text.trim()}\nבדוק את תיבת הדואר שלך',
                     'We sent a verification email to ${_emailCtrl.text.trim()}\nPlease check your inbox'),
                  style: uiText.body.copyWith(color: textSecondary),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpace.s16),
                AppNotice(text: tr('לא רואה? בדוק בתיקיית הספאם', "Don't see it? Check your spam folder")),
                const SizedBox(height: AppSpace.s24),
                PrimaryButton(
                  label: tr('המשך', 'Continue'),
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
                ),
              ],
            )),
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
    final t = context.text;
    String? required(String? v) => (v == null || v.isEmpty) ? tr('שדה חובה', 'Required') : null;
    return Scaffold(
      appBar: AppTopBar(title: tr('יצירת חשבון', 'Create account'), maxWidth: 480),
      body: SafeArea(child: Form(
        key: _formKey,
        child: PageList(maxWidth: 480, children: [
          Text(
            tr('הצטרף ל-STADIUM כדי להזמין מגרשים ולהצטרף למשחקים', 'Join STADIUM to book courts and join games'),
            style: t.body.copyWith(color: context.colors.textSecondary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpace.s24),
          AppTextField(
            controller: _nameCtrl,
            label: tr('שם מלא', 'Full name'),
            prefixIcon: Icons.person_outline_rounded,
            textInputAction: TextInputAction.next,
            validator: required,
          ),
          const SizedBox(height: AppSpace.s16),
          AppTextField(
            controller: _phoneCtrl,
            label: tr('טלפון', 'Phone'),
            prefixIcon: Icons.phone_outlined,
            keyboardType: TextInputType.phone,
            textInputAction: TextInputAction.next,
            validator: required,
          ),
          const SizedBox(height: AppSpace.s16),
          CityField(
            controller: _cityCtrl,
            label: tr('עיר', 'City'),
            identifier: 'register_city',
          ),
          const SizedBox(height: AppSpace.s16),
          AppTextField(
            controller: _emailCtrl,
            label: tr('אימייל', 'Email'),
            prefixIcon: Icons.email_outlined,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            validator: required,
          ),
          const SizedBox(height: AppSpace.s16),
          AppPasswordField(
            controller: _passCtrl,
            label: tr('סיסמה', 'Password'),
            textInputAction: TextInputAction.next,
            validator: (v) {
              if (v == null || v.isEmpty) return tr('שדה חובה', 'Required');
              if (v.length < 6) return tr('מינימום 6 תווים', 'Min 6 characters');
              return null;
            },
          ),
          const SizedBox(height: AppSpace.s16),
          AppPasswordField(
            controller: _pass2Ctrl,
            label: tr('אימות סיסמה', 'Confirm password'),
            validator: (v) {
              if (v == null || v.isEmpty) return tr('שדה חובה', 'Required');
              if (v != _passCtrl.text) return tr('הסיסמאות לא תואמות', 'Passwords do not match');
              return null;
            },
          ),
          const SizedBox(height: AppSpace.s24),
          PrimaryButton(label: tr('צור חשבון', 'Create account'), loading: _loading, onPressed: _register),
          const SizedBox(height: AppSpace.s16),
          Text(tr('ביצירת חשבון אתה מסכים למדיניות הפרטיות', 'By creating an account you agree to the privacy policy'),
            textAlign: TextAlign.center, style: t.caption),
          Center(child: privacyLink(context)),
        ]),
      )),
    );
  }
}
