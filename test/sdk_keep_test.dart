import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/desktop/private_file_writer.dart';
import 'package:uplink_admin/sdk_keep_io.dart';

Future<ProcessResult> _fakeWinAcl(
  String exe,
  List<String> args,
  Map<String, List<String>> acls, {
  bool failIcacls = false,
  String? extraPrincipal,
}) async {
  const account = r'WINBOX\admin';
  const sid = 'S-1-5-21-1-2-3-1001';
  if (exe == 'whoami') {
    return ProcessResult(0, 0, '"$account","$sid"\r\n', '');
  }
  if (exe != 'icacls') {
    return ProcessResult(0, 1, '', 'unexpected command $exe');
  }
  final path = args.first;
  if (args.length == 1) {
    final entries = acls[path] ?? [r'BUILTIN\Users:(I)(R)'];
    final out = StringBuffer('$path ${entries.first}\r\n');
    for (final e in entries.skip(1)) {
      out.write('    $e\r\n');
    }
    out.write('\r\nSuccessfully processed 1 files; Failed processing 0 files\r\n');
    return ProcessResult(0, 0, out.toString(), '');
  }
  if (failIcacls) return ProcessResult(0, 5, '', 'access denied');
  if (args.contains('/grant:r')) {
    final grant = args[args.indexOf('/grant:r') + 1];
    final rights = grant.substring(grant.indexOf(':') + 1);
    acls[path] = ['$account:$rights', ?extraPrincipal];
    return ProcessResult(0, 0, 'processed file: $path\r\n', '');
  }
  if (args.contains('/remove')) {
    if (extraPrincipal == null) {
      acls[path] = (acls[path] ?? const []).where((e) => e.startsWith('$account:')).toList();
    }
    return ProcessResult(0, 0, 'processed file: $path\r\n', '');
  }
  return ProcessResult(0, 1, '', 'unexpected args: $args');
}

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('admin-sdk-keep-');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('writes sdk-spaces with verified 0600 mode and preserves existing copy when chmod fails', () async {
    final file = File('${dir.path}/sdk-spaces.json');
    final keep = FileSdkKeep(file);
    await keep.write('{"initial":true}');
    expect(await keep.read(), '{"initial":true}');
    if (!Platform.isWindows) {
      expect((await dir.stat()).mode & 0x1FF, 0x1C0);
      expect((await file.stat()).mode & 0x1FF, 0x180);
    }

    final failing = FileSdkKeep(
      file,
      isWindows: false,
      runProcess: (_, _) async => ProcessResult(0, 1, '', 'permission denied'),
    );
    await expectLater(failing.write('{"secret":"NEVER-PERSIST"}'), throwsA(isA<FileSystemException>()));
    expect(await keep.read(), '{"initial":true}');
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('preserves existing copy when verified stat mode is broader than 0600', () async {
    final file = File('${dir.path}/sdk-spaces.json');
    final keep = FileSdkKeep(file);
    await keep.write('{"kept":1}');

    final broad = File('${dir.path}/broad.txt')..writeAsStringSync('');
    if (!Platform.isWindows) Process.runSync('chmod', ['644', broad.path]);
    final broadStat = broad.statSync();

    final badStat = FileSdkKeep(
      file,
      isWindows: false,
      runProcess: (_, _) async => ProcessResult(0, 0, '', ''),
      stat: (_) async => broadStat,
    );
    await expectLater(badStat.write('{"secret":"BROAD-LEAK"}'), throwsA(isA<FileSystemException>()));
    expect(await keep.read(), '{"kept":1}');
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('rejects symlink target without modifying pointed-to file', () async {
    if (Platform.isWindows) return;
    final victim = File('${dir.path}/victim.json')..writeAsStringSync('{"victim":true}');
    final link = Link('${dir.path}/sdk-spaces.json')..createSync(victim.path);
    final keep = FileSdkKeep(File(link.path));

    await expectLater(keep.write('{"secret":"NO"}'), throwsA(isA<PrivateFileException>()));
    expect(FileSystemEntity.typeSync(link.path, followLinks: false), FileSystemEntityType.link);
    expect(victim.readAsStringSync(), '{"victim":true}');
    expect(dir.listSync(followLinks: false).where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('enforces and verifies Windows ACL on Windows without calling chmod and fails closed on ACL errors', () async {
    final file = File('${dir.path}/sdk-spaces.json');
    final acls = <String, List<String>>{
      file.path: [r'WINBOX\admin:(F)'],
    };
    var chmodCalls = 0;
    var icaclsCalls = 0;

    final winKeep = FileSdkKeep(
      file,
      isWindows: true,
      runProcess: (exe, args) {
        if (exe.contains('chmod')) chmodCalls++;
        if (exe == 'icacls') icaclsCalls++;
        return _fakeWinAcl(exe, args, acls);
      },
    );
    await winKeep.write('{"win":true}');
    expect(chmodCalls, 0);
    expect(icaclsCalls, greaterThan(0));
    expect(await winKeep.read(), '{"win":true}');
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);

    // If Windows ACL enforcement fails (icacls access denied), preserve previous copy.
    final deniedKeep = FileSdkKeep(
      file,
      isWindows: true,
      runProcess: (exe, args) => _fakeWinAcl(exe, args, <String, List<String>>{}, failIcacls: true),
    );
    await expectLater(deniedKeep.write('{"win":"DENIED"}'), throwsA(isA<PrivateFileException>()));
    expect(await winKeep.read(), '{"win":true}');
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);

    // If Windows ACL verification fails (e.g. Everyone remains), preserve previous copy.
    final leakyKeep = FileSdkKeep(
      file,
      isWindows: true,
      runProcess: (exe, args) => _fakeWinAcl(exe, args, <String, List<String>>{}, extraPrincipal: 'Everyone:(F)'),
    );
    await expectLater(leakyKeep.write('{"win":"NEVER"}'), throwsA(isA<PrivateFileException>()));
    expect(await winKeep.read(), '{"win":true}');
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });

  test('preserves iOS sandbox model without invoking chmod or icacls', () async {
    final file = File('${dir.path}/sdk-spaces.json');
    var processCalls = 0;
    final iosKeep = FileSdkKeep(
      file,
      accessModel: PrivateAccessModel.iosSandbox,
      runProcess: (_, _) async {
        processCalls++;
        return ProcessResult(0, 1, '', 'unexpected');
      },
    );
    await iosKeep.write('{"ios":true}');
    expect(processCalls, 0);
    expect(await iosKeep.read(), '{"ios":true}');
    expect(dir.listSync().where((e) => e.path.endsWith('.tmp')), isEmpty);
  });
}
