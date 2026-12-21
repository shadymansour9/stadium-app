import 'package:flutter/material.dart';
import '../services/lang.dart';
import '../theme/colors.dart' show toggleAppTheme;
import '../widgets/booking_widgets.dart';
import '../widgets/court_info.dart';
import '../widgets/design/design.dart';

// ==================== BOOKING PREVIEW (debug builds only) ====================
// The real booking widgets with sample data, as in the reference:
// #/design-preview/booking. Taken times, "Yours" and a picked time without
// an account. Nothing here reads or writes Firestore.

class BookingPreviewScreen extends StatefulWidget {
  const BookingPreviewScreen({super.key});

  @override
  State<BookingPreviewScreen> createState() => _BookingPreviewScreenState();
}

class _BookingPreviewScreenState extends State<BookingPreviewScreen> {
  int _day = 2;
  int? _slot = 6;

  static const _slots = [
    ('11:00', '12:30'), ('12:30', '14:00'), ('14:00', '15:30'), ('15:30', '17:00'), ('17:00', '18:30'),
    ('18:30', '20:00'), ('20:00', '21:30'), ('21:30', '23:00'), ('23:00', '00:30'),
  ];
  static const _taken = {0, 2, 4};
  static const _mine = 7;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final days = List.generate(14, (i) => DateTime(now.year, now.month, now.day + i));
    final sel = _slot == null ? null : {'start': _slots[_slot!].$1, 'end': _slots[_slot!].$2};
    return Scaffold(
      appBar: AppTopBar(
        title: tr('הזמנת מגרש', 'Book a court'),
        showBack: true,
        actions: [
          // Preview only: switches the theme.
          CircleIconButton(icon: Icons.link_rounded, tooltip: tr('ערכת צבעים', 'Theme'), semanticsId: 'preview_theme',
            onPressed: () => setState(toggleAppTheme)),
        ],
      ),
      bottomNavigationBar: BookBar(price: '₪350', range: sel == null ? null : slotRange(sel), onBook: () {}),
      body: BookingLayout(
        cover: const MiniPitch(),
        name: tr('ארנה צפון', 'Arena North'),
        place: tr('חיפה · כדורגל · דשא סינתטי · חניה', 'Haifa · Football · Artificial turf · Parking'),
        address: tr('דרך יפו 12, חיפה', '12 Jaffa Rd, Haifa'),
        extras: [
          navigateButtons(context, {'address': 'דרך יפו 12, חיפה'}),
          Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
            AppChip(label: tr('מגרש 1', 'Field 1'), icon: Icons.sports_soccer, selected: true, onTap: () {}),
            AppChip(label: tr('מגרש 2', 'Field 2'), icon: Icons.sports_soccer, onTap: () {}),
          ]),
        ],
        dateStrip: DateStrip(days: days, selected: _day, onSelect: (i) => setState(() => _day = i)),
        minutesLabel: tr("משחק של 90 דק'", '90-min game'),
        slots: [
          for (var i = 0; i < _slots.length; i++)
            SlotPill(
              time: _slots[i].$1,
              state: slotStateFor(
                status: _taken.contains(i) ? 'booked' : 'available', selected: _slot == i, mine: i == _mine),
              trailing: _taken.contains(i) && i == 2
                  ? Icon(Icons.notifications_none_rounded, size: 14, color: context.colors.textDisabled) : null,
              onTap: _taken.contains(i) || i == _mine ? null : () => setState(() => _slot = _slot == i ? null : i),
            ),
        ],
      ),
    );
  }
}
