import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../widgets/app_bars.dart';
import '../widgets/design/design.dart';

// ==================== CONTACT (USER) ====================
class ContactScreen extends StatelessWidget {
  const ContactScreen({super.key});

  Future<void> _copyToClipboard(BuildContext context, String value, String label) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('$label הועתק', '$label copied')),
      duration: const Duration(seconds: 2),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PlayerAppBar(title: tr('צור קשר', 'Contact us'), maxWidth: 560),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('app_config').doc('contact').snapshots(),
        builder: (ctx, snap) {
          // Show the loader only while the very first snapshot is in flight.
          // If permissions are denied or the doc is missing, fall through to
          // the default contact card with the hard-coded email — never hang.
          if (snap.connectionState == ConnectionState.waiting && !snap.hasError) {
            return const SkeletonList(rows: 2);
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
          return PageList(maxWidth: 560, top: AppSpace.s16, children: [
            SectionHeader(title: tr('פרטי הקשר שלנו', 'Our contact details'), subtitle: tr('לחיצה מעתיקה', 'Tap to copy')),
            const SizedBox(height: AppSpace.item),
            RowGroup(children: [
              if (name.isNotEmpty)
                InfoRow(icon: Icons.person_outline_rounded, label: tr('שם', 'Name'), value: name),
              if (email.isNotEmpty)
                AppRow(
                  icon: Icons.email_outlined,
                  title: tr('אימייל', 'Email'),
                  subtitle: '\u2066$email\u2069',
                  trailing: Icon(Icons.copy_outlined, color: context.colors.textSecondary, size: 18),
                  onTap: () => _copyToClipboard(context, email, tr('האימייל', 'Email')),
                ),
              if (phone.isNotEmpty)
                AppRow(
                  icon: Icons.phone_outlined,
                  title: tr('טלפון', 'Phone'),
                  subtitle: '\u2066$phone\u2069',
                  trailing: Icon(Icons.copy_outlined, color: context.colors.textSecondary, size: 18),
                  onTap: () => _copyToClipboard(context, phone, tr('הטלפון', 'Phone')),
                ),
            ]),
            if (note.isNotEmpty) ...[
              const SizedBox(height: AppSpace.s16),
              AppNotice(text: note, tone: StatusTone.info),
            ],
          ]);
        },
      ),
    );
  }
}
