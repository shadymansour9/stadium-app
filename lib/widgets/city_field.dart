import 'package:flutter/material.dart';
import '../israel_cities.dart';
import '../theme/colors.dart';
import '../theme/dimens.dart';
import '../services/lang.dart';

/// City input that suggests Israeli cities from the first letter typed
/// (Hebrew or English). Only listed cities pass validation.
/// [onPicked] gets the (Hebrew, English) pair when a suggestion is chosen.
class CityField extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final String? Function(String?)? validator;
  final bool english;
  final void Function((String, String) city)? onPicked;
  final String? identifier;
  const CityField({
    super.key,
    required this.controller,
    required this.label,
    this.validator,
    this.english = false,
    this.onPicked,
    this.identifier,
  });

  @override
  State<CityField> createState() => _CityFieldState();
}

class _CityFieldState extends State<CityField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  String _name((String, String) c) => widget.english ? c.$2 : c.$1;

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<(String, String)>(
      textEditingController: widget.controller,
      focusNode: _focus,
      optionsBuilder: (value) => matchCities(value.text),
      displayStringForOption: _name,
      onSelected: (c) => widget.onPicked?.call(c),
      fieldViewBuilder: (context, controller, focusNode, onSubmit) {
        final field = TextFormField(
          controller: controller,
          focusNode: focusNode,
          // Only cities from the list: free text like "kika nazareth" can't
          // be matched to courts later.
          validator: (v) {
            final base = widget.validator?.call(v);
            if (base != null) return base;
            if ((v ?? '').trim().isEmpty) return null;
            return exactCity(v!) == null
                ? tr('בחר עיר מהרשימה שנפתחת', 'Pick a city from the list')
                : null;
          },
          onEditingComplete: () {
            // "נצרת " or "nazareth" becomes the list's exact spelling.
            final c = exactCity(controller.text);
            if (c != null) {
              controller.text = widget.english ? c.$2 : c.$1;
              widget.onPicked?.call(c);
            }
            focusNode.unfocus();
          },
          textDirection: widget.english ? TextDirection.ltr : null,
          style: TextStyle(color: textPrimary, fontSize: 14, fontWeight: FontWeight.w500),
          decoration: InputDecoration(
            labelText: widget.label,
            hintText: tr('הקלד את תחילת השם ובחר מהרשימה', 'Type the start and pick from the list'),
            prefixIcon: Icon(Icons.location_city_outlined, color: textSecondary, size: 20),
            labelStyle: TextStyle(color: textSecondary, fontSize: 13),
            hintStyle: TextStyle(color: textTertiary, fontSize: 13),
            filled: true,
            fillColor: cardColor,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: borderColor)),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: accentGreen, width: 2)),
            errorBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(radiusMd), borderSide: BorderSide(color: colorError)),
          ),
          onFieldSubmitted: (_) => onSubmit(),
        );
        return widget.identifier == null
            ? field
            : Semantics(identifier: widget.identifier, container: true, child: field);
      },
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: AlignmentDirectional.topStart,
        child: Material(
          color: cardColor,
          elevation: 6,
          borderRadius: BorderRadius.circular(radiusMd),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260, maxWidth: 420),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final c in options)
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.place_outlined, color: accentGreen, size: 18),
                    title: Text(_name(c), style: TextStyle(color: textPrimary, fontWeight: FontWeight.w600)),
                    subtitle: Text(widget.english ? c.$1 : c.$2, style: TextStyle(color: textTertiary, fontSize: 11)),
                    onTap: () => onSelected(c),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
