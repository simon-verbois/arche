import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

class TextPage {
  const TextPage(this.start, this.end, this.firstLine, this.lastLine);
  final int start, end, firstLine, lastLine;
}

class TextMatch {
  const TextMatch(this.page, this.line, this.excerpt);
  final int page, line;
  final String excerpt;
}

class TextMatches {
  const TextMatches(this.total, this.items);
  final int total;
  final List<TextMatch> items;
}

class TextDocument {
  TextDocument(this.file, {this.pageBytes = 512 * 1024})
    : assert(pageBytes >= 4);
  final File file;
  final int pageBytes;
  late final Future<List<TextPage>> pages = compute(_indexPages, (
    file.path,
    pageBytes,
  ));

  Future<String> read(TextPage page) async {
    final handle = await file.open();
    try {
      await handle.setPosition(page.start);
      return utf8
          .decode(
            await handle.read(page.end - page.start),
            allowMalformed: true,
          )
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n');
    } finally {
      await handle.close();
    }
  }

  Future<TextMatches> find(
    String term, {
    required bool Function() canceled,
  }) async {
    final index = await pages;
    final pattern = RegExp(RegExp.escape(term), caseSensitive: false);
    var total = 0, page = 0, number = 1;
    final results = <TextMatch>[];
    final lines = file
        .openRead()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    await for (final line in lines) {
      if (canceled()) break;
      while (page + 1 < index.length && index[page].lastLine < number) {
        page++;
      }
      final match = pattern.firstMatch(line);
      if (match != null) {
        total++;
        if (results.length < 500) {
          final start = math.max(0, match.start - 40);
          final end = math.min(line.length, match.end + 110);
          var matchPage = page;
          var position = match.start;
          while (matchPage + 1 < index.length &&
              index[matchPage + 1].firstLine == number) {
            final lastPart = (await read(index[matchPage])).split('\n').last;
            if (position < lastPart.length) break;
            position -= lastPart.length;
            matchPage++;
          }
          results.add(
            TextMatch(
              matchPage,
              number,
              '${start == 0 ? '' : '…'}${line.substring(start, end)}${end == line.length ? '' : '…'}',
            ),
          );
        }
      }
      number++;
    }
    return TextMatches(total, results);
  }
}

List<TextPage> _indexPages((String, int) input) {
  final file = File(input.$1).openSync();
  try {
    final size = file.lengthSync();
    var start = 0, line = 1;
    final pages = <TextPage>[];
    while (start < size) {
      file.setPositionSync(start);
      final chunk = file.readSync(input.$2 + 4);
      var end = math.min(input.$2, chunk.length);
      if (start + end < size) {
        // Prefer a complete line. Split unusually long lines at a UTF-8 boundary.
        final newline = math.max(
          chunk.lastIndexOf(10, end - 1),
          chunk.lastIndexOf(13, end - 1),
        );
        if (newline >= end ~/ 2) {
          end = newline + 1;
        } else {
          while (end < chunk.length && chunk[end] & 0xc0 == 0x80) {
            end++;
          }
        }
      }
      if (end < chunk.length && chunk[end - 1] == 13 && chunk[end] == 10) end++;
      final first = line;
      for (var index = 0; index < end; index++) {
        if (chunk[index] == 10 ||
            chunk[index] == 13 &&
                (index + 1 == chunk.length || chunk[index + 1] != 10)) {
          line++;
        }
      }
      final next = start + end;
      pages.add(
        TextPage(
          start,
          next,
          first,
          line -
              (next < size && (chunk[end - 1] == 10 || chunk[end - 1] == 13)
                  ? 1
                  : 0),
        ),
      );
      start = next;
    }
    return pages.isEmpty ? [const TextPage(0, 0, 1, 1)] : pages;
  } finally {
    file.closeSync();
  }
}
