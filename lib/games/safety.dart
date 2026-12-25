import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../home/match_open.dart' show confirmAction;
import '../services/errors.dart';
import '../services/lang.dart';
import '../widgets/design/design.dart';

// ==================== REPORT AND BLOCK ====================
// On any player (the player sheet in the match room, a request card):
// "דווח" (a reason and a few words) goes to the app's owner ("דיווחים"),
// "חסום" stops them asking to join your games and hides their requests and
// open games from you. Both are the player's own writes (reports,
// users/{uid}/blocks), checked by the rules; the player never learns who.
// Profile lists the players you blocked, to let them back.

/// The reasons, as the rules and the server (open_logic.js REASONS) know them.
const kReportReasons = ['abuse', 'no_show', 'fake', 'spam', 'other'];
const int kReportTextMax = 500;
const int kReportOtherMin = 3;

String reportReasonLabel(String reason) => switch (reason) {
  'abuse' => tr('התנהגות פוגענית', 'Abusive behavior'),
  'no_show' => tr('לא הגיע', "Didn't show up"),
  'fake' => tr('פרופיל מזויף', 'Fake profile'),
  'spam' => tr('ספאם', 'Spam'),
  _ => tr('אחר', 'Other'),
};

/// A known reason, at most 500 characters, and a few words when it's "other".
bool reportOk(String? reason, String text) {
  if (reason == null || !kReportReasons.contains(reason)) return false;
  final n = text.trim().length;
  return n <= kReportTextMax && (reason != 'other' || n >= kReportOtherMin);
}

String _cut(String s, int max) {
  final t = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length <= max ? t : t.substring(0, max);
}

/// The report as it's saved (createdAt is the server's time, added on write).
Map<String, dynamic> reportFields({required String reporterId, String reporterName = '', required String targetUid,
    String targetName = '', required String reason, String text = '', required String where, String bookingId = ''}) => {
  'reporterId': reporterId,
  if (reporterName.trim().isNotEmpty) 'reporterName': _cut(reporterName, 40),
  'targetUid': targetUid,
  if (targetName.trim().isNotEmpty) 'targetName': _cut(targetName, 40),
  'reason': reason,
  'text': text.trim().length > kReportTextMax ? text.trim().substring(0, kReportTextMax) : text.trim(),
  'where': where,
  if (bookingId.isNotEmpty) 'bookingId': bookingId,
  'status': 'open',
};

/// Firestore and sign-in; the design preview and the tests replace it.
class SafetyBackend {
  const SafetyBackend();
  String get uid => FirebaseAuth.instance.currentUser?.uid ?? '';
  bool get member => !(FirebaseAuth.instance.currentUser?.isAnonymous ?? true);
  String get myName => FirebaseAuth.instance.currentUser?.displayName ?? '';

  /// [where]: 'player' (the player sheet) or 'request' (a request card).
  Future<void> report({required String targetUid, required String targetName, required String reason, required String text,
      required String where, String bookingId = ''}) =>
    FirebaseFirestore.instance.collection('reports').add({
      ...reportFields(reporterId: uid, reporterName: myName, targetUid: targetUid, targetName: targetName,
        reason: reason, text: text, where: where, bookingId: bookingId),
      'createdAt': FieldValue.serverTimestamp(),
    });

  Future<void> block(String other, String name) => FirebaseFirestore.instance
      .collection('users').doc(uid).collection('blocks').doc(other)
      .set({'name': _cut(name, 40), 'at': FieldValue.serverTimestamp()});

  Future<void> unblock(String other) =>
      FirebaseFirestore.instance.collection('users').doc(uid).collection('blocks').doc(other).delete();

  /// The players you blocked: uid -> name.
  Stream<Map<String, String>> blocked() => !member ? Stream.value(const {}) : FirebaseFirestore.instance
      .collection('users').doc(uid).collection('blocks').snapshots()
      .map((s) => {for (final d in s.docs) d.id: '${d.data()['name'] ?? ''}'});
}

String _first(String name) {
  final n = name.trim().split(RegExp(r'\s+')).first;
  return n.isEmpty ? tr('השחקן', 'this player') : n;
}

