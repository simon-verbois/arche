import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:folira/ui/text_document.dart';

void main() {
  test(
    'keeps global line numbers and Unicode across page boundaries',
    () async {
      final temp = await Directory.systemTemp.createTemp('folira-reader');
      addTearDown(() => temp.delete(recursive: true));
      final longLine = '${'é🙂' * 40}mot-Cible';
      final file = await File('${temp.path}/notes.txt')
          .writeAsString('première\r\n$longLine\r\ndernière cible\nfin');
      final document = TextDocument(file, pageBytes: 64);
      final pages = await document.pages;
      expect(pages.length, greaterThan(3));
      final restored = (await Future.wait(pages.map(document.read))).join();
      expect(restored, 'première\n$longLine\ndernière cible\nfin');

      final matches = await document.find('CIBLE', canceled: () => false);
      expect(matches.total, 2);
      expect(matches.items.map((entry) => entry.line), [2, 3]);
      expect(matches.items.first.page, greaterThan(0));
      expect(
        await document.read(pages[matches.items.first.page]),
        contains('Cible'),
      );
      expect(pages[matches.items.last.page].lastLine, greaterThanOrEqualTo(3));
    },
  );
}
