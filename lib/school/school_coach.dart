import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_logic.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/admin_widgets.dart';
import '../widgets/app_bars.dart';
import '../widgets/design_widgets.dart';
import '../screens/player_shell.dart';
import 'school_admin.dart';
import 'school_attendance.dart';
import 'school_registrations.dart';
import 'school_parent.dart';

// ==================== KIDS SCHOOL: COACH ====================
// A coach signs in with the email the venue admin put on their coach card
// (verified, like court admins). They see only their groups: sign-ups to
// approve, attendance, and updates to the parents.

/// The coach's own cards (active), by the signed-in email.
Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> myCoachCards(String email) async {
  final snap = await schoolDb.collection('school_coaches')
      .where('email', isEqualTo: email.trim().toLowerCase())
      .where('active', isEqualTo: true)
      .limit(10)
      .get()
      .timeout(const Duration(seconds: 5));
  return snap.docs;
}

class CoachHomeScreen extends StatefulWidget {
  const CoachHomeScreen({super.key});
  @override State<CoachHomeScreen> createState() => _CoachHomeScreenState();
}

class _CoachHomeScreenState extends State<CoachHomeScreen> {
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _cards;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _groups;
  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>>? _pending;
  String _groupsKey = '';
  String _pendingKey = '';
  String? _venueId;

