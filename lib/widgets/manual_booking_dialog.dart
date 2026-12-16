import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../theme/colors.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/lang.dart';

// ==================== MANUAL BOOKING DIALOG ====================
Future<void> showManualBookingDialog(BuildContext context, String stadiumName, String stadiumId, int price) async {
  final nameCtrl = TextEditingController();
  final phoneCtrl = TextEditingController();
  final now = DateTime.now();
  final names = isHebrew ? ['אח','ב','ג','ד','ה','ו','ש'] : ['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
  final days = List.generate(14, (i) {
    final d = now.add(Duration(days: i));
    return {'name': names[d.weekday%7], 'date': '${d.day}/${d.month}'};
  });
  String selectedDate = days[0]['date']!;
  final court = stadiumById(stadiumId);
  final courtSlots = defaultSlotsForStadium(court);
  String selectedTime = slotRangeLabel(courtSlots.first);
  bool saving = false;
  String error = '';

  // The window opens straight away with the usual booking types. Nothing is
  // awaited before showDialog, so a slow or failed lookup can never leave the
  // button doing nothing. The court's own types replace them if they exist.
  List<Map<String, dynamic>> bookingTypes = defaultBookingTypes.map((t) => {...t, 'price': price}).toList();
  Map<String, dynamic>? selectedType = bookingTypes.isNotEmpty ? bookingTypes.first : null;
  void Function(void Function())? refreshDialog;
  FirebaseFirestore.instance.collection('booking_types').where('stadiumId', isEqualTo: stadiumId).get().then((tSnap) {
    if (tSnap.docs.isEmpty) return;
    final own = tSnap.docs.map((d) => {'id': d.id, ...d.data()}).toList();
    void apply() { bookingTypes = own; selectedType = own.first; }
    try {
      refreshDialog != null ? refreshDialog!(apply) : apply();
    } catch (_) {/* window already closed */}
  }).catchError((_) {/* keep the usual types */});

  await showDialog(context: context, builder: (_) => StatefulBuilder(
    builder: (ctx, setS) { refreshDialog = setS; return Dialog(
      backgroundColor: cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.add_circle_outline, color: accentGreen, size: 20), const SizedBox(width: 8),
            Text(tr('הזמנה ידנית','Manual Booking'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.bold, fontSize: 16)),
          ]),
          const SizedBox(height: 4),
          Text(stadiumName, style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 16),
          dialogTf(nameCtrl, tr('שם לקוח','Customer Name'), Icons.person_outline),
          const SizedBox(height: 12),
          dialogTf(phoneCtrl, tr('מספר טלפון','Phone Number'), Icons.phone_outlined, type: TextInputType.phone),
          const SizedBox(height: 12),
          Text(tr('תאריך','Date'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 6),
          // Wrap instead of ListView to avoid layout crash
          Wrap(spacing: 6, runSpacing: 6, children: days.map((d) {
            final isSel = selectedDate == d['date'];
            return GestureDetector(
              onTap: () => setS(() => selectedDate = d['date']!),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(color: isSel ? accentGreen : bgColor, borderRadius: BorderRadius.circular(8), border: Border.all(color: isSel ? accentGreen : borderColor)),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(d['name']!, style: TextStyle(color: isSel ? bgColor : textSecondary, fontSize: 10, fontWeight: FontWeight.bold)),
                  Text(d['date']!, style: TextStyle(color: isSel ? bgColor : textSecondary, fontSize: 10)),
                ]),
              ),
            );
          }).toList()),
          const SizedBox(height: 12),
          Text(tr('שעה','Time'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 6),
          DropdownButton<String>(
            value: selectedTime, isExpanded: true, dropdownColor: cardColor,
            items: courtSlots.map((s) {
              final label = '${s['start']} - ${s['end']}';
              return DropdownMenuItem(value: label, child: Text(label, style: TextStyle(color: textPrimary)));
            }).toList(),
            onChanged: (v) => setS(() => selectedTime = v!),
          ),
          const SizedBox(height: 12),
          Text(tr('סוג הזמנה','Booking Type'), style: TextStyle(color: textSecondary, fontSize: 12)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: bookingTypes.map((t) {
            final isSel = selectedType == t || (selectedType?['name'] == t['name'] && selectedType?['icon'] == t['icon']);
            final col = colorForType(t['color'] as String?);
            return GestureDetector(
              onTap: () => setS(() => selectedType = t),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: isSel ? col.withValues(alpha: 0.15) : bgColor, borderRadius: BorderRadius.circular(20), border: Border.all(color: isSel ? col : borderColor)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(iconForType(t['icon'] as String?), color: col, size: 14),
                  const SizedBox(width: 5),
                  Text(isHebrew ? (t['name'] ?? '') : (t['nameEn'] ?? t['name'] ?? ''), style: TextStyle(color: isSel ? col : textSecondary, fontSize: 12, fontWeight: isSel ? FontWeight.bold : FontWeight.normal)),
                ]),
              ),
            );
          }).toList()),
          const SizedBox(height: 10),
          Container(width: double.infinity, padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
            child: Text(
              courtHasOwnHours(court)
                  ? priceLabel((selectedType?['price'] ?? price) as int,
                      slotLengthMinutes(selectedTime.split(' - ')[0], selectedTime.split(' - ')[1]))
                  : '₪${selectedType?['price'] ?? price}/2hr',
              textAlign: TextAlign.center, style: TextStyle(color: accentGreen, fontWeight: FontWeight.bold))),
          if (error.isNotEmpty) ...[
            const SizedBox(height: 10),
            Semantics(identifier: 'manual_booking_error', container: true, child: Text(error,
              style: TextStyle(color: colorError, fontWeight: FontWeight.w700, fontSize: 13))),
          ],
          const SizedBox(height: 20),
          Row(children: [
            Expanded(child: TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(tr('ביטול','Cancel'), style: TextStyle(color: textSecondary)),
            )),
            const SizedBox(width: 8),
            Expanded(child: ElevatedButton(
              onPressed: saving ? null : () async {
                if (nameCtrl.text.trim().isEmpty) {
                  setS(() => error = tr('כתוב את שם הלקוח', "Enter the customer's name"));
                  return;
                }
                setS(() { saving = true; error = ''; });
                try {
                // The same court, day and time can't be booked twice.
                final taken = await FirebaseFirestore.instance.collection('bookings')
                    .where('stadiumId', isEqualTo: stadiumId)
                    .where('date', isEqualTo: selectedDate)
                    .get();
                if (!courtOpenBooking(court) && taken.docs.any((d) => d.data()['time'] == selectedTime)) {
                  setS(() { saving = false; error = tr('השעה הזו כבר תפוסה ביום הזה. בחר שעה אחרת.', 'That time is already booked on this day. Pick another.'); });
                  return;
                }
                final code = (1000 + DateTime.now().millisecondsSinceEpoch % 9000).toString();
                final dayName = days.firstWhere((d) => d['date'] == selectedDate)['name'] ?? '';
                final typePrice = selectedType?['price'] ?? price;
                final slotParts = selectedTime.split(' - ');
                final slotMins = slotLengthMinutes(slotParts[0], slotParts[1]);
                final courtSport = sportOf(court);
                await FirebaseFirestore.instance.collection('bookings').add({
                  'userId': 'manual', 'userName': nameCtrl.text.trim(),
                  'phone': phoneCtrl.text.trim(),
                  'stadiumName': stadiumName, 'stadiumId': stadiumId,
                  'day': dayName, 'date': selectedDate, 'time': selectedTime,
                  'price': courtHasOwnHours(court) ? priceLabel(typePrice as int, slotMins) : '₪$typePrice/2hr', 'bookingCode': code,
                  if (courtHasOwnHours(court)) 'durationMinutes': slotMins,
                  'maxPlayers': courtMaxPlayers(court),
                  'payMethod': 'cash', 'paymentStatus': 'unpaid',
                  if (isRacketSport(courtSport)) 'sport': courtSport,
                  if (court?['isDemo'] == true) 'isDemo': true,
                  'players': [nameCtrl.text.trim()],
                  'createdAt': DateTime.now().toIso8601String(), 'isManual': true,
                  if (selectedType != null) ...{
                    'bookingType':      selectedType!['name']   ?? '',
                    'bookingTypeEn':    selectedType!['nameEn'] ?? '',
                    'bookingTypeIcon':  selectedType!['icon']   ?? '',
                    'bookingTypeColor': selectedType!['color']  ?? '',
                  },
                });
                setS(() => saving = false);
                if (ctx.mounted) {
                  Navigator.pop(ctx);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(tr('ההזמנה נוספה! קוד: $code', 'Booking added! Code: $code')),
                      backgroundColor: accentGreen, duration: const Duration(seconds: 4),
                    ));
                  }
                }
                } catch (e) {
                  // Shown in the window, so a failed save never looks like "nothing happened".
                  debugPrint('Manual booking failed: $e');
                  setS(() { saving = false; error = '${tr('לא נשמר', 'Not saved')}: $e'; });
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: accentGreen, foregroundColor: bgColor),
              child: saving
                ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: bgColor, strokeWidth: 2))
                : Text(tr('הוסף','ADD'), style: const TextStyle(fontWeight: FontWeight.w900)),
            )),
          ]),
        ]),
      ),
    ); },
  ));
}

Widget dialogTf(TextEditingController c, String hint, IconData icon, {TextInputType? type}) => TextField(
  controller: c, keyboardType: type, style: TextStyle(color: textPrimary),
  decoration: InputDecoration(hintText: hint, hintStyle: TextStyle(color: textSecondary), prefixIcon: Icon(icon, color: textSecondary, size: 18), filled: true, fillColor: bgColor,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: borderColor)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: accentGreen, width: 1.5))));
