import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../widgets/manual_booking_dialog.dart';

// ==================== BOOKING TYPES SCREEN ====================
class BookingTypesScreen extends StatefulWidget {
  final String stadiumId;
  final String stadiumName;
  const BookingTypesScreen({super.key, required this.stadiumId, required this.stadiumName});
  @override State<BookingTypesScreen> createState() => _BookingTypesScreenState();
}
class _BookingTypesScreenState extends State<BookingTypesScreen> {
  final _col = FirebaseFirestore.instance.collection('booking_types');
  bool _loading = false;

  Future<void> _loadDefaults() async {
    setState(() => _loading = true);
    final stadium = allStadiums.firstWhere((s) => s['id'] == widget.stadiumId, orElse: () => {'price': 300});
    for (final t in defaultBookingTypes) {
      await _col.add({...t, 'stadiumId': widget.stadiumId, 'price': stadium['price'] ?? t['price']});
    }
    setState(() => _loading = false);
  }

  Future<void> _showTypeDialog({Map<String, dynamic>? type, String? docId}) async {
    final nameCtrl   = TextEditingController(text: type?['name']   ?? '');
    final nameEnCtrl = TextEditingController(text: type?['nameEn'] ?? '');
    final priceCtrl  = TextEditingController(text: '${type?['price'] ?? 300}');
    String selIcon  = type?['icon']  ?? 'soccer';
    String selColor = type?['color'] ?? 'green';
    const icons  = ['soccer', 'cake', 'celebration', 'groups', 'party'];
    const colors = ['green',  'pink', 'purple',      'blue',   'orange'];
    bool saving = false;

    await showDialog(context: context, builder: (_) => StatefulBuilder(
      builder: (ctx, setS) => Dialog(
        backgroundColor: cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(docId == null ? tr('הוסף סוג', 'Add Type') : tr('ערוך סוג', 'Edit Type'),
            style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 16),
          dialogTf(nameCtrl,   tr('שם (עברית)',  'Name (Hebrew)'),  Icons.label_outline),
          const SizedBox(height: 10),
          dialogTf(nameEnCtrl, tr('שם (אנגלית)', 'Name (English)'), Icons.label_outline),
          const SizedBox(height: 10),
          dialogTf(priceCtrl,  tr('מחיר', 'Price'), Icons.attach_money, type: TextInputType.number),
          const SizedBox(height: 14),
          Text(tr('אייקון', 'Icon'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: icons.map((ic) {
            final isSel = selIcon == ic;
            return GestureDetector(
              onTap: () => setS(() => selIcon = ic),
              child: Container(padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: isSel ? accentGreen.withValues(alpha: 0.15) : bgColor, borderRadius: BorderRadius.circular(8), border: Border.all(color: isSel ? accentGreen : borderColor)),
                child: Icon(iconForType(ic), color: isSel ? accentGreen : textSecondary, size: 22)),
            );
          }).toList()),
          const SizedBox(height: 14),
          Text(tr('צבע', 'Color'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: colors.map((c) {
            final isSel = selColor == c;
            final col = colorForType(c);
            return GestureDetector(
              onTap: () => setS(() => selColor = c),
              child: Container(width: 32, height: 32, decoration: BoxDecoration(color: col, shape: BoxShape.circle, border: isSel ? Border.all(color: textPrimary, width: 3) : null)),
            );
          }).toList()),
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary)))),
            const SizedBox(width: 8),
            Expanded(child: ElevatedButton(
              onPressed: saving ? null : () async {
                if (nameCtrl.text.trim().isEmpty) return;
                setS(() => saving = true);
                final data = {'name': nameCtrl.text.trim(), 'nameEn': nameEnCtrl.text.trim(), 'price': int.tryParse(priceCtrl.text.trim()) ?? 300, 'icon': selIcon, 'color': selColor, 'stadiumId': widget.stadiumId};
                if (docId == null) { await _col.add(data); } else { await _col.doc(docId).update(data); }
                setS(() => saving = false);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor),
              child: saving ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: bgColor, strokeWidth: 2))
                : Text(tr('שמור', 'SAVE'), style: const TextStyle(fontWeight: FontWeight.w900)),
            )),
          ]),
        ])),
      ),
    ));
  }

  Future<void> _deleteType(String docId) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('מחק סוג?', 'Delete Type?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
      content: Text(tr('האם למחוק סוג הזמנה זה?', 'Delete this booking type?'), style: TextStyle(color: textSecondary)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(context, true),  child: Text(tr('מחק',   'Delete'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
      ],
    ));
    if (ok == true) await _col.doc(docId).delete();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bgColor,
    appBar: AppBar(backgroundColor: bgColor, elevation: 0, iconTheme: IconThemeData(color: textSecondary),
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('סוגי הזמנות', 'Booking Types'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 16)),
        Text(widget.stadiumName, style: TextStyle(color: accentGreen, fontSize: 11)),
      ]),
      actions: [IconButton(icon: Icon(Icons.add_circle_outline, color: accentGreen), onPressed: () => _showTypeDialog()), langButton(context)],
    ),
    body: StreamBuilder(
      stream: _col.where('stadiumId', isEqualTo: widget.stadiumId).snapshots(),
      builder: (ctx, snap) {
        if (!snap.hasData) return Center(child: CircularProgressIndicator(color: accentGreen));
        final docs = snap.data!.docs;
        if (docs.isEmpty) {
          return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.category_outlined, color: textSecondary, size: 56), const SizedBox(height: 16),
            Text(tr('אין סוגי הזמנות', 'No booking types'), style: TextStyle(color: textSecondary, fontSize: 15)),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _loading ? null : _loadDefaults,
              icon: _loading ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: bgColor, strokeWidth: 2)) : const Icon(Icons.download_outlined, size: 18),
              label: Text(tr('טען ברירות מחדל', 'Load Defaults')),
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor, iconColor: bgColor, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
            ),
          ]));
        }
        return ListView(padding: const EdgeInsets.all(16), children: [
          secTitle(tr('סוגי הזמנות', 'BOOKING TYPES')), const SizedBox(height: 12),
          ...docs.map((doc) {
            final t = doc.data();
            final col = colorForType(t['color'] as String?);
            return ClipRRect(borderRadius: BorderRadius.circular(12), child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(color: cardColor, border: Border.all(color: borderColor)),
              child: IntrinsicHeight(child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Container(width: 3, color: col),
                Expanded(child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                  leading: Container(width: 40, height: 40, decoration: BoxDecoration(color: col.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)), child: Icon(iconForType(t['icon'] as String?), color: col, size: 20)),
                  title: Text('${t['name'] ?? ''} / ${t['nameEn'] ?? ''}', style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 13)),
                  subtitle: Text('₪${t['price'] ?? ''}/2hr', style: TextStyle(color: col.withValues(alpha: 0.8), fontSize: 11)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(icon: Icon(Icons.edit_outlined,   size: 18, color: textSecondary), onPressed: () => _showTypeDialog(type: t, docId: doc.id)),
                    IconButton(icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),     onPressed: () => _deleteType(doc.id)),
                  ]),
                )),
              ])),
            ));
          }),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _loading ? null : _loadDefaults,
            icon: const Icon(Icons.refresh, size: 16),
            label: Text(tr('טען ברירות מחדל', 'Load Defaults')),
            style: OutlinedButton.styleFrom(foregroundColor: textSecondary, side: BorderSide(color: borderColor), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
          ),
        ]);
      },
    ),
  );
}
