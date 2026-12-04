import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';

const maxArchiveFiles = 1000;
const maxArchiveBytes = 2 * 1024 * 1024 * 1024;

class ExtractedArchiveFile {
  const ExtractedArchiveFile(this.name, this.path);
  final String name;
  final String path;
}

class ExtractedArchive {
  const ExtractedArchive(this.files, this.directories);
  final List<ExtractedArchiveFile> files;
  final Set<String> directories;
}

List<String> _safeParts(String name) {
  if (name.contains('\x00')) throw const FormatException('Archive path');
  final normalized = name.replaceAll('\\', '/');
  if (normalized.startsWith('/') ||
      RegExp(r'^[a-zA-Z]:').hasMatch(normalized)) {
    throw const FormatException('Archive path');
  }
  final parts = normalized.split('/').where((part) => part.isNotEmpty).toList();
  if (parts.any((part) => part == '.' || part == '..')) {
    throw const FormatException('Archive path');
  }
  return parts;
}

ExtractedArchive extractZipArchive((String, String) inputs) {
  final input = InputFileStream(inputs.$1);
  try {
    final zip = ZipDecoder().decodeStream(input);
    final entries = <({ArchiveFile source, String name, String path})>[];
    final directories = <String>{};
    final names = <String>{};
    var totalBytes = 0;

    void addDirectory(String name) {
      final parts = _safeParts(name);
      for (var index = 1; index <= parts.length; index++) {
        final directory = parts.take(index).join('/');
        if (names.contains(directory)) {
          throw const FormatException('Duplicate archive path');
        }
        directories.add(directory);
      }
    }

    for (final entry in zip.files) {
      if (entry.isSymbolicLink) continue;
      if (!entry.isFile) {
        addDirectory(entry.name);
        continue;
      }
      final parts = _safeParts(entry.name);
      if (parts.isEmpty) throw const FormatException('Archive path');
      final name = parts.join('/');
      if (!names.add(name) || directories.contains(name)) {
        throw const FormatException('Duplicate archive path');
      }
      if (entry.size < 0 || entry.size > maxArchiveBytes) {
        throw const FormatException('Archive member size');
      }
      totalBytes += entry.size;
      if (totalBytes > maxArchiveBytes || names.length > maxArchiveFiles) {
        throw const FormatException('Archive size');
      }
      if (parts.length > 1) {
        addDirectory(parts.take(parts.length - 1).join('/'));
      }
      entries.add((source: entry, name: name, path: '${inputs.$2}/$name'));
    }

    final files = <ExtractedArchiveFile>[];
    for (final entry in entries) {
      final file = File(entry.path)..parent.createSync(recursive: true);
      final output = _LimitedOutputFileStream(file, entry.source.size);
      try {
        entry.source.writeContent(output);
      } finally {
        output.closeSync();
      }
      if (file.lengthSync() != entry.source.size) {
        throw const FormatException('Archive member content');
      }
      files.add(ExtractedArchiveFile(entry.name, file.path));
    }
    return ExtractedArchive(files, directories);
  } finally {
    input.closeSync();
  }
}

class _LimitedOutputFileStream extends OutputStream {
  _LimitedOutputFileStream(this.file, this.maxLength)
    : output = OutputFileStream(file.path),
      super(byteOrder: ByteOrder.littleEndian);
  final File file;
  final int maxLength;
  final OutputFileStream output;
  var written = 0;

  void _add(int count) {
    written += count;
    if (written > maxLength) throw const FormatException('Archive member size');
  }

  @override
  int get length => output.length;
  @override
  bool get isOpen => output.isOpen;
  @override
  void clear() => output.clear();
  @override
  Future<void> close() => output.close();
  @override
  void closeSync() => output.closeSync();
  @override
  void flush() => output.flush();
  @override
  void reserve(int total) => output.reserve(total);
  @override
  Uint8List subset(int start, [int? end]) => output.subset(start, end);

  @override
  void writeByte(int value) {
    _add(1);
    output.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _add(length ?? bytes.length);
    output.writeBytes(bytes, length: length);
  }

  @override
  void writeRange(Uint8List bytes, int start, int end) {
    _add(end - start);
    output.writeRange(bytes, start, end);
  }

  @override
  void writeStream(InputStream stream) {
    final held = stream.position;
    final chunk = Uint8List(128 * 1024);
    try {
      while (!stream.isEOS) {
        final count = stream.readInto(chunk, 0, chunk.length);
        if (count <= 0) break;
        writeBytes(chunk, length: count);
      }
    } finally {
      stream.setPosition(held);
    }
  }

  @override
  void writeBackReference(int distance, int count) {
    _add(count);
    output.writeBackReference(distance, count);
  }
}
