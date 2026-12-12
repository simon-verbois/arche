import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ui/localizations.dart';
import 'opencloud.dart';
import 'session.dart';
import 'storage.dart';

Future<void> recoverTransfers() async {
  const channel = MethodChannel('eu.arche/recovery');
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
    final configured = preferences.getString('language');
    final language = configured == null || configured == 'system'
        ? PlatformDispatcher.instance.locale.languageCode
        : configured;
    String label(TransferStatus status) {
      final english = switch (status) {
        TransferStatus.running => 'In progress',
        TransferStatus.done => 'Completed',
        TransferStatus.failed => 'Failed',
        _ => '',
      };
      return language == 'fr'
          ? switch (status) {
              TransferStatus.running => 'En cours',
              TransferStatus.done => 'Terminé',
              TransferStatus.failed => 'Échec',
              _ => '',
            }
          : translate(language, english);
    }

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
    for (final batch in groupTransfers(items)) {
      final progress = batch.status == TransferStatus.running
          ? batch.progress == null
                ? -1
                : (batch.progress! * 20).floor() * 5
          : null;
      final state = (batch.status, progress);
      final previous = _last[batch.id];
      if (previous == state) continue;
      _last[batch.id] = state;
      if (previous == null && batch.status != TransferStatus.running) continue;
      final visible = [
        TransferStatus.running,
        TransferStatus.done,
        TransferStatus.failed,
      ].contains(batch.status);
      unawaited(
        channel
            .invokeMethod<void>('notify', {
              'id': int.parse(batch.id.substring(0, 7), radix: 16),
              'name': batch.name,
              'status': visible ? label(batch.status) : '',
              'progress': progress,
              'completed': batch.status == TransferStatus.done,
            })
            .catchError((Object _) {}),
      );
    }
  }
}
