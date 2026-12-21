import 'package:flutter/material.dart';
import 'app_text.dart';

// Legacy number-font names: big numbers are Rubik with tabular figures now
// (DESIGN.md 4). New code uses `context.text.display` / `.tabular`.
const String kNumberFont = kAppFont;
const List<String> kNumberFontFallback = <String>[];
const List<FontVariation> kNumberWeight = <FontVariation>[];
