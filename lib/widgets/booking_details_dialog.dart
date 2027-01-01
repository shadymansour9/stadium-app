import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/lang.dart';
import '../home/price_split.dart';
import 'booking_widgets.dart' show notBookedBadge;
import 'design/design.dart';

// ==================== BOOKING DETAILS DIALOG ====================
void showBookingDetails(BuildContext context, Map<String,dynamic> b, {bool isAdmin = false, String? docId}) async {
  // Prefer the phone embedded on the booking doc itself (manual bookings
  // and bookings created by _book() store it). Fall back to the user's
  // profile only when the booking doesn't carry one.
  String phone = (b['phone'] as String?)?.trim() ?? '';
  if (phone.isEmpty) {
    phone = await fetchPhone(b['userId'] as String?);
  }
  final players = (b['players'] as List?)??[];
  if (!context.mounted) return;

  final start = bookingStart(b);
  final canCancel = isAdmin && docId != null && start != null && start.isAfter(DateTime.now());
  final type = isHebrew ? (b['bookingType'] as String?) ?? '' : (b['bookingTypeEn'] ?? b['bookingType'] ?? '') as String;
  // The court's admin still sees what was agreed; players don't get a price
  // for a court that isn't connected.
  final hidePrice = !isAdmin && bookingNotWithCourt(b);
  final price = hidePrice ? '' : '${b['price'] ?? ''}';
  final notBooked = isAdmin ? null : notBookedBadge(b);

  showDialog(context: context, builder: (dialog) => AlertDialog(
    title: Text((b['stadiumName'] as String?) ?? ''),
    contentPadding: const EdgeInsetsDirectional.fromSTEB(AppSpace.s24, AppSpace.s12, AppSpace.s24, 0),
    content: SizedBox(width: 440, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (type.isNotEmpty) ...[
        Align(alignment: AlignmentDirectional.centerStart,
          child: StatusBadge(label: type, tone: StatusTone.neutral, icon: iconForType(b['bookingTypeIcon'] as String?))),
        const SizedBox(height: AppSpace.s12),
      ],
      if (notBooked != null) ...[
        Align(alignment: AlignmentDirectional.centerStart, child: notBooked),
        const SizedBox(height: AppSpace.s12),
      ],
      RowGroup(children: [
        InfoRow(icon: Icons.calendar_today_outlined, label: tr('תאריך','Date'), value: '${b['day']??''} ${b['date']??''}'),
        InfoRow(icon: Icons.access_time_rounded, label: tr('שעה','Time'), value: b['time']??'', ltr: true),
        if (price.isNotEmpty) InfoRow(icon: Icons.payments_outlined, label: tr('מחיר','Price'), value: price),
        InfoRow(icon: Icons.person_outline_rounded, label: tr('מארגן','Organizer'), value: b['userName']??''),
        if (phone.isNotEmpty) AppRow(icon: Icons.phone_outlined, title: phone, trailing: Icon(Icons.copy_rounded, size: 18, color: textSecondary),
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: phone));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(tr('הטלפון הועתק', 'Phone copied')),
                duration: const Duration(seconds: 2),
              ));
            }
          }),
        InfoRow(icon: Icons.tag_rounded, label: tr('קוד','Code'), value: '${b['bookingCode']??''}', ltr: true),
      ]),
      const SizedBox(height: AppSpace.s20),
      playersFill(have: players.length, max: (b['maxPlayers'] as num?)?.toInt() ?? 15, amount: hidePrice ? 0 : bookingAmount(b)),
      if (players.isNotEmpty) ...[
        const SizedBox(height: AppSpace.s12),
        Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          for (final p in players) StatusBadge(label: '$p', tone: StatusTone.neutral),
        ]),
      ],
    ]))),
    actions: [
      if (canCancel)
        TextButton(
          onPressed: () async {
            Navigator.pop(dialog);
            final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
              title: Text(tr('לבטל את ההזמנה?','Cancel the booking?')),
              content: Text(tr('השעה תתפנה וההזמנה תימחק','The time opens up and the booking is deleted')),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('לא','No'))),
                TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('בטל הזמנה','Cancel booking'), style: TextStyle(color: colorError))),
              ],
            ));
            if (ok == true) await FirebaseFirestore.instance.collection('bookings').doc(docId).delete();
          },
          child: Text(tr('בטל הזמנה','Cancel booking'), style: TextStyle(color: colorError)),
        ),
      TextButton(onPressed: () => Navigator.pop(dialog), child: Text(tr('סגור','Close'))),
    ],
  ));
}
