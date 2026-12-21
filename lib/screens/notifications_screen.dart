import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/lang.dart';
import '../widgets/app_bars.dart';
import '../widgets/design/design.dart';

// ==================== NOTIFICATIONS ====================
class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    final notifications = FirebaseFirestore.instance.collection('notifications');
    return Scaffold(
      appBar: PlayerAppBar(title: tr('התראות', 'Notifications')),
      body: StreamBuilder(
        stream: notifications.where('userId', isEqualTo: uid).orderBy('createdAt', descending: true).snapshots(),
        builder: (ctx, snap) {
          if (!snap.hasData) return const SkeletonList(rows: 5, height: 84);
          final docs = snap.data!.docs;
          if (docs.isEmpty) {
            return EmptyState(
              icon: Icons.notifications_none_rounded,
              title: tr('אין התראות', 'No notifications'),
              subtitle: tr('אישורים, תזכורות והצטרפויות למשחקים יופיעו כאן', 'Approvals, reminders and players joining will show up here'),
            );
          }
          return PageList(children: [
            for (final d in docs) Padding(
              padding: const EdgeInsetsDirectional.only(bottom: AppSpace.item),
              child: _NotificationCard(
                title: savedText((d.data()['title'] as String?) ?? ''),
                body: savedText((d.data()['body'] as String?) ?? ''),
                read: d.data()['read'] == true,
                onTap: () => notifications.doc(d.id).update({'read': true}),
              ),
            ),
          ]);
        },
      ),
    );
  }
}

/// Unread: a full-colour title and an accent dot. Tapping marks it as read.
class _NotificationCard extends StatelessWidget {
  final String title;
  final String body;
  final bool read;
  final VoidCallback onTap;
  const _NotificationCard({required this.title, required this.body, required this.read, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return StadiumCard(onTap: onTap, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(read ? Icons.notifications_none_rounded : Icons.notifications_active_outlined,
        size: AppSize.icon, color: read ? c.textSecondary : c.accentText),
      const SizedBox(width: AppSpace.s12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: t.bodyStrong.copyWith(color: read ? c.textSecondary : c.textPrimary)),
        if (body.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s4),
          Text(body, style: t.body.copyWith(color: c.textSecondary)),
        ],
      ])),
      if (!read) Padding(
        padding: const EdgeInsetsDirectional.only(start: AppSpace.s8, top: AppSpace.s8),
        child: DecoratedBox(decoration: BoxDecoration(color: c.accentText, shape: BoxShape.circle), child: const SizedBox.square(dimension: 8)),
      ),
    ]));
  }
}
