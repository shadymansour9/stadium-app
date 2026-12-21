import 'package:flutter/material.dart';
import '../israel_cities.dart';
import '../services/lang.dart';
import 'design/design.dart';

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
        return AppTextField(
          controller: controller,
          focusNode: focusNode,
          label: widget.label,
          hint: tr('הקלד את תחילת השם ובחר מהרשימה', 'Type the start and pick from the list'),
          prefixIcon: Icons.location_city_outlined,
          forceLtr: widget.english,
          semanticsId: widget.identifier,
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
          onSubmitted: (_) => onSubmit(),
        );
      },
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: AlignmentDirectional.topStart,
        child: Material(
          color: context.colors.surfaceRaised,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
            side: BorderSide(color: context.colors.border),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 260, maxWidth: 420),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final c in options)
                  ListTile(
                    dense: true,
                    leading: Icon(Icons.place_outlined, color: context.colors.textSecondary, size: AppSize.icon),
                    title: Text(_name(c), style: context.text.bodyStrong),
                    subtitle: Text(widget.english ? c.$1 : c.$2, style: context.text.caption),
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
