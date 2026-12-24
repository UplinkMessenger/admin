#!/usr/bin/env node
/**
 * Builds Uplink Admin for a browser: a folder of plain files served at satellite.im/app/admin/, inside Uplink's web
 * app's folder and under its headers. It builds and says how big the result is; it does not put it anywhere.
 *
 *   node tool/build-web.mjs                   the release build, into build/web, speaking to satellite.im's hub
 *   node tool/build-web.mjs --profile         names kept in the JavaScript, for reading what went wrong
 *   node tool/build-web.mjs --out <folder>    somewhere else
 *   node tool/build-web.mjs --base /app/      where it will be served from (/app/admin/)
 *   node tool/build-web.mjs --hub <wss://…>   the hub it speaks to (ws:// to this computer, for a try here)
 *
 * The same steps Uplink's own web build takes (uplink/tool/build/build-web.mjs, which says why each is there), with
 * its own parts from the pinned Uplink (uplink/tool/lib, uplink/tool/web): the page and the password worker are checked
 * before anything is built, the emoji sets come off the list a browser loads first, main.dart.js is named by what is
 * in it, and every file is packed as .br and .gz.
 *
 * Shipped from a checkout of Uplink: node tool/release/deploy-site.mjs --admin <this repository>/build/web
 */
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { earlyFiles, loaderAsking, pageAsking } from '../uplink/tool/lib/web_early.mjs';
import { packWeb } from '../uplink/tool/lib/web_pack.mjs';
import { APP_HUB, connectFor, goodHub, pageWithHub, policyOf } from '../uplink/tool/lib/web_site.mjs';
import { posthogDefine } from '../uplink/tool/telegram-defines.mjs';
import { checkArgon2 } from '../uplink/tool/web/check-argon2.mjs';
import { engineFonts, fontsDir, present } from '../uplink/tool/web/fallback-fonts.mjs';

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..');
const UPLINK = join(ROOT, 'uplink');
const args = process.argv.slice(2);
const option = (name, fallback) => {
  const at = args.indexOf(`--${name}`);
  return at >= 0 && at + 1 < args.length ? args[at + 1] : fallback;
};
const fail = (words) => {
  console.error(`build-web: ${words}`);
  process.exit(1);
};
const out = resolve(option('out', join(ROOT, 'build/web')));
const profile = args.includes('--profile');
const base = option('base', '/app/admin/');
const hub = option('hub', APP_HUB);
if (!base.startsWith('/') || !base.endsWith('/')) fail(`--base starts and ends with a slash (${base}).`);
if (hub && !goodHub(hub)) fail(`--hub is a wss:// address with a path (or ws:// to this computer, for a try here): ${hub}`);

if (!existsSync(join(UPLINK, 'tool/lib/web_early.mjs'))) fail('uplink/ is empty: git submodule update --init uplink');

// 1. The page, before anything is built.
const pageTest = spawnSync('flutter', ['test', 'test/web_page_test.dart'], { cwd: ROOT, stdio: 'inherit' });
if (pageTest.status !== 0) fail('test/web_page_test.dart failed: this page is not Uplink\'s policy, worker and loader. Nothing was built.');

// 2. The one file of JavaScript the app carries beside itself.
try {
  const { count, slowest } = checkArgon2(UPLINK);
  console.log(`web/argon2id.js gives all ${count} vectors (the slowest in ${slowest} ms here).`);
} catch (e) {
  fail(`${e.message} Nothing was built.`);
}

