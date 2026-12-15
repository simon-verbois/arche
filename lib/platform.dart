import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

class PhoneDownload {
  const PhoneDownload(this.id, this.uri);
  final int id;
  final String uri;
}

/// Streams a download into the document chosen by the user.
///
/// Android only hands out a descriptor for that document, which cannot be
/// reopened by path, so bytes are forwarded to native code in large blocks.
class PhoneDownloadSink implements StreamConsumer<List<int>> {
  PhoneDownloadSink(this.download);
  final PhoneDownload download;
  static const _block = 512 * 1024;
  final _pending = BytesBuilder(copy: false);

  Future<void> _flush() async {
    if (_pending.isEmpty) return;
    await Phone.channel.invokeMethod<void>('writeDownload', {
      'id': download.id,
      'data': _pending.takeBytes(),
    });
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      _pending.add(chunk);
      if (_pending.length >= _block) await _flush();
    }
  }

  @override
  Future<void> close() async {
    await _flush();
    await Phone.channel.invokeMethod<void>('syncDownload', {'id': download.id});
  }
}

class Phone {
  static const channel = MethodChannel('eu.arche/files');

  static Future<void> readerFullscreen(bool enabled) {
    if (Platform.isAndroid) {
      return channel.invokeMethod<void>('readerFullscreen', {
        'enabled': enabled,
      });
    }
    return SystemChrome.setEnabledSystemUIMode(
      enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  static Future<void> document(
    File file,
    String mime,
    String mode, {
    String? app,
  }) async {
    if (Platform.isAndroid) {
      await channel.invokeMethod<bool>('document', {
        'path': file.path,
        'mime': mime,
        'mode': mode,
        'app': app,
      });
    } else {
      await SharePlus.instance.share(
        ShareParams(files: [XFile(file.path, mimeType: mime)]),
      );
    }
  }

  static Future<PhoneDownload?> createDownload(String name, String mime) async {
    if (!Platform.isAndroid) return null;
    final result = await channel.invokeMapMethod<String, Object?>(
      'downloadDocument',
      {'name': name, 'mime': mime},
    );
    if (result == null) return null;
    return PhoneDownload(result['id']! as int, result['uri']! as String);
  }

  /// Hands a downloaded APK to the system installer. Returns `false` when
  /// Android first needs the user to allow installing apps from Arche (the
  /// settings screen is opened for that); the caller offers to try again.
  static Future<bool> installApk(File file) async {
    if (!Platform.isAndroid) return false;
    final result = await channel.invokeMethod<String>('installApk', {
      'path': file.path,
    });
    return result == 'started';
  }

  static Future<void> closeDownload(PhoneDownload download, bool keep) async {
    if (!Platform.isAndroid) return;
    await channel.invokeMethod<void>('closeDownload', {
      'id': download.id,
      'keep': keep,
    });
  }

  /// Refreshes the roots shown by the Android file picker and Files app.
  static Future<void> documentsChanged() async {
    if (!Platform.isAndroid) return;
    try {
      await channel.invokeMethod<void>('documentsChanged');
    } on PlatformException {
      // The list refreshes the next time the picker opens.
    }
  }

  static Future<void> requestNotifications() async {
    if (!Platform.isAndroid) return;
    await channel.invokeMethod<void>('requestNotifications');
  }

  static Future<void> openNotificationSettings() async {
    if (!Platform.isAndroid) return;
    await channel.invokeMethod<void>('notificationSettings');
  }

  static Future<void> notifyDownload({
    required int id,
    required String name,
    required String status,
    int? progress,
    bool terminal = false,
    String channel = 'downloads',
  }) async {
    if (!Platform.isAndroid) return;
    await Phone.channel.invokeMethod<void>('notifyDownload', {
      'channel': channel,
      'id': id,
      'name': name,
      'status': status,
      'progress': progress,
      'terminal': terminal,
    });
  }

  static Future<void> cancelNotification(int id) async {
    if (!Platform.isAndroid) return;
    await channel.invokeMethod<void>('cancelNotification', {'id': id});
  }

  static Future<List<Map<String, String>>> apps(String mime) async {
    if (!Platform.isAndroid) return [];
    final values =
        await channel.invokeListMethod<Object?>('apps', {'mime': mime}) ?? [];
    return values
        .map((value) => (value as Map).cast<String, String>())
        .toList();
  }

  static Future<bool> hasIncoming() async {
    if (!Platform.isAndroid) return false;
    return await channel.invokeMethod<bool>('hasIncoming') ?? false;
  }

  static Future<List<Map<String, String>>> incoming() async {
    if (!Platform.isAndroid) return [];
    final values = await channel.invokeListMethod<Object?>('incoming') ?? [];
    return values
        .map((value) => (value as Map).cast<String, String>())
        .toList();
  }
}
