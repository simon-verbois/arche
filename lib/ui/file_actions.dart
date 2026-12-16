part of 'home.dart';

extension _FileActions on _HomeState {
  Future<void> _add(BuildContext anchor) async {
    final folder = _folder;
    final store = _store;
    if (folder == null || store == null) return;
    final action = await floatingActions(anchor, [
      SheetAction(
        'folder',
        LucideIcons.folder,
        t('Nouveau dossier', 'New folder'),
      ),
      SheetAction(
        'files',
        LucideIcons.upload,
        t('Importer des fichiers', 'Import files'),
      ),
      SheetAction(
        'photos',
        LucideIcons.camera,
        t('Importer une photo', 'Import a photo'),
      ),
    ]);
    if (action == null ||
        !mounted ||
        !identical(store, _store) ||
        _folder != folder) {
      return;
    }
    await _guard(() async {
      if (action == 'folder') {
        final name = await _fileName(t('Nouveau dossier', 'New folder'));
        if (name == null ||
            !mounted ||
            !identical(store, _store) ||
            _folder != folder) {
          return;
        }
        await store.cloud.mkdir(folder, name);
        if (mounted && identical(store, _store) && _folder == folder) {
          await _openFolder(childUri(folder, [name]), name);
        }
      } else if (action == 'files') {
        final result = await FilePicker.pickFiles();
        if (result.isEmpty || !mounted || !identical(store, _store)) return;
        for (final file in result) {
          final stream = file.readAsByteStream();
          await store.queueUpload(folder, localName(file.name), stream);
        }
        if (mounted) {
          _toast(t('Import ajouté aux tâches', 'Import added to tasks'));
        }
      } else if (action == 'photos') {
        // The system photo picker (Android Photo Picker, iOS photo library),
        // not the documents browser.
        if (_pickingPhotos) return;
        _pickingPhotos = true;
        try {
          if (Platform.isAndroid) {
            await _recoverPhotos();
            if (!mounted || !identical(store, _store)) return;
            final destination = [
              store.cloud.account.id,
              folder.toString(),
              DateTime.now().microsecondsSinceEpoch.toString(),
            ];
            await _savePhotoImport(destination);
            final files = await ImagePicker().pickMultipleMedia(
              requestFullMetadata: false,
            );
            await _finishPhotoImport(destination, files);
            if (files.isEmpty) return;
          } else {
            final files = await ImagePicker().pickMultipleMedia(
              requestFullMetadata: false,
            );
            if (files.isEmpty || !mounted || !identical(store, _store)) return;
            for (final file in files) {
              await store.queueUpload(
                folder,
                localName(file.name),
                file.openRead(),
              );
            }
          }
        } finally {
          _pickingPhotos = false;
        }
        if (mounted) {
          _toast(t('Import ajouté aux tâches', 'Import added to tasks'));
        }
      }
    });
  }

  Future<void> _savePhotoImport(List<String> manifest) async {
    if (!await _prefs.store.setStringList('photoDestination', manifest)) {
      throw StateError('Photo destination');
    }
  }

  Future<void> _finishPhotoImport(
    List<String> destination,
    List<XFile> files,
  ) async {
    final pending = [...destination, for (final file in files) file.path];
    await _savePhotoImport(pending);
    await _queueSavedPhotos(pending);
  }

  Future<void> _queueSavedPhotos(List<String> pending) async {
    final account = widget.sessions.accounts
        .where((a) => a.id == pending[0])
        .firstOrNull;
    if (account != null && pending.length > 3) {
      final store = await _getStore(account);
      final folder = Uri.parse(pending[1]);
      while (pending.length > 3) {
        final file = XFile(pending[3]);
        await store.queueUpload(
          folder,
          localName(file.name),
          file.openRead(),
          importId: digest('${pending[2]}:${pending.length}:${file.path}'),
        );
        pending.removeAt(3);
        await _savePhotoImport(pending);
      }
    }
    await _prefs.store.remove('photoDestination');
  }

  Future<void> _recoverPhotos() => _photoRecovery ??= _restorePhotoManifest()
      .whenComplete(() => _photoRecovery = null);

  Future<void> _restorePhotoManifest() async {
    final pending = _prefs.store.getStringList('photoDestination');
    if (pending == null) return;
    if (pending.length > 3) {
      await _queueSavedPhotos(pending);
      return;
    }
    final result = await ImagePicker().retrieveLostData();
    if (result.exception case final failure?) {
      await _prefs.store.remove('photoDestination');
      throw failure;
    }
    await _finishPhotoImport(pending, result.files ?? []);
  }

  Future<String?> _fileName(
    String title, {
    String initial = '',
    bool popup = true,
  }) => askText(
    context,
    title,
    initial: initial,
    popup: popup,
    label: t('Nom', 'Name'),
    submitLabel: title == t('Nouveau dossier', 'New folder')
        ? t('Créer', 'Create')
        : t('Enregistrer', 'Save'),
    validate: (name) =>
        name.isEmpty ||
            name == '.' ||
            name == '..' ||
            name.contains('/') ||
            name.contains('\\')
        ? t('Nom invalide', 'Invalid name')
        : null,
  );

