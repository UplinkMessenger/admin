import 'dart:io';

import 'package:ghost_messaging/desktop/private_file_writer.dart';

import 'sdk_spaces.dart';

/// The SDK spaces in a file of Uplink Admin's folder that only this computer's person may read (verified owner-only
/// permissions via [PrivateFileWriter]), written whole each time through an exclusively created sibling temporary file.
class FileSdkKeep implements SdkKeep {
  FileSdkKeep(
    this.file, {
    bool? isWindows,
    PrivateAccessModel? accessModel,
    PrivateProcessRunner? runProcess,
    PrivateFileStat? stat,
    PrivateEntityType? entityType,
  }) : _writer = PrivateFileWriter(
         isWindows: isWindows,
         accessModel: accessModel,
         runProcess: runProcess,
         stat: stat,
         entityType: entityType,
       );

  final File file;
  final PrivateFileWriter _writer;

  @override
  Future<String?> read() async {
    if (await FileSystemEntity.isLink(file.path)) throw const PrivateFileException('Unexpected link in owner key store.');
    try {
      return await file.readAsString();
    } on PathNotFoundException {
      return null;
    }
  }

  @override
  Future<void> write(String json) => _writer.writePrivateFile(file, json);
}
