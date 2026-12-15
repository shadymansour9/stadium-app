import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/lang.dart';
import '../widgets/app_bars.dart';

// ==================== NOTIFICATIONS ====================
class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    return Scaffold(backgroundColor: bgColor, appBar: PlayerAppBar(title: tr('התראות','NOTIFICATIONS')),
      body: StreamBuilder(
        stream: FirebaseFirestore.instance.collection('notifications').where('userId', isEqualTo: uid).orderBy('createdAt', descending: true).snapshots(),
        builder: (ctx, snap) {
          if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
          final docs = snap.data!.docs;
          if (docs.isEmpty) return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.notifications_none, color: mutedIcon, size: 64), const SizedBox(height: 16),
            Text(tr('אין התראות','No notifications'), style: TextStyle(color: textSecondary, fontSize: 16)),
          ]));
          return ListView.builder(padding: const EdgeInsets.all(16), itemCount: docs.length, addAutomaticKeepAlives: false, addRepaintBoundaries: true, itemBuilder: (ctx, i) {
            final n = docs[i].data(); final isRead = n['read'] == true;
            return GestureDetector(
              onTap: () => FirebaseFirestore.instance.collection('notifications').doc(docs[i].id).update({'read': true}),
              child: Container(margin: const EdgeInsets.only(bottom: 10), padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: isRead ? cardColor : accentGreen.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12), border: Border.all(color: isRead ? borderColor : accentGreen.withValues(alpha: 0.3))),
                child: Row(children: [
                  Container(width: 36, height: 36, decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), shape: BoxShape.circle), child: Icon(Icons.notifications_outlined, color: accentGreen, size: 18)),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(n['title'] ?? '', style: TextStyle(color: isRead ? textSecondary : textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 2),
                    Text(n['body'] ?? '', style: TextStyle(color: textSecondary, fontSize: 12)),
                  ])),
                  if (!isRead) Container(width: 8, height: 8, decoration: BoxDecoration(color: accentGreen, shape: BoxShape.circle)),
                ]),
              ),
            );
          });
        },
      ),
    );
  }
}
