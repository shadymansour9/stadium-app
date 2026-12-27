import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../games/open_games.dart';
import '../games/safety.dart' show SafetyMenu;
import '../services/contact_share.dart' show sendWhatsApp;
import '../services/errors.dart';
import '../services/lang.dart';
import '../services/server_calls.dart' as server;
import '../widgets/design/design.dart';

// ==================== OPEN GAME: THE ORGANIZER ====================
// DESIGN.md 8, match room. The organizer opens a game that is missing
// players ("פתוח לשחקנים נוספים": how many, a short note), answers the
// players who ask (a card each: who they are, their numbers, their message,
// אשר / דחה / וואטסאפ), takes a player out and, after the game, marks who
// didn't come. A yes when the game is full offers its waiting list. All of
// it goes through the server (server_calls.dart).

/// What the organizer does with an open game. [OpenGameActions.server]
/// calls the server; the design preview and the tests keep it in memory.
class OpenGameActions {
  final Future<void> Function(bool on, {int? missing, String? note}) setOpen;
  final Future<void> Function(String uid, bool approve) answer;
  final Future<void> Function(String uid) remove;
  final Future<void> Function(String uid, bool missed) markMissed;
  /// A new secret for the game's link; returns it.
  final Future<String> Function() newLink;
  /// Yes to a request when the game is full: the player goes on the waiting
  /// list; returns their place. Null: not offered.
  final Future<int> Function(String uid)? approveToWaitlist;
  const OpenGameActions({required this.setOpen, required this.answer, required this.remove, required this.markMissed,
    required this.newLink, this.approveToWaitlist});

  factory OpenGameActions.server(String bookingId) => OpenGameActions(
    setOpen: (on, {missing, note}) => server.setOpenGame(bookingId, on: on, missing: missing, note: note),
    answer: (uid, approve) => server.answerRequest(bookingId, uid, approve: approve),
    remove: (uid) => server.removePlayer(bookingId, uid),
    markMissed: (uid, missed) => server.markNoShow(bookingId, uid, missed: missed),
    newLink: () => server.newJoinLink(bookingId),
    approveToWaitlist: (uid) => server.approveToWaitlist(bookingId, uid),
  );
}

/// Asks first; [no] keeps everything as it is (as in My bookings).
Future<bool> confirmAction(BuildContext context, {required String title, required String text, required String yes,
    String? no, bool danger = true, String? semanticsId}) async =>
  await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
    title: Text(title),
    content: Text(text),
    actions: [
      GhostButton(label: no ?? tr('ביטול', 'Cancel'), onPressed: () => Navigator.pop(dialog, false)),
      danger
          ? DangerButton(label: yes, expand: false, semanticsId: semanticsId, onPressed: () => Navigator.pop(dialog, true))
          : PrimaryButton(label: yes, expand: false, semanticsId: semanticsId, onPressed: () => Navigator.pop(dialog, true)),
    ],
  )) ?? false;

void _snack(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 3)));

// ---------- the switch ----------

/// "פתוח לשחקנים נוספים" with how many are missing and the note.
class OpenGameSwitch extends StatefulWidget {
  final Map<String, dynamic> b;
  final String uid;
  final DateTime now;
  final bool racket;
  /// Requests still waiting: closing the game turns them away.
  final int pending;
  final OpenGameActions actions;
  const OpenGameSwitch({super.key, required this.b, required this.uid, required this.now, required this.actions,
    this.racket = false, this.pending = 0});

  @override
  State<OpenGameSwitch> createState() => _OpenGameSwitchState();
}

class _OpenGameSwitchState extends State<OpenGameSwitch> {
  bool _busy = false;

  Future<void> _edit() => showDialog<void>(context: context, builder: (_) => OpenGameForm(b: widget.b, actions: widget.actions));

