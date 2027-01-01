import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'school_logic.dart';
import '../theme/colors.dart';
import '../services/catalog.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/navigation.dart';
import '../widgets/adaptive_grid.dart';
import '../widgets/app_bars.dart';
import '../screens/player_shell.dart';
import 'school_admin.dart';
import 'school_attendance.dart';
import 'school_registrations.dart';
import 'school_parent.dart';
import '../widgets/design/design.dart';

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
      appBar: AdminAppBar(title: Semantics(identifier: 'coach_home_screen', container: true,
        child: Text(tr('המאמן', 'Coach')))),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _cards,
        builder: (context, cSnap) {
          if (cSnap.hasError) return EmptyState(icon: Icons.error_outline_rounded, title: tr('שגיאה בטעינה', "Couldn't load"));
          if (!cSnap.hasData) return const SkeletonList();
          final cards = cSnap.data!.docs;
          if (cards.isEmpty) {
            return EmptyState(
              icon: Icons.sports_outlined,
              title: tr('אין לך כרגע קבוצות', 'No groups for you right now'),
              subtitle: tr('מנהל בית הספר צריך לסמן אותך כמאמן פעיל.', 'The school admin needs to mark you as an active coach.'),
              action: GhostButton(label: tr('לאפליקציה הרגילה', 'Go to the regular app'), onPressed: () => navigateTo(context, const PlayerShell())),
            );
          }
          final venueIds = {for (final c in cards) c.data()['venueId'] as String? ?? ''}.where((v) => v.isNotEmpty).toList();
          if (_venueId == null || !venueIds.contains(_venueId)) _venueId = venueIds.isEmpty ? null : venueIds.first;
          final myCards = cards.where((c) => c.data()['venueId'] == _venueId).toList();
          final name = (myCards.isNotEmpty ? myCards.first.data()['name'] as String? : null) ?? '';
          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: _groupsOf([for (final c in cards) c.id]),
            builder: (context, gSnap) {
              if (!gSnap.hasData) return const SkeletonList();
              final mine = {for (final c in myCards) c.id};
              final groups = gSnap.data!.docs
                  .where((g) => g.data()['venueId'] == _venueId && mine.contains(g.data()['coachId']) && g.data()['active'] != false)
                  .toList()
                ..sort((a, b) => ((a.data()['startTime'] as String?) ?? '').compareTo((b.data()['startTime'] as String?) ?? ''));
              final ids = [for (final g in groups) g.id];
              final today = DateTime.now().weekday;
              final todays = groups.where((g) => ((g.data()['days'] as List?) ?? const []).contains(today)).toList();
              final venueId = _venueId!;
              return PageList(maxWidth: AppSize.wide, top: AppSpace.s16, children: [
                  Row(children: [
                    if (myCards.isNotEmpty) coachAvatar(myCards.first.data()['photoUrl'] as String?, name, size: 52),
                    const SizedBox(width: AppSpace.s12),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('שלום $name', 'Hi $name'), style: uiText.h1),
                      Text((venueById(venueId)?['name'] as String?) ?? '', style: uiText.label),
                    ])),
                  ]),
                  if (venueIds.length > 1) ...[
                    const SizedBox(height: AppSpace.s12),
                    Wrap(spacing: 8, children: [
                      for (final v in venueIds)
                        AppChip(label: (venueById(v)?['name'] as String?) ?? v, selected: v == _venueId, onTap: () => setState(() => _venueId = v)),
                    ]),
                  ],
                  const SizedBox(height: AppSpace.s24),
                  if (todays.isNotEmpty) ...[
                    FieldLabel(tr('האימונים של היום', "Today's sessions")),
                    for (final g in todays)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s8),
                        child: schoolMenuTile(context,
                          id: 'coach_today_${g.id}',
                          icon: Icons.today_outlined,
                          title: '${groupTitle(g.data())} · ${g.data()['startTime'] ?? ''}',
                          subtitle: tr('${(g.data()['seatCount'] as num?) ?? 0} ילדים · לחץ לסימון נוכחות', '${(g.data()['seatCount'] as num?) ?? 0} kids · tap to mark attendance'),
                          onTap: () => navigateTo(context, SchoolAttendanceScreen(venueId: venueId, groupId: g.id, group: g.data())),
                        ),
                      ),
                    const SizedBox(height: AppSpace.s16),
                  ],
                  StreamBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
                    stream: _pendingOf(venueId, ids),
                    builder: (context, pSnap) {
                      final n = pSnap.data?.length ?? 0;
                      return RowGroup(children: [
                        AppRow(
                          semanticsId: 'coach_registrations_open',
                          icon: Icons.how_to_reg_outlined,
                          title: tr('הרשמות', 'Sign-ups'),
                          subtitle: n > 0 ? tr('$n ממתינות לאישור', '$n to approve') : tr('אישור, דחייה, ומקום למי שברשימת ההמתנה', 'Approve, reject, and places for the waitlist'),
                          onTap: () => navigateTo(context, SchoolRegistrationsScreen(venueId: venueId, coachGroupIds: ids)),
                        ),
                        AppRow(
                          semanticsId: 'coach_attendance_open',
                          icon: Icons.fact_check_outlined,
                          title: tr('נוכחות', 'Attendance'),
                          subtitle: tr('מי הגיע לאימון (לא חובה)', 'Who came (optional)'),
                          onTap: () => navigateTo(context, SchoolAttendanceGroupsScreen(venueId: venueId, coachGroupIds: ids)),
                        ),
                        AppRow(
                          semanticsId: 'coach_message_open',
                          icon: Icons.campaign_outlined,
                          title: tr('עדכון להורים', 'Update the parents'),
                          subtitle: tr('למשל "האימון מחר בוטל". נשלח במייל ובהתראה', 'e.g. "No training tomorrow". Sent by email and notification'),
                          onTap: () => navigateTo(context, SchoolMessageScreen(venueId: venueId, groupIds: ids)),
                        ),
                      ]);
                    },
                  ),
                  const SizedBox(height: AppSpace.s24),
                  FieldLabel(tr('הקבוצות שלי', 'My groups')),
                  if (groups.isEmpty)
                    Text(tr('עוד לא שויכו אליך קבוצות.', 'No groups assigned to you yet.'), style: uiText.body.copyWith(color: textSecondary))
                  else
                    AdaptiveGrid(children: [
                      for (final g in groups)
                        StadiumCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(groupTitle(g.data()), style: uiText.bodyStrong),
                            Text(groupWhenLabel(g.data()), style: uiText.label),
                            const SizedBox(height: AppSpace.s4),
                            Text(tr('${(g.data()['seatCount'] as num?) ?? 0} מתוך ${(g.data()['capacity'] as num?) ?? 0} ילדים',
                                '${(g.data()['seatCount'] as num?) ?? 0} of ${(g.data()['capacity'] as num?) ?? 0} kids'),
                              style: uiText.label),
                          ])),
                    ]),
                  const SizedBox(height: AppSpace.s24),
                  Center(child: GhostButton(semanticsId: 'coach_player_app', label: tr('לאפליקציה הרגילה (משחק עם החברים)', 'Regular app (games with friends)'), icon: Icons.sports_soccer_rounded, onPressed: () => navigateTo(context, const PlayerShell()))),
                ]);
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
      title: Text(tr('לשלוח להורים?', 'Send to the parents?')),
      content: Text('$names\n\n$text'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('ביטול', 'Cancel'))),
        TextButton(onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('שלח', 'Send'))),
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('נשלח להורים', 'Sent to the parents'))));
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
      appBar: schoolAppBar(tr('עדכון להורים', 'Update the parents'), 'school_message_screen', maxWidth: 640),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _groups,
        builder: (context, gSnap) {
          if (!gSnap.hasData) return const SkeletonList();
          final groups = {
            for (final g in gSnap.data!.docs)
              if (g.data()['active'] != false && (widget.groupIds == null || widget.groupIds!.contains(g.id))) g.id: g.data(),
          };
          if (groups.length == 1 && _to.isEmpty) _to.add(groups.keys.first);
          return PageList(maxWidth: 640, top: AppSpace.s16, children: [
              FieldLabel(tr('לאיזו קבוצה?', 'Which group?')),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final e in groups.entries)
                  AppChip(semanticsId: 'school_message_group_${e.key}', label: groupTitle(e.value), selected: _to.contains(e.key), onTap: () => setState(() => !_to.contains(e.key) ? _to.add(e.key) : _to.remove(e.key))),
              ]),
              const SizedBox(height: AppSpace.s24),
              FieldLabel(tr('ההודעה', 'Message')),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final q in quick)
                  AppChip(label: q, onTap: () => setState(() {
                      _text.text = q;
                      _text.selection = TextSelection.collapsed(offset: q.length);
                    })),
              ]),
              const SizedBox(height: AppSpace.s12),
              schoolMultiline(_text, tr('מה לכתוב להורים?', 'What should the parents know?'), 'school_message_text'),
              const SizedBox(height: AppSpace.s4),
              Text(tr('ההורים של הילדים הרשומים לקבוצה יקבלו את זה במייל, בהתראה ובאפליקציה.',
                  "Parents of the group's children get it by email, notification and in the app."),
                style: uiText.label),
              const SizedBox(height: AppSpace.s16),
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: _text,
                builder: (context, v, _) => PrimaryButton(label: tr('שלח להורים', 'Send to the parents'), icon: Icons.send_rounded, loading: _busy, semanticsId: 'school_message_send', onPressed: v.text.trim().isEmpty || _to.isEmpty || v.text.trim().length > 1000 ? null : () => _send(groups)),
              ),
              const SizedBox(height: AppSpace.s32),
              FieldLabel(tr('נשלחו לאחרונה', 'Sent recently')),
              StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: _sent,
                builder: (context, sSnap) {
                  final list = (sSnap.data?.docs ?? const <QueryDocumentSnapshot<Map<String, dynamic>>>[]).toList()
                    ..sort((a, b) {
                      final ta = a.data()['createdAt'], tb = b.data()['createdAt'];
                      return (tb is Timestamp ? tb.millisecondsSinceEpoch : 1 << 52).compareTo(ta is Timestamp ? ta.millisecondsSinceEpoch : 1 << 52);
                    });
                  if (list.isEmpty) return Text(tr('עוד לא נשלחו עדכונים', 'No updates sent yet'), style: uiText.body.copyWith(color: textSecondary));
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    for (final m in list.take(20))
                      Builder(builder: (_) {
                        final d = m.data();
                        final at = d['createdAt'] is Timestamp ? (d['createdAt'] as Timestamp).toDate() : null;
                        final sent = d['sentTo'] as num?;
                        return Padding(padding: const EdgeInsetsDirectional.only(bottom: AppSpace.s8), child: StadiumCard(padding: const EdgeInsetsDirectional.all(AppSpace.s12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text([
                              groupTitle(groups[d['groupId']] ?? const {}),
                              if (at != null) '${at.day}/${at.month} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}',
                              if (widget.groupIds == null && ((d['authorName'] as String?) ?? '').isNotEmpty) d['authorName'] as String,
                            ].join(' · '), style: uiText.label),
                            const SizedBox(height: AppSpace.s4),
                            Text((d['text'] as String?) ?? '', style: uiText.body),
                            const SizedBox(height: AppSpace.s4),
                            Text(sent == null ? tr('בשליחה...', 'Sending...') : tr('נשלח ל-$sent הורים', 'Sent to $sent parents'),
                              style: uiText.label.copyWith(color: sent == null ? textSecondary : accentGreen)),
                          ])));
                      }),
                  ]);
                },
              ),
            ]);
        },
      ),
    );
  }
}
