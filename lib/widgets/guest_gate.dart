import 'package:flutter/material.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import 'app_bars.dart';
import 'design_widgets.dart';
import '../screens/login_screen.dart';
import '../screens/register_screen.dart';

/// Shown to guests on tabs that need an account (My bookings, Profile).
class GuestGate extends StatelessWidget {
  final String title;
  final String message;
  const GuestGate({super.key, required this.title, required this.message});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: PlayerAppBar(title: title),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(spaceLg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Icon(Icons.lock_outline_rounded, color: textSecondary, size: 56),
            const SizedBox(height: spaceMd),
            Text(message, textAlign: TextAlign.center,
              style: TextStyle(color: textSecondary, fontSize: 15, height: 1.4)),
            const SizedBox(height: spaceLg),
            appPrimaryButton(
              label: tr('כניסה', 'Sign in'),
              icon: Icons.login,
              onPressed: () => navigateTo(context, const LoginScreen()),
              identifier: 'guest_tab_sign_in',
            ),
            const SizedBox(height: spaceSm),
            TextButton(
              onPressed: () => navigateTo(context, const RegisterScreen()),
              child: Text(tr('אין לך חשבון? הירשם', 'No account? Register'),
                style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
      ),
    ),
  );
}
