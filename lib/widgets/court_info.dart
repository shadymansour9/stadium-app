import 'package:flutter/material.dart';
import '../theme/colors.dart';
import '../services/catalog.dart';
import '../services/contact_share.dart';
import '../services/court_photos.dart';
import '../services/lang.dart';
import 'design/design.dart';

/// "Navigate with Waze / Google Maps", shown when the court has a location.
/// Neutral buttons with each app's own logo (DESIGN.md 6, brand buttons).
Widget navigateButtons(BuildContext context, Map<String, dynamic> court) {
  if (!courtHasLocation(court)) return const SizedBox.shrink();
  return Row(children: [
    Expanded(child: BrandButton(brand: Brand.waze, label: 'Waze', semanticsId: 'navigate_waze',
      onPressed: () => openExternalLink(context, wazeUri(court)))),
    const SizedBox(width: AppSpace.s12),
    Expanded(child: BrandButton(brand: Brand.googleMaps, label: 'Google Maps', semanticsId: 'navigate_maps',
      onPressed: () => openExternalLink(context, googleMapsUri(court)))),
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
