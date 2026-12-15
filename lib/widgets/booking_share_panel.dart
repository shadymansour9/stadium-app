import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/booking_logic.dart';
import '../services/contact_share.dart';
import '../services/lang.dart';

/// Code, QR and link for inviting friends to a booking.
class BookingSharePanel extends StatelessWidget {
  final String bookingId;
  final String code;
  final String summary;

  const BookingSharePanel({super.key, required this.bookingId, required this.code, required this.summary});

  void _snack(BuildContext context, String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(text),
      backgroundColor: accentGreen,
      duration: const Duration(seconds: 2),
    ));
  }

  Future<void> _sendLink(BuildContext context, String link) async {
    final text = tr('הצטרף למשחק: $summary\nקוד: $code\n$link', 'Join the game: $summary\nCode: $code\n$link');
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: 'STADIUM'));
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
      if (context.mounted) _snack(context, tr('הקישור הועתק', 'Link copied'));
    }
  }

  Widget _action(String id, IconData icon, String label, VoidCallback onTap) => Expanded(
    child: Semantics(
      identifier: id,
      button: true,
      container: true,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 16, color: accentGreen),
        label: Text(label, style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w800)),
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
          side: BorderSide(color: accentGreen.withValues(alpha: 0.4)),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final link = bookingJoinLink(bookingId);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Semantics(
        identifier: 'share_whatsapp',
        button: true,
        container: true,
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () => sendWhatsApp(context,
              tr('בואו לשחק! ⚽ $summary\nלהצטרפות: $link\nקוד: $code', "Let's play! ⚽ $summary\nJoin: $link\nCode: $code")),
            icon: const Icon(Icons.chat),
            label: Text(tr('שלח לחברים בוואטסאפ', 'Send to friends on WhatsApp'), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15)),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white, iconColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
            ),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Text(tr('או שלח את הקוד', 'OR SHARE THE CODE'), style: TextStyle(color: textSecondary, fontSize: 11, letterSpacing: isHebrew ? 0 : 2)),
      const SizedBox(height: 8),
      GestureDetector(
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: code));
          if (context.mounted) _snack(context, tr('הקוד הועתק!', 'Code copied!'));
        },
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(color: accentGreen.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(12), border: Border.all(color: accentGreen.withValues(alpha: 0.3))),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Semantics(
                identifier: 'share_code',
                container: true,
                child: Text(code, style: TextStyle(color: accentGreen, fontSize: 40, fontWeight: FontWeight.w900, letterSpacing: 10)),
              ),
              const SizedBox(width: 12),
              Icon(Icons.copy_outlined, color: accentGreen, size: 20),
            ]),
          ),
        ),
      ),
      const SizedBox(height: 4),
      Text(tr('לחץ על הקוד להעתקה', 'Tap code to copy'), style: TextStyle(color: textSecondary, fontSize: 11)),
      const SizedBox(height: 14),
      // QR codes need dark modules on white to scan, in either app theme.
      Semantics(
        identifier: 'share_qr',
        container: true,
        image: true,
        label: tr('ברקוד להצטרפות', 'Join QR code'),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: QrImageView(data: link, size: 170, backgroundColor: Colors.white, padding: EdgeInsets.zero),
        ),
      ),
      const SizedBox(height: 6),
      Text(tr('סריקה במצלמת הטלפון פותחת את ההזמנה', "Scan with a phone camera to open the booking"), style: TextStyle(color: textSecondary, fontSize: 11), textAlign: TextAlign.center),
      const SizedBox(height: 14),
      Row(children: [
        _action('share_send_link', Icons.send_rounded, tr('שלח קישור', 'Send link'), () => _sendLink(context, link)),
        const SizedBox(width: 8),
        _action('share_copy_link', Icons.link_rounded, tr('העתק קישור', 'Copy link'), () async {
          await Clipboard.setData(ClipboardData(text: link));
          if (context.mounted) _snack(context, tr('הקישור הועתק', 'Link copied'));
        }),
      ]),
    ]);
  }
}
