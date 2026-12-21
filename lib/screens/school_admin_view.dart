import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:share_plus/share_plus.dart';
import '../school/school_logic.dart';
import '../services/contact_share.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../school/school_admin.dart';
import '../school/school_attendance.dart';
import '../school/school_coach.dart';
import '../school/school_registrations.dart';
import '../school/school_summary.dart';
import '../widgets/design/design.dart';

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
    void open(Widget page) => navigateTo(context, page);
    return PageList(maxWidth: AppSize.wide, top: AppSpace.s16, children: [
      schoolSwitch('school_on_off', true, (v) async {
        if (await setSchoolOn(context, venueId, v)) onChanged();
      }, tr('בית הספר פעיל', 'The school is on'), tr('ההורים רואים אותו ויכולים להירשם', 'Parents can see it and sign up')),
      const SizedBox(height: AppSpace.s24),
      StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: FirebaseFirestore.instance.collection('school_registrations')
            .where('venueId', isEqualTo: venueId).where('status', isEqualTo: kRegPending).snapshots(),
        builder: (context, snap) {
          final n = snap.data?.size ?? 0;
          return RowGroup(children: [
            AppRow(semanticsId: 'school_registrations_open', icon: Icons.how_to_reg_outlined,
              title: tr('הרשמות', 'Sign-ups'),
              subtitle: tr('אישור, רשימת המתנה, העברה בין קבוצות', 'Approve, waitlist, move between groups'),
              trailing: n == 0 ? null : StatusBadge(label: tr('$n ממתינות', '$n waiting'), tone: StatusTone.warning),
              onTap: () => open(SchoolRegistrationsScreen(venueId: venueId))),
            AppRow(semanticsId: 'school_attendance_open', icon: Icons.fact_check_outlined,
              title: tr('נוכחות', 'Attendance'),
              subtitle: tr('מי הגיע לאימון (לא חובה). בכרטיסייה יורד אימון.', 'Who came (optional). Punch cards go down.'),
              onTap: () => open(SchoolAttendanceGroupsScreen(venueId: venueId))),
            AppRow(semanticsId: 'school_message_open', icon: Icons.campaign_outlined,
              title: tr('עדכון להורים', 'Update the parents'),
              subtitle: tr('הודעה לקבוצה במייל ובהתראה', 'A message to a group by email and notification'),
              onTap: () => open(SchoolMessageScreen(venueId: venueId))),
            AppRow(semanticsId: 'school_summary_open', icon: Icons.insights_outlined,
              title: tr('סיכום', 'Summary'),
              subtitle: tr('רשומים, ממתינים, מי לא שילם, נוכחות לפי קבוצה', 'Signed up, waiting, who owes, attendance by group'),
              onTap: () => open(SchoolSummaryScreen(venueId: venueId))),
          ]);
        },
      ),
      const SizedBox(height: AppSpace.s24),
      FieldLabel(tr('הגדרות בית הספר', 'School setup')),
      RowGroup(children: [
        AppRow(semanticsId: 'school_groups_open', icon: Icons.groups_outlined,
          title: tr('קבוצות', 'Groups'),
          subtitle: tr('שנתון, מאמן, ימים, שעות ומספר מקומות', 'Birth years, coach, days, times and places'),
          onTap: () => open(SchoolGroupsScreen(venueId: venueId, defaultCourtId: court['id'] as String))),
        AppRow(semanticsId: 'school_coaches_open', icon: Icons.sports_outlined,
          title: tr('מאמנים', 'Coaches'),
          subtitle: tr('תמונה, טלפון, כמה מילים, וכניסה לאפליקציה', 'Photo, phone, a few words, and an app login'),
          onTap: () => open(SchoolCoachesScreen(venueId: venueId))),
        AppRow(semanticsId: 'school_plans_open', icon: Icons.card_membership_outlined,
          title: tr('מנויים ומחירים', 'Plans & prices'),
          subtitle: tr('חודשי, עונתי או כרטיסייה', 'Monthly, season or punch card'),
          onTap: () => open(SchoolPlansScreen(venueId: venueId))),
      ]),
      const SizedBox(height: AppSpace.section),
      SectionHeader(
        title: tr('קישור הרשמה להורים', 'Parents sign-up link'),
        subtitle: tr('שלח את הקישור בקבוצות הוואטסאפ של ההורים. ההורה לוחץ ומגיע ישר לקבוצות האימון ולהרשמה.',
            "Send this link to the parents' WhatsApp groups. A parent taps it and lands right on the groups and sign-up."),
      ),
      const SizedBox(height: AppSpace.item),
      StadiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SelectableText(link, textDirection: TextDirection.ltr, style: context.text.label),
        const SizedBox(height: AppSpace.s12),
        BrandButton(
          brand: Brand.whatsapp,
          semanticsId: 'school_link_whatsapp',
          label: tr('שלח בוואטסאפ', 'Send on WhatsApp'),
          onPressed: () => sendWhatsApp(context, message),
        ),
        const SizedBox(height: AppSpace.s8),
        Row(children: [
          Expanded(child: CompactButton(semanticsId: 'school_link_copy', icon: Icons.link_rounded, label: tr('העתק קישור', 'Copy link'), onPressed: () async {
            await Clipboard.setData(ClipboardData(text: link));
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('הקישור הועתק', 'Link copied'))));
            }
          })),
          const SizedBox(width: AppSpace.s8),
          Expanded(child: Builder(builder: (button) => CompactButton(semanticsId: 'school_link_share', icon: Icons.share_outlined, label: tr('שתף', 'Share'), onPressed: () async {
            try {
              await SharePlus.instance.share(ShareParams(text: message, subject: venueName, sharePositionOrigin: shareOrigin(button)));
            } catch (_) {
              await Clipboard.setData(ClipboardData(text: message));
            }
          }))),
        ]),
      ])),
    ]);
  }
}
