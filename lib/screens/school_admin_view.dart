import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:share_plus/share_plus.dart';
import '../school/school_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/contact_share.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/admin_widgets.dart';
import '../school/school_admin.dart';
import '../school/school_attendance.dart';
import '../school/school_coach.dart';
import '../school/school_registrations.dart';
import '../school/school_summary.dart';

/// "School": the parents' sign-up link to send, and the training groups.
class SchoolAdminView extends StatelessWidget {
  final Map<String, dynamic> court;
  final Map<String, dynamic> venue;
  final VoidCallback onChanged;
  const SchoolAdminView({super.key, required this.court, required this.venue, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final venueName = (venue['name'] as String?) ?? '';
    final link = schoolSignupLink(venue['id'] as String);
    final message = tr('ההרשמה לבית הספר של $venueName פתוחה! ⚽\nלפרטים ולהרשמה: $link',
        'Sign-up for the $venueName school is open! ⚽\nDetails and sign-up: $link');
    final venueId = venue['id'] as String;
    return ListView(padding: const EdgeInsets.all(spaceMd), children: [
      schoolSwitch('school_on_off', true, (v) async {
        if (await setSchoolOn(context, venueId, v)) onChanged();
      }, tr('בית הספר פעיל', 'The school is on'), tr('ההורים רואים אותו ויכולים להירשם', 'Parents can see it and sign up')),
      const SizedBox(height: spaceMd),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('school_registrations')
            .where('venueId', isEqualTo: venueId).where('status', isEqualTo: kRegPending).snapshots(),
        builder: (context, snap) {
          final n = snap.data?.size ?? 0;
          return schoolMenuTile(context, id: 'school_registrations_open', icon: Icons.how_to_reg_rounded,
            title: n > 0 ? tr('הרשמות · $n ממתינות לאישור', 'Sign-ups · $n to approve') : tr('הרשמות', 'Sign-ups'),
            subtitle: tr('אישור, רשימת המתנה, העברה בין קבוצות', 'Approve, waitlist, move between groups'),
            onTap: () => navigateTo(context, SchoolRegistrationsScreen(venueId: venueId)));
        },
      ),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_summary_open', icon: Icons.insights_rounded,
        title: tr('סיכום', 'Summary'),
        subtitle: tr('רשומים, ממתינים, מי לא שילם, נוכחות לפי קבוצה', 'Signed up, waiting, who owes, attendance by group'),
        onTap: () => navigateTo(context, SchoolSummaryScreen(venueId: venueId))),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_attendance_open', icon: Icons.fact_check_rounded,
        title: tr('נוכחות', 'Attendance'),
        subtitle: tr('מי הגיע לאימון (לא חובה). בכרטיסייה יורד אימון.', 'Who came (optional). Punch cards go down.'),
        onTap: () => navigateTo(context, SchoolAttendanceGroupsScreen(venueId: venueId))),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_message_open', icon: Icons.campaign_rounded,
        title: tr('עדכון להורים', 'Update the parents'),
        subtitle: tr('הודעה לקבוצה במייל ובהתראה', 'A message to a group by email and notification'),
        onTap: () => navigateTo(context, SchoolMessageScreen(venueId: venueId))),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_coaches_open', icon: Icons.sports_rounded,
        title: tr('מאמנים', 'Coaches'),
        subtitle: tr('תמונה, טלפון, כמה מילים, וכניסה לאפליקציה', 'Photo, phone, a few words, and an app login'),
        onTap: () => navigateTo(context, SchoolCoachesScreen(venueId: venueId))),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_plans_open', icon: Icons.card_membership_rounded,
        title: tr('מנויים ומחירים', 'Plans & prices'),
        subtitle: tr('חודשי, עונתי או כרטיסייה', 'Monthly, season or punch card'),
        onTap: () => navigateTo(context, SchoolPlansScreen(venueId: venueId))),
      const SizedBox(height: spaceSm),
      schoolMenuTile(context, id: 'school_groups_open', icon: Icons.groups_rounded,
        title: tr('קבוצות', 'Groups'),
        subtitle: tr('שנתון, מאמן, ימים, שעות ומספר מקומות', 'Birth years, coach, days, times and places'),
        onTap: () => navigateTo(context, SchoolGroupsScreen(venueId: venueId, defaultCourtId: court['id'] as String))),
      const SizedBox(height: spaceMd),
      Container(
        padding: const EdgeInsets.all(spaceMd),
        decoration: BoxDecoration(
          color: colorInfo.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(radiusXl),
          border: Border.all(color: colorInfo.withValues(alpha: 0.35)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.campaign_outlined, color: colorInfo, size: 28),
            const SizedBox(width: spaceSm),
            Expanded(child: Text(tr('קישור הרשמה להורים', 'Parents sign-up link'),
              style: TextStyle(color: textPrimary, fontSize: 17, fontWeight: FontWeight.w900))),
          ]),
          const SizedBox(height: spaceXs),
          Text(tr('שלח את הקישור בקבוצות הוואטסאפ של ההורים. ההורה לוחץ ומגיע ישר לקבוצות האימון ולהרשמה.',
              "Send this link to the parents' WhatsApp groups. A parent taps it and lands right on the groups and sign-up."),
            style: TextStyle(color: textSecondary, fontSize: 13, height: 1.4)),
          const SizedBox(height: spaceSm),
          Container(
            padding: const EdgeInsets.all(spaceSm),
            decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusMd), border: Border.all(color: borderColor)),
            child: SelectableText(link, textDirection: TextDirection.ltr, style: TextStyle(color: textPrimary, fontSize: 12)),
          ),
          const SizedBox(height: spaceSm),
          Semantics(
            identifier: 'school_link_whatsapp',
            button: true,
            container: true,
            child: ElevatedButton.icon(
              onPressed: () => sendWhatsApp(context, message),
              icon: const Icon(Icons.chat),
              label: Text(tr('שלח בוואטסאפ', 'Send on WhatsApp'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF25D366),
                foregroundColor: Colors.white, iconColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
              ),
            ),
          ),
          const SizedBox(height: spaceXs),
          Row(children: [
            Expanded(child: adminActionButton('school_link_copy', Icons.link, tr('העתק קישור', 'Copy link'), colorInfo, () async {
              await Clipboard.setData(ClipboardData(text: link));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('הקישור הועתק', 'Link copied')), backgroundColor: accentGreen));
              }
            })),
            const SizedBox(width: spaceXs),
            Expanded(child: adminActionButton('school_link_share', Icons.share_outlined, tr('שתף', 'Share'), colorInfo, () async {
              try {
                await SharePlus.instance.share(ShareParams(text: message, subject: venueName));
              } catch (_) {
                await Clipboard.setData(ClipboardData(text: message));
              }
            })),
          ]),
        ]),
      ),
      const SizedBox(height: spaceMd),
    ]);
  }
}