  List<List<SheetAction<String>>> _fileActionGroups(
    CloudFile file,
    AccountStorage store,
  ) {
    final sharing =
        file.id.isNotEmpty &&
        file.allows('R') &&
        asJson(_capabilities['files_sharing'])['api_enabled'] != false;
    return <List<SheetAction<String>>>[
      [
        if (file.downloadable)
          SheetAction('share', LucideIcons.share2, t('Partager', 'Share')),
        if (sharing)
          SheetAction(
            'permissions',
            LucideIcons.settings,
            t('Gérer l’accès', 'Manage access'),
          ),
      ],
      [
        if (file.folder || file.downloadable)
          SheetAction(
            'offline',
            LucideIcons.cloudDownload,
            store.available(file)
                ? t('Disponible hors ligne', 'Available offline')
                : t('Rendre accessible hors ligne', 'Make available offline'),
          ),
      ],
      [
        SheetAction(
          'favorite',
          LucideIcons.star,
          store.isFavorite(file)
              ? t('Retirer des favoris', 'Remove from favorites')
              : t('Ajouter aux favoris', 'Add to favorites'),
        ),
        if (file.downloadable)
          SheetAction(
            'download',
            LucideIcons.download,
            t('Enregistrer sur l’appareil', 'Save to device'),
          ),
        if (file.allows('N'))
          SheetAction(
            'rename',
            LucideIcons.textCursorInput,
            t('Renommer', 'Rename'),
          ),
        if (file.downloadable || file.folder)
          SheetAction(
            'copy',
            LucideIcons.copyPlus,
            t('Dupliquer', 'Duplicate'),
          ),
        if (file.allows('V'))
          SheetAction('move', LucideIcons.move, t('Déplacer', 'Move')),
        if (file.downloadable)
          SheetAction(
            'choose',
            LucideIcons.externalLink,
            t('Ouvrir dans…', 'Open in…'),
          ),
        if (!file.folder && file.id.isNotEmpty && file.downloadable)
          SheetAction(
            'versions',
            LucideIcons.history,
            t('Historique des versions', 'Version history'),
          ),
      ],
      [
        if (file.allows('D'))
          SheetAction(
            'delete',
            LucideIcons.trash2,
            t('Supprimer', 'Delete'),
            danger: true,
          ),
      ],
    ].where((group) => group.isNotEmpty).toList();
  }

