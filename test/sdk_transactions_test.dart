import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:uplink_admin/sdk_spaces.dart';

class _Keep implements SdkKeep {
  String? text;
  bool failRead = false, failWrite = false;
  int writes = 0;
  Completer<void>? hold;

  @override
  Future<String?> read() async {
    if (failRead) throw StateError('denied');
    return text;
  }

  @override
  Future<void> write(String json) async {
    writes++;
    await hold?.future;
    if (failWrite) throw StateError('disk full');
    text = json;
  }
}

void main() {
  final spaces = SdkSpaces.instance;
  final a = makeSdkSpace('a'), b = makeSdkSpace('b');
  late _Keep keep;

  setUp(() async {
    keep = _Keep();
    await spaces.load(keep);
  });
  tearDown(spaces.clearForTest);

  test('failed add is retried durably, rename and forget only take effect after save', () async {
    keep.failWrite = true;
    await expectLater(spaces.add(a.link, a.keyHex), throwsA(isA<SdkSaveError>()));
    expect(spaces.all, isEmpty);
    keep.failWrite = false;
    final id = await spaces.add(a.link, a.keyHex);
    expect(keep.writes, 2);
    spaces.clearForTest();
    await spaces.load(keep);
    expect(spaces.byId(id)!.keyHex, a.keyHex);
    keep.failWrite = true;
    await expectLater(spaces.rename(id, 'New'), throwsA(isA<SdkSaveError>()));
    await expectLater(spaces.remove(id), throwsA(isA<SdkSaveError>()));
    expect(spaces.byId(id)!.as, 'Team');
    keep.failWrite = false;
    await spaces.rename(id, 'New');
    await spaces.load(keep);
    expect(spaces.byId(id)!.as, 'New');
    await spaces.remove(id);
    await spaces.load(keep);
    expect(spaces.all, isEmpty);
  });

  test('failed reads and malformed entries preserve state and block every mutation until retry', () async {
    final id = await spaces.add(a.link, a.keyHex);
    final previous = keep.text;
    for (final broken in [null, '{', '{}', '[{}]', '${previous!.substring(0, previous.length - 1)},{}]']) {
      keep.failRead = broken == null;
      keep.text = broken;
      await spaces.load(keep);
      expect(spaces.loadFailed, isTrue);
      expect(spaces.byId(id)!.keyHex, a.keyHex);
      await expectLater(spaces.add(b.link, b.keyHex), throwsA(isA<SdkSaveError>()));
      await expectLater(spaces.rename(id, 'New'), throwsA(isA<SdkSaveError>()));
      await expectLater(spaces.remove(id), throwsA(isA<SdkSaveError>()));
      expect(keep.writes, 1);
    }
    keep.text = previous;
    await spaces.retryLoad();
    expect(spaces.loadFailed, isFalse);
    await spaces.add(b.link, b.keyHex);
    expect(spaces.all, hasLength(2));
  });

  test('pending writes stay private and concurrent edits serialize', () async {
    keep.hold = Completer<void>();
    final first = spaces.add(a.link, a.keyHex);
    final second = spaces.add(b.link, b.keyHex);
    await Future<void>.delayed(Duration.zero);
    expect(spaces.all, isEmpty);
    expect(keep.writes, 1);
    keep.hold!.complete();
    await Future.wait([first, second]);
    spaces.clearForTest();
    await spaces.load(keep);
    expect(spaces.all.map((s) => s.keyHex), [a.keyHex, b.keyHex]);
  });
}
