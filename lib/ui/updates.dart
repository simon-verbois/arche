import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../cloud/updates.dart';
import '../platform.dart';
import 'preferences.dart';
import 'style.dart';

enum UpdateStage {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  needsPermission,
  failed,
}

enum UpdateProblem { network, verify, install }

/// What the user sees about updates: checks GitHub for a newer release, and
/// downloads and hands it to the system installer. One instance serves the
/// launch prompt and the Settings screen.
class UpdateController extends ChangeNotifier {
  UpdateController({Updater? updater, this._current, bool? supported})
    : _updater = updater ?? Updater(),
      supported = supported ?? (Platform.isAndroid && selfUpdate);

  final Updater _updater;
  String? _current;

  /// Installing an APK only makes sense on Android, in the GitHub build.
  final bool supported;

  UpdateStage stage = UpdateStage.idle;
  UpdateProblem? problem;
  AppRelease? release;

  /// The release has been downloaded and checked, whether or not the system
  /// installer could be shown (it cannot while Arche is in the background).
  bool downloaded = false;

  /// 0..1 while downloading, null when the size is not known.
  double? progress;
  CancelToken? _cancel;

  Future<String> currentVersion() async =>
      _current ??= (await rootBundle.loadString('VERSION')).trim();

  void _set(UpdateStage next, {UpdateProblem? error}) {
    stage = next;
    problem = error;
    notifyListeners();
  }

  /// Looks for a newer release. A quiet check (at launch) leaves no trace when
  /// it fails, and never replaces a download in progress.
  Future<AppRelease?> check({bool quiet = false}) async {
    if (!supported ||
        stage == UpdateStage.checking ||
        stage == UpdateStage.downloading) {
      return null;
    }
    _set(UpdateStage.checking);
    try {
      final latest = await _updater.latest();
      final current = versionCode(await currentVersion());
      if (latest != null && current != null && latest.code > current) {
        release = latest;
        _set(UpdateStage.available);
        return latest;
      }
      release = null;
      _set(UpdateStage.upToDate);
    } on UpdateException {
      _set(
        quiet ? UpdateStage.idle : UpdateStage.failed,
        error: quiet ? null : UpdateProblem.network,
      );
    }
    return null;
  }

  /// Downloads the release, then opens the system installer.
  Future<void> install() async {
    final target = release;
    if (target == null || stage == UpdateStage.downloading) return;
    progress = 0;
    downloaded = false;
    _cancel = CancelToken();
    _set(UpdateStage.downloading);
    try {
      final file = await _updater.download(
        target,
        cancel: _cancel,
        onProgress: (received, total) {
          progress = total > 0 ? received / total : null;
          notifyListeners();
        },
      );
      downloaded = true;
      final started = await Phone.installApk(file);
      _set(started ? UpdateStage.available : UpdateStage.needsPermission);
    } on UpdateException catch (error) {
      switch (error.message) {
        case 'cancelled':
          _set(UpdateStage.available);
        case 'verify':
          _set(UpdateStage.failed, error: UpdateProblem.verify);
        default:
          _set(UpdateStage.failed, error: UpdateProblem.network);
      }
    } on PlatformException {
      _set(UpdateStage.failed, error: UpdateProblem.install);
    } finally {
      _cancel = null;
    }
  }

  void cancel() => _cancel?.cancel();

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }
}

String _fill(String text, Map<String, String> values) => values.entries.fold(
  text,
  (result, entry) => result.replaceAll('{${entry.key}}', entry.value),
);

/// The update window: reachable from Settings at any time, and from the launch
/// prompt and the "downloaded" notification. Closing it never stops a download,
/// which carries on in the background and in its notification.
Future<void> showUpdateDialog(BuildContext context, UpdateController updates) {
  if (updates.stage == UpdateStage.idle ||
      updates.stage == UpdateStage.upToDate ||
      updates.stage == UpdateStage.failed) {
    unawaited(updates.check());
  }
  return showDialog<void>(
    context: context,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 14, 14, 22),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr(context, 'Mises à jour', 'Updates'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.4,
                      ),
                    ),
                  ),
                  ArcheIconButton(
                    icon: LucideIcons.x,
                    tooltip: tr(context, 'Fermer', 'Close'),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ListenableBuilder(
                  listenable: updates,
                  builder: (context, _) => UpdatePanel(updates),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Shown once per new version when the app starts; leaves the install itself
/// to the update window.
Future<void> showUpdatePrompt(
  BuildContext context,
  UpdateController updates,
) async {
  final release = updates.release;
  if (release == null) return;
  final current = await updates.currentVersion();
  if (!context.mounted) return;
  final open = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr(context, 'Mise à jour disponible', 'Update available')),
      content: Text(
        _fill(
          tr(
            context,
            'La version {version} d’Arche est disponible. Vous utilisez la {current}. Vous pouvez aussi la retrouver plus tard dans les Paramètres.',
            'Arche {version} is available. You are using {current}. You can also find it later in Settings.',
          ),
          {'version': release.version, 'current': current},
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(tr(context, 'Plus tard', 'Later')),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(tr(context, 'Mettre à jour', 'Update')),
        ),
      ],
    ),
  );
  if (open == true && context.mounted) await showUpdateDialog(context, updates);
}