  Future<void> _fileMenu(BuildContext anchor, CloudFile file) async {
    final store = _store;
    if (store == null) return;
    final sourceRoute = ModalRoute.of(anchor);
    final groups = _fileActionGroups(file, store);
    final meta = fileMeta(context, file);
    final muted = Palette.of(context).muted;
    final action = await anchoredActions<String>(
      anchor,
      groups.expand((group) => group).toList(),
      dividersBefore: {for (final group in groups.skip(1)) group.first.value},
      trailing: (value) => value == 'offline'
          ? ExcludeSemantics(
              child: IgnorePointer(
                child: ArcheSwitch(
                  value: store.available(file),
                  onChanged: (_) {},
                ),
              ),
            )
          : null,
      header: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            TypeIcon(file, image: _thumbnail(file)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (meta.isNotEmpty)
                    Text(meta, style: TextStyle(fontSize: 12.5, color: muted)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (action != null) {
      await _runFileAction(store, file, action, sourceRoute: sourceRoute);
    }
  }

  Future<void> _runFileAction(
    AccountStorage store,
    CloudFile file,
    String action, {
    ModalRoute<dynamic>? sourceRoute,
  }) async {
    if (!mounted || !identical(store, _store)) return;
    await _guard(() async {
      switch (action) {
        case 'choose' || 'share':
          await Phone.document(
            await store.fileFor(file),
            file.contentType,
            action,
          );
        case 'download':
          await _downloadFile(store, file);
        case 'extract':
          await _extractArchive(store, file);
        case 'editText':
          final saved = await editTextFile(context, store, file);
          if (saved && mounted) {
            _toast(
              t('Modification ajoutée aux tâches', 'Change added to tasks'),
            );
          }
        case 'editExternal':
          await Phone.document(
            await store.workingCopy(file),
            file.contentType,
            'edit',
          );
          await store.syncEdits();
        case 'replace':
          final source = await FilePicker.pickFile();
          if (source == null || !mounted) return;
          await store.queueUpload(
            file.uri,
            file.name,
            source.readAsByteStream(),
            replacement: file,
          );
          if (mounted) {
            _toast(t('Version ajoutée aux tâches', 'Version added to tasks'));
          }
        case 'offline':
          if (store.available(file)) {
            await store.removeOffline(file);
          } else {
            await store.queueOffline(file);
          }
        case 'favorite':
          await store.changeFavorite(file);
        case 'rename':
          final name = await _fileName(
            t('Renommer', 'Rename'),
            initial: file.name,
          );
          if (name == null || name == file.name) return;
          final path = file.uri.pathSegments
              .where((part) => part.isNotEmpty)
              .toList();
          path[path.length - 1] = name;
          await store.cloud.relocate(
            file.uri,
            file.uri.replace(pathSegments: path),
          );
          await _refreshAfter(store);
        case 'move' || 'copy':
          await _relocate(
            store,
            [file],
            copy: action == 'copy',
            sourceRoute: sourceRoute,
          );
        case 'delete':
          await _deleteFiles(store, [file]);
        case 'info':
          await _fileInfo(file);
        case 'versions':
          await Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => VersionsPage(
                cloud: store.cloud,
                file: file,
                errorText: _message,
              ),
            ),
          );
        case 'permissions' || 'link':
          final route = store.cloud.itemPath(file);
          if (action == 'link') {
            await editLink(
              context,
              store.cloud,
              route,
              folder: file.folder,
              errorText: _message,
            );
          } else {
            await Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => PermissionsPage(
                  cloud: store.cloud,
                  path: route,
                  title: file.name,
                  folder: file.folder,
                  canShare: file.allows('R'),
                  errorText: _message,
                ),
              ),
            );
          }
      }
    });
  }

  Future<void> _downloadFile(AccountStorage store, CloudFile file) async {
    if (!Platform.isAndroid) {
      await Phone.document(
        await store.fileFor(file),
        file.contentType,
        'export',
      );
      return;
    }
    final download = await Phone.createDownload(file.name, file.contentType);
    if (download == null || !mounted) return;
    final notifications = _prefs.enabled('notifications');
    final notificationId = 700000 + download.id;
    void notify(String status, {int? progress, bool terminal = false}) {
      if (!notifications) return;
      unawaited(
        Phone.notifyDownload(
          id: notificationId,
          name: file.name,
          status: status,
          progress: progress,
          terminal: terminal,
        ).catchError((Object _) {}),
      );
    }

    if (notifications) {
      await Phone.requestNotifications().catchError((Object _) {});
      notify(t('Téléchargement', 'Downloading'), progress: -1);
    }
    if (!mounted) {
      await Phone.closeDownload(download, false);
      return;
    }
    final downloading = showToast(
      t('Téléchargement…', 'Downloading…'),
      busy: true,
    );
    var complete = false;
    var lastProgress = -2;
    try {
      await store.cloud.downloadToSink(
        file.uri,
        PhoneDownloadSink(download),
        CancelToken(),
        (received, total) {
          final current = total > 0 ? received * 100 ~/ total : -1;
          final progress = current < 0 ? -1 : current ~/ 5 * 5;
          if (progress != lastProgress) {
            lastProgress = progress;
            notify(t('Téléchargement', 'Downloading'), progress: progress);
          }
        },
      );
      complete = true;
    } finally {
      downloading.dismiss();
      await Phone.closeDownload(download, complete);
      notify(
        complete
            ? t('Téléchargement terminé', 'Download complete')
            : t('Échec du téléchargement', 'Download failed'),
        progress: complete ? 100 : null,
        terminal: true,
      );
    }
    if (mounted) _toast(t('Téléchargement terminé', 'Download complete'));
  }

  Future<void> _extractArchive(AccountStorage store, CloudFile file) async {
    final destination = await _chooseDestination(
      store,
      [_personal, ..._projects].whereType<Space>().toList(),
      initialFolder: _parentFolder(file.uri),
      selection: [file],
      confirmLabel: t('Extraire ici', 'Extract here'),
    );
    if (destination == null || !mounted || !identical(store, _store)) return;
    final task = await store.queueArchive(file, destination);
    if (task != null && mounted && identical(store, _store)) {
      await _archiveProgress(store, task);
    }
  }

  String _archiveStatus(Transfer task) {
    if (task.status == TransferStatus.waiting && task.retryAt != null) {
      return t('Nouvelle tentative prévue', 'Retry scheduled');
    }
    if (task.status != TransferStatus.running) {
      return _transferStatus(task.status);
    }
    if (task.cancellation?.isCancelled == true &&
        task.archivePhase != ArchivePhase.publishing) {
      return t('Annulation…', 'Canceling…');
    }
    return switch (task.archivePhase) {
      ArchivePhase.downloading => t(
        'Téléchargement de l’archive…',
        'Downloading archive…',
      ),
      ArchivePhase.extracting => t('Décompression…', 'Extracting archive…'),
      ArchivePhase.uploading => t('Envoi des fichiers…', 'Uploading files…'),
      ArchivePhase.publishing => t('Finalisation…', 'Finalizing…'),
      null => _transferStatus(task.status),
    };
  }

  Future<void> _archiveProgress(
    AccountStorage store,
    Transfer task,
  ) => showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final active =
            task.status == TransferStatus.waiting ||
            task.status == TransferStatus.running;
        final failed = task.status == TransferStatus.failed;
        final canCancel =
            active &&
            task.archivePhase != ArchivePhase.publishing &&
            (task.status == TransferStatus.waiting ||
                task.cancellation?.isCancelled != true);
        final percentage = '${task.received}%';
        return AlertDialog(
          scrollable: true,
          title: Text(t('Décompression', 'Archive extraction')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(task.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 16),
              Text(
                _archiveStatus(task),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (failed && task.error != null) ...[
                const SizedBox(height: 4),
                Text(_message(task.error!)),
              ],
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: task.progress ?? 0,
                semanticsLabel: t('Progression globale', 'Overall progress'),
                semanticsValue: percentage,
              ),
              const SizedBox(height: 8),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: ExcludeSemantics(child: Text(percentage)),
              ),
            ],
          ),
          actions: [
            if (active)
              TextButton(
                onPressed: canCancel
                    ? () => _guard(() => store.cancelArchive(task))
                    : null,
                child: Text(t('Annuler', 'Cancel')),
              ),
            if (failed)
              TextButton(
                onPressed: () =>
                    _guard(() => store.setStatus(task, TransferStatus.waiting)),
                child: Text(t('Relancer', 'Retry')),
              ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(
                active ? t('Réduire', 'Minimize') : t('Fermer', 'Close'),
              ),
            ),
          ],
        );
      },
    ),
  );

  Future<void> _fileInfo(CloudFile file) async {
    final parts = file.uri.pathSegments
        .skipWhile((part) => part != 'spaces')
        .skip(2)
        .toList();
    if (parts.isNotEmpty) parts.removeLast();
    final location = parts.isEmpty
        ? t('Mes fichiers', 'My files')
        : parts.join('/');
    Widget row(String label, String value, bool divider) {
      final p = Palette.of(context);
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          border: divider ? Border(bottom: BorderSide(color: p.line)) : null,
        ),
        child: Row(
          children: [
            Text(label),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.right,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
    }

    await archeSheet<void>(
      context,
      t('Informations', 'Information'),
      (context) => Panel(
        child: Column(
          children: [
            row(t('Nom', 'Name'), file.name, true),
            row(
              t('Taille', 'Size'),
              file.folder
                  ? (file.count == null
                        ? '—'
                        : amount(context, file.count!, 'élément', 'item'))
                  : (file.size == null ? '—' : units(context, file.size!)),
              true,
            ),
            row(
              t('Modifié', 'Modified'),
              file.modified == null ? '—' : dateLabel(context, file.modified!),
              true,
            ),
            row(t('Emplacement', 'Location'), location, false),
          ],
        ),
      ),
    );
  }

  Future<void> _refreshAfter(AccountStorage store) async {
    if (!mounted || !identical(store, _store)) return;
    _clearSelection();
    if (_folder != null) await _loadFolder(refresh: true);
  }

  Future<void> _deleteFiles(AccountStorage store, List<CloudFile> files) async {
    if (!await confirm(
      context,
      t('Supprimer', 'Delete'),
      files.length == 1
          ? t(
              'Placer ${files.single.name} dans la corbeille ?',
              'Move ${files.single.name} to trash?',
            )
          : t(
              'Déplacer ${files.length} élément(s) vers la corbeille ?',
              'Move ${files.length} item(s) to trash?',
            ),
      confirmLabel: t('Placer dans la corbeille', 'Move to trash'),
    )) {
      return;
    }
    try {
      for (final file in files) {
        await store.cloud.delete(file.uri);
      }
    } finally {
      await _refreshAfter(store);
    }
  }

  Future<Uri?> _chooseDestination(
    AccountStorage store,
    List<Space> spaces, {
    Uri? initialFolder,
    List<CloudFile> exclude = const [],
    List<CloudFile> selection = const [],
    int? selectionCount,
    String? confirmLabel,
  }) => Navigator.push<Uri>(
    context,
    MaterialPageRoute(
      builder: (_) => DestinationPage(
        store: store,
        spaces: spaces,
        exclude: exclude,
        initialFolder: initialFolder,
        selection: selection,
        selectionCount: selectionCount,
        thumbnail: (file) =>
            mounted && identical(store, _store) ? _thumbnail(file) : null,
        showHidden: _prefs.enabled('hidden'),
        errorText: _message,
        confirmLabel: confirmLabel,
        sort: _prefs.value('sort', 'name'),
        descending: _prefs.enabled('descending'),
      ),
    ),
  );

  Future<void> _relocate(
    AccountStorage store,
    List<CloudFile> files, {
    required bool copy,
    ModalRoute<dynamic>? sourceRoute,
  }) async {
    if (files.isEmpty) return;
    final spaces = [_personal, ..._projects].whereType<Space>().toList();
    final to = await _chooseDestination(
      store,
      spaces,
      initialFolder: _parentFolder(files.first.uri),
      exclude: files,
      selection: files,
      confirmLabel: copy
          ? t('Copier ici', 'Copy here')
          : t('Déplacer ici', 'Move here'),
    );
    if (to == null || !mounted || !identical(store, _store)) return;
    try {
      for (final file in files) {
        final dest = childUri(to, [file.name]);
        if (OpenCloud.pathKey(dest) == OpenCloud.pathKey(file.uri)) continue;
        await store.cloud.relocate(file.uri, dest, copy: copy);
      }
    } finally {
      await _refreshAfter(store);
    }
    if (!mounted || !identical(store, _store)) return;
    final space = _spaceFor(to, spaces);
    if (space == null) return;
    showToast(
      copy
          ? t('Copie terminée.', 'Copy complete.')
          : t('Déplacement terminé.', 'Move complete.'),
      duration: const Duration(seconds: 5),
      action: (
        t('Afficher dans le dossier', 'Show in folder'),
        () {
          if (!mounted || !identical(store, _store)) return;
          if (ModalRoute.of(context)?.isCurrent != true) {
            if (sourceRoute?.isCurrent != true) return;
            Navigator.of(context).pop();
          }
          final tab = space.type == 'project' && _spacesTab
              ? TabPage.spaces
              : TabPage.files;
          _jumpTo(tab, space, to);
          unawaited(_loadFolder());
        },
      ),
    );
  }

  Future<void> _bulk(BuildContext anchor) async {
    final store = _store;
    if (store == null) return;
    final files = _visibleFiles()
        .where((file) => _selected.contains(file.key))
        .toList();
    final action = await floatingActions(anchor, [
      if (files.every((file) => file.downloadable)) ...[
        SheetAction('export', LucideIcons.download, t('Exporter', 'Export')),
        SheetAction('share', LucideIcons.share2, t('Partager', 'Share')),
        SheetAction(
          'download',
          LucideIcons.arrowDownToLine,
          t('Télécharger', 'Download'),
        ),
      ],
      if (files.every((file) => file.downloadable || file.folder))
        SheetAction(
          'offline',
          LucideIcons.circleArrowDown,
          t('Disponible hors ligne', 'Make available offline'),
        ),
      if (files.every((file) => file.downloadable || file.folder))
        SheetAction('copy', LucideIcons.copy, t('Copier', 'Copy')),
      if (files.every((file) => file.allows('V')))
        SheetAction('move', LucideIcons.folderInput, t('Déplacer', 'Move')),
      if (files.every((file) => file.allows('D')))
        SheetAction(
          'delete',
          LucideIcons.trash2,
          t('Supprimer', 'Delete'),
          danger: true,
        ),
    ]);
    if (!mounted || action == null || !identical(store, _store)) return;
    await _guard(() async {
      switch (action) {
        case 'delete':
          await _deleteFiles(store, files);
        case 'copy' || 'move':
          await _relocate(store, files, copy: action == 'copy');
        case 'export' || 'share':
          for (final file in files) {
            await Phone.document(
              await store.fileFor(file),
              file.contentType,
              action,
            );
          }
          if (mounted) _clearSelection();
        case 'download' || 'offline':
          for (final file in files) {
            if (action == 'download') {
              await store.queueDownload(file);
            } else {
              await store.queueOffline(file);
            }
          }
          if (mounted) _clearSelection();
      }
    });
  }

  Future<void> _sort(BuildContext anchor) async {
    final choice = await _chooseFileOrder(
      anchor,
      _prefs.value('sort', 'name'),
      _prefs.enabled('descending'),
    );
    if (!mounted || choice == null) return;
    if (choice == 'descending') {
      await _prefs.put('descending', !_prefs.enabled('descending'));
    } else {
      await _prefs.put('sort', choice);
    }
  }

  Future<void> _search() async {
    final store = _store;
    final cloud = _cloud;
    if (store == null || cloud == null) return;
    final result = await _searchFiles(
      context,
      store: store,
      showHidden: _prefs.enabled('hidden'),
      errorText: _message,
      tile: (file, open) => _entry(file, grid: false, search: true, open: open),
    );
    if (!mounted || result == null || !identical(cloud, _cloud)) return;
    if (result.$1.folder) {
      final match = _spaceFor(result.$1.uri, _spaces);
      if (match != null) {
        final tab = match.type == 'project' && _spacesTab
            ? TabPage.spaces
            : TabPage.files;
        _jumpTo(tab, match, result.$1.uri);
        await _loadFolder();
        return;
      }
    }
    await _open(result.$1, siblings: result.$2);
  }
}

