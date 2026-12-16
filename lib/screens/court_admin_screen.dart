import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../models/enums.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/app_bars.dart';
import '../widgets/design_widgets.dart';
import 'admin_stadium_tab.dart';
import 'court_bookings_view.dart';
import 'court_settings_screen.dart';
import 'fixed_requests_admin_view.dart';
import '../modules/crm_screens.dart';
import '../modules/venue_modules.dart';

/// Top of the court admin screen: a red "players can't see your court yet"
/// banner until a price is set, otherwise a small "court settings" row.
class _CourtSetupBar extends StatelessWidget {
  final Map<String, dynamic> court;
  final VoidCallback onSaved;
  const _CourtSetupBar({required this.court, required this.onSaved});

  Future<void> _open(BuildContext context) async {
    final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => CourtSettingsScreen(court: court)));
    if (saved == true) onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final ready = courtIsReady(court);
    final price = (court['pricePerHour'] as num?)?.round();
    final summary = [
      if (price != null) '₪$price / ${tr('שעה', 'hour')}',
      '${court['openTime'] ?? '08:00'}–${court['closeTime'] ?? '23:00'}',
      slotLengthLabel((court['slotMinutes'] as int?) ?? (sportDefaults[sportOf(court)]!['defaultSlotMinutes'] as int)),
      tr('עד ${courtMaxPlayers(court)} שחקנים', 'up to ${courtMaxPlayers(court)} players'),
    ].join('  ·  ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(spaceMd, spaceSm, spaceMd, 0),
      child: Semantics(
        identifier: ready ? 'court_settings_open' : 'court_setup_needed',
        button: true,
        container: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusMd),
          onTap: () => _open(context),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: 12),
            decoration: BoxDecoration(
              color: ready ? cardColor : colorError.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(radiusMd),
              border: Border.all(color: ready ? borderColor : colorError, width: ready ? 1 : 2),
            ),
            child: Row(children: [
              Icon(ready ? Icons.settings_outlined : Icons.warning_amber_rounded, color: ready ? textSecondary : colorError),
              const SizedBox(width: spaceSm),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(ready ? tr('הגדרות המגרש', 'Court settings') : tr('קבע מחיר ושעות פתיחה', 'Set the price and opening hours'),
                  style: TextStyle(color: ready ? textPrimary : colorError, fontWeight: FontWeight.w900, fontSize: 14)),
                const SizedBox(height: 2),
                Text(ready ? summary : tr('השחקנים לא רואים את המגרש עד שתקבע מחיר', "Players can't see the court until you set a price"),
                  style: TextStyle(color: textSecondary, fontSize: 12)),
              ])),
              Icon(Icons.chevron_left_rounded, color: textSecondary),
            ]),
          ),
        ),
      ),
    );
  }
}

/// "Booking link": the court admin sends players a link that opens right on
/// this court's booking page (WhatsApp, copy, share, or a QR code to hang up).
class _CourtLinkBar extends StatelessWidget {
  final Map<String, dynamic> court;
  const _CourtLinkBar({required this.court});

  void _qr(BuildContext context, String link, String name) {
    showDialog(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(name, textAlign: TextAlign.center, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(radiusMd)),
          child: QrImageView(data: link, size: 220, backgroundColor: Colors.white, padding: EdgeInsets.zero),
        ),
        const SizedBox(height: spaceSm),
        Text(tr('סורקים במצלמה ומגיעים ישר להזמנת המגרש. אפשר לצלם מסך ולהדפיס.',
            'Scan with the camera to book this court. Take a screenshot to print it.'),
          textAlign: TextAlign.center, style: TextStyle(color: textSecondary, fontSize: 12)),
      ]),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('סגור', 'Close')))],
    ));
  }

  @override
  Widget build(BuildContext context) {
    final id = court['id'] as String;
    final name = (court['name'] as String?) ?? '';
    final link = courtBookingLink(id);
    final message = tr('להזמנת $name בקליק: $link', 'Book $name in one tap: $link');
    Widget btn(String sid, IconData icon, String label, Color color, VoidCallback onTap) => Semantics(
      identifier: sid, button: true, container: true,
      child: TextButton.icon(
        onPressed: onTap,
        style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8), visualDensity: VisualDensity.compact),
        icon: Icon(icon, size: 18, color: color),
        label: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: 13)),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(spaceMd, spaceXs, spaceMd, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: spaceSm, vertical: 4),
        decoration: BoxDecoration(
          color: colorInfo.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(radiusMd),
          border: Border.all(color: colorInfo.withValues(alpha: 0.3)),
        ),
        child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 4, children: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 6),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.link_rounded, color: colorInfo, size: 20),
              const SizedBox(width: 6),
              Text(tr('קישור להזמנה ישירה', 'Direct booking link'),
                style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900, fontSize: 14)),
            ]),
          ),
          btn('court_link_whatsapp', Icons.chat_rounded, tr('וואטסאפ', 'WhatsApp'), const Color(0xFF25D366), () => sendWhatsApp(context, message)),
          btn('court_link_copy', Icons.copy_rounded, tr('העתק', 'Copy'), colorInfo, () async {
            await Clipboard.setData(ClipboardData(text: link));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('הקישור הועתק', 'Link copied')), backgroundColor: accentGreen));
            }
          }),
          btn('court_link_share', Icons.share_outlined, tr('שתף', 'Share'), colorInfo, () async {
            try {
              await SharePlus.instance.share(ShareParams(text: message, subject: name));
            } catch (_) {
              await Clipboard.setData(ClipboardData(text: link));
            }
          }),
          btn('court_link_qr', Icons.qr_code_2_rounded, 'QR', textPrimary, () => _qr(context, link, name)),
        ]),
      ),
    );
  }
}