  Future<void> _turn(bool on) async {
    if (on) return _edit();
    final n = widget.pending;
    if (n > 0) {
      final ok = await confirmAction(context, semanticsId: 'open_close_confirm',
        title: tr('לסגור את המשחק לשחקנים נוספים?', 'Close the game to more players?'),
        text: n == 1
            ? tr('בקשה אחת מחכה לתשובה. היא תבוטל והשחקן יקבל הודעה.', 'One request is waiting. It will be cancelled and the player told.')
            : tr('$n בקשות מחכות לתשובה. הן יבוטלו והשחקנים יקבלו הודעה.', '$n requests are waiting. They will be cancelled and the players told.'),
        yes: tr('סגור', 'Close'), no: tr('השאר פתוח', 'Keep open'));
      if (!ok || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      await widget.actions.setOpen(false);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.b;
    final on = openOn(b);
    final canOpen = openBlock(b, widget.uid, widget.now) == null;
    final s = openSettingsOf(b);
    return RowGroup(children: [
      SwitchRow(
        semanticsId: 'room_open',
        icon: Icons.person_search_outlined,
        title: tr('פתוח לשחקנים נוספים', 'Open to more players'),
        subtitle: openSwitchLine(b, widget.uid, widget.now, racket: widget.racket),
        value: on,
        onChanged: _busy || (!on && !canOpen) ? null : _turn,
      ),
      if (on && s != null)
        AppRow(
          semanticsId: 'room_open_edit',
          icon: Icons.tune_rounded,
          title: s.missing == 1 ? tr('חסר שחקן אחד', 'One player missing') : tr('חסרים ${s.missing} שחקנים', '${s.missing} players missing'),
          subtitle: s.note.isEmpty ? tr('בלי הערה · לשינוי', 'No note · tap to change') : savedText(s.note),
          onTap: _busy ? null : _edit,
        ),
    ]);
  }
}

/// Opening the game, or changing how many and the note.
class OpenGameForm extends StatefulWidget {
  final Map<String, dynamic> b;
  final OpenGameActions actions;
  const OpenGameForm({super.key, required this.b, required this.actions});

  @override
  State<OpenGameForm> createState() => _OpenGameFormState();
}

class _OpenGameFormState extends State<OpenGameForm> {
  late final bool _editing = openOn(widget.b);
  late final _saved = openSettingsOf(widget.b);
  late final int _most = math.max(1, math.min(kOpenMissingMax, roomLeft(widget.b)));
  late int _missing = (_editing ? _saved!.missing : defaultMissing(widget.b)).clamp(1, _most);
  late final _note = TextEditingController(text: _editing ? _saved!.note : '');
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() { _busy = true; _error = null; });
    try {
      await widget.actions.setOpen(true, missing: _missing, note: _note.text.replaceAll(RegExp(r'\s+'), ' ').trim());
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() { _busy = false; _error = errorMessageFor(e); });
    }
  }

  @override
  Widget build(BuildContext context) => AppFormDialog(
    title: _editing ? tr('משחק פתוח', 'Open game') : tr('פתוח לשחקנים נוספים', 'Open to more players'),
    submitLabel: _editing ? tr('שמור', 'Save') : tr('פתח את המשחק', 'Open the game'),
    submitId: 'open_submit',
    errorId: 'open_error',
    busy: _busy,
    error: _error,
    onSubmit: _busy ? null : _submit,
    children: [
      Text(tr('המשחק יופיע ב"משחקים שמחפשים שחקנים": המגרש, השעה, כמה חסרים, השם הפרטי שלך וההערה. בלי מספרי טלפון. מי שמבקש להצטרף מחכה לאישור שלך.',
          'The game shows in "Games looking for players": the court, the time, how many are missing, your first name and the note. No phone numbers. Whoever asks to join waits for your approval.'),
        style: context.text.label),
      const SizedBox(height: AppSpace.s16),
      FieldLabel(tr('כמה שחקנים חסרים?', 'How many players are missing?')),
      AppStepper(value: _missing, min: 1, max: _most, semanticsId: 'open_missing',
        label: (v) => v == 1 ? tr('שחקן אחד', 'One player') : tr('$v שחקנים', '$v players'),
        onChanged: _busy ? null : (v) => setState(() => _missing = v)),
      const SizedBox(height: AppSpace.s16),
      AppTextField(controller: _note, label: tr('הערה (לא חובה)', 'Note (optional)'), maxLength: kOpenNoteMax,
        hint: tr('רמה, עמדה... למשל: מחפשים שוער', 'Level, position... e.g. looking for a goalkeeper'),
        semanticsId: 'open_note', enabled: !_busy),
    ],
  );
}

// ---------- the requests ----------