  @override
  void initState() {
    super.initState();
    final email = (FirebaseAuth.instance.currentUser?.email ?? '').toLowerCase();
    _cards = schoolDb.collection('school_coaches').where('email', isEqualTo: email).where('active', isEqualTo: true).snapshots();
    loadCatalog().then((_) { if (mounted) setState(() {}); });
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> _groupsOf(List<String> coachIds) {
    final key = coachIds.join(',');
    if (key != _groupsKey || _groups == null) {
      _groupsKey = key;
      _groups = schoolDb.collection('school_groups').where('coachId', whereIn: coachIds.take(10).toList()).snapshots();
    }
    return _groups!;
  }

  Stream<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _pendingOf(String venueId, List<String> groupIds) {
    final key = '$venueId|${groupIds.join(',')}';
    if (key != _pendingKey || _pending == null) {
      _pendingKey = key;
      _pending = mergeQueries([
        for (final g in groupIds)
          schoolDb.collection('school_registrations').where('venueId', isEqualTo: venueId).where('groupId', isEqualTo: g).where('status', isEqualTo: kRegPending),
      ]);
    }
    return _pending!;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bgColor,
      appBar: AdminAppBar(title: Semantics(identifier: 'coach_home_screen', container: true,
        child: Text(tr('המאמן', 'COACH'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)))),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _cards,
        builder: (context, cSnap) {
          if (cSnap.hasError) return appEmptyState(icon: Icons.error_outline, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!cSnap.hasData) return appLoading();
          final cards = cSnap.data!.docs;
          if (cards.isEmpty) {
            return appEmptyState(
              icon: Icons.sports_rounded,
              title: tr('אין לך כרגע קבוצות', 'No groups for you right now'),
              subtitle: tr('מנהל בית הספר צריך לסמן אותך כמאמן פעיל.', 'The school admin needs to mark you as an active coach.'),
              action: TextButton(
                onPressed: () => navigateTo(context, const PlayerShell()),
                child: Text(tr('לאפליקציה הרגילה', 'Go to the regular app'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w800)),
              ),
            );
          }
          final venueIds = {for (final c in cards) c.data()['venueId'] as String? ?? ''}.where((v) => v.isNotEmpty).toList();
          if (_venueId == null || !venueIds.contains(_venueId)) _venueId = venueIds.isEmpty ? null : venueIds.first;
          final myCards = cards.where((c) => c.data()['venueId'] == _venueId).toList();
          final name = (myCards.isNotEmpty ? myCards.first.data()['name'] as String? : null) ?? '';
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _groupsOf([for (final c in cards) c.id]),
            builder: (context, gSnap) {
              if (!gSnap.hasData) return appLoading();
              final mine = {for (final c in myCards) c.id};
              final groups = gSnap.data!.docs
                  .where((g) => g.data()['venueId'] == _venueId && mine.contains(g.data()['coachId']) && g.data()['active'] != false)
                  .toList()
                ..sort((a, b) => ((a.data()['startTime'] as String?) ?? '').compareTo((b.data()['startTime'] as String?) ?? ''));
              final ids = [for (final g in groups) g.id];
              final today = DateTime.now().weekday;
              final todays = groups.where((g) => ((g.data()['days'] as List?) ?? const []).contains(today)).toList();
              final venueId = _venueId!;
              return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: kAdminMaxWidth), child: ListView(
                padding: const EdgeInsets.all(spaceMd),
                children: [
                  Row(children: [
                    if (myCards.isNotEmpty) coachAvatar(myCards.first.data()['photoUrl'] as String?, name, size: 52),
                    const SizedBox(width: spaceSm),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('שלום $name', 'Hi $name'), style: TextStyle(color: textPrimary, fontSize: 20, fontWeight: FontWeight.w900)),
                      Text((venueById(venueId)?['name'] as String?) ?? '', style: TextStyle(color: textSecondary, fontSize: 13)),
                    ])),
                  ]),
                  if (venueIds.length > 1) ...[
                    const SizedBox(height: spaceSm),
                    Wrap(spacing: 8, children: [
                      for (final v in venueIds)
                        ChoiceChip(
                          selected: v == _venueId,
                          onSelected: (_) => setState(() => _venueId = v),
                          label: Text((venueById(v)?['name'] as String?) ?? v),
                          showCheckmark: false,
                          selectedColor: accentGreen,
                          backgroundColor: cardColor,
                          labelStyle: TextStyle(color: v == _venueId ? onAccent : textPrimary, fontWeight: FontWeight.w800),
                          side: BorderSide(color: v == _venueId ? accentGreen : borderColor),
                        ),
                    ]),
                  ],
                  const SizedBox(height: spaceLg),
                  if (todays.isNotEmpty) ...[
                    choiceLabel(tr('האימונים של היום', "Today's sessions")),
                    for (final g in todays)
                      Padding(
                        padding: const EdgeInsets.only(bottom: spaceXs),
                        child: schoolMenuTile(context,
                          id: 'coach_today_${g.id}',
                          icon: Icons.today_rounded,
                          title: '${groupTitle(g.data())} · ${g.data()['startTime'] ?? ''}',
                          subtitle: tr('${(g.data()['seatCount'] as num?) ?? 0} ילדים · לחץ לסימון נוכחות', '${(g.data()['seatCount'] as num?) ?? 0} kids · tap to mark attendance'),
                          onTap: () => navigateTo(context, SchoolAttendanceScreen(venueId: venueId, groupId: g.id, group: g.data())),
                        ),
                      ),
                    const SizedBox(height: spaceMd),
                  ],
                  StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
                    stream: _pendingOf(venueId, ids),
                    builder: (context, pSnap) {
                      final n = pSnap.data?.length ?? 0;
                      return schoolMenuTile(context,
                        id: 'coach_registrations_open',
                        icon: Icons.how_to_reg_rounded,
                        title: n > 0 ? tr('הרשמות · $n ממתינות לאישור', 'Sign-ups · $n to approve') : tr('הרשמות', 'Sign-ups'),
                        subtitle: tr('אישור, דחייה, ומקום למי שברשימת ההמתנה', 'Approve, reject, and places for the waitlist'),
                        onTap: () => navigateTo(context, SchoolRegistrationsScreen(venueId: venueId, coachGroupIds: ids)),
                      );
                    },
                  ),
                  const SizedBox(height: spaceSm),
                  schoolMenuTile(context,
                    id: 'coach_attendance_open',
                    icon: Icons.fact_check_rounded,
                    title: tr('נוכחות', 'Attendance'),
                    subtitle: tr('מי הגיע לאימון (לא חובה)', 'Who came (optional)'),
                    onTap: () => navigateTo(context, SchoolAttendanceGroupsScreen(venueId: venueId, coachGroupIds: ids)),
                  ),
                  const SizedBox(height: spaceSm),
                  schoolMenuTile(context,
                    id: 'coach_message_open',
                    icon: Icons.campaign_rounded,
                    title: tr('עדכון להורים', 'Update the parents'),
                    subtitle: tr('למשל "האימון מחר בוטל". נשלח במייל ובהתראה', 'e.g. "No training tomorrow". Sent by email and notification'),
                    onTap: () => navigateTo(context, SchoolMessageScreen(venueId: venueId, groupIds: ids)),
                  ),
                  const SizedBox(height: spaceLg),
                  choiceLabel(tr('הקבוצות שלי', 'My groups')),
                  if (groups.isEmpty)
                    Text(tr('עוד לא שויכו אליך קבוצות.', 'No groups assigned to you yet.'), style: TextStyle(color: textSecondary))
                  else
                    AdaptiveGrid(children: [
                      for (final g in groups)
                        Container(
                          padding: const EdgeInsets.all(spaceMd),
                          decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusXl), border: Border.all(color: borderColor)),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(groupTitle(g.data()), style: TextStyle(color: textPrimary, fontSize: 16, fontWeight: FontWeight.w900)),
                            Text(groupWhenLabel(g.data()), style: TextStyle(color: textSecondary, fontSize: 13)),
                            const SizedBox(height: 4),
                            Text(tr('${(g.data()['seatCount'] as num?) ?? 0} מתוך ${(g.data()['capacity'] as num?) ?? 0} ילדים',
                                '${(g.data()['seatCount'] as num?) ?? 0} of ${(g.data()['capacity'] as num?) ?? 0} kids'),
                              style: TextStyle(color: accentGreen, fontSize: 13, fontWeight: FontWeight.w800)),
                          ]),
                        ),
                    ]),
                  const SizedBox(height: spaceLg),
                  Center(child: Semantics(identifier: 'coach_player_app', button: true, container: true, child: TextButton.icon(
                    onPressed: () => navigateTo(context, const PlayerShell()),
                    icon: Icon(Icons.sports_soccer_rounded, color: textSecondary),
                    label: Text(tr('לאפליקציה הרגילה (הזמנת מגרשים)', 'Regular app (book courts)'), style: TextStyle(color: textSecondary)),
                  ))),
                ],
              )));
            },
          );
        },
      ),
    );
  }
}

