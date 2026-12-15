part of 'home.dart';

extension _FileActions on _HomeState {
  Future<void> _add(BuildContext anchor) async {
    final folder = _folder;
    final store = _store;
    if (folder == null || store == null) return;
    final action = await anchoredActions(anchor, [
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

  Future<void> _fileMenu(CloudFile file) async {
    final store = _store;
    if (store == null) return;
    final groups = _fileActionGroups(file, store);
    final action = await archeSheet<String>(
      context,
      file.name,
      (sheet) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < groups.length; index++) ...[
              if (index > 0) const SheetDivider(),
              for (final item in groups[index])
                ActionRow(
                  icon: item.icon,
                  label: item.label,
                  danger: item.danger,
                  trailing: item.value == 'offline'
                      ? IgnorePointer(
                          child: ArcheSwitch(
                            value: store.available(file),
                            onChanged: (_) {},
                          ),
                        )
                      : null,
                  onTap: () => Navigator.pop(sheet, item.value),
                ),
            ],
          ],
        );
      },
      header: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          children: [
            TypeIcon(file, image: _thumbnail(file), size: 88),
            const SizedBox(height: 16),
            Text(
              file.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                letterSpacing: -.3,
              ),
            ),
            if (fileMeta(context, file).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  fileMeta(context, file),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: Palette.of(context).muted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    if (action != null) await _runFileAction(store, file, action);
  }

  Future<void> _runFileAction(
    AccountStorage store,
    CloudFile file,
    String action,
  ) async {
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
          await _relocate(store, [file], copy: action == 'copy');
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
    List<CloudFile> exclude = const [],
    String? confirmLabel,
  }) => Navigator.push<Uri>(
    context,
    MaterialPageRoute(
      builder: (_) => DestinationPage(
        store: store,
        spaces: spaces,
        exclude: exclude,
        showHidden: _prefs.enabled('hidden'),
        errorText: _message,
        confirmLabel: confirmLabel,
      ),
    ),
  );

  Future<void> _relocate(
    AccountStorage store,
    List<CloudFile> files, {
    required bool copy,
  }) async {
    final to = await _chooseDestination(
      store,
      [_personal, ..._projects].whereType<Space>().toList(),
      exclude: files,
      confirmLabel: copy
          ? t('Copier ici', 'Copy here')
          : t('Déplacer ici', 'Move here'),
    );
    if (to == null) return;
    try {
      for (final file in files) {
        final dest = childUri(to, [file.name]);
        if (OpenCloud.pathKey(dest) == OpenCloud.pathKey(file.uri)) continue;
        await store.cloud.relocate(file.uri, dest, copy: copy);
      }
    } finally {
      await _refreshAfter(store);
    }
  }

  Future<void> _bulk(BuildContext anchor) async {
    final store = _store;
    if (store == null) return;
    final files = _visibleFiles()
        .where((file) => _selected.contains(file.key))
        .toList();
    final action = await anchoredActions(anchor, [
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
    final values = {
      'name': t('Nom', 'Name'),
      'date': t('Date', 'Date'),
      'size': t('Taille', 'Size'),
      'type': t('Type', 'Type'),
    };
    final choice = await anchoredActions(anchor, [
      for (final entry in values.entries)
        SheetAction(
          entry.key,
          _prefs.value('sort', 'name') == entry.key
              ? LucideIcons.check
              : LucideIcons.circle,
          entry.value,
        ),
      SheetAction(
        'descending',
        LucideIcons.arrowDown,
        _prefs.enabled('descending')
            ? t('Ordre croissant', 'Ascending order')
            : t('Ordre décroissant', 'Descending order'),
      ),
    ]);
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
    final result = await showGeneralDialog<(CloudFile, List<CloudFile>)>(
      context: context,
      barrierDismissible: true,
      barrierLabel: t('Fermer la recherche', 'Close search'),
      barrierColor: const Color(0x52000000),
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      transitionBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOut,
        );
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
        showHidden: _prefs.enabled('hidden'),
        errorText: _message,
        tile: (file, open) =>
            _entry(file, grid: false, search: true, open: open),
      ),
    );
    if (!mounted || result == null || !identical(cloud, _cloud)) return;
    if (result.$1.folder) {
      final match = _spaces
          .where(
            (space) =>
                OpenCloud.pathKey(result.$1.uri) ==
                    OpenCloud.pathKey(space.root) ||
                result.$1.uri.path.startsWith(
                  '${OpenCloud.pathKey(space.root)}/',
                ),
          )
          .firstOrNull;
      if (match != null) {
        final tab = match.type == 'project' && _spacesTab
            ? TabPage.spaces
            : TabPage.files;
        _jumpTo(tab, match, result.$1);
        await _loadFolder();
        return;
      }
    }
    await _open(result.$1, siblings: result.$2);
  }
}

