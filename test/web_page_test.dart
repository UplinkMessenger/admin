import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Uplink Admin's page in a browser is served under Uplink's web app's block (Uplink's tool/release/deploy-site.mjs --admin), which
/// sends Uplink's page's policy as a header: its own page says the same, word for word, and carries Uplink's own
/// password worker and loader, linked from web/.
void main() {
  String policy(String page) => RegExp(r'http-equiv="Content-Security-Policy" content="([^"]+)"').firstMatch(File(page).readAsStringSync())!.group(1)!;

  test('the page\'s policy is Uplink\'s', () {
    expect(policy('web/index.html'), policy('uplink/apps/uplink/web/index.html'));
  });

  test('the worker and the loader are Uplink\'s own', () {
    for (final f in ['argon2id.js', 'flutter_bootstrap.js']) {
      expect(File('web/$f').readAsStringSync(), File('uplink/apps/uplink/web/$f').readAsStringSync(), reason: f);
    }
  });

  test('a link to the page shows its own card', () {
    final page = File('web/index.html').readAsStringSync();
    String? said(String name) => RegExp('<meta (?:property|name)="$name" content="([^"]+)"').firstMatch(page)?.group(1);
    // The site makes the picture (UplinkMessenger/website's src/share/), at 1200 by 630.
    const card = 'https://uplinkmessenger.com/art/orbit/app-admin.jpg';
    expect([said('og:image'), said('twitter:image')], [card, card]);
    expect([said('og:image:type'), said('og:image:width'), said('og:image:height')], ['image/jpeg', '1200', '630']);
    expect(said('twitter:card'), 'summary_large_image');
    expect(said('twitter:image:alt'), said('og:image:alt'));
  });
}
