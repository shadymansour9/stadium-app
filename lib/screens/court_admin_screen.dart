import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../models/enums.dart';
import '../services/booking_logic.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/app_bars.dart';
import 'admin_stadium_tab.dart';
import 'court_bookings_view.dart';
import 'court_settings_screen.dart';
import 'fixed_requests_admin_view.dart';
import '../modules/crm_screens.dart';
import '../modules/venue_modules.dart';
import '../widgets/design/design.dart';

/// The court's settings: "players can't see your court yet" in danger
/// until a price is set, otherwise a row with the price and hours.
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
    final c = context.colors;
    final t = context.text;
    final ready = !courtConnected(court) || courtIsReady(court);
    final price = (court['pricePerHour'] as num?)?.round();
    final summary = [
      if (price != null) tr('₪$price לשעה', '₪$price an hour'),
      '\u2066${court['openTime'] ?? '08:00'}–${court['closeTime'] ?? '23:00'}\u2069',
      slotLengthLabel((court['slotMinutes'] as int?) ?? (sportDefaults[sportOf(court)]!['defaultSlotMinutes'] as int)),
      tr('עד ${courtMaxPlayers(court)} שחקנים', 'up to ${courtMaxPlayers(court)} players'),
    ].join(' · ');
    return StadiumCard(
      semanticsId: ready ? 'court_settings_open' : 'court_setup_needed',
      onTap: () => _open(context),
      padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.card, vertical: AppSpace.s12),
      child: Row(children: [
        Icon(ready ? Icons.tune_rounded : Icons.warning_amber_rounded, size: AppSize.icon, color: ready ? c.textSecondary : c.danger),
        const SizedBox(width: AppSpace.s12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ready ? tr('הגדרות המגרש', 'Court settings') : tr('קבע מחיר ושעות פתיחה', 'Set the price and opening hours'),
            style: t.bodyStrong.copyWith(color: ready ? c.textPrimary : c.danger)),
          Text(ready ? summary : tr('השחקנים לא רואים את המגרש עד שתקבע מחיר', "Players can't see the court until you set a price"),
            style: t.label.tabular),
        ])),
        const SizedBox(width: AppSpace.s8),
        Icon(Icons.arrow_forward_ios_rounded, size: 14, color: c.textSecondary),
      ]),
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
      title: Text(name, textAlign: TextAlign.center),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        // A QR code scans only as dark on white, in both themes.
        Container(
          padding: const EdgeInsetsDirectional.all(AppSpace.s12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppRadius.md)),
          // The fixed box lets the dialog measure itself; the QR widget can't.
          child: SizedBox(width: 220, height: 220,
            child: QrImageView(data: link, size: 220, backgroundColor: Colors.white, padding: EdgeInsets.zero)),
        ),
        const SizedBox(height: AppSpace.s12),
        Text(tr('סורקים במצלמה ומגיעים ישר להזמנת המגרש. אפשר לצלם מסך ולהדפיס.',
            'Scan with the camera to book this court. Take a screenshot to print it.'),
          textAlign: TextAlign.center, style: ctx.text.label),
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
    return StadiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(tr('קישור להזמנה ישירה', 'Direct booking link'), style: context.text.bodyStrong),
      Text(tr('שלח לשחקנים, והם מגיעים ישר להזמנת המגרש', 'Send it to players and they land on this court'), style: context.text.label),
      const SizedBox(height: AppSpace.s12),
      Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
        CompactButton(leading: const BrandLogo(Brand.whatsapp, size: 20), label: tr('וואטסאפ', 'WhatsApp'), semanticsId: 'court_link_whatsapp',
          onPressed: () => sendWhatsApp(context, message)),
        CompactButton(icon: Icons.copy_rounded, label: tr('העתק', 'Copy'), semanticsId: 'court_link_copy', onPressed: () async {
          await Clipboard.setData(ClipboardData(text: link));
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('הקישור הועתק', 'Link copied'))));
          }
        }),
        Builder(builder: (button) => CompactButton(icon: Icons.share_outlined, label: tr('שתף', 'Share'), semanticsId: 'court_link_share', onPressed: () async {
          try {
            await SharePlus.instance.share(ShareParams(text: message, subject: name, sharePositionOrigin: shareOrigin(button)));
          } catch (_) {
            await Clipboard.setData(ClipboardData(text: link));
          }
        })),
        CompactButton(icon: Icons.qr_code_2_rounded, label: 'QR', semanticsId: 'court_link_qr', onPressed: () => _qr(context, link, name)),
      ]),
    ]));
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
        child: Text(text),
      );

  static const _tabs = ['today', 'schedule', 'requests', 'customers', 'more'];

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Scaffold(appBar: AdminAppBar(title: _title(tr('ניהול המגרש', 'My court'))), body: const SkeletonList());
    }
    final courts = allStadiums.where((s) => widget.stadiumIds.contains(s['id'])).toList();
    if (courts.isEmpty) {
      return Scaffold(
        appBar: AdminAppBar(title: _title(tr('ניהול המגרש', 'My court'))),
        body: EmptyState(
          icon: Icons.sports_tennis_rounded,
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

    // Not connected: players see no price here and can't book, so a missing
    // price is no problem and there's no booking link to send.
    final connected = courtConnected(court);
    final ready = !connected || courtIsReady(court);
    final setup = _CourtSetupBar(court: court, onSaved: () => loadCatalog().then((_) { if (mounted) setState(() {}); }));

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
        body = CourtBookingsView(key: ValueKey('today_$id'), court: court, onOpenRequests: () => setState(() => _tab = 'requests'),
          // They scroll away with the page, so the bookings get the screen.
          header: [if (ready) ...[
            if (!connected) ...[
              AppNotice(semanticsId: 'admin_not_connected', tone: StatusTone.info,
                text: tr('המגרש לא מחובר ל-STADIUM. השחקנים לא רואים מחירים ושעות ולא יכולים להזמין. לחיבור, פנה לבעל המערכת.',
                    "This court isn't connected to STADIUM. Players don't see prices or times and can't book. To connect it, contact the app owner.")),
              const SizedBox(height: AppSpace.item),
            ],
            setup, const SizedBox(height: AppSpace.item),
            if (connected) ...[_CourtLinkBar(court: court), const SizedBox(height: AppSpace.item)],
          ]]);
    }

    return Scaffold(
      appBar: AdminAppBar(title: _title((venue?['name'] as String?) ?? tr('ניהול המגרש', 'My court'))),
      body: Column(children: [
        if (courts.length > 1) _column(SizedBox(
          height: AppSize.touch,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: courts.length,
            separatorBuilder: (_, __) => const SizedBox(width: AppSpace.s8),
            itemBuilder: (_, i) => AppChip(
              label: courts[i]['name'] as String,
              icon: sportIcon(sportOf(courts[i])),
              selected: i == _courtIdx,
              onTap: () => setState(() => _courtIdx = i),
              semanticsId: 'admin_court_${courts[i]['id']}',
            ),
          ),
        )),
        // Until there's a price, on every tab; then on the first and the last.
        if (!ready || _tab == 'more') _column(Padding(padding: const EdgeInsetsDirectional.only(top: AppSpace.s8), child: setup)),
        Expanded(child: body),
      ]),
      bottomNavigationBar: AppBottomNav(
        items: [
          AppNavItem(0, 'admin_tab_today', Icons.event_note_outlined, tr('הזמנות', 'Bookings')),
          AppNavItem(1, 'admin_tab_schedule', Icons.calendar_month_outlined, tr('לוח שעות', 'Schedule')),
          AppNavItem(2, 'admin_tab_requests', Icons.event_repeat_outlined, tr('בקשות', 'Requests')),
          AppNavItem(3, 'admin_tab_customers', Icons.people_alt_outlined, tr('לקוחות', 'Customers')),
          AppNavItem(4, 'admin_tab_more', Icons.grid_view_outlined, tr('עוד', 'More')),
        ],
        current: _tabs.indexOf(_tab),
        onSelect: (i) => setState(() => _tab = _tabs[i]),
      ),
    );
  }

  Widget _column(Widget child) => PageColumn(
    child: Padding(padding: const EdgeInsetsDirectional.symmetric(horizontal: AppSpace.screen), child: child));
}
