import 'package:flutter/material.dart';

/// Big numbers (prices, dates): a condensed face, Hebrew falls back to Heebo.
const String kNumberFont = 'Oswald';
const List<String> kNumberFontFallback = ['Heebo'];
/// Oswald ships as one variable font; this picks its semi-bold weight.
const List<FontVariation> kNumberWeight = [FontVariation('wght', 600)];
