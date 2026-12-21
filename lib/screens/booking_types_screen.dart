import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';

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
      builder: (ctx, setS) => AppFormDialog(
        title: docId == null ? tr('הוספת סוג', 'Add a type') : tr('עריכת סוג', 'Edit type'),
        submitLabel: tr('שמור', 'Save'),
        busy: saving,
        onSubmit: () async {
          if (nameCtrl.text.trim().isEmpty) return;
          setS(() => saving = true);
          final data = {'name': nameCtrl.text.trim(), 'nameEn': nameEnCtrl.text.trim(), 'price': int.tryParse(priceCtrl.text.trim()) ?? 300, 'icon': selIcon, 'color': selColor, 'stadiumId': widget.stadiumId};
          if (docId == null) { await _col.add(data); } else { await _col.doc(docId).update(data); }
          setS(() => saving = false);
          if (ctx.mounted) Navigator.pop(ctx);
        },
        children: [
          AppTextField(controller: nameCtrl, label: tr('שם (עברית)', 'Name (Hebrew)')),
          const SizedBox(height: AppSpace.s16),
          AppTextField(controller: nameEnCtrl, label: tr('שם (אנגלית)', 'Name (English)'), forceLtr: true),
          const SizedBox(height: AppSpace.s16),
          AppTextField(controller: priceCtrl, label: tr('מחיר (₪)', 'Price (₪)'), keyboardType: TextInputType.number),
          const SizedBox(height: AppSpace.s16),
          FieldLabel(tr('אייקון', 'Icon')),
          Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
            for (final ic in icons) _pick(ctx, selected: selIcon == ic, onTap: () => setS(() => selIcon = ic),
              child: Icon(iconForType(ic), size: AppSize.icon, color: selIcon == ic ? ctx.colors.accentText : ctx.colors.textSecondary)),
          ]),
          const SizedBox(height: AppSpace.s16),
          FieldLabel(tr('צבע', 'Colour')),
          Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
            for (final col in colors) _pick(ctx, selected: selColor == col, onTap: () => setS(() => selColor = col),
              child: DecoratedBox(decoration: BoxDecoration(color: colorForType(col), shape: BoxShape.circle), child: const SizedBox.square(dimension: 20))),
          ]),
        ],
      ),
    ));
  }

  /// One square of the icon and colour choices.
  Widget _pick(BuildContext context, {required bool selected, required VoidCallback onTap, required Widget child}) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(AppRadius.sm),
    child: Container(
      width: AppSize.touch,
      height: AppSize.touch,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: selected ? context.colors.accentText : context.colors.border, width: selected ? 1.5 : 1),
      ),
      child: child,
    ),
  );

  Future<void> _deleteType(String docId) async {
    final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
      title: Text(tr('למחוק את הסוג?', 'Delete this type?')),
      content: Text(tr('האם למחוק סוג הזמנה זה?', 'Delete this booking type?')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('ביטול', 'Cancel'), style: TextStyle(color: textSecondary))),
        TextButton(onPressed: () => Navigator.pop(context, true),  child: Text(tr('מחק',   'Delete'), style: TextStyle(color: colorError))),
      ],
    ));
    if (ok == true) await _col.doc(docId).delete();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTopBar(title: '${tr('סוגי הזמנות', 'Booking types')} · ${widget.stadiumName}', actions: [
      CircleIconButton(icon: Icons.add_rounded, tooltip: tr('הוספת סוג', 'Add a type'), onPressed: () => _showTypeDialog()),
    ]),
    body: StreamBuilder(
      stream: _col.where('stadiumId', isEqualTo: widget.stadiumId).snapshots(),
      builder: (ctx, snap) {
        if (!snap.hasData) return const SkeletonList();
        final docs = snap.data!.docs;
        if (docs.isEmpty) {
          return EmptyState(
            icon: Icons.category_outlined,
            title: tr('אין סוגי הזמנות', 'No booking types'),
            subtitle: tr('סוגים כמו משחק רגיל או יום הולדת, לכל אחד מחיר משלו', 'Types such as a regular game or a birthday, each with its own price'),
            action: PrimaryButton(label: tr('טען ברירות מחדל', 'Load the defaults'), loading: _loading, onPressed: _loadDefaults),
          );
        }
        return PageList(children: [
          RowGroup(children: [
            for (final doc in docs) AppRow(
              leading: Icon(iconForType(doc.data()['icon'] as String?), color: colorForType(doc.data()['color'] as String?), size: AppSize.icon),
              title: isHebrew ? '${doc.data()['name'] ?? ''}' : '${doc.data()['nameEn'] ?? doc.data()['name'] ?? ''}',
              subtitle: '₪${doc.data()['price'] ?? ''}',
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(icon: const Icon(Icons.edit_outlined, size: AppSize.icon), tooltip: tr('עריכה', 'Edit'),
                  onPressed: () => _showTypeDialog(type: doc.data(), docId: doc.id)),
                IconButton(icon: Icon(Icons.delete_outline_rounded, size: AppSize.icon, color: colorError), tooltip: tr('מחיקה', 'Delete'),
                  onPressed: () => _deleteType(doc.id)),
              ]),
            ),
          ]),
          const SizedBox(height: AppSpace.s16),
          SecondaryButton(label: tr('טען ברירות מחדל', 'Load the defaults'), icon: Icons.refresh_rounded, onPressed: _loading ? null : _loadDefaults),
        ]);
      },
    ),
  );
}
