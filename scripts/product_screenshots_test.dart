import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/storage.dart';
import 'package:arche/main.dart';
import 'package:arche/ui/home.dart';
import 'package:arche/ui/preferences.dart';
import 'package:arche/ui/reader.dart';
import 'package:arche/ui/style.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _server = Uri.https('example.org');
final _personalRoot = _server.resolve('/dav/spaces/personal');
final _account = Account(
  _server,
  'demo',
  'Demo',
  'client',
  _server.origin,
  const [],
  'demo',
  null,
  null,
  basic: true,
);
final _spaces = [
  Space({'id': 'personal', 'driveType': 'personal'}, _server),
  for (final (id, name, description) in [
    ('garden', 'Community garden', 'Planting plans and volunteer guides'),
    ('home', 'Home renovation', 'Quotes, drawings and receipts'),
    ('research', 'Research', 'Working notes and reference documents'),
  ])
    Space({
      'id': id,
      'driveType': 'project',
      'name': name,
      'description': description,
    }, _server),
];
final _folders = ['Archives', 'Documents', 'Project notes', 'Photos', 'Travel'];

class _ScreenshotCloud extends OpenCloud {
  _ScreenshotCloud() : super(Sessions(), _account);

  final folder = CloudFile(
    uri: _personalRoot,
    name: 'My files',
    folder: true,
    permissions: 'K',
  );
  final children = <CloudFile>[
    for (final name in _folders)
      CloudFile(uri: childUri(_personalRoot, [name]), name: name, folder: true),
  ];

  @override
  Future<FolderListing> list(Uri uri) async => FolderListing(folder, children);
}

class _ReaderStorage extends AccountStorage {
  _ReaderStorage(this.document) : super(_ScreenshotCloud(), document.parent);
  final File document;
  @override
  Future<File> fileFor(CloudFile file, {bool allowStale = true}) async =>
      document;
}

// Route the app's HTTPS requests to the local fixture. No external host is
// reachable through this client.
class _FixtureHttpClient implements HttpClient {
  _FixtureHttpClient(this.client, this.port);

  final HttpClient client;
  final int port;

  @override
  set connectionTimeout(Duration? timeout) =>
      client.connectionTimeout = timeout;

  @override
  set idleTimeout(Duration timeout) => client.idleTimeout = timeout;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (url.origin != _server.origin) throw StateError('Unexpected URL: $url');
    return client.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  void close({bool force = false}) => client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FixtureHttpOverrides extends HttpOverrides {
  _FixtureHttpOverrides(this.port);

  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FixtureHttpClient(super.createHttpClient(context), port);
}

String _davEntry(String name, {required bool folder, bool root = false}) {
  final uri = root ? _personalRoot : childUri(_personalRoot, [name]);
  return '''
    <d:response><d:href>${uri.path}</d:href><d:propstat><d:prop>
    <d:displayname>$name</d:displayname>
    <d:resourcetype>${folder ? '<d:collection/>' : ''}</d:resourcetype>
    <oc:permissions>${folder ? 'K' : 'R'}</oc:permissions>
    ${folder ? '' : '<d:getcontentlength>17280</d:getcontentlength>'}
    </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>''';
}

Future<void> _serveFixture(HttpRequest request) async {
  await request.drain<void>();
  final response = request.response;
  switch (request.uri.path) {
    case '/graph/v1.0/me/drives':
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode({'value': _spaces.map((space) => space.data).toList()}),
      );
    case '/dav/spaces/personal':
      response.statusCode = 207;
      response.headers.contentType = ContentType('application', 'xml');
      response.write('''
        <d:multistatus xmlns:d="DAV:" xmlns:oc="http://owncloud.org/ns">
        ${_davEntry('My files', folder: true, root: true)}
        ${_folders.map((name) => _davEntry(name, folder: true)).join()}
        ${['Garden plan.pdf', 'Project notes.md', 'Winter photos.zip'].map((name) => _davEntry(name, folder: false)).join()}
        </d:multistatus>''');
    case '/api/v0/settings/permissions-list':
    case '/ocs/v1.php/cloud/capabilities':
      response.headers.contentType = ContentType.json;
      response.write('{}');
    default:
      response.statusCode = HttpStatus.notFound;
  }
  await response.close();
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var attempt = 0; attempt < 100 && finder.evaluate().isEmpty; attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(finder, findsOneWidget);
}