class CourtAdminScreen extends StatefulWidget {
  final List<String> stadiumIds;
  const CourtAdminScreen({super.key, required this.stadiumIds});
  @override State<CourtAdminScreen> createState() => _CourtAdminScreenState();
}

class _CourtAdminScreenState extends State<CourtAdminScreen> {
  bool _loaded = false;
  int _courtIdx = 0;
  String _tab = 'today';

  @override
  void initState() {
    super.initState();
    loadCatalog().then((_) { if (mounted) setState(() => _loaded = true); });
  }

  Widget _title(String text) => Semantics(
        identifier: 'court_admin_screen',
        container: true,
        child: Text(text, style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      );

  Widget _navItem(String id, IconData icon, String label) {
    final sel = _tab == id;
    return Expanded(
      child: Semantics(
        identifier: 'admin_tab_$id',
        button: true,
        selected: sel,
        container: true,
        child: InkWell(
          onTap: () => setState(() => _tab = id),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: sel ? accentGreen.withValues(alpha: 0.15) : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(icon, size: 24, color: sel ? accentGreen : textSecondary),
              ),
              const SizedBox(height: 3),
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: sel ? FontWeight.w800 : FontWeight.w600, color: sel ? accentGreen : textSecondary)),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Scaffold(backgroundColor: bgColor, appBar: AdminAppBar(title: _title(tr('ניהול המגרש', 'MY COURT'))), body: appLoading());
    }
    final courts = allStadiums.where((s) => widget.stadiumIds.contains(s['id'])).toList();
    if (courts.isEmpty) {
      return Scaffold(
        backgroundColor: bgColor,
        appBar: AdminAppBar(title: _title(tr('ניהול המגרש', 'MY COURT'))),
        body: appEmptyState(
          icon: Icons.sports_tennis,
          title: tr('אין מגרשים פעילים', 'No active courts'),
          subtitle: tr('פנה לבעל המערכת', 'Contact the app owner'),
        ),
      );
    }
    if (_courtIdx >= courts.length) _courtIdx = 0;
    final court = courts[_courtIdx];
    final id = court['id'] as String;
    final name = court['name'] as String;
    final price = (court['price'] as num?)?.round() ?? 0;
    final venue = venueForStadium(id);
    if (_tab == 'school' || _tab == 'reports') _tab = 'more';

    final Widget body;
    switch (_tab) {
      case 'schedule':
        body = AdminStadiumTab(key: ValueKey('sched_$id'), stadiumName: name, stadiumId: id, price: price, limitedTools: true, mode: AdminTabMode.schedule);
        break;
      case 'requests':
        body = FixedRequestsAdminView(key: ValueKey('req_$id'), court: court);
        break;
      case 'customers':
        // Free for every venue.
        body = CrmHome(key: ValueKey('crm_${venue?['id']}'), venueId: venue?['id'] as String? ?? '');
        break;
      case 'more':
        body = VenueMoreView(key: ValueKey('more_$id'), court: court, venue: venue,
          onChanged: () => loadCatalog().then((_) { if (mounted) setState(() {}); }));
        break;
      default:
        body = CourtBookingsView(key: ValueKey('today_$id'), court: court, onOpenRequests: () => setState(() => _tab = 'requests'));
    }

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AdminAppBar(title: _title((venue?['name'] as String?) ?? tr('ניהול המגרש', 'MY COURT'))),
      // On a computer the page uses the screen (up to kAdminMaxWidth); lists go two per row.
      body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: Column(children: [
        if (courts.length > 1)
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: spaceMd, vertical: 8),
              children: [
                for (var i = 0; i < courts.length; i++)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: Semantics(
                      identifier: 'admin_court_${courts[i]['id']}',
                      button: true,
                      selected: i == _courtIdx,
                      container: true,
                      child: ChoiceChip(
                        selected: i == _courtIdx,
                        onSelected: (_) => setState(() => _courtIdx = i),
                        avatar: Icon(sportIcon(sportOf(courts[i])), size: 16, color: i == _courtIdx ? bgColor : accentGreen),
                        label: Text(courts[i]['name'] as String),
                        showCheckmark: false,
                        labelStyle: TextStyle(color: i == _courtIdx ? bgColor : textPrimary, fontWeight: FontWeight.w800),
                        selectedColor: accentGreen,
                        backgroundColor: cardColor,
                        side: BorderSide(color: i == _courtIdx ? accentGreen : borderColor),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        _CourtSetupBar(court: court, onSaved: () => loadCatalog().then((_) { if (mounted) setState(() {}); })),
        if (_tab == 'today' && courtIsReady(court)) _CourtLinkBar(court: court),
        Expanded(child: body),
      ]))),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(color: cardColor, border: Border(top: BorderSide(color: borderColor))),
        child: SafeArea(
          top: false,
          child: Row(children: [
            _navItem('today', Icons.event_note_rounded, tr('הזמנות', 'Bookings')),
            _navItem('schedule', Icons.calendar_month_rounded, tr('לוח שעות', 'Schedule')),
            _navItem('requests', Icons.event_repeat_rounded, tr('בקשות', 'Requests')),
            _navItem('customers', Icons.people_alt_rounded, tr('לקוחות', 'Customers')),
            _navItem('more', Icons.grid_view_rounded, tr('עוד', 'More')),
          ]),
        ),
      ),
    );
  }
}
