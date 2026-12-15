import 'package:flutter/material.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/court_photos.dart';
import '../services/lang.dart';

/// "Navigate with Waze / Google Maps", shown when the court has a location.
Widget navigateButtons(BuildContext context, Map<String, dynamic> court) {
  if (!courtHasLocation(court)) return const SizedBox.shrink();
  Widget btn(String id, String label, Color color, Uri uri) => Expanded(child: Semantics(
    identifier: id,
    button: true,
    container: true,
    child: OutlinedButton.icon(
      onPressed: () => openExternalLink(context, uri),
      icon: Icon(Icons.navigation_rounded, size: 18, color: color),
      label: Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800)),
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: color.withValues(alpha: 0.5)),
        padding: const EdgeInsets.symmetric(vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusMd)),
      ),
    ),
  ));
  return Row(children: [
    btn('navigate_waze', tr('נווט ב-Waze', 'Waze'), const Color(0xFF1F9BD7), wazeUri(court)),
    const SizedBox(width: spaceSm),
    btn('navigate_maps', tr('Google Maps', 'Google Maps'), const Color(0xFF34A853), googleMapsUri(court)),
  ]);
}

/// Amenity chips ("Free parking", "Showers", ...).
Widget amenityChips(List<String> keys) => Wrap(spacing: 6, runSpacing: 6, children: [
  for (final k in keys)
    Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: accentGreen.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: accentGreen.withValues(alpha: 0.55)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(kAmenities[k]!.$3, size: 14, color: accentGreen),
        const SizedBox(width: 4),
        Text(tr(kAmenities[k]!.$1, kAmenities[k]!.$2),
          style: TextStyle(color: accentGreen, fontSize: 12, fontWeight: FontWeight.w700)),
      ]),
    ),
]);

/// Shows a court photo: a Storage URL, or (older) base64 JPEG.
Widget courtPhoto(String src, {BoxFit fit = BoxFit.cover}) {
  if (src.startsWith('http')) {
    return Image.network(src, fit: fit, gaplessPlayback: true, filterQuality: FilterQuality.medium,
      // On the web, fall back to a plain <img> if the browser blocks reading it.
      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
      errorBuilder: (_, __, ___) => Container(color: cardColor));
  }
  final bytes = photoBytes(src);
  if (bytes == null || bytes.isEmpty) return Container(color: cardColor);
  return Image.memory(bytes, fit: fit, gaplessPlayback: true, filterQuality: FilterQuality.medium);
}