class UpdatePanel extends StatelessWidget {
  const UpdatePanel(this.updates, {super.key});
  final UpdateController updates;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    String t(String fr, String en) => tr(context, fr, en);
    final release = updates.release;
    Widget message(IconData icon, String text, {Color? color}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 22),
      child: Row(
        children: [
          Icon(icon, size: 22, color: color ?? p.accent),
          const SizedBox(width: 13),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 15))),
        ],
      ),
    );

    switch (updates.stage) {
      case UpdateStage.idle:
      case UpdateStage.checking:
        return message(LucideIcons.refreshCw, t('Recherche…', 'Checking…'));
      case UpdateStage.upToDate:
        return FutureBuilder<String>(
          future: updates.currentVersion(),
          builder: (context, snapshot) => message(
            LucideIcons.circleCheck,
            _fill(
              t(
                'Arche est à jour (version {version}).',
                'Arche is up to date (version {version}).',
              ),
              {'version': snapshot.data ?? ''},
            ),
          ),
        );
      case UpdateStage.failed:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            message(LucideIcons.triangleAlert, switch (updates.problem) {
              UpdateProblem.verify => t(
                'Le fichier téléchargé n’a pas pu être vérifié, il a été supprimé.',
                'The downloaded file could not be verified and was deleted.',
              ),
              UpdateProblem.install => t(
                'L’installation n’a pas pu être lancée.',
                'The installation could not be started.',
              ),
              _ => t(
                'Impossible de joindre GitHub. Vérifiez la connexion.',
                'Could not reach GitHub. Check your connection.',
              ),
            }, color: p.danger),
            OutlinedButton(
              style: sheetSecondaryStyle(context),
              onPressed: release == null
                  ? updates.check
                  : () => unawaited(updates.install()),
              child: Text(t('Réessayer', 'Retry')),
            ),
          ],
        );
      case UpdateStage.downloading:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 22, 0, 10),
              child: Text(
                updates.progress == null
                    ? t('Téléchargement…', 'Downloading…')
                    : '${t('Téléchargement…', 'Downloading…')} ${(updates.progress! * 100).round()} %',
                style: const TextStyle(fontSize: 15),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: updates.progress,
                minHeight: 6,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 18),
              child: Text(
                t(
                  'Vous pouvez fermer cette fenêtre : le téléchargement continue en arrière-plan et une notification vous proposera d’installer la mise à jour.',
                  'You can close this window: the download carries on in the background and a notification will offer to install the update.',
                ),
                style: TextStyle(color: p.muted, fontSize: 13.5),
              ),
            ),
            OutlinedButton(
              style: sheetSecondaryStyle(context),
              onPressed: updates.cancel,
              child: Text(t('Annuler', 'Cancel')),
            ),
          ],
        );
      case UpdateStage.available:
      case UpdateStage.needsPermission:
        final waiting = updates.stage == UpdateStage.needsPermission;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (release != null) ...[
              FutureBuilder<String>(
                future: updates.currentVersion(),
                builder: (context, snapshot) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _fill(
                      t(
                        'Version {version} disponible, vous utilisez la {current}.',
                        'Version {version} is available, you are using {current}.',
                      ),
                      {
                        'version': release.version,
                        'current': snapshot.data ?? '',
                      },
                    ),
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
              ),
              if (release.notes.isNotEmpty)
                Flexible(
                  child: Container(
                    constraints: const BoxConstraints(maxHeight: 260),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: p.bg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: p.line),
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(14),
                      child: MarkdownBody(data: release.notes),
                    ),
                  ),
                ),
            ],
            if (waiting)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Text(
                  t(
                    'Autorisez Arche à installer des applications dans l’écran qui s’est ouvert, puis revenez ici et réessayez.',
                    'Allow Arche to install apps in the screen that opened, then come back here and try again.',
                  ),
                  style: TextStyle(color: p.muted, fontSize: 13.5),
                ),
              ),
            FilledButton(
              style: sheetPrimaryStyle(context),
              onPressed: () => unawaited(updates.install()),
              child: Text(
                waiting
                    ? t('Réessayer l’installation', 'Try installing again')
                    : updates.downloaded
                    ? t('Installer', 'Install')
                    : t('Télécharger et installer', 'Download and install'),
              ),
            ),
          ],
        );
    }
  }
}

/// Settings rows: check now, and whether to check at launch.
List<Widget> updateSettings(
  BuildContext context,
  UpdateController updates,
  Preferences preferences,
) {
  String t(String fr, String en) => tr(context, fr, en);
  final available = updates.stage == UpdateStage.available
      ? updates.release
      : null;
  final value = preferences.enabled('updateCheck', fallback: true);
  return [
    ListTile(
      title: Text(t('Rechercher les mises à jour', 'Check for updates')),
      subtitle: FutureBuilder<String>(
        future: updates.currentVersion(),
        builder: (context, snapshot) => Text(
          available != null
              ? _fill(
                  t(
                    'Version {version} disponible',
                    'Version {version} available',
                  ),
                  {'version': available.version},
                )
              : _fill(
                  t(
                    'Version installée : {version}',
                    'Installed version: {version}',
                  ),
                  {'version': snapshot.data ?? ''},
                ),
          style: available == null
              ? null
              : TextStyle(
                  color: Palette.of(context).accent,
                  fontWeight: FontWeight.w600,
                ),
        ),
      ),
      trailing: const Icon(LucideIcons.chevronRight, size: 18),
      onTap: () => showUpdateDialog(context, updates),
    ),
    ListTile(
      title: Text(t('Vérifier au lancement', 'Check at launch')),
      subtitle: Text(
        t(
          'Interroge GitHub une fois par lancement et propose la mise à jour une seule fois par version.',
          'Asks GitHub once per launch and offers each version only once.',
        ),
      ),
      trailing: ArcheSwitch(
        value: value,
        onChanged: (next) => preferences.put('updateCheck', next),
      ),
      onTap: () => preferences.put('updateCheck', !value),
    ),
  ];
}
