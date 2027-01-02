import 'package:flutter/material.dart';
import '../services/auth_service.dart' show isGuestUser;
import '../services/lang.dart';
import '../services/server_calls.dart' show newJoinLink;
import 'booking_share_panel.dart';
import 'design/design.dart';
import 'push_prompt_banner.dart';

/// The window after a booking, or after organizing a game at a court that
/// isn't connected: what was set, WhatsApp, the join code, the links and the
/// QR code.
class BookingDoneDialog extends StatelessWidget {
  final String title;
  final String court;
  /// "יום א' 3/1 · 20:00–22:00".
  final String when;
  final String bookingId;
  final String code;
  final String token;
  /// In the message to friends.
  final String summary;
  /// The saved booking: the server may still change the code or the secret.
  final Stream<Map<String, dynamic>?> live;
  /// Between the details and the sharing, by the join code.
  final List<Widget> Function(BuildContext context, String code)? extras;
  /// The reminders offer (off in tests).
  final bool prompt;
  const BookingDoneDialog({super.key, required this.title, required this.court, required this.when, required this.bookingId,
    required this.code, required this.token, required this.summary, required this.live, this.extras, this.prompt = true});

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, dynamic>?>(
    stream: live,
    builder: (context, snap) {
      final c = context.colors;
      final t = context.text;
      String saved(String key, String or) => '${snap.data?[key] ?? ''}'.isEmpty ? or : '${snap.data![key]}';
      final code = saved('bookingCode', this.code);
      return AlertDialog(
        scrollable: true,
        // A small phone: narrow margins, so the buttons' words fit.
        insetPadding: EdgeInsets.symmetric(horizontal: MediaQuery.sizeOf(context).width < 360 ? AppSpace.s16 : 40, vertical: AppSpace.s24),
        title: Semantics(identifier: 'booking_done_dialog', container: true, child: Text(title)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsetsDirectional.all(AppSpace.s12),
            decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(AppRadius.sm)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(court, style: t.bodyStrong.copyWith(color: c.accentText)),
              Text(when, style: t.label),
            ]),
          ),
          ...?extras?.call(context, code),
          const SizedBox(height: AppSpace.s20),
          BookingSharePanel(bookingId: bookingId, code: code, token: saved('joinToken', token),
            onNewLink: () => newJoinLink(bookingId), summary: summary, stackLinks: true),
          // Now that a game is set, offer the reminders (not on the home).
          if (prompt && !isGuestUser) const PushPromptBanner(),
        ]),
        actions: [
          PrimaryButton(label: tr('הבנתי', 'Got it'), expand: false, semanticsId: 'booking_done',
            onPressed: () => Navigator.pop(context)),
        ],
      );
    },
  );
}
