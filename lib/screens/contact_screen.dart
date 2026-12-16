import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../widgets/app_bars.dart';
import '../widgets/design_widgets.dart';

// ==================== CONTACT (USER) ====================
class ContactScreen extends StatelessWidget {
  const ContactScreen({super.key});

  Future<void> _copyToClipboard(BuildContext context, String value, String label) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('$label הועתק', '$label copied')),
      backgroundColor: accentGreen,
      duration: const Duration(seconds: 2),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: PlayerAppBar(title: tr('צור קשר', 'CONTACT US')),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('app_config').doc('contact').snapshots(),
        builder: (ctx, snap) {
          // Show the loader only while the very first snapshot is in flight.
          // If permissions are denied or the doc is missing, fall through to
          // the default contact card with the hard-coded email — never hang.
          if (snap.connectionState == ConnectionState.waiting && !snap.hasError) {
            return Center(child: CircularProgressIndicator(color: accentGreen));
          }
          final hasDoc = snap.hasData && snap.data!.exists;
          final data = hasDoc ? (snap.data!.data() ?? <String, dynamic>{}) : <String, dynamic>{};
          final name  = (data['name']  as String?) ?? '';
          var   email = (data['email'] as String?)?.trim() ?? '';
          final phone = (data['phone'] as String?) ?? '';
          final note  = (data['note']  as String?) ?? '';
          // Always show at least the default email so the user has a way to
          // reach support, even if the doc is unset / unreadable.
          if (email.isEmpty) email = kDefaultContactEmail;
          return ListView(padding: const EdgeInsets.all(spaceMd), children: [
            Container(
              padding: const EdgeInsets.all(spaceLg),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [accentAmber.withValues(alpha: 0.18), accentAmber.withValues(alpha: 0.04)],
                  begin: Alignment.topLeft, end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(radiusXl),
                border: Border.all(color: accentAmber.withValues(alpha: 0.25)),
              ),
              child: Row(children: [
                Container(
                  width: 56, height: 56,
                  decoration: BoxDecoration(color: accentAmber.withValues(alpha: 0.2), borderRadius: BorderRadius.circular(14)),
                  child: Icon(Icons.support_agent_rounded, color: accentAmber, size: 28),
                ),
                const SizedBox(width: spaceMd),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('צור קשר', 'CONTACT'), style: TextStyle(color: accentAmber, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: isHebrew ? 0 : 2)),
                  const SizedBox(height: 4),
                  Text(tr('פרטי הקשר שלנו', 'Our contact details'), style: TextStyle(color: textPrimary, fontSize: 18, fontWeight: FontWeight.w900)),
                ])),
              ]),
            ),
            const SizedBox(height: spaceMd),
            if (name.isNotEmpty) ...[
              appListTile(icon: Icons.person_outline, title: tr('שם', 'Name'), subtitle: name, iconColor: accentGreen),
              const SizedBox(height: spaceSm),
            ],
            if (email.isNotEmpty) ...[
              appListTile(
                icon: Icons.email_outlined,
                title: tr('אימייל', 'Email'),
                subtitle: email,
                iconColor: Colors.blue,
                trailing: const Icon(Icons.copy_outlined, color: Colors.blue, size: 16),
                onTap: () => _copyToClipboard(context, email, tr('האימייל', 'Email')),
              ),
              const SizedBox(height: spaceSm),
            ],
            if (phone.isNotEmpty) ...[
              appListTile(
                icon: Icons.phone_outlined,
                title: tr('טלפון', 'Phone'),
                subtitle: phone,
                iconColor: Colors.green,
                trailing: const Icon(Icons.copy_outlined, color: Colors.green, size: 16),
                onTap: () => _copyToClipboard(context, phone, tr('הטלפון', 'Phone')),
              ),
              const SizedBox(height: spaceSm),
            ],
            if (note.isNotEmpty)
              Container(
                padding: const EdgeInsets.all(spaceMd),
                decoration: BoxDecoration(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(radiusLg),
                  border: Border.all(color: borderColor),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(tr('הערה', 'Note'), style: TextStyle(color: textSecondary, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: isHebrew ? 0 : 1.5)),
                  const SizedBox(height: 6),
                  Text(note, style: TextStyle(color: textPrimary, fontSize: 13, height: 1.5)),
                ]),
              ),
          ]);
        },
      ),
    );
  }
}
