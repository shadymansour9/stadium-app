import 'package:flutter/material.dart';
import '../games/organize_game_screen.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/court_photos.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/booking_widgets.dart';
import '../widgets/court_info.dart';
import '../widgets/design/design.dart';

// ==================== A COURT THAT ISN'T CONNECTED ====================
// DESIGN.md 8 (Court that isn't connected). The venue's owner hasn't agreed
// to take bookings through the app, so this page only says where the court
// is: name, city, address and navigation, and that the court is arranged
// with the court itself. No price, free hours, booking, store or school.
// Players can organize their own game there.
class PlaceScreen extends StatefulWidget {
  final Map<String, dynamic> court;
  /// All courts of the venue.
  final List<Map<String, dynamic>> courts;
  const PlaceScreen({super.key, required this.court, this.courts = const []});

  @override
  State<PlaceScreen> createState() => _PlaceScreenState();
}

class _PlaceScreenState extends State<PlaceScreen> {
  late Map<String, dynamic> _court = widget.court;

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    final c = context.colors;
    final venue = venueForStadium('${_court['id']}');
    final courtName = '${_court['name'] ?? ''}';
    final venueName = venue == null ? '' : isHebrew ? '${venue['name'] ?? ''}' : '${venue['nameEn'] ?? venue['name'] ?? ''}';
    final name = venueName.isEmpty ? courtName : venueName;
    final address = courtAddress(_court);
    final thumb = courtPhotosAllowed(_court) ? courtThumb(_court) : null;
    final many = widget.courts.length > 1;
    return Scaffold(
      appBar: AppTopBar(
        title: tr('פרטי המגרש', 'Court details'),
        showBack: true,
        actions: [
          Builder(builder: (button) => CircleIconButton(
            icon: sharesLinks ? Icons.share_outlined : Icons.link_rounded,
            tooltip: sharesLinks ? tr('שתף את המגרש', 'Share court') : tr('העתק קישור למגרש', 'Copy court link'),
            semanticsId: 'place_share',
            onPressed: () => shareOrCopyLink(button, link: courtBookingLink('${_court['id']}'), title: name,
              copied: tr('הקישור למגרש הועתק', 'Court link copied')))),
        ],
      ),
      body: PageList(children: [
        LayoutBuilder(builder: (context, box) => ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: SizedBox(
            height: (box.maxWidth * 9 / 16).clamp(0.0, BookingLayout.maxCoverHeight),
            child: thumb == null ? const MiniPitch() : courtPhoto(thumb)),
        )),
        const SizedBox(height: AppSpace.s16),
        Semantics(identifier: 'place_screen', container: true, child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Text(name, style: t.h1, maxLines: 2, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: AppSpace.s8),
          StatusBadge(label: notConnectedTag, tone: StatusTone.neutral),
        ])),
        const SizedBox(height: AppSpace.s4),
        Text([
          if (!many && courtName.isNotEmpty && courtName != name) courtName,
          if (venue != null) cityLabel(venueCityKey(venue)),
          sportLabel(sportOf(_court)),
        ].join(' · '), style: t.label),
        if (address.isNotEmpty) ...[
          const SizedBox(height: AppSpace.s4),
          Semantics(identifier: 'place_address', container: true, child: Row(children: [
            Icon(Icons.place_outlined, size: 16, color: c.textSecondary),
            const SizedBox(width: AppSpace.s4),
            Expanded(child: Text(address, style: t.label, maxLines: 2, overflow: TextOverflow.ellipsis)),
          ])),
        ],
        if (many) ...[
          const SizedBox(height: AppSpace.s16),
          Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
            for (final o in widget.courts)
              AppChip(label: '${o['name'] ?? ''}', icon: sportIcon(sportOf(o)), selected: o['id'] == _court['id'],
                semanticsId: 'stadium_card_${o['id']}', onTap: () => setState(() => _court = o)),
          ]),
        ],
        const SizedBox(height: AppSpace.s24),
        AppNotice(semanticsId: 'not_connected_note', tone: StatusTone.info, text: notConnectedNote),
        if (courtHasLocation(_court)) ...[
          const SizedBox(height: AppSpace.s16),
          navigateButtons(context, _court),
        ],
        const SizedBox(height: AppSpace.section),
        Text(tr('כבר סגרת את המגרש?', 'Already have the court?'), style: t.h2),
        const SizedBox(height: AppSpace.s4),
        Text(tr('ארגן כאן משחק: קישור לחברים, אישורי הגעה וחלוקה לקבוצות.',
            'Organize a game here: a link for your friends, who is coming, and the teams.'),
          style: t.body.copyWith(color: c.textSecondary)),
        const SizedBox(height: AppSpace.s16),
        ButtonWidth(child: PrimaryButton(label: tr('ארגן משחק', 'Organize a game'), semanticsId: 'place_organize',
          onPressed: () => openOrganizeGame(context, court: _court))),
        const SizedBox(height: AppSpace.section),
        RowGroup(children: [
          AppRow(semanticsId: 'place_owner_contact', icon: Icons.storefront_outlined,
            title: tr('בעל המגרש? צרו קשר', 'Own this court? Contact us'),
            subtitle: '\u2066$kOwnerContactEmail\u2069',
            onTap: () => mailAboutCourt(context, [name, if (courtName.isNotEmpty && courtName != name) courtName].join(' · '))),
        ]),
      ]),
    );
  }
}
