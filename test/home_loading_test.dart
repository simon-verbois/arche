import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';
import 'package:arche/cloud/storage.dart';
import 'package:arche/main.dart';
import 'package:arche/ui/preferences.dart';

class _FixtureClient implements HttpClient {
  _FixtureClient(this.client, this.port);

  final HttpClient client;
  final int port;

  @override
  set connectionTimeout(Duration? value) => client.connectionTimeout = value;

  @override
  set idleTimeout(Duration value) => client.idleTimeout = value;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) => client.openUrl(
    method,
    url.replace(scheme: 'http', host: '127.0.0.1', port: port),
  );

  @override
  void close({bool force = false}) => client.close(force: force);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FixtureNetwork extends HttpOverrides {
  _FixtureNetwork(this.port);

  final int port;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FixtureClient(super.createHttpClient(context), port);
}

Future<void> _pumpUntil(WidgetTester tester, Finder target) async {
  for (var attempt = 0; attempt < 100 && target.evaluate().isEmpty; attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await tester.pump();
  }
  expect(target, findsOneWidget);
}

void main() {
  for (final (layout, empty) in [
    ('list', false),
    ('grid', false),
    ('list', true),
  ]) {
    testWidgets(
      'cached $layout loads together and only scrolls on overflow (empty: $empty)',
      (tester) async {
        debugDefaultTargetPlatformOverride = layout == 'grid'
            ? TargetPlatform.iOS
            : TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 940);
        tester.view.padding = tester.view.viewPadding = const FakeViewPadding(
          top: 24,
          bottom: 20,
        );
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({
          'language': 'en',
          'layout': layout,
        });
        final preferences = Preferences(await SharedPreferences.getInstance());
        addTearDown(preferences.dispose);
        final origin = Uri.https('example.org');
        final account = Account(
          origin,
          'demo',
          'Demo',
          'client',
          origin.origin,
          const [],
          'demo',
          null,
          null,
          basic: true,
        );
        final sessions = Sessions()
          ..accounts.add(account)
          ..active = account.id;
        final space = Space({
          'id': 'personal',
          'driveType': 'personal',
        }, origin);
        final root = space.root;
        final folder = CloudFile(
          uri: root,
          name: 'My files',
          folder: true,
          permissions: 'K',
        );
        final listing = FolderListing(folder, [
          if (!empty)
            CloudFile(
              uri: childUri(root, ['cached.txt']),
              name: 'cached.txt',
              folder: false,
            ),
          CloudFile(
            uri: childUri(root, ['.hidden.txt']),
            name: '.hidden.txt',
            folder: false,
          ),
        ]);
        final directory = Directory.systemTemp.createTempSync('arche-home-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final accountPath = '${directory.path}/accounts/${account.id}';
        final listingFile = File(
          '$accountPath/listings/${digest(OpenCloud.pathKey(root))}.json',
        )..createSync(recursive: true);
        listingFile.writeAsStringSync(jsonEncode(listing.toJson()));
        File('$accountPath/spaces.json').writeAsStringSync(
          jsonEncode({
            'spaces': [space.data],
          }),
        );

        final createdFolder = childUri(root, ['Created']);
        if (empty) {
          final pending = Transfer(
            'pending',
            TransferKind.upload,
            childUri(createdFolder, ['pending.txt']),
            'pending.txt',
            '',
          )..status = TransferStatus.paused;
          File('$accountPath/state.json').writeAsStringSync(
            jsonEncode({
              'transfers': [pending.toJson()],
            }),
          );
        }

        final messenger = tester.binding.defaultBinaryMessenger;
        for (final (channel, result) in <(MethodChannel, Object?)>[
          (
            const MethodChannel('plugins.flutter.io/path_provider'),
            directory.path,
          ),
          (
            const MethodChannel(
              'dev.fluttercommunity.plus/connectivity_status',
            ),
            null,
          ),
          (
            const MethodChannel('dev.fluttercommunity.plus/connectivity'),
            ['wifi'],
          ),
        ]) {
          messenger.setMockMethodCallHandler(channel, (_) async => result);
          addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        }

        final allowDrives = Completer<void>();
        final allowFolder = Completer<void>();
        var rootRequests = 0;
        var madeFolder = false;
        final server = (await tester.runAsync(() async {
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          server.listen((request) async {
            await request.drain<void>();
            final response = request.response;
            if (request.uri.path == '/graph/v1.0/me/drives') {
              await allowDrives.future;
              response.headers.contentType = ContentType.json;
              response.write(
                jsonEncode({
                  'value': [space.data],
                }),
              );
            } else if (request.method == 'MKCOL' &&
                request.uri.path == createdFolder.path) {
              madeFolder = true;
              response.statusCode = HttpStatus.created;
            } else if (request.uri.path == root.path ||
                (madeFolder && request.uri.path == createdFolder.path)) {
              final isRoot = request.uri.path == root.path;
              if (isRoot) {
                rootRequests++;
                await allowFolder.future;
              }
              response.statusCode = 207;
              response.headers.contentType = ContentType('application', 'xml');
              String entry(String uri, String name, {bool folder = false}) =>
                  '''
              <d:response><d:href>$uri</d:href><d:propstat><d:prop>
              <d:displayname>$name</d:displayname>
              <d:resourcetype>${folder ? '<d:collection/>' : ''}</d:resourcetype>
              <d:permissions>K</d:permissions>
              </d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
            ''';
              response.write('''
              <d:multistatus xmlns:d="DAV:">
              ${entry(request.uri.path, isRoot ? 'My files' : 'Created', folder: true)}
              ${isRoot ? List.generate(8, (index) {
                      final name = index == 1 && layout == 'list' && !empty ? 'file 2.ZIP' : 'file ${index + 1}.txt';
                      return entry('${root.path}/$name', name);
                    }).join() : ''}
              ${isRoot && madeFolder ? entry(createdFolder.path, 'Created', folder: true) : ''}
              </d:multistatus>
            ''');
            } else {
              response.statusCode = HttpStatus.notFound;
            }
            await response.close();
          });
          return server;
        }))!;
        try {
          await tester.runAsync(
            () => HttpOverrides.runWithHttpOverrides(() async {
              await tester.pumpWidget(Arche(preferences, sessions));
              final cached = find.text(
                empty ? 'This folder is empty' : 'cached.txt',
              );
              await _pumpUntil(tester, cached);
              expect(find.text('.hidden.txt'), findsNothing);

              allowDrives.complete();
              for (
                var attempt = 0;
                attempt < 100 && rootRequests == 0;
                attempt++
              ) {
                await Future<void>.delayed(const Duration(milliseconds: 10));
                await tester.pump();
              }
              expect(rootRequests, 1);
              expect(cached, findsOneWidget);

              allowFolder.complete();
              await _pumpUntil(tester, find.text('file 8.txt'));
              expect(cached, findsNothing);
              final index = File('$accountPath/index.json');
              for (
                var attempt = 0;
                attempt < 100 && !index.existsSync();
                attempt++
              ) {
                await Future<void>.delayed(const Duration(milliseconds: 10));
              }
              expect(index.existsSync(), isTrue);
              expect(rootRequests, 1);

              final scrollView = find.byType(CustomScrollView);
              final position = tester
                  .widget<CustomScrollView>(scrollView)
                  .controller!
                  .position;
              final dragStart =
                  tester.getTopLeft(scrollView) + const Offset(100, 110);
              expect(position.maxScrollExtent, 0);
              final first = find.text('file 1.txt');
              final firstRow = tester.getRect(first);
              final swipe = await tester.startGesture(dragStart);
              await swipe.moveBy(const Offset(0, -40));
              await swipe.moveBy(const Offset(0, -120));
              await tester.pump(const Duration(milliseconds: 80));
              expect(position.pixels, 0);
              expect(tester.getRect(first), firstRow);
              await swipe.up();
              expect(rootRequests, 1);

              final refresh = await tester.startGesture(dragStart);
              await refresh.moveBy(const Offset(0, 40));
              await refresh.moveBy(const Offset(0, 390));
              await tester.pump();
              expect(position.pixels, 0);
              expect(tester.getRect(first), firstRow);
              await refresh.up();
              for (var attempt = 0; attempt < 100; attempt++) {
                await Future<void>.delayed(const Duration(milliseconds: 10));
                await tester.pump(const Duration(milliseconds: 30));
                if (rootRequests == 2 &&
                    find.byType(RefreshProgressIndicator).evaluate().isEmpty) {
                  break;
                }
              }
              expect(rootRequests, 2);
              expect(position.pixels, 0);
              expect(find.byType(RefreshProgressIndicator), findsNothing);

              // The same listing needs to scroll when the available height shrinks.
              tester.view.physicalSize = const Size(390, 340);
              await tester.pump();
              expect(position.maxScrollExtent, greaterThan(0));
              await tester.dragFrom(dragStart, const Offset(0, -180));
              await tester.pumpAndSettle();
              expect(position.pixels, greaterThan(0));
              position.jumpTo(position.maxScrollExtent);
              await tester.pumpAndSettle();
              expect(
                tester.getBottomLeft(find.text('file 8.txt')).dy,
                lessThan(
                  tester
                      .getTopLeft(
                        find.byWidget(
                          tester
                              .widget<Scaffold>(find.byType(Scaffold))
                              .bottomNavigationBar!,
                        ),
                      )
                      .dy,
                ),
              );

              if (empty) {
                tester.view.physicalSize = const Size(390, 940);
                await tester.pumpAndSettle();
                await tester.tap(find.byTooltip('Add'));
                await tester.pumpAndSettle();
                expect(find.text('In “My files”'), findsOneWidget);
                await tester.tap(find.text('Create a folder'));
                await tester.pumpAndSettle();
                await tester.enterText(find.byType(TextFormField), 'Created');
                await tester.tap(find.text('Create'));
                await _pumpUntil(tester, find.text('Open'));
                expect(madeFolder, isTrue);
                expect(find.text('My files'), findsOneWidget);

                await tester.pump(const Duration(milliseconds: 300));
                await tester.tap(find.text('Open'));
                final pendingFile = find.text('pending.txt');
                await _pumpUntil(tester, pendingFile);
                final startX = tester.getTopLeft(pendingFile).dx;
                await tester.pump(const Duration(milliseconds: 155));
                final middleX = tester.getTopLeft(pendingFile).dx;
                await tester.pumpAndSettle();
                expect(middleX, lessThan(startX));
                expect(tester.getTopLeft(pendingFile).dx, lessThan(middleX));
                expect(find.text('This folder is empty'), findsOneWidget);
                expect(find.text('Paused'), findsOneWidget);
                expect(
                  find.widgetWithText(FilledButton, 'Upload'),
                  findsOneWidget,
                );

                await tester.tap(find.byTooltip('Tasks'));
                await tester.pumpAndSettle();
                expect(find.text('Tasks'), findsOneWidget);
                await tester.tap(find.byTooltip('Back'));
                await _pumpUntil(tester, find.text('This folder is empty'));
                expect(find.text('Created'), findsOneWidget);
              } else if (layout == 'list') {
                tester.view.physicalSize = const Size(390, 940);
                position.jumpTo(0);
                await tester.pumpAndSettle();
                final zipMenu = find.byTooltip('Actions for file 2.ZIP');
                final extract = find.text('Extract archive');
                await tester.tap(zipMenu);
                await tester.pumpAndSettle();
                await tester.tap(extract.hitTestable());
                final confirm = find.widgetWithText(
                  FilledButton,
                  'Extract here',
                );
                await _pumpUntil(
                  tester,
                  find.byWidgetPredicate(
                    (widget) =>
                        widget is FilledButton &&
                        widget.onPressed != null &&
                        widget.child is Text &&
                        (widget.child as Text).data == 'Extract here',
                  ),
                );
                await tester.pumpAndSettle();
                Navigator.of(tester.element(confirm)).pop();
                await tester.pumpAndSettle();

                await tester.tap(find.byTooltip('Actions for file 1.txt'));
                await tester.pumpAndSettle();
                expect(extract, findsNothing);
                await tester.tap(find.text('File information'));
                await tester.pumpAndSettle();
                final title = find.text('Information');
                expect(title, findsOneWidget);
                expect(find.text('Location'), findsOneWidget);
                Navigator.of(tester.element(title)).pop();
                await tester.pumpAndSettle();

                await tester.tap(find.text('Shares'));
                await tester.pump();
                // The page and its title slide in, along with the pill.
                await tester.pump(const Duration(milliseconds: 155));
                expect(find.byType(RawImage), findsWidgets);
                await tester.pump(const Duration(milliseconds: 200));
                expect(find.byType(RawImage), findsNothing);
                final sharedWithMe = find.text('Shared with me');
                final tabX = tester.getTopLeft(sharedWithMe).dx;
                await tester.pump(const Duration(milliseconds: 200));
                expect(tester.getTopLeft(sharedWithMe).dx, tabX);
              }
            }, _FixtureNetwork(server.port)),
          );
        } finally {
          if (!allowDrives.isCompleted) allowDrives.complete();
          if (!allowFolder.isCompleted) allowFolder.complete();
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.runAsync(() => server.close(force: true));
        }
      },
    );
  }
}