class _SearchOverlay extends StatefulWidget {
  const _SearchOverlay({
    required this.store,
    required this.showHidden,
    required this.errorText,
    required this.tile,
  });
  final AccountStorage store;
  final bool showHidden;
  final String Function(Object) errorText;
  final Widget Function(CloudFile, VoidCallback) tile;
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
      final visible = visibleCloudFiles(
        result.files,
        widget.showHidden,
      ).toList();
      setState(() {
        _results = [..._results, ...visible];
        _offset += result.files.length;
        _hiddenResults += result.files.length - visible.length;
        _serverTotal = result.files.isEmpty ? _offset : result.total;
        final displayedTotal = _serverTotal - _hiddenResults;
        _total = widget.showHidden || displayedTotal < 0
            ? _serverTotal
            : displayedTotal;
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

class DestinationPage extends StatefulWidget {
  const DestinationPage({
    super.key,
    required this.store,
    required this.spaces,
    required this.exclude,
    required this.showHidden,
    required this.errorText,
    this.confirmLabel,
  });
  final AccountStorage store;
  final List<Space> spaces;
  final List<CloudFile> exclude;
  final bool showHidden;
  final String Function(Object) errorText;

  /// Label of the main button, e.g. "Move here".
  final String? confirmLabel;
  @override
  State<DestinationPage> createState() => _DestinationPageState();
}

class _DestinationPageState extends State<DestinationPage> {
  final stack = <(Uri, String)>[];
  Future<FolderListing>? listing;

  void open(Uri folder, String title) {
    setState(() {
      stack.add((folder, title));
      listing = widget.store.cloud.list(folder);
    });
  }

  void back() {
    setState(() {
      stack.removeLast();
      listing = stack.isEmpty ? null : widget.store.cloud.list(stack.last.$1);
    });
  }

  void retry() =>
      setState(() => listing = widget.store.cloud.list(stack.last.$1));

  Future<void> createFolder() async {
    final parent = stack.lastOrNull;
    if (parent == null) return;
    final name = await askText(
      context,
      tr(context, 'Nouveau dossier', 'New folder'),
      label: tr(context, 'Nom', 'Name'),
      submitLabel: tr(context, 'Créer', 'Create'),
      popup: true,
      validate: (name) =>
          name.isEmpty ||
              name == '.' ||
              name == '..' ||
              name.contains('/') ||
              name.contains('\\')
          ? tr(context, 'Nom invalide', 'Invalid name')
          : null,
    );
    if (name == null || !mounted || stack.lastOrNull != parent) return;
    try {
      await widget.store.cloud.mkdir(parent.$1, name);
      if (mounted && stack.lastOrNull == parent) {
        open(childUri(parent.$1, [name]), name);
      }
    } catch (error) {
      if (mounted) {
        showToast(widget.errorText(error));
      }
    }
  }

  String _spaceName(Space space) => space.type == 'personal'
      ? tr(context, 'Mes fichiers', 'My files')
      : space.name;

  Widget _row({
    required Object id,
    required Widget icon,
    required String name,
    required VoidCallback onTap,
    required bool last,
  }) {
    final p = Palette.of(context);
    return Column(
      children: [
        // Keyed, with a Material of its own, so that a press highlight never
        // carries over to another row when the listing is replaced.
        Material(
          key: ValueKey(id),
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  icon,
                  const SizedBox(width: 13),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(LucideIcons.chevronRight, size: 20, color: p.muted),
                ],
              ),
            ),
          ),
        ),
        if (!last) Divider(height: 1, color: p.line),
      ],
    );
  }

  Widget _tile(IconData icon) {
    final p = Palette.of(context);
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: p.soft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, size: 20, color: p.accent),
    );
  }

  Widget _group(String? title, List<Widget> rows) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 3),
              child: Text(
                title,
                style: TextStyle(color: p.muted, fontWeight: FontWeight.w700),
              ),
            ),
          Panel(radius: 14, child: Column(children: rows)),
        ],
      ),
    );
  }

  Widget _spaces() {
    final personal = widget.spaces.where((s) => s.type == 'personal').toList();
    final projects = widget.spaces.where((s) => s.type != 'personal').toList();
    Widget rows(List<Space> spaces, IconData icon) => Column(
      children: [
        for (var i = 0; i < spaces.length; i++)
          _row(
            id: spaces[i].root,
            icon: _tile(icon),
            name: _spaceName(spaces[i]),
            last: i == spaces.length - 1,
            onTap: () => open(spaces[i].root, _spaceName(spaces[i])),
          ),
      ],
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(19, 12, 19, 32),
      children: [
        if (personal.isNotEmpty)
          _group(null, [rows(personal, LucideIcons.hardDrive)]),
        if (projects.isNotEmpty)
          _group(tr(context, 'Espaces', 'Spaces'), [
            rows(projects, LucideIcons.layoutGrid),
          ]),
      ],
    );
  }

  Widget _folders(FolderListing data) {
    final folders =
        visibleCloudFiles(data.files, widget.showHidden)
            .where(
              (file) =>
                  file.folder &&
                  !widget.exclude.any(
                    (item) =>
                        item.key == file.key ||
                        file.uri.path.startsWith(
                          '${OpenCloud.pathKey(item.uri)}/',
                        ),
                  ),
            )
            .toList()
          ..sort(_compareFileNames);
    if (folders.isEmpty) {
      return EmptyNotice(
        icon: LucideIcons.folderOpen,
        tr(context, 'Aucun sous-dossier', 'No subfolders'),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(19, 12, 19, 32),
      children: [
        _group(null, [
          for (var i = 0; i < folders.length; i++)
            _row(
              id: folders[i].uri,
              icon: _tile(LucideIcons.folder),
              name: folders[i].name,
              last: i == folders.length - 1,
              onTap: () => open(folders[i].uri, folders[i].name),
            ),
        ]),
      ],
    );
  }

  /// The bar under the list: where the files will go, and the button.
  Widget _bar(FolderListing? data) {
    final p = Palette.of(context);
    final destination = stack.last.$1;
    final ready = data != null;
    final canDrop =
        ready && (data.folder.allows('C') || data.folder.allows('K'));
    final canCreate = ready && data.folder.allows('K');
    return Material(
      color: p.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: p.line)),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(19, 12, 19, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (ready && !canDrop)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      tr(
                        context,
                        'Vous ne pouvez pas ajouter d’éléments ici.',
                        'You can’t add items here.',
                      ),
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ),
                Row(
                  children: [
                    if (canCreate) ...[
                      Expanded(
                        flex: 5,
                        child: OutlinedButton.icon(
                          style: sheetSecondaryStyle(context),
                          onPressed: createFolder,
                          icon: const Icon(LucideIcons.folderPlus, size: 19),
                          label: Text(
                            tr(context, 'Nouveau', 'New'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      flex: 8,
                      child: FilledButton(
                        style: sheetPrimaryStyle(context),
                        onPressed: canDrop
                            ? () {
                                if (stack.lastOrNull?.$1 == destination) {
                                  Navigator.pop(context, destination);
                                }
                              }
                            : null,
                        child: Text(
                          widget.confirmLabel ??
                              tr(
                                context,
                                'Choisir ce dossier',
                                'Choose this folder',
                              ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: stack.isEmpty,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && stack.isNotEmpty) back();
    },
    child: Scaffold(
      // There is no text field here: the keyboard of the "New folder" dialog
      // must never resize the page behind it.
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        leading: stack.isEmpty ? null : BackButton(onPressed: back),
        title: Text(
          stack.lastOrNull?.$2 ?? tr(context, 'Destination', 'Destination'),
        ),
      ),
      body: stack.isEmpty
          ? Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: _spaces(),
              ),
            )
          : FutureBuilder(
              key: ValueKey(stack.last.$1),
              future: listing,
              builder: (context, snapshot) {
                final data = snapshot.data;
                final Widget content;
                if (snapshot.hasError) {
                  content = EmptyNotice(
                    widget.errorText(snapshot.error!),
                    action: TextButton(
                      onPressed: retry,
                      child: Text(tr(context, 'Réessayer', 'Retry')),
                    ),
                  );
                } else if (data == null) {
                  content = const Center(child: CircularProgressIndicator());
                } else {
                  content = _folders(data);
                }
                return Column(
                  children: [
                    Expanded(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 680),
                          child: content,
                        ),
                      ),
                    ),
                    _bar(data),
                  ],
                );
              },
            ),
    ),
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