void _say(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));

/// "דווח": the form, then a thank-you. True once it's sent.
Future<bool> reportPlayer(BuildContext context, SafetyBackend api, {required String uid, required String name,
    required String where, String bookingId = ''}) async {
  final sent = await showDialog<bool>(context: context,
    builder: (_) => ReportForm(api: api, uid: uid, name: name, where: where, bookingId: bookingId));
  if (sent == true && context.mounted) {
    _say(context, tr('הדיווח נשלח. נבדוק אותו, ו${_first(name)} לא יידע מי דיווח.',
        "Report sent. We'll look into it, and ${_first(name)} won't know who reported."));
  }
  return sent == true;
}

/// "חסום", asked first ([also]: what else happens, e.g. the request is
/// declined). True once they're blocked.
Future<bool> blockPlayer(BuildContext context, SafetyBackend api, {required String uid, required String name, String? also}) async {
  final first = _first(name);
  final ok = await confirmAction(context, semanticsId: 'block_confirm',
    title: tr('לחסום את $first?', 'Block $first?'),
    text: [
      tr('$first לא יוכל לבקש להצטרף למשחקים שלך, ולא תראה את הבקשות ואת המשחקים הפתוחים שלו. הוא לא יקבל על כך הודעה.',
          "$first won't be able to ask to join your games, and you won't see their requests or open games. They won't be told."),
      if (also != null) also,
      tr('אפשר לבטל את החסימה בפרופיל.', 'You can unblock them in your profile.'),
    ].join('\n\n'),
    yes: tr('חסום', 'Block'));
  if (!ok || !context.mounted) return false;
  try {
    await api.block(uid, name);
  } catch (e) {
    if (context.mounted) showAppError(context, e);
    return false;
  }
  if (context.mounted) _say(context, tr('$first נחסם', '$first is blocked'));
  return true;
}

Future<void> unblockPlayer(BuildContext context, SafetyBackend api, {required String uid, required String name}) async {
  try {
    await api.unblock(uid);
    if (context.mounted) _say(context, tr('החסימה של ${_first(name)} בוטלה', '${_first(name)} is unblocked'));
  } catch (e) {
    if (context.mounted) showAppError(context, e);
  }
}

/// A reason (one of five) and a few words; "other" needs the words.
class ReportForm extends StatefulWidget {
  final SafetyBackend api;
  final String uid, name, where, bookingId;
  const ReportForm({super.key, required this.api, required this.uid, required this.name, required this.where, this.bookingId = ''});

  @override
  State<ReportForm> createState() => _ReportFormState();
}

class _ReportFormState extends State<ReportForm> {
  String? _reason;
  final _text = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() { _busy = true; _error = null; });
    try {
      await widget.api.report(targetUid: widget.uid, targetName: widget.name, reason: _reason!, text: _text.text,
        where: widget.where, bookingId: widget.bookingId);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = errorMessageFor(e); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ok = reportOk(_reason, _text.text);
    return AppFormDialog(
      title: tr('דיווח על ${_first(widget.name)}', 'Report ${_first(widget.name)}'),
      submitLabel: tr('שלח דיווח', 'Send report'),
      submitId: 'report_send',
      errorId: 'report_error',
      busy: _busy,
      error: _error,
      onSubmit: ok && !_busy ? _send : null,
      children: [
        Text(tr('הדיווח מגיע רק לצוות האפליקציה, ו${_first(widget.name)} לא יידע מי דיווח.',
            "Only the app's team sees the report, and ${_first(widget.name)} won't know who sent it."),
          style: context.text.label),
        const SizedBox(height: AppSpace.s16),
        FieldLabel(tr('מה קרה?', 'What happened?')),
        Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          for (final r in kReportReasons)
            AppChip(label: reportReasonLabel(r), selected: _reason == r, semanticsId: 'report_reason_$r',
              onTap: _busy ? null : () => setState(() => _reason = r)),
        ]),
        const SizedBox(height: AppSpace.s16),
        AppTextField(controller: _text, semanticsId: 'report_text', maxLines: 4, maxLength: kReportTextMax, enabled: !_busy,
          label: _reason == 'other' ? tr('פרטים', 'Details') : tr('פרטים (לא חובה)', 'Details (optional)'),
          hint: tr('מה קרה, ומתי', 'What happened, and when'),
          onChanged: (_) => setState(() {})),
      ],
    );
  }
}