// ---------------- updates to parents ----------------

/// The venue admin or a coach writes to a group's parents. The server sends
/// it (email, push, and the parents' in-app notifications).
class SchoolMessageScreen extends StatefulWidget {
  final String venueId;
  /// The coach's groups; null = all the venue's groups (venue admin).
  final List<String>? groupIds;
  const SchoolMessageScreen({super.key, required this.venueId, this.groupIds});
  @override State<SchoolMessageScreen> createState() => _SchoolMessageScreenState();
}

class _SchoolMessageScreenState extends State<SchoolMessageScreen> {
  final _text = TextEditingController();
  final Set<String> _to = {};
  bool _busy = false;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _groups;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _sent;

  @override
  void initState() {
    super.initState();
    _groups = schoolDb.collection('school_groups').where('venueId', isEqualTo: widget.venueId).snapshots();
    _sent = widget.groupIds == null
        ? schoolDb.collection('school_messages').where('venueId', isEqualTo: widget.venueId).snapshots()
        : schoolDb.collection('school_messages').where('authorUid', isEqualTo: currentUid).snapshots();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send(Map<String, Map<String, dynamic>> groups) async {
    final text = _text.text.trim();
    if (text.isEmpty || _to.isEmpty) return;
    final names = _to.map((g) => groupTitle(groups[g] ?? const {})).join(', ');
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: cardColor,
      title: Text(tr('לשלוח להורים?', 'Send to the parents?'), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w900)),
      content: Text('$names\n\n$text', style: TextStyle(color: textSecondary, height: 1.5)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'))),
        TextButton(onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('שלח', 'Send'), style: TextStyle(color: accentGreen, fontWeight: FontWeight.w900))),
      ],
    ));
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final user = FirebaseAuth.instance.currentUser!;
      final profile = (await schoolDb.collection('users').doc(user.uid).get()).data() ?? const {};
      final batch = schoolDb.batch();
      for (final g in _to) {
        batch.set(schoolDb.collection('school_messages').doc(), {
          'venueId': widget.venueId,
          'groupId': g,
          'authorUid': user.uid,
          'authorName': (profile['name'] as String?) ?? user.displayName ?? '',
          'text': text,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
      await batch.commit().timeout(const Duration(seconds: 15));
      if (!mounted) return;
      _text.clear();
      setState(() { _busy = false; _to.clear(); });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('נשלח להורים ✓', 'Sent to the parents ✓')), backgroundColor: accentGreen));
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      showAppError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final quick = [
      tr('האימון היום בוטל.', "Today's training is cancelled."),
      tr('האימון מחר בוטל.', "Tomorrow's training is cancelled."),
      tr('שינוי שעה: האימון הבא מתחיל ב-', 'Time change: the next session starts at '),
      tr('להביא בקבוק מים ונעלי כדורגל.', 'Bring a water bottle and football boots.'),
    ];
    return Scaffold(
      backgroundColor: bgColor,
      appBar: schoolAppBar(tr('עדכון להורים', 'Update the parents'), 'school_message_screen'),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _groups,
        builder: (context, gSnap) {
          if (!gSnap.hasData) return appLoading();
          final groups = {
            for (final g in gSnap.data!.docs)
              if (g.data()['active'] != false && (widget.groupIds == null || widget.groupIds!.contains(g.id))) g.id: g.data(),
          };
          if (groups.length == 1 && _to.isEmpty) _to.add(groups.keys.first);
          return Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: ListView(
            padding: const EdgeInsets.all(spaceMd),
            children: [
              choiceLabel(tr('לאיזו קבוצה?', 'Which group?')),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in groups.entries)
                  Semantics(identifier: 'school_message_group_${e.key}', button: true, selected: _to.contains(e.key), container: true, child: FilterChip(
                    selected: _to.contains(e.key),
                    onSelected: (v) => setState(() => v ? _to.add(e.key) : _to.remove(e.key)),
                    label: Text(groupTitle(e.value)),
                    showCheckmark: false,
                    selectedColor: accentGreen,
                    backgroundColor: cardColor,
                    labelStyle: TextStyle(color: _to.contains(e.key) ? onAccent : textPrimary, fontWeight: FontWeight.w800),
                    side: BorderSide(color: _to.contains(e.key) ? accentGreen : borderColor),
                  )),
              ]),
              const SizedBox(height: spaceLg),
              choiceLabel(tr('ההודעה', 'Message')),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final q in quick)
                  ActionChip(
                    onPressed: () => setState(() {
                      _text.text = q;
                      _text.selection = TextSelection.collapsed(offset: q.length);
                    }),
                    label: Text(q, style: TextStyle(color: textPrimary, fontSize: 12)),
                    backgroundColor: cardColor,
                    side: BorderSide(color: borderColor),
                  ),
              ]),
              const SizedBox(height: spaceSm),
              schoolMultiline(_text, tr('מה לכתוב להורים?', 'What should the parents know?'), 'school_message_text'),
              const SizedBox(height: 4),
              Text(tr('ההורים של הילדים הרשומים לקבוצה יקבלו את זה במייל, בהתראה ובאפליקציה.',
                  "Parents of the group's children get it by email, notification and in the app."),
                style: TextStyle(color: textSecondary, fontSize: 12)),
              const SizedBox(height: spaceMd),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _text,
                builder: (context, v, _) => appPrimaryButton(
                  label: _busy ? tr('שולח...', 'Sending...') : tr('שלח להורים', 'Send to the parents'),
                  icon: _busy ? null : Icons.send_rounded,
                  identifier: 'school_message_send',
                  onPressed: _busy || v.text.trim().isEmpty || _to.isEmpty || v.text.trim().length > 1000 ? null : () => _send(groups),
                ),
              ),
              const SizedBox(height: spaceXl),
              choiceLabel(tr('נשלחו לאחרונה', 'Sent recently')),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: _sent,
                builder: (context, sSnap) {
                  final list = (sSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]).toList()
                    ..sort((a, b) {
                      final ta = a.data()['createdAt'], tb = b.data()['createdAt'];
                      return (tb is Timestamp ? tb.millisecondsSinceEpoch : 1 << 52).compareTo(ta is Timestamp ? ta.millisecondsSinceEpoch : 1 << 52);
                    });
                  if (list.isEmpty) return Text(tr('עוד לא נשלחו עדכונים', 'No updates sent yet'), style: TextStyle(color: textSecondary));
                  return Column(children: [
                    for (final m in list.take(20))
                      Builder(builder: (_) {
                        final d = m.data();
                        final at = d['createdAt'] is Timestamp ? (d['createdAt'] as Timestamp).toDate() : null;
                        final sent = d['sentTo'] as num?;
                        return Container(
                          margin: const EdgeInsets.only(bottom: spaceXs),
                          padding: const EdgeInsets.all(spaceSm),
                          decoration: BoxDecoration(color: cardColor, borderRadius: BorderRadius.circular(radiusLg), border: Border.all(color: borderColor)),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text([
                              groupTitle(groups[d['groupId']] ?? const {}),
                              if (at != null) '${at.day}/${at.month} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
                              if (widget.groupIds == null && ((d['authorName'] as String?) ?? '').isNotEmpty) d['authorName'] as String,
                            ].join(' · '), style: TextStyle(color: textSecondary, fontSize: 12)),
                            const SizedBox(height: 4),
                            Text((d['text'] as String?) ?? '', style: TextStyle(color: textPrimary, fontSize: 14, height: 1.4)),
                            const SizedBox(height: 4),
                            Text(sent == null ? tr('בשליחה...', 'Sending...') : tr('נשלח ל-$sent הורים', 'Sent to $sent parents'),
                              style: TextStyle(color: sent == null ? textSecondary : accentGreen, fontSize: 12, fontWeight: FontWeight.w700)),
                          ]),
                        );
                      }),
                  ]);
                },
              ),
            ],
          )));
        },
      ),
    );
  }
}