Future<String?> _chooseFileOrder(
  BuildContext anchor,
  String order,
  bool descending,
) {
  String t(String fr, String en) => tr(anchor, fr, en);
  final values = {
    'name': t('Nom', 'Name'),
    'date': t('Date', 'Date'),
    'size': t('Taille', 'Size'),
    'type': t('Type', 'Type'),
  };
  return anchoredActions(anchor, [
    for (final entry in values.entries)
      SheetAction(
        entry.key,
        order == entry.key ? LucideIcons.check : LucideIcons.circle,
        entry.value,
      ),
    SheetAction(
      'descending',
      LucideIcons.arrowDown,
      descending
          ? t('Ordre croissant', 'Ascending order')
          : t('Ordre décroissant', 'Descending order'),
    ),
  ]);
}

Future<(CloudFile, List<CloudFile>)?> _searchFiles(
  BuildContext context, {
  required AccountStorage store,
  required bool showHidden,
  required String Function(Object) errorText,
  required Widget Function(CloudFile, VoidCallback) tile,
  bool Function(CloudFile)? accept,
}) {
  return showGeneralDialog<(CloudFile, List<CloudFile>)>(
    context: context,
    barrierDismissible: true,
    barrierLabel: tr(context, 'Fermer la recherche', 'Close search'),
    barrierColor: const Color(0x52000000),
    transitionDuration: MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180),
    transitionBuilder: (context, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOut);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, -.025),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
    pageBuilder: (context, _, _) => _SearchOverlay(
      store: store,
      showHidden: showHidden,
      errorText: errorText,
      tile: tile,
      accept: accept,
    ),
  );
}

