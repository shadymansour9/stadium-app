import 'package:flutter/material.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_dimens.dart';
import '../../theme/app_theme.dart';
import 'buttons.dart';

// ==================== BRAND BUTTONS ====================
// DESIGN.md 6, the one exception to "tokens only": a button that opens
// another company's app keeps that company's logo or colour, so people
// recognise it at a glance.

enum Brand {
  waze('waze'),
  googleMaps('google_maps'),
  whatsapp('whatsapp'),
  google('google'),
  /// No file: the logo is the font's own Apple icon.
  apple(null);

  final String? file;
  const Brand(this.file);
}

/// The brand's own logo in its own colours, the same in both themes. Only
/// Apple's changes: black on light, white on dark, as Apple asks.
class BrandLogo extends StatelessWidget {
  final Brand brand;
  final double size;
  const BrandLogo(this.brand, {super.key, this.size = AppSize.icon});

  @override
  Widget build(BuildContext context) => brand == Brand.apple
    ? Icon(Icons.apple, size: size, color: context.isLight ? BrandColors.appleOnLight : BrandColors.appleOnDark)
    : Image.asset('assets/brands/${brand.file}.png',
      width: size, height: size, fit: BoxFit.contain, filterQuality: FilterQuality.medium,
      gaplessPlayback: true, excludeFromSemantics: true);
}

/// A [SecondaryButton] (neutral border and text) with the brand's logo.
class BrandButton extends StatelessWidget {
  final Brand brand;
  final String label;
  final VoidCallback? onPressed;
  final bool expand;
  final String? semanticsId;
  const BrandButton({super.key, required this.brand, required this.label, required this.onPressed,
    this.expand = true, this.semanticsId});

  @override
  Widget build(BuildContext context) => SecondaryButton(label: label, onPressed: onPressed,
    leading: BrandLogo(brand), expand: expand, semanticsId: semanticsId);
}

/// "Pay ₪350 with PayBox": PayBox blue with white text, sized like
/// [PrimaryButton].
class PayboxButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final String? semanticsId;
  const PayboxButton({super.key, required this.label, required this.onPressed, this.semanticsId});

  @override
  Widget build(BuildContext context) => PrimaryButton(label: label, onPressed: onPressed,
    icon: Icons.phone_iphone_rounded, semanticsId: semanticsId,
    fill: BrandColors.paybox, onFill: BrandColors.onPaybox);
}
