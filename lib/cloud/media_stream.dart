import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';

import 'opencloud.dart';

class MediaStream {
  MediaStream._(this.server, this.secret, this.cloud, this.file);

  final HttpServer server;
  final String secret;
  final OpenCloud cloud;
  final CloudFile file;
  final _requests = <CancelToken>{};

  Uri get uri => Uri.parse('http://127.0.0.1:${server.port}/$secret');

  static Future<MediaStream> open(OpenCloud cloud, CloudFile file) async {
    final random = Random.secure();
    final secret = List.generate(
      24,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final stream = MediaStream._(server, secret, cloud, file);
    server.listen(stream._serve);
    return stream;
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    if (request.uri.path != '/$secret' ||
        !['HEAD', 'GET'].contains(request.method)) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    final cancel = CancelToken();
    _requests.add(cancel);
    try {
      final range = request.headers.value(HttpHeaders.rangeHeader);
      final upstream = await cloud.request<ResponseBody>(
        request.method,
        file.uri,
        type: ResponseType.stream,
        redirectDownload: true,
        cancel: cancel,
        headers: {
          HttpHeaders.acceptEncodingHeader: 'identity',
          HttpHeaders.rangeHeader: ?range,
        },
      );
      response.statusCode = upstream.statusCode!;
      for (final name in [
        HttpHeaders.contentRangeHeader,
        HttpHeaders.contentLengthHeader,
        HttpHeaders.acceptRangesHeader,
      ]) {
        final value = upstream.headers.value(name);
        if (value != null) response.headers.set(name, value);
      }
      response.headers.set(HttpHeaders.contentTypeHeader, file.contentType);
      if (request.method == 'GET') {
        await response.addStream(upstream.data!.stream);
      }
    } on DioException catch (error) {
      try {
        response.statusCode =
            error.response?.statusCode ?? HttpStatus.badGateway;
      } on StateError {
        /* already sent */
      }
    } on IOException {
      cancel.cancel();
    } finally {
      _requests.remove(cancel);
      await response.close().catchError((Object _) {});
    }
  }

  Future<void> close() async {
    for (final request in _requests) {
      request.cancel();
    }
    await server.close(force: true);
  }
}