Future<void> _capture(String name) => expectLater(
  find.byType(MaterialApp),
  matchesGoldenFile('../docs/illustrations/$name.png'),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // The site and the README show the dark identity.
  final dispatcher = TestWidgetsFlutterBinding.instance.platformDispatcher;
  setUp(() => dispatcher.platformBrightnessTestValue = Brightness.dark);
  tearDown(dispatcher.clearPlatformBrightnessTestValue);

  setUpAll(() async {
    for (final (family, asset) in [
      ('Inter', 'assets/fonts/Inter.ttf'),
      ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
      (
        'packages/lucide_icons_flutter/Lucide',
        'packages/lucide_icons_flutter/assets/lucide.ttf',
      ),
    ]) {
      final loader = FontLoader(family)..addFont(rootBundle.load(asset));
      await loader.load();
    }
  });

  Future<void> configure(WidgetTester tester) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(780, 1688);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    // This opt-in widget test lives outside the default test directory.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({'language': 'en'});
  }

  Widget wrap(Widget child) => MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('en'),
    supportedLocales: const [Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: const Palette(true).theme(),
    home: child,
  );

  testWidgets('files, spaces and transfers screenshots', (tester) async {
    await configure(tester);
    final preferences = Preferences(await SharedPreferences.getInstance());
    addTearDown(preferences.dispose);
    final sessions = Sessions()
      ..accounts.add(_account)
      ..active = _account.id;
    final directory = Directory.systemTemp.createTempSync('arche-screenshot-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final accountDir = Directory('${directory.path}/accounts/${_account.id}')
      ..createSync(recursive: true);
    final transfers = [
      for (final (name, kind, status, received) in [
        ('Winter photos.zip', TransferKind.upload, TransferStatus.paused, 62),
        ('Garden plan.pdf', TransferKind.offline, TransferStatus.done, 100),
        ('Project notes.md', TransferKind.download, TransferStatus.done, 100),
      ])
        Transfer(name, kind, childUri(_personalRoot, [name]), name, name)
          ..status = status
          ..received = received
          ..total = 100,
    ];
    File('${accountDir.path}/state.json').writeAsStringSync(
      jsonEncode({
        'transfers': transfers.map((item) => item.toJson()).toList(),
      }),
    );

    final messenger = tester.binding.defaultBinaryMessenger;
    for (final (channel, result) in <(MethodChannel, Object?)>[
      (const MethodChannel('plugins.flutter.io/path_provider'), directory.path),
      (
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        null,
      ),
      (const MethodChannel('dev.fluttercommunity.plus/connectivity'), ['wifi']),
    ]) {
      messenger.setMockMethodCallHandler(channel, (_) async => result);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    final server = (await tester.runAsync(() async {
      final fixture = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      fixture.listen(_serveFixture);
      return fixture;
    }))!;
    try {
      await tester.runAsync(
        () => HttpOverrides.runWithHttpOverrides(() async {
          await tester.pumpWidget(Arche(preferences, sessions));
          await _waitFor(tester, find.text('Garden plan.pdf'));
        }, _FixtureHttpOverrides(server.port)),
      );
      await tester.pumpAndSettle();
      await _capture('files');

      await tester.tap(find.text('Spaces'));
      await tester.pumpAndSettle();
      expect(find.text('Community garden'), findsOneWidget);
      await _capture('spaces');

      await tester.tap(find.byIcon(LucideIcons.menu));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tasks'));
      await tester.pumpAndSettle();
      expect(find.text('Winter photos.zip'), findsOneWidget);
      await _capture('transfers');
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.runAsync(() => server.close(force: true));
    }
  });

  testWidgets('share screenshot', (tester) async {
    await configure(tester);
    final storage = AccountStorage(_ScreenshotCloud(), Directory.systemTemp);
    addTearDown(storage.dispose);
    await tester.pumpWidget(
      wrap(
        DestinationPage(
          store: storage,
          spaces: _spaces,
          exclude: const [],
          showHidden: false,
          errorText: (error) => '$error',
        ),
      ),
    );
    await tester.tap(find.text('My files'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('New folder'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'Garden photos');
    await tester.pump(const Duration(milliseconds: 600));
    await _capture('share');
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Cancel'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('reader screenshot', (tester) async {
    await configure(tester);
    final preferences = Preferences(await SharedPreferences.getInstance());
    addTearDown(preferences.dispose);
    final directory = Directory.systemTemp.createTempSync('arche-screenshot-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final source = File('${directory.path}/Project notes.md');
    source.writeAsStringSync('''# Field notes

Community garden · December 2026

## Winter planting

The north bed is ready for garlic. Leave the south bed covered until spring.

## Saturday checklist

- Label the seed trays
- Photograph the new beds
- Share the planting plan

**Next meeting:** Saturday at 10:00.''');
    final file = CloudFile(
      uri: Uri.parse('https://example.org/Project-notes.md'),
      name: 'Project notes.md',
      folder: false,
      mime: 'text/markdown',
    );
    final storage = _ReaderStorage(source);
    addTearDown(storage.dispose);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        wrap(
          ReaderPage(
            file: file,
            storage: storage,
            preferences: preferences,
            siblings: [file],
            share: (_) async {},
            open: (_) async {},
          ),
        ),
      );
      await _waitFor(tester, find.text('Field notes', findRichText: true));
    });
    await tester.pumpAndSettle();
    await _capture('reader');
  });
}
