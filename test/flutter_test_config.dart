import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter_test/flutter_test.dart';

/// Font edge rasterization differs slightly across macOS releases, Flutter patch
/// versions, and Linux hosts (even when layout and colors match). Mirrors root
/// `test/support/off_the_mac.dart`: a pixel only counts as different when neither
/// image has a similar color within a 1px neighborhood, while real layout or
/// color regressions still fail.
class _TolerantGoldenComparator extends LocalFileComparator {
  _TolerantGoldenComparator(super.testFile);

  static const most = 0.0001;
  static const _alike = 32;

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final master = await getGoldenBytes(golden);
    final result = await GoldenFileComparator.compareLists(imageBytes, master);
    if (result.passed || await _apart(imageBytes, Uint8List.fromList(master)) <= most) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }

  static Future<double> _apart(Uint8List one, Uint8List other) async {
    Future<(int, int, Uint8List)> pixels(Uint8List png) async {
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      final bytes = (await image.toByteData())!;
      final out = (image.width, image.height, bytes.buffer.asUint8List());
      image.dispose();
      codec.dispose();
      return out;
    }

    final (w, h, a) = await pixels(one);
    final (w2, h2, b) = await pixels(other);
    if (w != w2 || h != h2) return 1;

    bool like(Uint8List p, Uint8List q, int x, int y) {
      for (var c = 0; c < 4; c++) {
        var low = 255, high = 0;
        for (var j = math.max(0, y - 1); j <= math.min(h - 1, y + 1); j++) {
          for (var i = math.max(0, x - 1); i <= math.min(w - 1, x + 1); i++) {
            final v = q[(j * w + i) * 4 + c];
            if (v < low) low = v;
            if (v > high) high = v;
          }
        }
        final v = p[(y * w + x) * 4 + c];
        if (v < low - _alike || v > high + _alike) return false;
      }
      return true;
    }

    var count = 0;
    for (var n = 0, at = 0; n < w * h; n++, at += 4) {
      if (a[at] == b[at] && a[at + 1] == b[at + 1] && a[at + 2] == b[at + 2] && a[at + 3] == b[at + 3]) continue;
      if (!like(a, b, n % w, n ~/ w) && !like(b, a, n % w, n ~/ w)) count++;
    }
    return count / (w * h);
  }
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  if (goldenFileComparator case final LocalFileComparator local) {
    goldenFileComparator = _TolerantGoldenComparator(local.basedir.resolve('flutter_test_config.dart'));
  }
  await testMain();
}
