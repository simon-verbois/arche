import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:arche/cloud/opencloud.dart';
import 'package:arche/cloud/session.dart';

class _DownloadCloud extends OpenCloud {
  _DownloadCloud(this.payload, this.declaredLength)
    : super(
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
  final String payload;
  final int declaredLength;

  @override
  Future<Response<T>> request<T>(
    String method,
    Uri uri, {
    Object? data,
    Map<String, String> headers = const {},
    ResponseType? type,
    CancelToken? cancel,
    ProgressCallback? progress,
    Duration? receiveTimeout,
    bool redirectDownload = false,
  }) async {
    final body = ResponseBody.fromString(
      payload,
      200,
      headers: {
        Headers.contentLengthHeader: ['$declaredLength'],
      },
    );
    return Response<T>(
      data: body as T,
      statusCode: 200,
      headers: Headers()..add(Headers.contentLengthHeader, '$declaredLength'),
      requestOptions: RequestOptions(),
    );
  }
}

void main() {
  late Directory temporary;

  setUp(
    () async =>
        temporary = await Directory.systemTemp.createTemp('download-test-'),
  );
  tearDown(() async {
    if (await temporary.exists()) await temporary.delete(recursive: true);
  });

  test('streams a complete download to the supplied sink', () async {
    final cloud = _DownloadCloud('downloaded bytes', 16);
    final output = File('${temporary.path}/document.pdf');
    final progress = <(int, int)>[];
    await cloud.downloadToSink(
      Uri.parse('https://example.org/dav/document.pdf'),
      output.openWrite(),
      CancelToken(),
      (received, total) => progress.add((received, total)),
    );
    expect(output.readAsStringSync(), 'downloaded bytes');
    expect(progress.last, (16, 16));
    cloud.terminate();
  });

  test('rejects an incomplete download', () async {
    final cloud = _DownloadCloud('short', 100);
    final output = File('${temporary.path}/partial.pdf');
    await expectLater(
      cloud.downloadToSink(
        Uri.parse('https://example.org/dav/document.pdf'),
        output.openWrite(),
        CancelToken(),
        (_, _) {},
      ),
      throwsA(isA<FileSystemException>()),
    );
    cloud.terminate();
  });
}
