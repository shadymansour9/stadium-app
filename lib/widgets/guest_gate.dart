import 'package:flutter/material.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import 'app_bars.dart';
import '../screens/login_screen.dart';
import '../screens/register_screen.dart';
import 'design/design.dart';

/// Shown to guests on tabs that need an account (My bookings, Profile).
class GuestGate extends StatelessWidget {
  final String title;
  final String message;
  const GuestGate({super.key, required this.title, required this.message});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: PlayerAppBar(title: title),
    body: Center(child: SingleChildScrollView(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: EmptyState(
        icon: Icons.lock_outline_rounded,
        title: tr('צריך חשבון', 'You need an account'),
        subtitle: message,
        action: Column(children: [
          PrimaryButton(
            label: tr('כניסה', 'Sign in'),
            onPressed: () => navigateTo(context, const LoginScreen()),
            semanticsId: 'guest_tab_sign_in',
          ),
          const SizedBox(height: AppSpace.item),
          SecondaryButton(label: tr('הרשמה', 'Register'), onPressed: () => navigateTo(context, const RegisterScreen())),
        ]),
      ),
    ))),
  );
}
