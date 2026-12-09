import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/cloud/updates.dart';
import 'package:arche/ui/updates.dart';

Map<String, dynamic> _release({
  String tag = '2026.50.1',
  bool draft = false,
  bool prerelease = false,
  List<Map<String, Object?>>? assets,
}) => {
  'tag_name': tag,
  'draft': draft,
  'prerelease': prerelease,
  'body': '### Changed\n\n- Something',
  'assets':
      assets ??
      [
        {
          'name': 'eu.arche.arche_2026500001.apk',
          'size': 1000,
          'digest': 'sha256:ABCDEF',
          'browser_download_url':
              'https://github.com/simon-verbois/arche/releases/download/$tag/eu.arche.arche_2026500001.apk',
        },
        {
          'name': 'SHA256SUMS',
          'size': 96,
          'browser_download_url':
              'https://github.com/simon-verbois/arche/releases/download/$tag/SHA256SUMS',
        },
      ],
};

class _FakeUpdater extends Updater {
  _FakeUpdater(this.result, {this.fail = false});
  final AppRelease? result;
  final bool fail;
  @override
  Future<AppRelease?> latest() async {
    if (fail) throw const UpdateException('network');
    return result;
  }
}

AppRelease _available(String version) => AppRelease(
  version: version,
  notes: 'notes',
  apkName: 'eu.arche.arche_1.apk',
  apkUrl: Uri.parse('https://github.com/x/y/releases/download/a/b.apk'),
  size: 1,
  sha256: 'ab',
);

void main() {
  test('calendar versions compare like the Android version code', () {
    expect(versionCode('2026.49.22'), 2026490022);
    expect(versionCode('2026.50.1'), greaterThan(versionCode('2026.49.22')!));
    expect(versionCode('2027.1.1'), greaterThan(versionCode('2026.53.9')!));
    expect(versionCode('2026.49.10'), greaterThan(versionCode('2026.49.9')!));
    expect(versionCode('v2026.49.22'), isNull);
    expect(versionCode('1.2.3'), isNull);
    expect(versionCode('2026.54.1'), isNull);
  });

  test('reads the APK, its hash and the checksums from a release', () {
    final release = Updater().parse(_release());
    expect(release, isNotNull);
    expect(release!.version, '2026.50.1');
    expect(release.apkName, 'eu.arche.arche_2026500001.apk');
    expect(release.sha256, 'abcdef');
    expect(release.size, 1000);
    expect(release.checksumsUrl?.path, endsWith('/SHA256SUMS'));
    expect(release.notes, contains('Something'));
  });

  test('ignores drafts, prereleases, odd tags and foreign downloads', () {
    final updater = Updater();
    expect(updater.parse(_release(draft: true)), isNull);
    expect(updater.parse(_release(prerelease: true)), isNull);
    expect(updater.parse(_release(tag: 'nightly')), isNull);
    expect(updater.parse(_release(assets: const [])), isNull);
    expect(
      updater.parse(
        _release(
          assets: [
            {
              'name': 'eu.arche.arche_2026500001.apk',
              'browser_download_url':
                  'https://example.com/eu.arche.arche_2026500001.apk',
            },
          ],
        ),
      ),
      isNull,
    );
    expect(
      updater.parse(
        _release(
          assets: [
            {
              'name': 'other.apk',
              'browser_download_url': 'https://github.com/simon-verbois/arche/releases/download/2026.50.1/other.apk',
            },
          ],
        ),
      ),
      isNull,
    );
  });

  test(
    'offers a newer release and stays quiet on an equal or older one',
    () async {
      final newer = UpdateController(
        updater: _FakeUpdater(_available('2026.50.1')),
        current: '2026.49.22',
        supported: true,
      );
      expect((await newer.check())?.version, '2026.50.1');
      expect(newer.stage, UpdateStage.available);

      for (final version in ['2026.49.22', '2026.49.21']) {
        final same = UpdateController(
          updater: _FakeUpdater(_available(version)),
          current: '2026.49.22',
          supported: true,
        );
        expect(await same.check(), isNull);
        expect(same.stage, UpdateStage.upToDate);
      }
    },
  );

  test('a failed check shows an error, but not when it is quiet', () async {
    final loud = UpdateController(
      updater: _FakeUpdater(null, fail: true),
      current: '2026.49.22',
      supported: true,
    );
    await loud.check();
    expect(loud.stage, UpdateStage.failed);
    expect(loud.problem, UpdateProblem.network);

    final quiet = UpdateController(
      updater: _FakeUpdater(null, fail: true),
      current: '2026.49.22',
      supported: true,
    );
    await quiet.check(quiet: true);
    expect(quiet.stage, UpdateStage.idle);
  });

  test('does nothing where APKs cannot be installed', () async {
    final updates = UpdateController(
      updater: _FakeUpdater(_available('2026.50.1')),
      current: '2026.49.22',
      supported: false,
    );
    expect(await updates.check(), isNull);
    expect(updates.stage, UpdateStage.idle);
  });

  group('download', () {
    late HttpServer server;
    late Directory temp;
    var requests = 0;
    final bytes = List<int>.generate(5000, (i) => i % 251);

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      // The test binding refuses real HTTP; this one talks to a local server.
      HttpOverrides.global = null;
      temp = Directory.systemTemp.createTempSync('arche-update-');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => temp.path,
          );
      requests = 0;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        requests++;
        request.response.add(bytes);
        await request.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      temp.deleteSync(recursive: true);
    });

    AppRelease release(String hash) => AppRelease(
      version: '2026.50.1',
      notes: '',
      apkName: 'eu.arche.arche_2026500001.apk',
      apkUrl: Uri.parse('http://127.0.0.1:${server.port}/a.apk'),
      size: bytes.length,
      sha256: hash,
    );

    test('keeps a file whose hash matches and reuses it next time', () async {
      final hash = sha256.convert(bytes).toString();
      final progress = <int>[];
      final file = await Updater().download(
        release(hash),
        onProgress: (received, _) => progress.add(received),
      );
      expect(file.readAsBytesSync(), bytes);
      expect(file.parent.path, endsWith('/updates'));
      expect(progress.last, bytes.length);
      await Updater().download(release(hash));
      expect(requests, 1);
    });

    test('deletes a file whose hash does not match', () async {
      await expectLater(
        Updater().download(release('00' * 32)),
        throwsA(
          isA<UpdateException>().having((e) => e.message, 'message', 'verify'),
        ),
      );
      final folder = Directory('${temp.path}/updates');
      expect(folder.listSync(), isEmpty);
    });

    test('removes the files of older downloads', () async {
      final folder = Directory('${temp.path}/updates')..createSync();
      File('${folder.path}/eu.arche.arche_1.apk').writeAsStringSync('old');
      await Updater().download(release(sha256.convert(bytes).toString()));
      expect(folder.listSync().map((e) => e.path.split('/').last), [
        'eu.arche.arche_2026500001.apk',
      ]);
    });
  });
}
