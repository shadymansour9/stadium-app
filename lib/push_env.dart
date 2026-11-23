// What the browser allows for push notifications. On the web this asks the
// page (package:web); in the apps there is no browser, so the stub answers.
export 'push_env_stub.dart' if (dart.library.js_interop) 'push_env_web.dart';
