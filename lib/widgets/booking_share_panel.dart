import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../services/booking_logic.dart';
import '../services/contact_share.dart';
import '../services/errors.dart';
import '../services/lang.dart';
import 'design/design.dart';

/// Code, QR and link for inviting friends to a booking. The link carries
/// the booking's secret ([token]): without it nobody gets in by the link.
/// The organizer can make a new one ([onNewLink]) so old links stop working.
class BookingSharePanel extends StatefulWidget {
  final String bookingId;
  final String code;
  final String summary;
  final String token;
  /// A new secret from the server; null hides "קישור חדש".
  final Future<String> Function()? onNewLink;
  /// The two link buttons one under the other (always on a small phone or
  /// with large text), so their words fit.
  final bool stackLinks;

  const BookingSharePanel({super.key, required this.bookingId, required this.code, required this.summary,
    this.token = '', this.onNewLink, this.stackLinks = false});

  @override
  State<BookingSharePanel> createState() => _BookingSharePanelState();
}

class _BookingSharePanelState extends State<BookingSharePanel> {
  late String _token = widget.token;
  bool _renewing = false;

  @override
  void didUpdateWidget(BookingSharePanel old) {
    super.didUpdateWidget(old);
    // The booking came back from the server with its secret.
    if (widget.token != old.token && widget.token.isNotEmpty) _token = widget.token;
  }

  String get code => widget.code;
  String get summary => widget.summary;

  void _snack(BuildContext context, String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(text), duration: const Duration(seconds: 2)));

  Future<void> _copy(BuildContext context, String text, String done) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (context.mounted) _snack(context, done);
  }

  /// [context] is the button's: an iPad opens the sheet next to it.
  Future<void> _sendLink(BuildContext context, String link) async {
    final text = tr('הצטרף למשחק: $summary\nקוד: $code\n$link', 'Join the game: $summary\nCode: $code\n$link');
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: 'STADIUM', sharePositionOrigin: shareOrigin(context)));
    } catch (_) {
      if (context.mounted) await _copy(context, text, tr('הקישור הועתק', 'Link copied'));
    }
  }

  Future<void> _newLink() async {
    final ok = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
      title: Text(tr('ליצור קישור חדש?', 'Make a new link?')),
      content: Text(tr('הקישורים ששלחת קודם יפסיקו להכניס שחקנים. מי שכבר ברשימה נשאר בה.',
          'The links you sent before stop letting players in. Everyone on the list stays on it.')),
      actions: [
        GhostButton(label: tr('ביטול', 'Cancel'), onPressed: () => Navigator.pop(dialog, false)),
        PrimaryButton(label: tr('קישור חדש', 'New link'), expand: false, semanticsId: 'share_new_link_confirm',
          onPressed: () => Navigator.pop(dialog, true)),
      ],
    ));
    if (ok != true || !mounted) return;
    setState(() => _renewing = true);
    try {
      final token = await widget.onNewLink!();
      if (!mounted) return;
      setState(() => _token = token);
      _snack(context, tr('יש קישור חדש. שלח אותו שוב לחברים.', 'There is a new link. Send it to your friends again.'));
    } catch (e) {
      if (mounted) showAppError(context, e);
    }
    if (mounted) setState(() => _renewing = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final link = bookingJoinLink(widget.bookingId, token: _token);
    final stack = widget.stackLinks || MediaQuery.sizeOf(context).width < 360 || MediaQuery.textScalerOf(context).scale(10) > 11;
    final send = Builder(builder: (button) => SecondaryButton(label: tr('שלח קישור', 'Send link'), icon: Icons.send_outlined, semanticsId: 'share_send_link',
      onPressed: () => _sendLink(button, link)));
    final copy = SecondaryButton(label: tr('העתק קישור', 'Copy link'), icon: Icons.link_rounded, semanticsId: 'share_copy_link',
      onPressed: () => _copy(context, link, tr('הקישור הועתק', 'Link copied')));
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      BrandButton(brand: Brand.whatsapp, label: tr('שלח לחברים בוואטסאפ', 'Send to friends on WhatsApp'), semanticsId: 'share_whatsapp',
        onPressed: () => sendWhatsApp(context,
          tr('בואו לשחק! ⚽ $summary\nלהצטרפות: $link\nקוד: $code', "Let's play! ⚽ $summary\nJoin: $link\nCode: $code"))),
      const SizedBox(height: AppSpace.s12),
      StadiumCard(
        onTap: () => _copy(context, code, tr('הקוד הועתק', 'Code copied')),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('קוד הצטרפות', 'Join code'), style: t.label),
            Text(tr('לחיצה מעתיקה', 'Tap to copy'), style: t.caption),
          ])),
          Semantics(identifier: 'share_code', container: true,
            child: Text(code, textDirection: TextDirection.ltr, style: t.display.copyWith(letterSpacing: 4))),
          const SizedBox(width: AppSpace.s8),
          Icon(Icons.copy_rounded, color: c.textSecondary, size: AppSize.icon),
        ]),
      ),
      const SizedBox(height: AppSpace.s12),
      if (stack) ...[send, const SizedBox(height: AppSpace.s12), copy]
      else Row(children: [Expanded(child: send), const SizedBox(width: AppSpace.s12), Expanded(child: copy)]),
      const SizedBox(height: AppSpace.s20),
      // QR codes need dark modules on white to scan, in either app theme.
      Center(child: Semantics(
        identifier: 'share_qr',
        container: true,
        image: true,
        label: tr('ברקוד להצטרפות', 'Join QR code'),
        child: Container(
          padding: const EdgeInsetsDirectional.all(AppSpace.s12),
          decoration: BoxDecoration(color: AppColors.light.surface, borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: c.border)),
          child: SizedBox(width: 168, height: 168,
            child: QrImageView(data: link, size: 168, backgroundColor: AppColors.light.surface, padding: EdgeInsets.zero)),
        ),
      )),
      const SizedBox(height: AppSpace.s8),
      Text(tr('סריקה במצלמת הטלפון פותחת את ההזמנה', 'Scan with a phone camera to open the booking'),
        style: t.caption, textAlign: TextAlign.center),
      if (widget.onNewLink != null) ...[
        const SizedBox(height: AppSpace.s16),
        Center(child: GhostButton(label: _renewing ? tr('יוצר קישור...', 'Making a link...') : tr('קישור חדש', 'New link'),
          icon: Icons.autorenew_rounded, semanticsId: 'share_new_link', onPressed: _renewing ? null : _newLink)),
        Text(tr('הקישורים הקודמים יפסיקו לעבוד', 'Older links stop working'), style: t.caption, textAlign: TextAlign.center),
      ],
    ]);
  }
}
