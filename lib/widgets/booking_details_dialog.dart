import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/lang.dart';
import '../home/price_split.dart';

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

  showDialog(context: context, builder: (_) => AlertDialog(
    backgroundColor: cardColor,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    title: Row(children: [
      Icon(Icons.sports_soccer, color: accentGreen, size: 20), const SizedBox(width: 8),
      Text(tr('פרטי הזמנה','Booking Details'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
    ]),
    content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      _detailRow(Icons.sports_soccer_outlined, courtWord(b['sport'] as String? ?? kSportFootball, 'מגרש', 'Stadium'), b['stadiumName']??''),
      if ((b['bookingType'] as String?)?.isNotEmpty == true)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(children: [
            Icon(iconForType(b['bookingTypeIcon'] as String?), color: colorForType(b['bookingTypeColor'] as String?), size: 16),
            const SizedBox(width: 8),
            Text('${tr('סוג','Type')}: ', style: TextStyle(color: textSecondary, fontSize: 13)),
            Expanded(child: Text(isHebrew ? (b['bookingType'] ?? '') : (b['bookingTypeEn'] ?? b['bookingType'] ?? ''), style: TextStyle(color: colorForType(b['bookingTypeColor'] as String?), fontSize: 13, fontWeight: FontWeight.bold))),
          ]),
        ),
      _detailRow(Icons.calendar_today_outlined, tr('תאריך','Date'), '${b['day']??''} ${b['date']??''}'),
      _detailRow(Icons.access_time_outlined, tr('שעה','Time'), b['time']??''),
      _detailRow(Icons.attach_money, tr('מחיר','Price'), b['price']??''),
      _detailRow(Icons.person_outline, tr('מארגן','Organizer'), b['userName']??''),
      if (phone.isNotEmpty)
        GestureDetector(
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: phone));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(tr('הטלפון הועתק', 'Phone copied')),
                backgroundColor: accentGreen,
                duration: const Duration(seconds: 2),
              ));
            }
          },
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(Icons.phone_outlined, color: accentGreen, size: 16),
              const SizedBox(width: 8),
              Flexible(
                child: Text('${tr('טלפון','Phone')}: ',
                  style: TextStyle(color: textSecondary, fontSize: 13),
                  overflow: TextOverflow.ellipsis),
              ),
              Expanded(
                child: Text(phone,
                  style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.bold, decoration: TextDecoration.underline),
                  overflow: TextOverflow.ellipsis, maxLines: 1),
              ),
              Icon(Icons.copy_outlined, color: accentGreen, size: 14),
            ]),
          ),
        ),
      _detailRow(Icons.tag, tr('קוד','Code'), b['bookingCode']??''),
      const SizedBox(height: 12),
      Divider(color: borderColor), const SizedBox(height: 8),
      playersFill(have: players.length, max: (b['maxPlayers'] as num?)?.toInt() ?? 15, amount: bookingAmount(b)),
      const SizedBox(height: 10),
      Wrap(spacing: 6, runSpacing: 6, children: players.map((p) =>
        Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(20), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
          child: Text(p.toString(), style: TextStyle(color: accentGreen, fontSize: 12)))).toList()),
    ])),
    actions: [
      if (isAdmin && docId != null && () {
        try {
          final parts = (b['date'] as String).split('/');
          final h = int.parse((b['time'] as String).split(':')[0]);
          return DateTime(DateTime.now().year, int.parse(parts[1]), int.parse(parts[0]), h).isAfter(DateTime.now());
        } catch(_) { return false; }
      }())
        TextButton(
          onPressed: () async {
            Navigator.pop(context);
            final ok = await showDialog<bool>(context: context, builder: (_) => AlertDialog(
              backgroundColor: cardColor,
              title: Text(tr('ביטול הזמנה?','Cancel Booking?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold)),
              content: Text(tr('האם לבטל את ההזמנה הזו?','Cancel this booking?'), style: TextStyle(color: textSecondary)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('לא','No'), style: TextStyle(color: textSecondary))),
                TextButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('בטל','Cancel'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold))),
              ],
            ));
            if (ok == true) await FirebaseFirestore.instance.collection('bookings').doc(docId).delete();
          },
          child: Text(tr('בטל הזמנה','Cancel Booking'), style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
        ),
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('סגור','Close'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold))),
    ],
  ));
}

Widget _detailRow(IconData icon, String label, String value) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Icon(icon, color: accentGreen, size: 16), const SizedBox(width: 8),
    Flexible(
      child: Text('$label: ', style: TextStyle(color: textSecondary, fontSize: 13), overflow: TextOverflow.ellipsis),
    ),
    Expanded(
      child: Text(value, style: TextStyle(color: textPrimary, fontSize: 13, fontWeight: FontWeight.bold), overflow: TextOverflow.ellipsis, maxLines: 2),
    ),
  ]),
);