/// The "⋮" on a request card: report, block. Rare actions sit in a menu.
class SafetyMenu extends StatelessWidget {
  final String semanticsId;
  final VoidCallback onReport;
  final VoidCallback onBlock;
  const SafetyMenu({super.key, required this.semanticsId, required this.onReport, required this.onBlock});

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    PopupMenuItem<String> item(String value, IconData icon, String label, {bool danger = false}) => PopupMenuItem<String>(
      value: value,
      child: Semantics(identifier: '${semanticsId}_$value', container: true, child: Row(children: [
        Icon(icon, size: 20, color: danger ? c.danger : c.textSecondary),
        const SizedBox(width: AppSpace.s12),
        Text(label, style: context.text.body.copyWith(color: danger ? c.danger : c.textPrimary)),
      ])),
    );
    return Semantics(identifier: semanticsId, container: true, child: PopupMenuButton<String>(
      tooltip: tr('עוד', 'More'),
      icon: Icon(Icons.more_vert_rounded, color: c.textSecondary, size: AppSize.icon),
      itemBuilder: (_) => [
        item('report', Icons.flag_outlined, tr('דווח', 'Report')),
        item('block', Icons.block_rounded, tr('חסום', 'Block'), danger: true),
      ],
      onSelected: (v) => v == 'report' ? onReport() : onBlock(),
    ));
  }
}

/// Profile → "שחקנים שחסמת": who, and "בטל חסימה".
class BlockedPlayersScreen extends StatefulWidget {
  final SafetyBackend? api;
  const BlockedPlayersScreen({super.key, this.api});

  @override
  State<BlockedPlayersScreen> createState() => _BlockedPlayersScreenState();
}

class _BlockedPlayersScreenState extends State<BlockedPlayersScreen> {
  SafetyBackend get _api => widget.api ?? const SafetyBackend();
  late final _blocked = _api.blocked();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppTopBar(title: tr('שחקנים שחסמת', 'Players you blocked'), showBack: true),
    body: StreamBuilder<Map<String, String>>(
      stream: _blocked,
      builder: (context, snap) {
        if (snap.hasError) {
          return EmptyState(icon: Icons.wifi_off_rounded, title: tr('לא הצלחנו לטעון', "Couldn't load"),
            subtitle: tr('בדוק את החיבור ונסה שוב', 'Check your connection and try again'));
        }
        if (!snap.hasData) return const SkeletonList(rows: 2);
        final all = snap.data!.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
        if (all.isEmpty) {
          return EmptyState(icon: Icons.block_rounded, semanticsId: 'blocked_empty',
            title: tr('לא חסמת אף אחד', "You haven't blocked anyone"),
            subtitle: tr('אפשר לחסום שחקן מחדר המשחק או מבקשה להצטרף', 'You can block a player from the match room or a request to join'));
        }
        return PageList(children: [
          Text(tr('הם לא יכולים לבקש להצטרף למשחקים שלך, ואתה לא רואה את הבקשות ואת המשחקים הפתוחים שלהם.',
              "They can't ask to join your games, and you don't see their requests or open games."), style: context.text.label),
          const SizedBox(height: AppSpace.s16),
          RowGroup(children: [
            for (final e in all)
              AppRow(
                semanticsId: 'blocked_${e.key}',
                icon: Icons.block_rounded,
                title: e.value.isEmpty ? tr('שחקן', 'Player') : e.value,
                trailing: GhostButton(label: tr('בטל חסימה', 'Unblock'), semanticsId: 'unblock_${e.key}',
                  onPressed: () => unblockPlayer(context, _api, uid: e.key, name: e.value)),
              ),
          ]),
        ]);
      },
    ),
  );
}