/// "בקשות להצטרף": a card for each player waiting, oldest first.
class OpenRequests extends StatelessWidget {
  final List<JoinRequest> requests;
  final Map<String, dynamic> b;
  final OpenGameActions actions;
  /// Report and block from a card's menu; null hides the menu.
  final void Function(JoinRequest r)? onReport;
  final void Function(JoinRequest r)? onBlock;
  const OpenRequests({super.key, required this.requests, required this.b, required this.actions, this.onReport, this.onBlock});

  @override
  Widget build(BuildContext context) {
    final n = requests.length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader(semanticsId: 'room_requests', title: tr('בקשות להצטרף', 'Requests to join'),
        subtitle: n == 1 ? tr('בקשה אחת מחכה לתשובה שלך', 'One request is waiting for your answer')
            : tr('$n בקשות מחכות לתשובה שלך', '$n requests are waiting for your answer')),
      for (final r in requests) ...[
        const SizedBox(height: AppSpace.s12),
        RequestCard(key: ValueKey(r.uid), r: r, b: b, actions: actions,
          onReport: onReport == null ? null : () => onReport!(r), onBlock: onBlock == null ? null : () => onBlock!(r)),
      ],
    ]);
  }
}

/// One player asking to join: name, photo and city, their numbers (games,
/// attendance, no-shows), who on the list they played with, their message,
/// and the answers. WhatsApp only when they shared their phone. Report and
/// block in the card's menu.
class RequestCard extends StatefulWidget {
  final JoinRequest r;
  final Map<String, dynamic> b;
  final OpenGameActions actions;
  final VoidCallback? onReport;
  final VoidCallback? onBlock;
  const RequestCard({super.key, required this.r, required this.b, required this.actions, this.onReport, this.onBlock});

  @override
  State<RequestCard> createState() => _RequestCardState();
}

class _RequestCardState extends State<RequestCard> {
  /// 'yes' or 'no' while it's being saved.
  String? _busy;

  JoinRequest get _r => widget.r;
  String get _first => _r.name.trim().split(RegExp(r'\s+')).first;

  Future<void> _answer(bool approve) async {
    if (!approve) {
      final ok = await confirmAction(context, semanticsId: 'request_decline_confirm',
        title: tr('לדחות את הבקשה של $_first?', "Decline $_first's request?"),
        text: tr('הוא יקבל הודעה מנומסת, ולא יוכל לבקש שוב להצטרף למשחק הזה.', "They'll get a polite message and can't ask to join this game again."),
        yes: tr('דחה', 'Decline'));
      if (!ok || !mounted) return;
    }
    setState(() => _busy = approve ? 'yes' : 'no');
    try {
      await widget.actions.answer(_r.uid, approve);
      if (mounted) {
        _snack(context, approve
            ? tr('$_first נוסף לרשימה. שלחנו לו לאשר הגעה.', "$_first is on the list. We asked them to confirm they're coming.")
            : tr('הבקשה נדחתה', 'Request declined'));
      }
    } on server.Refusal catch (e) {
      // Full: the yes can still put them on the waiting list.
      if (e.reason == 'full' && approve && widget.actions.approveToWaitlist != null && mounted) {
        setState(() => _busy = null);
        await _toWaitlist();
        return;
      }
      if (mounted) showAppError(context, e);
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _busy = null);
  }

  Future<void> _toWaitlist() async {
    final ok = await confirmAction(context, semanticsId: 'request_waitlist_confirm', danger: false,
      title: tr('המשחק מלא · להכניס את $_first לרשימת ההמתנה?', 'The game is full · put $_first on the waiting list?'),
      text: tr('כשמתפנה מקום, הראשון בהמתנה נכנס למשחק אוטומטית ומקבל הודעה.',
          'When a spot frees up, the first in line gets it automatically and is told.'),
      yes: tr('להכניס לרשימת ההמתנה', 'Put on the waiting list'));
    if (!ok || !mounted) return;
    setState(() => _busy = 'yes');
    try {
      final place = await widget.actions.approveToWaitlist!(_r.uid);
      if (mounted) _snack(context, tr('$_first ברשימת ההמתנה, מקום $place', '$_first is on the waiting list, number $place'));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _busy = null);
  }

