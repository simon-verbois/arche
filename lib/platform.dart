import 'dart:io';

import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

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
