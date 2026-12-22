// Stops a deploy when build/web was made without one of the app's web plugins.
// Flutter keeps the plugin list of an older build, so after adding a plugin the
// site builds fine but the plugin is missing (the Home video, 2026-12-21).
// Runs by itself before every hosting deploy (firebase.json); by hand:
//   node scripts/check_web_build.js
const fs = require('fs');
const path = require('path');

const root = path.join(__dirname, '..');
const read = (...p) => fs.readFileSync(path.join(root, ...p), 'utf8');
const stop = (why) => {
  console.error(`Web build check failed: ${why}\nDelete the folder .dart_tool/flutter_build, then run: flutter build web --release --pwa-strategy=none`);
  process.exit(1);
};

let wanted, registered;
try {
  wanted = JSON.parse(read('.flutter-plugins-dependencies')).plugins.web.map((p) => p.name);
  const id = read('build', 'web', '.last_build_id').trim();
  registered = read('.dart_tool', 'flutter_build', id, 'web_plugin_registrant.dart');
} catch (e) {
  stop(`can't read the build (${e.message}).`);
}

const missing = wanted.filter((name) => !registered.includes(`import 'package:${name}/`));
if (missing.length) stop(`build/web is missing these plugins: ${missing.join(', ')}.`);

// The files that let STADIUM links open the app (web/.well-known). The Play
// signing key has to be in assetlinks.json first: a placeholder there would
// stop Android from trusting the links.
for (const f of ['apple-app-site-association', 'assetlinks.json']) {
  let text;
  try {
    text = read('build', 'web', '.well-known', f);
    JSON.parse(text);
  } catch (e) {
    stop(`build/web/.well-known/${f} is missing or broken (${e.message}).`);
  }
  if (text.includes('_GOES_HERE')) {
    console.error(`Web build check failed: web/.well-known/${f} still has a placeholder. Put the Play Console app signing key's SHA-256 in it (Play Console > Test and release > App integrity > App signing), or remove that line, then build again.`);
    process.exit(1);
  }
}
console.log(`Web build check: all ${wanted.length} web plugins are in, and the app link files are there.`);