  void _whatsApp(BuildContext button) {
    final b = widget.b;
    sendWhatsApp(button, tr('היי $_first, לגבי הבקשה שלך להצטרף למשחק ב${b['stadiumName'] ?? ''} ${b['date'] ?? ''} \u2066${b['time'] ?? ''}\u2069',
        'Hi $_first, about your request to join the game at ${b['stadiumName'] ?? ''} ${b['date'] ?? ''} ${b['time'] ?? ''}'),
      phone: _r.phone);
  }

  Widget _numbers() {
    final c = context.colors;
    final t = context.text;
    final s = _r.stats;
    Widget number(String id, String value, String label) => Expanded(child: Semantics(identifier: id, container: true, child: Column(children: [
      Text(value, style: t.display.tabular, textDirection: TextDirection.ltr),
      Text(label, style: t.label, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis),
    ])));
    final line = SizedBox(height: AppSpace.s32, child: VerticalDivider(width: 1, thickness: 1, color: c.border));
    return Row(children: [
      number('request_games', '${s.games}', tr('משחקים', 'Games')),
      line,
      number('request_attendance', s.attendance == null ? '—' : '${s.attendance}%', tr('הגעה', 'Attendance')),
      line,
      number('request_no_shows', '${s.noShows}', tr('לא הגיע', 'No-shows')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final s = _r.stats;
    final played = s.playedWithLine;
    final busy = _busy != null;
    return StadiumCard(
      semanticsId: 'request_${_r.uid}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          AppAvatar(name: _r.name, photoUrl: _r.photoUrl, size: AppSize.touch),
          const SizedBox(width: AppSpace.s12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_r.name, style: t.h2, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(_r.city.isEmpty ? tr('רוצה להצטרף', 'Wants to join') : '${_r.city} · ${tr('רוצה להצטרף', 'wants to join')}',
              style: t.label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ])),
          if (widget.onReport != null && widget.onBlock != null)
            SafetyMenu(semanticsId: 'request_menu', onReport: widget.onReport!, onBlock: widget.onBlock!),
        ]),
        const SizedBox(height: AppSpace.s16),
        _numbers(),
        const SizedBox(height: AppSpace.s8),
        Text(s.attendance == null
            ? tr('חדש באפליקציה: פחות מ-${RequestStats.minPromised} משחקים שאישר בהם הגעה.', 'New to the app: fewer than ${RequestStats.minPromised} games answered "coming".')
            : tr('הגעה: מתוך המשחקים שאישר בהם הגעה, כולל פעמים שלא הגיע.', 'Attendance: out of the games answered "coming", no-shows included.'),
          style: t.caption, textAlign: TextAlign.center),
        if (played != null) ...[
          const SizedBox(height: AppSpace.s12),
          Semantics(identifier: 'request_played_with', container: true, child: Row(children: [
            Icon(Icons.group_outlined, size: 18, color: c.textSecondary),
            const SizedBox(width: AppSpace.s8),
            Expanded(child: Text(played, style: t.label.copyWith(color: c.textPrimary), maxLines: 2, overflow: TextOverflow.ellipsis)),
          ])),
        ],
        const SizedBox(height: AppSpace.s12),
        Divider(height: 1, color: c.border),
        const SizedBox(height: AppSpace.s12),
        Semantics(identifier: 'request_message', container: true,
          child: Text(savedText(_r.message), style: t.body.copyWith(color: c.textPrimary))),
        const SizedBox(height: AppSpace.s16),
        Wrap(spacing: AppSpace.s8, runSpacing: AppSpace.s8, children: [
          CompactButton(label: tr('אשר', 'Approve'), icon: Icons.check_rounded, semanticsId: 'request_approve',
            leading: _busy == 'yes' ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: c.textDisabled)) : null,
            onPressed: busy ? null : () => _answer(true)),
          CompactButton(label: tr('דחה', 'Decline'), icon: Icons.close_rounded, semanticsId: 'request_decline',
            onPressed: busy ? null : () => _answer(false)),
          if (_r.phone.isNotEmpty)
            Builder(builder: (button) => CompactButton(label: tr('וואטסאפ', 'WhatsApp'), semanticsId: 'request_whatsapp',
              leading: const BrandLogo(Brand.whatsapp, size: 18), onPressed: () => _whatsApp(button))),
        ]),
      ]),
    );
  }
}