// 3. The build. web/flutter_bootstrap.js opts out of service worker registration; Flutter's old PWA flag stays unset.
// GHOST_BUILD is Uplink's own build number: the code that reads it (update notices, reports) is Uplink's.
const versionOf = (pubspec) => /^version:\s*(\S+?)\+(\d+)/m.exec(readFileSync(pubspec, 'utf8'));
const version = versionOf(join(ROOT, 'pubspec.yaml'));
const uplink = versionOf([join(UPLINK, 'pubspec.yaml'), join(UPLINK, 'apps/uplink/pubspec.yaml')].find((p) => existsSync(p)));
const built = spawnSync(
  'flutter',
  ['build', 'web', '-t', 'lib/main.dart', profile ? '--profile' : '--release', '--no-web-resources-cdn', '--csp', '--no-wasm-dry-run', `--base-href=${base}`, ...(hub ? [`--dart-define=GHOST_WEB_HUB=${hub}`] : []), '--dart-define=GHOST_WEB_CALLS=true', '--dart-define=GHOST_WEB_FILES=true', ...(uplink ? ['--dart-define=GHOST_BUILD=' + uplink[2]] : []), ...posthogDefine(), '-o', out],
  { cwd: ROOT, stdio: 'inherit' },
);
if (built.status !== 0) fail('flutter build web failed.');
for (const needed of ['index.html', 'main.dart.js', 'flutter_bootstrap.js', 'argon2id.js', 'assets/FontManifest.json', 'canvaskit/canvaskit.wasm']) {
  if (!existsSync(join(out, needed))) fail(`the build has no ${needed}.`);
}
// The hub named: the page's policy lets it speak to that one, beside its own address, and send there what it sends
// over plain HTTP (feedback, and a report where the hub is Uplink's own: tool/lib/web_site.mjs sentBeside),
// and nothing else.
if (hub) {
  const pagePath = join(out, 'index.html');
  const page = pageWithHub(readFileSync(pagePath, 'utf8'), hub);
  writeFileSync(pagePath, page);
  const said = policyOf(page).split(';').map((p) => p.trim()).find((p) => p.startsWith('connect-src '));
  if (said !== connectFor(hub)) fail(`the built page's policy says ${said}, not ${connectFor(hub)}.`);
}

// What a build before this one left beside the files: packed copies and a main.dart.js by another name.
const walk = (dir) => readdirSync(dir, { withFileTypes: true }).flatMap((e) => (e.isDirectory() ? walk(join(dir, e.name)) : [join(dir, e.name)]));
for (const file of walk(out)) {
  if (/\.(br|gz)$/.test(file) || /^main\.dart\.[0-9a-f]{8,}\.js$/.test(relative(out, file))) rmSync(file);
}
rmSync(join(out, 'fallback-fonts'), { recursive: true, force: true });

// 4. The emoji sets: in the build, off the list of what is loaded before the first frame.
const manifestPath = join(out, 'assets', 'FontManifest.json');
const families = JSON.parse(readFileSync(manifestPath, 'utf8'));
const emoji = families.filter((f) => f.family.startsWith('Ghost Emoji '));
if (emoji.length !== 4) fail(`expected the four emoji sets in the font list, found ${emoji.length}: lib/emoji/emoji_sets.dart and pubspec.yaml have changed, and lib/web/emoji.dart with this script must follow.`);
for (const f of emoji) {
  for (const font of f.fonts) {
    if (!existsSync(join(out, 'assets', font.asset))) fail(`the build has no ${font.asset}.`);
  }
}
if (!families.some((f) => f.family === 'Roboto')) fail('the font list has no Roboto of the build\'s own: Flutter would fetch it from Google.');
writeFileSync(manifestPath, JSON.stringify(families.filter((f) => !emoji.includes(f))));

// 5. The fonts the engine asks for when a letter is in none of the app's own (web/flutter_bootstrap.js: beside the
// page), where they have been brought here (tool/web/fallback-fonts.mjs --fetch), with their licence.
const fallback = (() => {
  const dir = fontsDir(UPLINK);
  let wanted;
  try {
    wanted = engineFonts();
  } catch (e) {
    return `not put beside the page: ${e.message}`;
  }
  const { have, missing } = present(wanted, dir);
  if (missing.length || !existsSync(join(dir, 'OFL.txt'))) {
    return `not put beside the page: ${missing.length} of the ${wanted.length} the engine names are not in ${relative(ROOT, dir)}${existsSync(join(dir, 'OFL.txt')) ? '' : ', nor their licence (OFL.txt)'}. Letters outside the app's own fonts (Chinese, Japanese, Korean, Arabic, Devanagari, mathematics, …) are drawn as boxes. node uplink/tool/web/fallback-fonts.mjs --fetch brings them, once.`;
  }
  for (const p of have) {
    mkdirSync(dirname(join(out, 'fallback-fonts', p)), { recursive: true });
    copyFileSync(join(dir, p), join(out, 'fallback-fonts', p));
  }
  copyFileSync(join(dir, 'OFL.txt'), join(out, 'fallback-fonts', 'OFL.txt'));
  return `beside the page: all ${have.length} the engine names, in fallback-fonts/, with their licence.`;
})();

