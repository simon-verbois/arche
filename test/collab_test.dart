import 'package:arche/cloud/collab.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tags and locks are read from a PROPFIND response', () {
    final files = parseDavResponse(
      '<?xml version="1.0"?><d:multistatus xmlns:d="DAV:" '
      'xmlns:oc="http://owncloud.org/ns">'
      '<d:response><d:href>/dav/spaces/x/a.txt</d:href><d:propstat><d:prop>'
      '<oc:fileid>a</oc:fileid><oc:tags>Work, Private,</oc:tags>'
      '<d:lockdiscovery><d:activelock><d:lockscope><d:exclusive/></d:lockscope>'
      '<d:owner>Ana</d:owner></d:activelock></d:lockdiscovery>'
      '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
      '<d:response><d:href>/dav/spaces/x/b.txt</d:href><d:propstat><d:prop>'
      '<oc:fileid>b</oc:fileid><oc:tags/><d:lockdiscovery/>'
      '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>'
      '</d:multistatus>',
      Uri.parse('https://example.org'),
    );
    expect(files[0].tags, ['Work', 'Private']);
    expect(files[0].lock, 'Ana');
    expect(files[0].locked, isTrue);
    expect(files[1].tags, isEmpty);
    expect(files[1].locked, isFalse);
    final copy = CloudFile.fromJson(files[0].toJson());
    expect(copy.tags, files[0].tags);
    expect(copy.lock, 'Ana');
  });

  test('events are parsed from the lines of a stream', () async {
    final events = await parseServerEvents(
      Stream.fromIterable([
        ': keep-alive',
        'event: share-created',
        r'data: {"itemid":"a$b"}',
        '',
        'data: not json',
        '',
        'event: userlog-notification',
        'data: {"notification_id":"1",',
        'data: "subject":"x"}',
        '',
      ]),
    ).toList();
    expect(events.map((e) => e.type), [
      'share-created',
      'userlog-notification',
    ]);
    expect(events.first.data['itemid'], 'a\$b');
    expect(events.last.data['notification_id'], '1');
  });

  test('a search query combines the words and the filters', () {
    expect(buildSearchQuery('report'), 'report');
    expect(
      buildSearchQuery(
        ' report ',
        type: 'image',
        since: DateTime(2026, 3, 7),
        tag: 'Work "A"',
      ),
      'report AND mediatype:image AND mtime>=2026-03-07 AND tag:"Work A"',
    );
    expect(buildSearchQuery('', tag: 'x'), 'tag:"x"');
    expect(buildSearchQuery(' '), '');
  });

  test('an activity message names what it is about', () {
    final activity = Activity.fromJson({
      'id': '1',
      'times': {'recordedTime': '2026-12-01T10:00:00Z'},
      'template': {
        'message': '{user} shared {resource} with {sharee} {unknown}',
        'variables': {
          'user': {'displayName': 'Ana'},
          'resource': {'name': 'plan.pdf'},
          'sharee': {'displayName': 'Bob'},
        },
      },
    });
    expect(activity.text, 'Ana shared plan.pdf with Bob {unknown}');
    expect(activity.user, 'Ana');
    expect(activity.time, DateTime.utc(2026, 12, 1, 10));
  });

  test('an activity the server does not attribute names no one', () {
    final activity = Activity.fromJson({
      'id': '2',
      'template': {
        'message': '{user} added {resource} to {folder}',
        'variables': {
          'user': {'id': 'gone'},
          'resource': {'name': 'ID.pdf'},
          'folder': {'name': 'Papers'},
        },
      },
    });
    expect(activity.user, isNull);
    expect(activity.textFor('Someone'), 'Someone added ID.pdf to Papers');
  });

  test('a search summary loses its markup', () {
    expect(
      cleanSummary('…the <c0>budget</c0>\n  report…'),
      '…the budget report…',
    );
    expect(cleanSummary('  '), isNull);
    expect(cleanSummary(null), isNull);
  });

  test('a notification keeps its actions', () {
    final notification = AppNotification.fromJson({
      'notification_id': 'n1',
      'subject': 'Share',
      'message': 'Ana shared a folder',
      'object_type': 'ocm_share',
      'datetime': '2026-12-01T10:00:00Z',
      'actions': [
        {
          'label': 'Accept',
          'link': '/x/accept',
          'type': 'post',
          'primary': true,
        },
        {'label': 'Broken'},
      ],
    });
    expect(notification.actions, hasLength(1));
    expect(notification.actions.single.method, 'POST');
    expect(notification.actions.single.primary, isTrue);
  });
}
