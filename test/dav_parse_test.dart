import 'package:flutter_test/flutter_test.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';

void main() {
  test('big PROPFIND responses parse off the UI isolate with the same result', () async {
    final cloud = OpenCloud(
      Sessions(),
      Account(
        Uri.parse('https://example.org'),
        'user',
        'User',
        'client',
        'https://example.org',
        const [],
        'token',
        null,
        null,
        basic: true,
      ),
    );
    String xml(int count) {
      final out = StringBuffer(
        '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">',
      );
      for (var i = 0; i < count; i++) {
        out.write(
          '<d:response><d:href>/dav/spaces/x/Fichier_$i.pdf</d:href><d:propstat><d:prop>'
          '<oc:fileid>id$i</oc:fileid><d:getcontentlength>${1000 + i}</d:getcontentlength>'
          '<d:getlastmodified>Mon, 01 Dec 2025 10:00:00 GMT</d:getlastmodified>'
          '<d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
        );
      }
      // Entries of another origin are dropped.
      out.write(
        '<d:response><d:href>https://evil.example/x</d:href><d:propstat><d:prop><oc:fileid>z</oc:fileid></d:prop>'
        '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>',
      );
      return out.toString();
    }

    final big = xml(800);
    expect(big.length, greaterThan(64 * 1024));
    final sync = cloud.parseDav(big);
    final async = await cloud.parseDavAsync(big);
    expect(async.length, 800);
    expect(
      async.map((file) => (file.name, file.id, file.size, file.modified)),
      sync.map((file) => (file.name, file.id, file.size, file.modified)),
    );
    final small = xml(3);
    expect((await cloud.parseDavAsync(small)).length, 3);
  });
}
