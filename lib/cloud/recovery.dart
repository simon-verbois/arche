import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'opencloud.dart';
import 'session.dart';
import 'storage.dart';

Future<void> recoverTransfers() async {
  const channel = MethodChannel('eu.folira/recovery');
  final stopped = Completer<void>();
  channel.setMethodCallHandler((call) async {
    if (call.method == 'stop' && !stopped.isCompleted) stopped.complete();
  });

  var retry = false;
  try {
    if (await channel.invokeMethod<bool>('ready') != true) return;
    final preferences = await SharedPreferences.getInstance();
    final wifi = preferences.getBool('wifiOnly') ?? false;
    final notices = TransferNotices();
    final language = preferences.getString('language');
    final french =
        language == 'fr' ||
        (language != 'en' &&
            PlatformDispatcher.instance.locale.languageCode == 'fr');
    String label(TransferStatus status) => switch (status) {
      TransferStatus.running => french ? 'En cours' : 'In progress',
      TransferStatus.done => french ? 'Terminé' : 'Completed',
      TransferStatus.failed => french ? 'Échec' : 'Failed',
      _ => '',
    };
    final sessions = Sessions();
    await sessions.load();
    for (final account in sessions.accounts) {
      if (stopped.isCompleted) break;
      final store = await AccountStorage.load(
        OpenCloud(sessions, account),
        wifi,
        start: false,
      );
      if (preferences.getBool('notifications') == true) {
        store.addListener(
          () => notices.update(store.transfers, channel, label),
        );
      }
      try {
        if (!stopped.isCompleted) {
          await Future.any([store.runRecovery(), stopped.future]);
          retry |= store.hasActiveTransfers;
        }
      } catch (_) {
        retry = true;
      } finally {
        await store.close(terminateNetwork: true);
      }
    }
  } catch (_) {
    retry = true;
  } finally {
    await channel.invokeMethod<void>('finished', {
      'retry': retry || stopped.isCompleted,
    });
    channel.setMethodCallHandler(null);
  }
}

class TransferNotices {
  final _last = <String, (TransferStatus, int?)>{};

  void update(
    Iterable<Transfer> items,
    MethodChannel channel,
    String Function(TransferStatus) label,
  ) {
    for (final item in items) {
      final progress = item.status == TransferStatus.running
          ? item.progress == null
                ? -1
                : (item.progress! * 20).floor() * 5
          : null;
      final state = (item.status, progress);
      final previous = _last[item.id];
      if (previous == state) continue;
      _last[item.id] = state;
      if (previous == null && item.status != TransferStatus.running) continue;
      final visible = [
        TransferStatus.running,
        TransferStatus.done,
        TransferStatus.failed,
      ].contains(item.status);
      unawaited(
        channel
            .invokeMethod<void>('notify', {
              'id': int.parse(item.id.substring(0, 7), radix: 16),
              'name': item.name,
              'status': visible ? label(item.status) : '',
              'progress': progress,
            })
            .catchError((Object _) {}),
      );
    }
  }
}
