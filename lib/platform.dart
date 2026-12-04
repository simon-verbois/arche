import 'dart:io';

import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

class PhoneDownload {
  const PhoneDownload(this.id, this.fd, this.uri);
  final int id;
  final int fd;
  final String uri;
  File get file => File('/proc/self/fd/$fd');
}

class Phone {
  static const channel = MethodChannel('eu.folira/files');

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
    return PhoneDownload(
      result['id']! as int,
      result['fd']! as int,
      result['uri']! as String,
    );
  }

  static Future<void> closeDownload(PhoneDownload download, bool keep) async {
    if (!Platform.isAndroid) return;
    await channel.invokeMethod<void>('closeDownload', {
      'id': download.id,
      'keep': keep,
    });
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
  }) async {
    if (!Platform.isAndroid) return;
    await channel.invokeMethod<void>('notifyDownload', {
      'id': id,
      'name': name,
      'status': status,
      'progress': progress,
      'terminal': terminal,
    });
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