class _SearchOverlay extends StatefulWidget {
  const _SearchOverlay({
    required this.store,
    required this.showHidden,
    required this.errorText,
    required this.tile,
    this.accept,
  });
  final AccountStorage store;
  final bool showHidden;
  final String Function(Object) errorText;
  final Widget Function(CloudFile, VoidCallback) tile;
  final bool Function(CloudFile)? accept;
  @override
  State<_SearchOverlay> createState() => _SearchOverlayState();
}

class _SearchOverlayState extends State<_SearchOverlay>
    with WidgetsBindingObserver {
  final _query = TextEditingController();
  bool _keyboardSeen = false;
  // Set when the search is validated with the keyboard's action key: the
  // keyboard then hides to show the results, which must not close the panel.
  bool _submitted = false;
  final _focus = FocusNode();
  Timer? _timer;
  CancelToken? _cancel;
  List<CloudFile> _results = [];
  int _total = 0;
  int _offset = 0, _serverTotal = 0, _hiddenResults = 0;
  Object? _error;
  bool _pending = false;
  // The results come from the index on this phone, not from the server.
  bool _local = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Tapping the field again reopens the keyboard; closing it then closes
    // the search as usual.
    _focus.addListener(() {
      if (_focus.hasFocus) _submitted = false;
    });
  }

  // Android's back button first hides the keyboard without telling Flutter, so
  // closing the keyboard is treated as closing the search: one back is enough.
  @override
  void didChangeMetrics() {
    if (!mounted) return;
    final open = View.of(context).viewInsets.bottom > 0;
    if (open) {
      _keyboardSeen = true;
    } else if (_keyboardSeen) {
      _keyboardSeen = false;
      if (_submitted) return;
      final route = ModalRoute.of(context);
      if (route != null && route.isCurrent) Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _cancel?.cancel();
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _schedule(String value) {
    _timer?.cancel();
    _cancel?.cancel();
    setState(() {
      _error = null;
      _total = 0;
      _offset = 0;
      _serverTotal = 0;
      _hiddenResults = 0;
      _local = false;
      _results = [];
      _pending = value.trim().isNotEmpty;
    });
    if (!_pending) return;
    _timer = Timer(const Duration(milliseconds: 260), _load);
  }

  void _submit(String _) {
    _submitted = true;
    if (_timer?.isActive == true) {
      _timer!.cancel();
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    final token = CancelToken();
    _cancel = token;
    setState(() => _pending = true);
    var triedLocal = false;
    try {
      // The index answers first: instant, and without the network. The server
      // takes over when the index has nothing (or cannot answer).
      SearchResults? indexed;
      if (_offset == 0 || _local) {
        triedLocal = true;
        indexed = await widget.store.searchIndex(
          query,
          offset: _offset,
          online: await widget.store.reachable,
        );
        if (indexed != null && indexed.total == 0) indexed = null;
        if (!mounted || token.isCancelled) return;
        _local = indexed != null;
      }
      final result =
          indexed ??
          await widget.store.cloud.search(
            query,
            offset: _offset,
            cancel: token,
          );
      if (!mounted || token.isCancelled) return;
      final visible = [
        for (final file in visibleCloudFiles(result.files, widget.showHidden))
          if (widget.accept?.call(file) ?? true) file,
      ];
      setState(() {
        _results = [..._results, ...visible];
        _offset += result.files.length;
        _hiddenResults += result.files.length - visible.length;
        _serverTotal = result.files.isEmpty ? _offset : result.total;
        final displayedTotal = _serverTotal - _hiddenResults;
        _total = displayedTotal < 0 ? _serverTotal : displayedTotal;
        _pending = false;
      });
    } catch (error) {
      // Offline with nothing in the index: no results, not a failure.
      final offline = error is DioException && error.response == null;
      if (mounted && !token.isCancelled) {
        setState(() {
          if (!(triedLocal && offline)) _error = error;
          _pending = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final hasQuery = _query.text.trim().isNotEmpty;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: AnimatedPadding(
          duration: duration,
          curve: Curves.easeOut,
          padding: EdgeInsets.fromLTRB(
            10,
            16,
            10,
            // Right above the keyboard when it is open, above the bar otherwise.
            MediaQuery.viewInsetsOf(context).bottom > 0
                ? MediaQuery.viewInsetsOf(context).bottom + 12
                : 110,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: AnimatedSize(
              duration: duration,
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: Material(
                color: p.surface,
                elevation: 12,
                shadowColor: p.dark ? Colors.black54 : const Color(0x1517231f),
                shape: RoundedRectangleBorder(
                  side: BorderSide(color: p.line),
                  borderRadius: BorderRadius.circular(24),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              decoration: BoxDecoration(
                                color: p.bg,
                                border: Border.all(color: p.line),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    LucideIcons.search,
                                    size: 21,
                                    color: p.muted,
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: TextField(
                                      controller: _query,
                                      focusNode: _focus,
                                      autofocus: true,
                                      onChanged: _schedule,
                                      onSubmitted: _submit,
                                      textInputAction: TextInputAction.search,
                                      decoration: InputDecoration(
                                        hintText: tr(
                                          context,
                                          'Rechercher',
                                          'Search',
                                        ),
                                        border: InputBorder.none,
                                        enabledBorder: InputBorder.none,
                                        focusedBorder: InputBorder.none,
                                        filled: false,
                                        isCollapsed: true,
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                              vertical: 13,
                                            ),
                                      ),
                                    ),
                                  ),
                                  if (_query.text.isNotEmpty)
                                    ArcheIconButton(
                                      icon: LucideIcons.x,
                                      tooltip: tr(context, 'Effacer', 'Clear'),
                                      width: 44,
                                      height: 44,
                                      iconSize: 18,
                                      onPressed: () {
                                        _query.clear();
                                        _schedule('');
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      fit: FlexFit.loose,
                      child: ConstrainedBox(
                        // Grows with the results up to the space left above the
                        // keyboard (the padding around the panel bounds it).
                        constraints: const BoxConstraints(maxHeight: 900),
                        child: _resultsView(context, hasQuery),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _resultsView(BuildContext context, bool hasQuery) {
    final p = Palette.of(context);
    // EmptyNotice centres itself in the space it is given; inside a Column it
    // gets unbounded height and hugs its content, so the panel never grows
    // taller than needed (and never shrinks again when the keyboard opens).
    Widget notice(EmptyNotice child) =>
        Column(mainAxisSize: MainAxisSize.min, children: [child]);
    if (_error != null) {
      return notice(EmptyNotice(widget.errorText(_error!)));
    }
    if (!hasQuery) return const SizedBox.shrink();
    if (_pending && _results.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: LinearProgressIndicator(minHeight: 2),
      );
    }
    if (_results.isEmpty && !_pending) {
      return notice(
        EmptyNotice(
          tr(
            context,
            'Aucun résultat pour cette recherche.',
            'No results for this search.',
          ),
          action: _offset < _serverTotal
              ? TextButton(
                  onPressed: _load,
                  child: Text(tr(context, 'Afficher la suite', 'Show more')),
                )
              : null,
        ),
      );
    }
    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
      itemCount: _results.length + 2,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: Text(
              tr(
                context,
                '$_total résultat(s)',
                '$_total result(s)',
              ).toUpperCase(),
              style: TextStyle(
                color: p.muted,
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1,
              ),
            ),
          );
        }
        if (index == _results.length + 1) {
          return _offset < _serverTotal
              ? TextButton(
                  onPressed: _pending ? null : _load,
                  child: Text(tr(context, 'Afficher la suite', 'Show more')),
                )
              : const SizedBox.shrink();
        }
        final fileIndex = index - 1;
        final file = _results[fileIndex];
        final side = BorderSide(color: p.line);
        return Container(
          decoration: BoxDecoration(
            color: p.surface,
            border: Border(
              top: fileIndex == 0 ? side : BorderSide.none,
              bottom: side,
            ),
          ),
          child: widget.tile(
            file,
            () => Navigator.pop(context, (file, _results)),
          ),
        );
      },
    );
  }
}

Uri _parentFolder(Uri file) => file.replace(
  pathSegments:
      file.pathSegments.where((segment) => segment.isNotEmpty).toList()
        ..removeLast(),
  query: '',
);

bool _within(Uri parent, Uri child) {
  final path = OpenCloud.pathKey(parent);
  final candidate = OpenCloud.pathKey(child);
  return parent.scheme == child.scheme &&
      parent.host == child.host &&
      parent.port == child.port &&
      (candidate == path || candidate.startsWith('$path/'));
}

Space? _spaceFor(Uri folder, List<Space> spaces) => spaces
    .where((space) => _within(space.root, folder))
    .fold<Space?>(
      null,
      (closest, space) =>
          closest == null || space.root.path.length > closest.root.path.length
          ? space
          : closest,
    );

/// Where a search result lives: its folders from the root of its space, with
/// the space's name in front for a project space.
String? _locationLabel(Uri file, List<Space> spaces) {
  final space = _spaceFor(file, spaces);
  if (space == null) return null;
  final path = file.pathSegments
      .where((part) => part.isNotEmpty)
      .skip(space.root.pathSegments.where((part) => part.isNotEmpty).length)
      .toList();
  if (path.isEmpty) return null;
  final folders = path.take(path.length - 1);
  return [if (space.type == 'project') space.name, ...folders].join(' / ');
}

List<(Uri, String)> _folderTrail(Space space, Uri folder) {
  final tail = folder.pathSegments
      .where((part) => part.isNotEmpty)
      .skip(space.root.pathSegments.where((part) => part.isNotEmpty).length)
      .toList();
  return [
    (space.root, space.name),
    for (var index = 0; index < tail.length; index++)
      (childUri(space.root, tail.take(index + 1)), tail[index]),
  ];
}

class DestinationPage extends StatefulWidget {
  const DestinationPage({
    super.key,
    required this.store,
    required this.spaces,
    required this.exclude,
    required this.showHidden,
    required this.errorText,
    this.initialFolder,
    this.selection = const [],
    this.selectionCount,
    this.thumbnail,
    this.confirmLabel,
    this.sort = 'name',
    this.descending = false,
  });

  final AccountStorage store;
  final List<Space> spaces;
  final List<CloudFile> exclude, selection;
  final bool showHidden, descending;
  final String sort;
  final String Function(Object) errorText;
  final Uri? initialFolder;
  final int? selectionCount;
  final Widget? Function(CloudFile)? thumbnail;
  final String? confirmLabel;

  @override
  State<DestinationPage> createState() => _DestinationPageState();
}

class _DestinationPageState extends State<DestinationPage> {
  late final _spaces = widget.spaces.where((space) => !space.disabled).toList();
  late String _sort = widget.sort;
  late bool _descending = widget.descending;
  Space? _space;
  List<(Uri, String)> _trail = [];
  Future<FolderListing>? _listing;
  Uri? get _folder => _trail.lastOrNull?.$1;

  String t(String fr, String en) => tr(context, fr, en);

  @override
  void initState() {
    super.initState();
    final initial = widget.initialFolder;
    final personal = _spaces
        .where((space) => space.type == 'personal')
        .firstOrNull;
    final space =
        (initial == null ? null : _spaceFor(initial, _spaces)) ??
        personal ??
        _spaces.firstOrNull;
    if (space != null) {
      final start =
          initial != null &&
              _within(space.root, initial) &&
              !_excludedFolder(initial)
          ? initial
          : space.root;
      _browse(space, start);
    }
  }

  void _browse(Space space, Uri folder) {
    _space = space;
    _trail = _folderTrail(space, folder);
    _listing = widget.store.list(folder);
  }

  void _open(Space space, Uri folder) {
    if (!_within(space.root, folder) ||
        _excludedFolder(folder) ||
        folder == _folder) {
      return;
    }
    setState(() => _browse(space, folder));
  }

  void _back() => _open(_space!, _trail[_trail.length - 2].$1);

  bool _excludedFolder(Uri folder) =>
      widget.exclude.any((item) => item.folder && _within(item.uri, folder));

  bool _canEnter(CloudFile file) =>
      file.folder &&
      !_excludedFolder(file.uri) &&
      !widget.exclude.any((item) => item.folder && item.key == file.key);

  bool _canConfirm(FolderListing? listing) =>
      listing != null &&
      (listing.folder.allows('C') || listing.folder.allows('K')) &&
      !_excludedFolder(listing.folder.uri) &&
      (widget.exclude.isEmpty ||
          widget.exclude.any(
            (item) =>
                OpenCloud.pathKey(childUri(listing.folder.uri, [item.name])) !=
                OpenCloud.pathKey(item.uri),
          ));

  String _spaceName(Space space) =>
      space.type == 'personal' ? t('Mes fichiers', 'My files') : space.name;

  Future<void> _chooseSpace(BuildContext anchor) async {
    final space = await anchoredActions(anchor, [
      for (final space in _spaces)
        SheetAction(
          space,
          space == _space
              ? LucideIcons.check
              : space.type == 'personal'
              ? LucideIcons.hardDrive
              : LucideIcons.layoutGrid,
          _spaceName(space),
        ),
    ]);
    if (mounted && space != null && space != _space) _open(space, space.root);
  }

  Future<void> _search() async {
    final result = await _searchFiles(
      context,
      store: widget.store,
      showHidden: widget.showHidden,
      errorText: widget.errorText,
      tile: (file, open) => _row(file, open, search: true),
      accept: (file) => _canEnter(file) && _spaceFor(file.uri, _spaces) != null,
    );
    if (!mounted || result == null) return;
    final file = result.$1;
    final space = _spaceFor(file.uri, _spaces);
    if (space != null && _canEnter(file)) _open(space, file.uri);
  }

  Future<void> _changeOrder(BuildContext anchor) async {
    final choice = await _chooseFileOrder(anchor, _sort, _descending);
    if (!mounted || choice == null) return;
    setState(() {
      if (choice == 'descending') {
        _descending = !_descending;
      } else {
        _sort = choice;
      }
    });
  }

  Future<void> _createFolder() async {
    final parent = _folder;
    final space = _space;
    if (parent == null || space == null) return;
    final name = await askText(
      context,
      t('Nouveau dossier', 'New folder'),
      label: t('Nom', 'Name'),
      submitLabel: t('Créer', 'Create'),
      popup: true,
      validate: (name) =>
          name.isEmpty ||
              name == '.' ||
              name == '..' ||
              name.contains('/') ||
              name.contains('\\')
          ? t('Nom invalide', 'Invalid name')
          : null,
    );
    if (name == null || !mounted || _folder != parent) return;
    try {
      await widget.store.cloud.mkdir(parent, name);
      if (mounted && _folder == parent) _open(space, childUri(parent, [name]));
    } catch (error) {
      if (mounted) showToast(widget.errorText(error));
    }
  }

  Widget _row(CloudFile file, VoidCallback? open, {bool search = false}) =>
      _FileEntry(
        key: ValueKey(file.uri),
        file: file,
        location: search ? _locationLabel(file.uri, _spaces) : null,
        store: widget.store,
        image: widget.thumbnail?.call(file),
        onTap: open,
        trailing: open == null
            ? null
            : SizedBox.square(
                dimension: 44,
                child: Icon(
                  Directionality.of(context) == TextDirection.ltr
                      ? LucideIcons.chevronRight
                      : LucideIcons.chevronLeft,
                  size: 19,
                  color: Palette.of(context).muted,
                ),
              ),
      );

  Widget _location(Space space) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Row(
        children: [
          if (_spaces.length > 1)
            Builder(
              builder: (anchor) => ArcheIconButton(
                icon: LucideIcons.hardDrive,
                tooltip: t('Changer d’espace', 'Change location'),
                onPressed: () => _chooseSpace(anchor),
              ),
            ),
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                reverse: true,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var index = 0; index < _trail.length; index++) ...[
                      if (index > 0)
                        Icon(
                          Directionality.of(context) == TextDirection.ltr
                              ? LucideIcons.chevronRight
                              : LucideIcons.chevronLeft,
                          size: 14,
                          color: p.muted,
                        ),
                      if (index == _trail.length - 1)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            index == 0 ? _spaceName(space) : _trail[index].$2,
                            style: TextStyle(
                              color: p.ink,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        )
                      else
                        TextButton(
                          onPressed: () => _open(space, _trail[index].$1),
                          child: Text(
                            index == 0 ? _spaceName(space) : _trail[index].$2,
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _contents(FolderListing data) {
    final files = _orderFiles(
      visibleCloudFiles(data.files, widget.showHidden),
      _sort,
      _descending,
    );
    if (files.isEmpty) {
      return EmptyNotice(
        icon: LucideIcons.folderOpen,
        t('Ce dossier est vide.', 'This folder is empty.'),
      );
    }
    final p = Palette.of(context);
    return ListView.separated(
      key: PageStorageKey(_folder),
      itemCount: files.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: p.line),
      itemBuilder: (_, index) {
        final file = files[index];
        final space = _space!;
        return _row(
          file,
          _canEnter(file) && _within(space.root, file.uri)
              ? () => _open(space, file.uri)
              : null,
        );
      },
    );
  }

  Widget _bar(FolderListing? ready) {
    final p = Palette.of(context);
    final folder = _folder;
    final count = widget.selectionCount ?? widget.selection.length;
    final first = widget.selection.firstOrNull;
    return Material(
      color: p.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: p.line)),
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              if (count > 0) ...[
                Semantics(
                  label: amount(context, count, 'élément', 'item'),
                  excludeSemantics: true,
                  child: Badge(
                    backgroundColor: p.brandGradient.colors.first,
                    textColor: p.onBrand,
                    label: Text('$count'),
                    child: first != null
                        ? TypeIcon(
                            first,
                            image: widget.thumbnail?.call(first),
                            size: 36,
                          )
                        : const Icon(LucideIcons.files, size: 32),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('Annuler', 'Cancel')),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  style: sheetPrimaryStyle(context),
                  onPressed: _canConfirm(ready) && folder != null
                      ? () => Navigator.pop(context, folder)
                      : null,
                  child: Text(
                    widget.confirmLabel ??
                        t('Choisir ce dossier', 'Choose this folder'),
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<FolderListing>(
    future: _listing,
    initialData: _folder == null ? null : widget.store.recent(_folder!),
    builder: (context, snapshot) {
      final folder = _folder;
      final current = snapshot.data;
      final data = folder == null
          ? null
          : current != null &&
                OpenCloud.pathKey(current.folder.uri) ==
                    OpenCloud.pathKey(folder)
          ? current
          : widget.store.recent(folder);
      final done = snapshot.connectionState == ConnectionState.done;
      final ready = done && !snapshot.hasError ? data : null;
      final space = _space;
      return PopScope(
        canPop: _trail.length <= 1,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _trail.length > 1) _back();
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          appBar: AppBar(
            automaticallyImplyLeading: false,
            leading: _trail.length > 1 ? BackButton(onPressed: _back) : null,
            title: Text(t('Sélection d’un dossier', 'Select a folder')),
            actions: [
              if (space != null) ...[
                ArcheIconButton(
                  icon: LucideIcons.search,
                  tooltip: t('Rechercher', 'Search'),
                  onPressed: _search,
                ),
                ArcheIconButton(
                  icon: LucideIcons.folderPlus,
                  tooltip: t('Nouveau dossier', 'New folder'),
                  onPressed: ready?.folder.allows('K') == true
                      ? _createFolder
                      : null,
                ),
                Builder(
                  builder: (anchor) => ArcheIconButton(
                    icon: LucideIcons.listFilter,
                    tooltip: t('Trier', 'Sort'),
                    onPressed: data == null ? null : () => _changeOrder(anchor),
                  ),
                ),
              ],
            ],
          ),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: Column(
                children: [
                  if (space != null) _location(space),
                  if (snapshot.connectionState == ConnectionState.waiting)
                    const LinearProgressIndicator(minHeight: 2)
                  else
                    const SizedBox(height: 2),
                  Expanded(
                    child: done && snapshot.hasError
                        ? EmptyNotice(
                            widget.errorText(snapshot.error!),
                            action: TextButton(
                              onPressed: () =>
                                  setState(() => _browse(space!, _folder!)),
                              child: Text(t('Réessayer', 'Retry')),
                            ),
                          )
                        : data != null
                        ? _contents(data)
                        : space == null
                        ? EmptyNotice(
                            t(
                              'Aucun espace disponible.',
                              'No locations available.',
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                  _bar(ready),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class VersionsPage extends StatefulWidget {
  const VersionsPage({
    super.key,
    required this.cloud,
    required this.file,
    required this.errorText,
  });
  final OpenCloud cloud;
  final CloudFile file;
  final String Function(Object) errorText;
  @override
  State<VersionsPage> createState() => _VersionsPageState();
}

class _VersionsPageState extends State<VersionsPage> {
  late Future<List<CloudFile>> versions = widget.cloud.entries(
    widget.cloud.versions(widget.file),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(tr(context, 'Historique des versions', 'Version history')),
    ),
    body: FutureBuilder(
      future: versions,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return EmptyNotice(widget.errorText(snapshot.error!));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.data!.isEmpty) {
          return EmptyNotice(tr(context, 'Aucune version', 'No versions'));
        }
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            for (final version in snapshot.data!)
              ListTile(
                title: Text(
                  version.modified == null
                      ? version.name
                      : dateLabel(context, version.modified!),
                ),
                subtitle: version.size == null
                    ? null
                    : Text(units(context, version.size!)),
                trailing: widget.file.allows('W')
                    ? IconButton(
                        tooltip: tr(context, 'Restaurer', 'Restore'),
                        icon: const Icon(LucideIcons.history),
                        onPressed: () async {
                          final go = await confirm(
                            context,
                            tr(context, 'Restaurer', 'Restore'),
                            tr(
                              context,
                              'Restaurer cette version ?',
                              'Restore this version?',
                            ),
                          );
                          if (!go || !mounted) return;
                          try {
                            await widget.cloud.restoreVersion(
                              version,
                              widget.file,
                            );
                            if (mounted) {
                              setState(
                                () => versions = widget.cloud.entries(
                                  widget.cloud.versions(widget.file),
                                ),
                              );
                            }
                          } catch (error) {
                            if (context.mounted) {
                              showToast(widget.errorText(error));
                            }
                          }
                        },
                      )
                    : null,
              ),
          ],
        );
      },
    ),
  );
}