// 6. The app's JavaScript, named by what is in it.
const mainPath = join(out, 'main.dart.js');
const hash = createHash('sha256').update(readFileSync(mainPath)).digest('hex').slice(0, 16);
const named = `main.dart.${hash}.js`;
renameSync(mainPath, join(out, named));
const bootstrapPath = join(out, 'flutter_bootstrap.js');
const bootstrap = readFileSync(bootstrapPath, 'utf8');
if (bootstrap.split('"mainJsPath":"main.dart.js"').length !== 2) fail('flutter_bootstrap.js does not name main.dart.js once, as it did: Flutter\'s loader has changed.');
if (bootstrap.includes('gstatic.com') && !bootstrap.includes('"useLocalCanvasKit":true')) fail('flutter_bootstrap.js would fetch the engine from Google.');
// And what the app starts from, asked for before it is running. Read from the lists as they are now, the emoji sets off.
const early = earlyFiles(JSON.parse(readFileSync(manifestPath, 'utf8')));
for (const file of early) {
  if (!existsSync(join(out, file))) fail(`the build has no ${file}, which the app starts from: uplink/tool/lib/web_early.mjs must follow what it reads.`);
}
writeFileSync(bootstrapPath, loaderAsking(bootstrap.replace('"mainJsPath":"main.dart.js"', `"mainJsPath":"${named}"`), early));
writeFileSync(join(out, 'index.html'), pageAsking(readFileSync(join(out, 'index.html'), 'utf8'), named));
// Source maps of a profile build name the file they belong to; a release build has none.
if (existsSync(`${mainPath}.map`)) renameSync(`${mainPath}.map`, join(out, `${named}.map`));

// 7. Packed beforehand, for the relay to send as they are.
const { sizes, hits, built: packed } = await packWeb(out, walk(out), join(ROOT, 'build/web-compression'));
console.log(`Web compression: ${hits} files reused, ${packed} packed.`);

// 8. How big.
const mb = (n) => `${(n / 1048576).toFixed(2)} MB`;
const kb = (n) => (n >= 1048576 ? mb(n) : `${(n / 1024).toFixed(0)} KB`);
const show = (name) => {
  const s = sizes.get(name);
  return s ? `${kb(s.raw).padStart(9)}  ${kb(s.sent).padStart(9)} sent  ${name}` : `        ?  ${name}`;
};
const kept = JSON.parse(readFileSync(manifestPath, 'utf8')).flatMap((f) => f.fonts.map((x) => `assets/${x.asset}`));
// What a browser asks for to draw the first screen: the page, the loader, the app, the engine (Chromium's build of
// it; other browsers take canvaskit/canvaskit.wasm, a little bigger), the fonts on the list, and the emoji set in use.
const first = ['index.html', 'flutter_bootstrap.js', named, 'canvaskit/chromium/canvaskit.js', 'canvaskit/chromium/canvaskit.wasm', 'assets/AssetManifest.bin.json', 'assets/FontManifest.json', ...kept, 'assets/assets/css/ink.css', 'assets/assets/css/app.css', 'assets/assets/art/ghost-mark.png'].filter((n) => sizes.has(n));
const emojiInUse = 'assets/assets/emoji/NotoColor.ttf';
const sum = (names, key) => names.reduce((n, name) => n + (sizes.get(name)?.[key] ?? 0), 0);
const all = [...sizes.keys()];
console.log(`\nUplink Admin for a browser${version ? ` ${version[1]} (${version[2]})` : ''}, on Uplink ${uplink?.[1]}, ${profile ? 'profile' : 'release'}, to be served from ${base}, speaking to ${hub}: ${out}`);
console.log(`  the app's JavaScript   ${show(named)}`);
console.log(`  Argon2id, as a worker  ${show('argon2id.js')}`);
console.log('  a first visit fetches, before the first screen:');
for (const name of first) console.log(`    ${show(name)}`);
console.log(`    ${kb(sum(first, 'raw')).padStart(9)}  ${kb(sum(first, 'sent')).padStart(9)} sent  in all, ${first.length} files`);
console.log(`  then the emoji set in use (Noto where none was chosen):\n    ${show(emojiInUse)}`);
console.log(`  the whole folder: ${mb(sum(all, 'raw'))} in ${all.length} files (every engine variant, every emoji set, stickers, sounds), fetched only as wanted.`);
console.log(`  not on the font list any more: ${emoji.map((f) => f.family).join(', ')}.`);
console.log(`  the fonts for letters outside the app's own: ${fallback}`);
console.log(`\nShip it to satellite.im/app/admin/ from a checkout of Uplink: node tool/release/deploy-site.mjs --admin ${out} --print first, to see what it does.`);
