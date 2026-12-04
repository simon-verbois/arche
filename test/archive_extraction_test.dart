import 'dart:io';

import 'package:archive/archive.dart';
import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:folira/cloud/archive.dart';

void main() {
  late Directory temporary;

  setUp(
    () async => temporary = await Directory.systemTemp.createTemp('zip-test-'),
  );
  tearDown(() async {
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  String writeArchive(String name, Archive archive) {
    final file = File('${temporary.path}/$name')
      ..writeAsBytesSync(ZipEncoder().encode(archive));
    return file.path;
  }

  test('extracts files and directories without following symbolic links', () {
    final archive = Archive()
      ..addFile(ArchiveFile.string('docs/note.txt', 'Bonjour'))
      ..addFile(ArchiveFile.bytes('docs/empty.txt', <int>[]))
      ..addFile(ArchiveFile.directory('empty/'))
      ..addFile(ArchiveFile.symlink('shortcut', 'docs/note.txt'));
    final output = Directory('${temporary.path}/output')..createSync();
    final result = extractZipArchive((
      writeArchive('valid.zip', archive),
      output.path,
    ));

    expect(result.files.map((file) => file.name), [
      'docs/note.txt',
      'docs/empty.txt',
    ]);
    expect(File('${output.path}/docs/note.txt').readAsStringSync(), 'Bonjour');
    expect(File('${output.path}/docs/empty.txt').lengthSync(), 0);
    expect(result.directories, containsAll(['docs', 'empty']));
    expect(File('${output.path}/shortcut').existsSync(), isFalse);
  });

  test('rejects parent and absolute paths before extracting anything', () {
    for (final name in ['../escape.txt', '/absolute.txt', 'C:/drive.txt']) {
      final archive = Archive()..addFile(ArchiveFile.string(name, 'unsafe'));
      final output = Directory('${temporary.path}/${name.hashCode}')
        ..createSync();
      expect(
        () => extractZipArchive((
          writeArchive('${name.hashCode}.zip', archive),
          output.path,
        )),
        throwsFormatException,
      );
      expect(output.listSync(recursive: true), isEmpty);
    }
  });

  test('rejects duplicate normalized paths', () {
    final archive = Archive()
      ..addFile(ArchiveFile.string('docs/note.txt', 'first'))
      ..addFile(ArchiveFile.string('docs//note.txt', 'second'));
    final output = Directory('${temporary.path}/duplicates')..createSync();
    expect(
      () => extractZipArchive((
        writeArchive('duplicates.zip', archive),
        output.path,
      )),
      throwsFormatException,
    );
    expect(output.listSync(recursive: true), isEmpty);
  });

  test('rejects file and folder conflicts', () {
    final archive = Archive()
      ..addFile(ArchiveFile.string('docs/note.txt', 'nested'))
      ..addFile(ArchiveFile.string('docs', 'file'));
    final output = Directory('${temporary.path}/conflicts')..createSync();
    expect(
      () => extractZipArchive((
        writeArchive('conflicts.zip', archive),
        output.path,
      )),
      throwsFormatException,
    );
    expect(output.listSync(recursive: true), isEmpty);
  });

  test('rejects archives with too many files', () {
    final archive = Archive();
    for (var index = 0; index <= maxArchiveFiles; index++) {
      archive.addFile(ArchiveFile.bytes('file-$index.txt', <int>[]));
    }
    final output = Directory('${temporary.path}/limits')..createSync();
    expect(
      () =>
          extractZipArchive((writeArchive('limits.zip', archive), output.path)),
      throwsFormatException,
    );
    expect(output.listSync(recursive: true), isEmpty);
  });
}
