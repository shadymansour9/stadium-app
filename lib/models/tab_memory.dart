import 'package:firebase_auth/firebase_auth.dart';

/// Last data a tab loaded, per signed-in user. Opening the tab again shows
/// it at once while fresh data loads (the web has no local Firestore cache,
/// so without this every visit showed a spinner first).
class TabMemory<T> {
  String? _uid;
  T? _value;
  T? get value => _uid == FirebaseAuth.instance.currentUser?.uid ? _value : null;
  void save(T v) {
    _uid = FirebaseAuth.instance.currentUser?.uid;
    _value = v;
  }
}
