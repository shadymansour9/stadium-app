import 'dart:async';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/lang.dart';
import 'booking_widgets.dart';
import 'design/design.dart';

// ==================== MANUAL BOOKING DIALOG ====================
Future<void> showManualBookingDialog(BuildContext context, String stadiumName, String stadiumId, int price) async {
  final nameCtrl = TextEditingController();
  final phoneCtrl = TextEditingController();
  final now = DateTime.now();
  final names = isHebrew ? ['אח','ב','ג','ד','ה','ו','ש'] : ['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
  final dates = List.generate(14, (i) => DateTime(now.year, now.month, now.day + i));
  final days = List.generate(14, (i) {
    final d = dates[i];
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
    builder: (ctx, setS) {
      refreshDialog = setS;
      final t = ctx.text;
      final times = selectedTime.split(' - ');
      return AppFormDialog(
        title: tr('הזמנה ידנית', 'Manual booking'),
        subtitle: stadiumName,
        submitLabel: tr('הוסף הזמנה', 'Add booking'),
        busy: saving,
        error: error,
        errorId: 'manual_booking_error',
        onSubmit: () async {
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
                duration: const Duration(seconds: 4),
              ));
            }
          }
          } catch (e) {
            // Shown in the window, so a failed save never looks like "nothing happened".
            debugPrint('Manual booking failed: $e');
            setS(() { saving = false; error = '${tr('לא נשמר', 'Not saved')}: $e'; });
          }
        },
        children: [
          AppTextField(controller: nameCtrl, label: tr('שם לקוח', 'Customer name'), prefixIcon: Icons.person_outline_rounded),
          const SizedBox(height: AppSpace.s16),
          AppTextField(controller: phoneCtrl, label: tr('מספר טלפון', 'Phone number'), prefixIcon: Icons.phone_outlined, keyboardType: TextInputType.phone),
          const SizedBox(height: AppSpace.s16),
          FieldLabel(tr('תאריך', 'Date')),
          DateStrip(
            days: dates,
            selected: days.indexWhere((d) => d['date'] == selectedDate),
            onSelect: (i) => setS(() => selectedDate = days[i]['date']!),
          ),
          const SizedBox(height: AppSpace.s16),
          AppDropdown<String>(
            label: tr('שעה', 'Time'),
            icon: Icons.access_time_rounded,
            value: selectedTime,
            options: [for (final s in courtSlots) (slotRangeLabel(s), '\u2066${slotRangeLabel(s)}\u2069')],
            onChanged: (v) => setS(() => selectedTime = v!),
          ),
          const SizedBox(height: AppSpace.s16),
          FieldLabel(tr('סוג הזמנה', 'Booking type')),
          Wrap(spacing: AppSpace.s8, children: [
            for (final type in bookingTypes) AppChip(
              label: isHebrew ? (type['name'] ?? '') : (type['nameEn'] ?? type['name'] ?? ''),
              icon: iconForType(type['icon'] as String?),
              selected: selectedType == type || (selectedType?['name'] == type['name'] && selectedType?['icon'] == type['icon']),
              onTap: () => setS(() => selectedType = type),
            ),
          ]),
          const SizedBox(height: AppSpace.s16),
          Row(children: [
            Expanded(child: Text(tr('מחיר', 'Price'), style: t.label)),
            Text(
              courtHasOwnHours(court)
                  ? '₪${selectedType?['price'] ?? price} · ${slotLengthLabel(slotLengthMinutes(times[0], times[1]))}'
                  : '₪${selectedType?['price'] ?? price}',
              style: t.h1.tabular),
          ]),
        ],
      );
    },
  ));
}
