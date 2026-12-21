import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../services/booking_logic.dart';
import '../services/contact_share.dart';
import '../services/lang.dart';
import 'design/design.dart';

/// Code, QR and link for inviting friends to a booking.
class BookingSharePanel extends StatelessWidget {
  final String bookingId;
  final String code;
  final String summary;

  const BookingSharePanel({super.key, required this.bookingId, required this.code, required this.summary});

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

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final link = bookingJoinLink(bookingId);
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
      Row(children: [
        Expanded(child: Builder(builder: (button) => SecondaryButton(label: tr('שלח קישור', 'Send link'), icon: Icons.send_outlined, semanticsId: 'share_send_link',
          onPressed: () => _sendLink(button, link)))),
        const SizedBox(width: AppSpace.s12),
        Expanded(child: SecondaryButton(label: tr('העתק קישור', 'Copy link'), icon: Icons.link_rounded, semanticsId: 'share_copy_link',
          onPressed: () => _copy(context, link, tr('הקישור הועתק', 'Link copied')))),
      ]),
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
    ]);
  }
}
