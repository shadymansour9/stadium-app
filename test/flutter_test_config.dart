import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Runs before every test file: the app's own font, so layout tests measure
/// what users see (the default test font is about twice as wide).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  TestWidgetsFlutterBinding.ensureInitialized();
  final rubik = FontLoader('Rubik');
  for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    rubik.addFont(File('assets/fonts/Rubik-$weight.ttf').readAsBytes().then((b) => ByteData.view(b.buffer)));
  }
  await rubik.load();
  await testMain();
}
