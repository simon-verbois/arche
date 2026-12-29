part of 'home.dart';

extension _FileActions on _HomeState {
  Future<void> _add(BuildContext anchor) async {
    final folder = _folder;
    final store = _store;
    final folderName = _title();
    if (folder == null || store == null || !_canAdd) return;
    final mobile = Platform.isAndroid || Platform.isIOS;
    final palette = Palette.of(context);
    final action = await anchoredActions(
      anchor,
      closeButton: (context, close) => OverlayButton(
        tooltip: MaterialLocalizations.of(context).closeButtonLabel,
        icon: LucideIcons.x,
        size: 62,
        onPressed: close,
      ),
      header: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
        child: Text(
          _withName('Dans « {name} »', 'In “{name}”', folderName),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 12.5, color: palette.muted),
        ),
      ),
      [
        SheetAction(
          'files',
          LucideIcons.fileUp,
          t('Importer un fichier', 'Import files'),
        ),
        SheetAction(
          'directory',
          LucideIcons.folderUp,
          t('Importer un dossier', 'Import a folder'),
        ),
        if (mobile)
          SheetAction(
            'camera',
            LucideIcons.camera,
            t('Prendre une nouvelle photo', 'Take a photo'),
          ),
        SheetAction(
          'photos',
          LucideIcons.images,
          t('Choisir des photos ou vidéos', 'Choose photos or videos'),
        ),
        SheetAction(
          'folder',
          LucideIcons.folderPlus,
          t('Créer un dossier', 'Create a folder'),
        ),
        SheetAction(
          'document',
          LucideIcons.filePlus,
          t('Créer un document', 'Create a document'),
        ),
        if (mobile)
          SheetAction(
            'scan',
            LucideIcons.scanLine,
            t('Scanner un document', 'Scan a document'),
          ),
      ],
    );
    if (action == null) return;
    await _performAdd(action, folder, store, folderName);
  }

  Future<void> _performAdd(
    String action,
    Uri folder,
    AccountStorage store,
    String folderName,
  ) async {
    if (!mounted || !identical(store, _store) || _folder != folder) return;
    await _guard(() async {
      switch (action) {
        case 'folder':
          final name = await _fileName(
            t('Nouveau dossier', 'New folder'),
            save: (name) {
              if (!mounted || !identical(store, _store) || _folder != folder) {
                throw StateError('Folder destination changed');
              }
              return store.cloud.mkdir(folder, name);
            },
          );
          if (name == null ||
              !mounted ||
              !identical(store, _store) ||
              _folder != folder) {
            return;
          }
          await _loadFolder(refresh: true);
          if (!mounted || !identical(store, _store) || _folder != folder) {
            return;
          }
          _folderFeedback(
            _withName('« {name} » a été créé.', '“{name}” was created.', name),
            action: SnackBarAction(
              label: t('Ouvrir', 'Open'),
              textColor: Palette.of(context).surface,
              onPressed: () {
                if (mounted && identical(store, _store) && _folder == folder) {
                  unawaited(_openFolder(childUri(folder, [name]), name));
                }
              },
            ),
          );
        case 'files':
          final files = await FilePicker.pickFiles();
          if (files.isEmpty || !mounted || !identical(store, _store)) return;
          for (final file in files) {
            await store.queueUpload(
              folder,
              localName(file.name),
              file.readAsByteStream(),
            );
          }
          if (mounted && identical(store, _store) && _folder == folder) {
            _importFeedback(store, folder, folderName);
          }
        case 'directory':
          if (await _importDirectory(store, folder) &&
              mounted &&
              identical(store, _store) &&
              _folder == folder) {
            await _loadFolder(refresh: true);
            if (mounted && identical(store, _store) && _folder == folder) {
              _importFeedback(store, folder, folderName);
            }
          }
        case 'photos' || 'camera':
          if (await _pickImportPhotos(
                store,
                folder,
                camera: action == 'camera',
              ) &&
              mounted &&
              identical(store, _store) &&
              _folder == folder) {
            _importFeedback(store, folder, folderName);
          }
        case 'document':
          // The office app of the server can create more kinds than plain
          // text; it is only offered when the server lists them.
          final parentId = _listing?.folder.id ?? '';
          var office = const <(String, String)>[];
          if (parentId.isNotEmpty) {
            office = await store.cloud.creatableDocuments();
            if (!mounted || !identical(store, _store) || _folder != folder) {
              return;
            }
          }
          if (office.isNotEmpty) {
            final kind = await actionSheet(
              context,
              t('Créer un document', 'Create a document'),
              [
                SheetAction(
                  'text',
                  LucideIcons.fileText,
                  t('Texte ou Markdown', 'Text or Markdown'),
                  detail: '.txt · .md',
                ),
                for (final (ext, label) in office)
                  SheetAction(
                    'app:$ext',
                    switch (ext) {
                      'xlsx' || 'ods' => LucideIcons.fileSpreadsheet,
                      'pptx' || 'odp' => LucideIcons.presentation,
                      _ => LucideIcons.fileType,
                    },
                    label,
                    detail: '.$ext',
                  ),
              ],
            );
            if (kind == null ||
                !mounted ||
                !identical(store, _store) ||
                _folder != folder) {
              return;
            }
            if (kind.startsWith('app:')) {
              final ext = kind.substring(4);
              final name = await _fileName(
                office.firstWhere((type) => type.$1 == ext).$2,
              );
              if (name == null ||
                  !mounted ||
                  !identical(store, _store) ||
                  _folder != folder) {
                return;
              }
              final lower = name.toLowerCase();
              await store.cloud.createWithApp(
                parentId,
                lower.endsWith('.$ext') ? name : '$name.$ext',
              );
              if (!mounted || !identical(store, _store) || _folder != folder) {
                return;
              }
              final created = lower.endsWith('.$ext') ? name : '$name.$ext';
              await _loadFolder(refresh: true);
              if (mounted && identical(store, _store) && _folder == folder) {
                _folderFeedback(
                  _withName(
                    '« {name} » a été créé.',
                    '“{name}” was created.',
                    created,
                  ),
                );
              }
              return;
            }
          }
          final name = await _fileName(
            t('Créer un document', 'Create a document'),
            validateExtension: (name) {
              if (!name.contains('.') ||
                  isEditableText(name.split('.').last.toLowerCase())) {
                return null;
              }
              return t(
                'Utilisez une extension .txt ou .md.',
                'Use a .txt or .md extension.',
              );
            },
          );
          if (name == null ||
              !mounted ||
              !identical(store, _store) ||
              _folder != folder) {
            return;
          }
          final fileName = name.contains('.') ? name : '$name.txt';
          if (await createTextFile(context, store, folder, fileName) &&
              mounted &&
              identical(store, _store) &&
              _folder == folder) {
            _importFeedback(store, folder, folderName);
          }
        case 'scan':
          final scanned = Platform.isAndroid
              ? await Phone.channel.invokeMethod<String>('scanDocument')
              : (await CunningDocumentScanner.scanDocuments(
                  output: ScanOutput.pdf,
                ))?.pdf;
          if (scanned case final path?) {
            final file = File(path);
            try {
              if (!mounted || !identical(store, _store)) return;
              final name = localName(file.uri.pathSegments.last);
              await store.queueUpload(folder, name, file.openRead());
              if (mounted && identical(store, _store) && _folder == folder) {
                _importFeedback(store, folder, folderName);
              }
            } finally {
              await file.delete().catchError((Object _) => file);
            }
          }
      }
    });
  }

  void _folderFeedback(String message, {SnackBarAction? action}) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(message), action: action));
  }

  /// Uploads of [folder] (and of the folders imported into it) not finished.
  int _pendingUploads(AccountStorage store, Uri folder) {
    final root = OpenCloud.pathKey(folder);
    return store.transfers
        .where(
          (item) =>
              item.kind == TransferKind.upload &&
              !item.finished &&
              (OpenCloud.pathKey(_transferFolder(item)) == root ||
                  OpenCloud.pathKey(_transferFolder(item))
                      .startsWith('$root/')),
        )
        .length;
  }

  void _importFeedback(AccountStorage store, Uri folder, String folderName) {
    final pending = _pendingUploads(store, folder);
    final count = pending < 1 ? 1 : pending;
    _folderFeedback(
      _withName(
        count == 1
            ? '1 fichier est en cours d’importation dans « {name} ».'
            : '{count} fichiers sont en cours d’importation dans « {name} ».',
        count == 1
            ? '1 file is being uploaded to “{name}”.'
            : '{count} files are being uploaded to “{name}”.',
        folderName,
      ).replaceFirst('{count}', '$count'),
    );
  }

  Future<bool> _importDirectory(AccountStorage store, Uri folder) async {
    final String? path;
    Directory? staging;
    if (Platform.isIOS) {
      path = await Phone.channel.invokeMethod<String>('pickImportDirectory');
      if (path != null) staging = Directory(path).parent;
    } else {
      final picked = await FilePicker.pickDirectory();
      if (picked == null || !mounted || !identical(store, _store)) return false;
      if (picked.scheme == 'content') {
        path = await Phone.channel.invokeMethod<String>(
          'stageImportDirectory',
          {'uri': picked.toString()},
        );
        if (path != null) staging = Directory(path).parent;
      } else {
        path = picked.toFilePath();
      }
    }
    if (path == null) return false;
    try {
      if (!mounted || !identical(store, _store)) return false;
      await _queueDirectory(store, folder, Directory(path));
      return true;
    } finally {
      if (staging != null) {
        await staging
            .delete(recursive: true)
            .catchError((Object _) => staging!);
      }
    }
  }

  Future<void> _queueDirectory(
    AccountStorage store,
    Uri parent,
    Directory directory,
  ) async {
    if (!mounted || !identical(store, _store)) {
      throw StateError('Folder import interrupted');
    }
    final name = localName(
      directory.uri.pathSegments.where((part) => part.isNotEmpty).last,
    );
    await store.cloud.mkdir(parent, name);
    final folder = childUri(parent, [name]);
    await for (final entry in directory.list(followLinks: false)) {
      if (!mounted || !identical(store, _store)) {
        throw StateError('Folder import interrupted');
      }
      if (entry is Directory) {
        await _queueDirectory(store, folder, entry);
      } else if (entry is File) {
        await store.queueUpload(
          folder,
          localName(entry.uri.pathSegments.last),
          entry.openRead(),
        );
      }
    }
  }

  Future<bool> _pickImportPhotos(
    AccountStorage store,
    Uri folder, {
    required bool camera,
  }) async {
    if (_pickingPhotos) return false;
    _pickingPhotos = true;
    try {
      final picker = ImagePicker();
      Future<List<XFile>> pick() async {
        if (!camera)
          return picker.pickMultipleMedia(requestFullMetadata: false);
        final picture = await picker.pickImage(
          source: ImageSource.camera,
          requestFullMetadata: false,
        );
        return [?picture];
      }

      if (Platform.isAndroid) {
        await _recoverPhotos();
        if (!mounted || !identical(store, _store)) return false;
        final destination = [
          store.cloud.account.id,
          folder.toString(),
          DateTime.now().microsecondsSinceEpoch.toString(),
        ];
        await _savePhotoImport(destination);
        final files = await pick();
        await _finishPhotoImport(destination, files);
        return files.isNotEmpty;
      }
      final files = await pick();
      if (!mounted || !identical(store, _store)) return false;
      for (final file in files) {
        await store.queueUpload(folder, localName(file.name), file.openRead());
      }
      return files.isNotEmpty;
    } finally {
      _pickingPhotos = false;
    }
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
    Future<void> Function(String)? save,
    String? Function(String)? validateExtension,
    int? selectionEnd,
  }) => askText(
    context,
    title,
    initial: initial,
    selectionEnd: selectionEnd,
    popup: popup,
    save: save,
    errorText: _message,
    label: t('Nom', 'Name'),
    submitLabel:
        save != null ||
            validateExtension != null ||
            title == t('Nouveau dossier', 'New folder')
        ? t('Créer', 'Create')
        : t('Enregistrer', 'Save'),
    validate: (name) =>
        name.isEmpty ||
            name == '.' ||
            name == '..' ||
            name.contains('/') ||
            name.contains('\\')
        ? t('Nom invalide', 'Invalid name')
        : validateExtension?.call(name),
  );

  Future<void> _fileMenu(
    BuildContext anchor,
    CloudFile file, {
    List<SheetAction<Future<void> Function()>> readerActions = const [],
    ValueChanged<CloudFile>? onFileChanged,
  }) async {
    final store = _store;
    if (store == null) return;
    final sourceRoute = ModalRoute.of(anchor);
    final sharing =
        file.id.isNotEmpty &&
        file.allows('R') &&
        asJson(_capabilities['files_sharing'])['api_enabled'] != false;
    final action = await archeSheet<String>(
      anchor,
      file.name,
      (sheetContext) => Column(
        children: [
          for (final item in [
            if (file.folder || file.downloadable)
              SheetAction(
                'offline',
                store.available(file)
                    ? LucideIcons.circleCheck
                    : LucideIcons.circleArrowDown,
                store.available(file)
                    ? t('Disponible hors ligne', 'Available offline')
                    : t(
                        'Rendre disponible hors ligne',
                        'Make available offline',
                      ),
              ),
            if (sharing) ...[
              SheetAction('link', LucideIcons.userPlus, t('Partager', 'Share')),
              SheetAction(
                'permissions',
                LucideIcons.users,
                t('Gérer l’accès', 'Manage access'),
              ),
            ],
            if (file.downloadable) ...[
              SheetAction('share', LucideIcons.send, t('Envoyer', 'Send')),
              SheetAction(
                'download',
                LucideIcons.download,
                t('Télécharger', 'Download'),
              ),
              if (file.extension == 'zip')
                SheetAction(
                  'extract',
                  LucideIcons.archiveRestore,
                  t('Décompresser', 'Extract archive'),
                ),
            ],
            if (file.allows('V'))
              SheetAction('move', LucideIcons.move, t('Déplacer', 'Move')),
            if (file.allows('N'))
              SheetAction(
                'rename',
                LucideIcons.squarePen,
                t('Renommer', 'Rename'),
              ),
            SheetAction(
              'info',
              LucideIcons.info,
              file.folder
                  ? t('Informations sur le dossier', 'Folder information')
                  : t('Informations sur le fichier', 'File information'),
            ),
            if (readerActions.isNotEmpty)
              SheetAction(
                'readerTools',
                LucideIcons.slidersHorizontal,
                t('Outils de lecture', 'Reader tools'),
              ),
            SheetAction(
              'more',
              LucideIcons.ellipsis,
              t('Autres actions', 'More actions'),
            ),
            if (file.allows('D'))
              SheetAction(
                'delete',
                LucideIcons.trash2,
                t('Déplacer vers la corbeille', 'Move to trash'),
                danger: true,
              ),
          ])
            ActionRow(
              icon: item.icon,
              label: item.label,
              danger: item.danger,
              onTap: () => Navigator.pop(sheetContext, item.value),
            ),
        ],
      ),
      header: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: SizedBox(
          height: 62,
          child: Row(
            children: [
              TypeIcon(file, image: _thumbnail(file), size: 36),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (file.size != null || file.modified != null)
                      Text(
                        [
                          if (!file.folder && file.size != null)
                            units(context, file.size!),
                          if (file.modified case final modified?)
                            shortDateLabel(context, modified),
                        ].join(' | '),
                        style: TextStyle(
                          fontSize: 12,
                          color: Palette.of(context).muted,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted ||
        !anchor.mounted ||
        !identical(store, _store) ||
        action == null)
      return;
    if (action == 'readerTools') {
      final tool = await actionSheet(
        anchor,
        t('Outils de lecture', 'Reader tools'),
        readerActions,
      );
      if (anchor.mounted && tool != null) await tool();
      return;
    }
    final choice = action == 'more'
        ? await actionSheet(context, file.name, [
            SheetAction(
              'favorite',
              LucideIcons.star,
              store.isFavorite(file)
                  ? t('Retirer des favoris', 'Remove from favorites')
                  : t('Ajouter aux favoris', 'Add to favorites'),
            ),
            if (file.downloadable || file.folder)
              SheetAction(
                'copy',
                LucideIcons.copyPlus,
                t('Dupliquer', 'Duplicate'),
              ),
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
            if (file.id.isNotEmpty)
              SheetAction(
                'tags',
                LucideIcons.tag,
                file.tags.isEmpty
                    ? t('Étiquettes', 'Tags')
                    : '${t('Étiquettes', 'Tags')} · ${file.tags.length}',
              ),
            if (file.id.isNotEmpty)
              SheetAction(
                'activity',
                LucideIcons.activity,
                t('Activité', 'Activity'),
              ),
          ])
        : action;
    if (choice != null) {
      await _runFileAction(
        store,
        file,
        choice,
        sourceRoute: sourceRoute,
        onFileChanged: onFileChanged,
      );
    }
  }

  Future<void> _runFileAction(
    AccountStorage store,
    CloudFile file,
    String action, {
    ModalRoute<dynamic>? sourceRoute,
    ValueChanged<CloudFile>? onFileChanged,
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
          final dot = file.name.lastIndexOf('.');
          final name = await _fileName(
            t('Renommer', 'Rename'),
            initial: file.name,
            selectionEnd: !file.folder && dot > 0 ? dot : file.name.length,
          );
          if (name == null || name == file.name) return;
          final path = file.uri.pathSegments
              .where((part) => part.isNotEmpty)
              .toList();
          path[path.length - 1] = name;
          final destination = file.uri.replace(pathSegments: path);
          await store.cloud.relocate(file.uri, destination);
          onFileChanged?.call(_fileAt(file, destination, name));
          await _refreshAfter(store);
          if (onFileChanged != null && mounted) {
            _toast(t('Fichier renommé.', 'File renamed.'));
          }
        case 'move' || 'copy':
          await _relocate(
            store,
            [file],
            copy: action == 'copy',
            sourceRoute: sourceRoute,
            onMoved: onFileChanged == null || action == 'copy'
                ? null
                : (uri) => onFileChanged(_fileAt(file, uri, file.name)),
          );
        case 'delete':
          await _deleteFiles(store, [file]);
          if (mounted &&
              onFileChanged != null &&
              sourceRoute?.isCurrent == true) {
            Navigator.of(context).pop();
          }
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
        case 'tags':
          final tags = await editTags(
            context,
            store.cloud,
            file,
            errorText: _message,
            canEdit: file.allows('W') || file.allows('K'),
          );
          if (!listEquals(tags, file.tags)) await _refreshAfter(store);
        case 'activity':
          await Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => ActivityPage(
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
                  guests: _guestInvites,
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
    final directory = _locationLabel(file.uri, _spaces);
    final location = directory?.isNotEmpty == true
        ? directory!
        : t('Mes fichiers', 'My files');
    await archeSheet<void>(context, t('Informations', 'Information'), (
      context,
    ) {
      final p = Palette.of(context);
      final details = [
        (
          t('Taille', 'Size'),
          file.folder
              ? (file.count == null
                    ? '—'
                    : amount(context, file.count!, 'élément', 'item'))
              : (file.size == null ? '—' : units(context, file.size!)),
        ),
        (
          t('Modifié', 'Modified'),
          file.modified == null ? '—' : dateTimeLabel(context, file.modified!),
        ),
        if (file.tags.isNotEmpty)
          (t('Étiquettes', 'Tags'), file.tags.map((tag) => '#$tag').join(' ')),
        if (file.locked)
          (
            t('Verrouillé', 'Locked'),
            file.lock!.isEmpty
                ? t('Oui', 'Yes')
                : t(
                    'par {name}',
                    'by {name}',
                  ).replaceFirst('{name}', file.lock!),
          ),
        (t('Emplacement', 'Location'), location),
      ];
      return Padding(
        padding: const EdgeInsets.only(top: 14, bottom: 4),
        child: Column(
          children: [
            Row(
              children: [
                TypeIcon(file, image: _thumbnail(file), size: 36),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    file.name,
                    style: TextStyle(
                      color: p.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const SheetDivider(),
            for (final (label, value) in details)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 9),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 2,
                      child: Text(
                        label,
                        style: TextStyle(color: p.muted, fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: Text(
                        value,
                        textAlign: TextAlign.end,
                        style: TextStyle(color: p.ink, fontSize: 14),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    });
  }

  Future<void> _refreshAfter(AccountStorage store) async {
    if (!mounted || !identical(store, _store)) return;
    _clearSelection();
    if (_folder != null) await _loadFolder(refresh: true);
  }

  /// Sends [files] to the trash at once: the trash keeps them, so the message
  /// offers to put them back instead of asking first.
  Future<void> _deleteFiles(AccountStorage store, List<CloudFile> files) async {
    final spaces = [_personal, ..._projects].whereType<Space>().toList();
    final trashed = <CloudFile>[];
    try {
      for (final file in files) {
        await store.cloud.delete(file.uri);
        trashed.add(file);
      }
    } finally {
      await _refreshAfter(store);
    }
    if (trashed.isEmpty || !mounted || !identical(store, _store)) return;
    final space = _spaceFor(trashed.first.uri, spaces);
    _folderFeedback(
      trashed.length == 1
          ? t('1 élément envoyé dans la corbeille.', '1 item moved to trash.')
          : t(
              '{count} éléments envoyés dans la corbeille.',
              '{count} items moved to trash.',
            ).replaceFirst('{count}', '${trashed.length}'),
      action: space == null
          ? null
          : _undoAction(store, () => _restoreFromTrash(store, space, trashed)),
    );
  }

  SnackBarAction _undoAction(
    AccountStorage store,
    Future<void> Function() undo,
  ) => SnackBarAction(
    label: t('Annuler', 'Undo'),
    textColor: Palette.of(context).surface,
    onPressed: () {
      if (!mounted || !identical(store, _store)) return;
      unawaited(
        _guard(() async {
          try {
            await undo();
          } finally {
            await _refreshAfter(store);
          }
        }),
      );
    },
  );

  /// Puts back what the trash of [space] holds for [files]: the most recently
  /// trashed entry that came from the same place.
  Future<void> _restoreFromTrash(
    AccountStorage store,
    Space space,
    List<CloudFile> files,
  ) async {
    List<String> parts(String path) =>
        path.split('/').where((part) => part.isNotEmpty).toList();
    final inside = space.root.pathSegments.where((part) => part.isNotEmpty);
    final entries = await store.cloud.entries(store.cloud.trash(space));
    for (final file in files) {
      final original = parts(
        file.uri.pathSegments
            .where((part) => part.isNotEmpty)
            .skip(inside.length)
            .join('/'),
      ).join('/');
      final candidates =
          entries
              .where(
                (entry) => parts(entry.original ?? '').join('/') == original,
              )
              .toList()
            ..sort(
              (a, b) => (b.modified ?? DateTime(0)).compareTo(
                a.modified ?? DateTime(0),
              ),
            );
      final entry = candidates.firstOrNull;
      if (entry == null) continue;
      await store.cloud.relocate(entry.uri, file.uri);
      entries.remove(entry);
    }
  }

  Future<Uri?> _chooseDestination(
    AccountStorage store,
    List<Space> spaces, {
    Uri? initialFolder,
    List<CloudFile> exclude = const [],
    List<CloudFile> selection = const [],
    int? selectionCount,
    String? title,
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
        title: title,
        confirmLabel: confirmLabel,
        sort: _prefs.value('sort', 'date'),
        descending: _prefs.enabled('descending', fallback: true),
      ),
    ),
  );

  CloudFile _fileAt(CloudFile file, Uri destination, String name) =>
      CloudFile.fromJson({
        ...file.toJson(),
        'uri': destination.toString(),
        'name': name,
      });

  Future<void> _relocate(
    AccountStorage store,
    List<CloudFile> files, {
    required bool copy,
    ModalRoute<dynamic>? sourceRoute,
    ValueChanged<Uri>? onMoved,
  }) async {
    if (files.isEmpty) return;
    final spaces = [_personal, ..._projects].whereType<Space>().toList();
    final to = await _chooseDestination(
      store,
      spaces,
      initialFolder: _parentFolder(files.first.uri),
      exclude: files,
      selection: files,
      title: copy
          ? t('Copier vers {name}', 'Copy to {name}')
          : t('Déplacer vers {name}', 'Move to {name}'),
      confirmLabel: copy ? t('Copier', 'Copy') : t('Déplacer', 'Move'),
    );
    if (to == null || !mounted || !identical(store, _store)) return;
    final moved = <(Uri, Uri)>[];
    try {
      for (final file in files) {
        final dest = childUri(to, [file.name]);
        if (OpenCloud.pathKey(dest) == OpenCloud.pathKey(file.uri)) continue;
        await store.cloud.relocate(file.uri, dest, copy: copy);
        moved.add((file.uri, dest));
        onMoved?.call(dest);
      }
    } finally {
      await _refreshAfter(store);
    }
    if (!mounted || !identical(store, _store) || moved.isEmpty) return;
    if (!copy) {
      _folderFeedback(
        moved.length == 1
            ? t('Le fichier a été déplacé.', 'The file was moved.')
            : t(
                '{count} éléments ont été déplacés.',
                '{count} items were moved.',
              ).replaceFirst('{count}', '${moved.length}'),
        action: _undoAction(store, () async {
          for (final (from, dest) in moved) {
            await store.cloud.relocate(dest, from);
            onMoved?.call(from);
          }
        }),
      );
      return;
    }
    final space = _spaceFor(to, spaces);
    if (space == null) return;
    showToast(
      t('Copie terminée.', 'Copy complete.'),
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

  Future<void> _bulk() async {
    final store = _store;
    if (store == null) return;
    final files = _visibleFiles()
        .where((file) => _selected.contains(file.key))
        .toList();
    if (files.isEmpty) return;
    final action = await actionSheet(
      context,
      t('Actions sur la sélection', 'Actions on selection'),
      [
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
      ],
    );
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
    final current = _prefs.value('sort', 'date');
    final descending = _prefs.enabled('descending', fallback: true);
    final choice = await _chooseFileOrder(anchor, current, descending);
    if (!mounted || choice == null) return;
    final (order, down) = _nextOrder(current, descending, choice);
    await _prefs.put('sort', order);
    await _prefs.put('descending', down);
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
      tile: (file, open, {note, matchedTag}) => _entry(
        file,
        grid: false,
        search: true,
        open: open,
        note: note,
        matchedTag: matchedTag,
      ),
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

/// What a tap on [choice] in the sort menu gives: the same criterion again
/// reverses the order, another one starts with its natural direction (names
/// and types from A to Z, dates and sizes from the largest or newest).
(String, bool) _nextOrder(String order, bool descending, String choice) =>
    choice == order
    ? (order, !descending)
    : (choice, choice == 'date' || choice == 'size');

Future<String?> _chooseFileOrder(
  BuildContext anchor,
  String order,
  bool descending,
) {
  String t(String fr, String en) => tr(anchor, fr, en);
  final values = {
    'name': t('Nom', 'Name'),
    'date': t('Dernière modification', 'Last modified'),
    'size': t('Taille', 'Size'),
    'type': t('Type de fichier', 'File type'),
  };
  return archeSheet<String>(
    anchor,
    t('Trier par', 'Sort by'),
    (sheetContext) => Column(
      children: [
        for (final entry in values.entries)
          _SortRow(
            label: entry.value,
            // The arrow of the active criterion sits in the icon column.
            arrow: entry.key != order
                ? null
                : descending
                ? LucideIcons.arrowDown
                : LucideIcons.arrowUp,
            onTap: () => Navigator.pop(sheetContext, entry.key),
          ),
      ],
    ),
  );
}

class _SortRow extends StatelessWidget {
  const _SortRow({
    required this.label,
    required this.arrow,
    required this.onTap,
  });
  final String label;
  final IconData? arrow;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 57),
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              SizedBox.square(
                dimension: 24,
                child: arrow == null
                    ? null
                    : Icon(arrow, size: 24, color: p.ink),
              ),
              const SizedBox(width: 23),
              Expanded(
                child: Text(label, style: const TextStyle(fontSize: 16)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<(CloudFile, List<CloudFile>)?> _searchFiles(
  BuildContext context, {
  required AccountStorage store,
  required bool showHidden,
  required String Function(Object) errorText,
  required _SearchTile tile,
  bool Function(CloudFile)? accept,
}) {
  return Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => _SearchOverlay(
        store: store,
        showHidden: showHidden,
        errorText: errorText,
        tile: tile,
        accept: accept,
      ),
    ),
  );
}

/// A search result row: the file, what a tap does, the text around the match
/// and the tag that matched.
typedef _SearchTile = Widget Function(
  CloudFile file,
  VoidCallback open, {
  String? note,
  String? matchedTag,
});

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
  final _SearchTile tile;
  final bool Function(CloudFile)? accept;
  @override
  State<_SearchOverlay> createState() => _SearchOverlayState();
}

class _SearchOverlayState extends State<_SearchOverlay> {
  final _query = TextEditingController();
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
  // Filters, how the results are ordered and what each one matched.
  String? _type, _tag;
  int _days = 0;
  String _order = 'relevance';
  final _notes = <String, String>{};

  DateTime? get _since {
    if (_days <= 0) return null;
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day - (_days - 1));
  }

  String get _kql =>
      buildSearchQuery(_query.text, type: _type, since: _since, tag: _tag);

  List<CloudFile> get _ordered {
    if (_order == 'relevance') return _results;
    final list = [..._results];
    int byName(CloudFile a, CloudFile b) =>
        AccountStorage.fold(a.name).compareTo(AccountStorage.fold(b.name));
    list.sort(switch (_order) {
      'name' => byName,
      'date' => (a, b) => (b.modified ?? DateTime(0)).compareTo(
        a.modified ?? DateTime(0),
      ),
      _ => (a, b) => (b.size ?? 0).compareTo(a.size ?? 0),
    });
    return list;
  }

  String? _matchedTag(CloudFile file) {
    final words = _query.text
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toSet();
    for (final tag in file.tags) {
      final lower = tag.toLowerCase();
      if (lower == _tag?.toLowerCase() || words.contains(lower)) return tag;
    }
    return null;
  }

  @override
  void dispose() {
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
      _notes.clear();
      _pending = _kql.isNotEmpty;
    });
    if (!_pending) return;
    _timer = Timer(const Duration(milliseconds: 260), _load);
  }

  void _submit(String _) {
    if (_timer?.isActive == true) {
      _timer!.cancel();
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final query = _kql;
    if (query.isEmpty) return;
    final token = CancelToken();
    _cancel = token;
    setState(() {
      _pending = true;
      _error = null;
    });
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
      if (indexed == null && _query.text.trim().isNotEmpty) {
        // The text around each match arrives a moment after the results.
        final from = _offset;
        unawaited(
          widget.store.cloud
              .searchSummaries(query, from: from, cancel: token)
              .then((notes) {
                if (mounted && !token.isCancelled && notes.isNotEmpty) {
                  setState(() => _notes.addAll(notes));
                }
              })
              .catchError((Object _) {}),
        );
      }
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

  Future<void> _pick(String kind) async {
    String t(String fr, String en) => tr(context, fr, en);
    final String? choice;
    switch (kind) {
      case 'type':
        choice = await choiceDialog(context, t('Type', 'Type'), {
          '': t('Tous les types', 'All types'),
          'document': t('Documents', 'Documents'),
          'spreadsheet': t('Tableurs', 'Spreadsheets'),
          'presentation': t('Présentations', 'Presentations'),
          'pdf': 'PDF',
          'image': t('Images', 'Images'),
          'video': t('Vidéos', 'Videos'),
          'audio': 'Audio',
          'archive': t('Archives', 'Archives'),
          'folder': t('Dossiers', 'Folders'),
        }, _type ?? '');
        if (choice != null) _type = choice.isEmpty ? null : choice;
      case 'date':
        choice = await choiceDialog(context, t('Modifié', 'Modified'), {
          '0': t('À tout moment', 'Any time'),
          '1': t('Aujourd’hui', 'Today'),
          '7': t('7 derniers jours', 'Last 7 days'),
          '30': t('30 derniers jours', 'Last 30 days'),
          '365': t('12 derniers mois', 'Last 12 months'),
        }, '$_days');
        if (choice != null) _days = int.parse(choice);
      case 'tag':
        List<String> tags;
        try {
          tags = await widget.store.cloud.allTags();
        } catch (error) {
          if (mounted) showToast(widget.errorText(error));
          return;
        }
        if (!mounted) return;
        if (tags.isEmpty) {
          showToast(t('Aucune étiquette pour le moment.', 'No tags yet.'));
          return;
        }
        choice = await choiceDialog(context, t('Étiquette', 'Tag'), {
          '': t('Toutes les étiquettes', 'All tags'),
          for (final tag in tags) tag: tag,
        }, _tag ?? '');
        if (choice != null) _tag = choice.isEmpty ? null : choice;
      default:
        choice = await choiceDialog(context, t('Trier par', 'Sort by'), {
          'relevance': t('Pertinence', 'Relevance'),
          'name': t('Nom', 'Name'),
          'date': t('Dernière modification', 'Last modified'),
          'size': t('Taille', 'Size'),
        }, _order);
        if (choice != null) {
          setState(() => _order = choice!);
        }
        return;
    }
    if (choice == null || !mounted) return;
    _schedule(_query.text);
  }

  Widget _filterBar(BuildContext context) {
    String t(String fr, String en) => tr(context, fr, en);
    final p = Palette.of(context);
    Widget chip(String kind, String label, bool active) => Padding(
      padding: const EdgeInsetsDirectional.only(end: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: active,
        showCheckmark: false,
        avatar: Icon(
          LucideIcons.chevronDown,
          size: 16,
          color: active ? p.accent : p.muted,
        ),
        onSelected: (_) => unawaited(_pick(kind)),
      ),
    );
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          Expanded(child: _chips(chip, t)),
          IconButton(
            tooltip: t('Trier', 'Sort'),
            icon: Icon(
              LucideIcons.arrowUpDown,
              size: 20,
              color: _order == 'relevance' ? p.muted : p.accent,
            ),
            onPressed: () => unawaited(_pick('sort')),
          ),
        ],
      ),
    );
  }

  Widget _chips(
    Widget Function(String, String, bool) chip,
    String Function(String, String) t,
  ) {
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      children: [
        chip(
          'type',
          _type == null
              ? t('Type', 'Type')
              : switch (_type!) {
                  'document' => t('Documents', 'Documents'),
                  'spreadsheet' => t('Tableurs', 'Spreadsheets'),
                  'presentation' => t('Présentations', 'Presentations'),
                  'pdf' => 'PDF',
                  'image' => t('Images', 'Images'),
                  'video' => t('Vidéos', 'Videos'),
                  'audio' => 'Audio',
                  'archive' => t('Archives', 'Archives'),
                  _ => t('Dossiers', 'Folders'),
                },
          _type != null,
        ),
        chip('date', switch (_days) {
          0 => t('Date', 'Date'),
          1 => t('Aujourd’hui', 'Today'),
          7 => t('7 jours', '7 days'),
          30 => t('30 jours', '30 days'),
          _ => t('12 mois', '12 months'),
        }, _days > 0),
        chip(
          'tag',
          _tag == null ? t('Étiquette', 'Tag') : '#$_tag',
          _tag != null,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final hasQuery = _kql.isNotEmpty;
    return Scaffold(
      backgroundColor: p.bg,
      appBar: AppBar(
        leading: const BackButton(),
        titleSpacing: 0,
        title: TextField(
          controller: _query,
          focusNode: _focus,
          autofocus: true,
          onChanged: _schedule,
          onSubmitted: _submit,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: tr(context, 'Rechercher', 'Search'),
            prefixIcon: const Icon(LucideIcons.search, size: 20),
            filled: false,
          ),
        ),
        actions: [
          if (_query.text.isNotEmpty)
            IconButton(
              tooltip: tr(context, 'Effacer', 'Clear'),
              icon: const Icon(LucideIcons.x),
              onPressed: () {
                _query.clear();
                _schedule('');
              },
            )
          else
            const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              children: [
                _filterBar(context),
                Expanded(
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: _resultsView(context, hasQuery),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _resultsView(BuildContext context, bool hasQuery) {
    final p = Palette.of(context);
    Widget notice(EmptyNotice child) => Center(child: child);
    if (_error != null) {
      return notice(
        EmptyNotice(
          widget.errorText(_error!),
          action: TextButton(
            onPressed: _load,
            child: Text(tr(context, 'Réessayer', 'Retry')),
          ),
        ),
      );
    }
    if (!hasQuery) {
      return notice(
        EmptyNotice(
          tr(
            context,
            'Recherchez dans vos fichiers et dossiers.',
            'Search your files and folders.',
          ),
          icon: LucideIcons.search,
        ),
      );
    }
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
    final ordered = _ordered;
    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 12),
      itemCount: ordered.length + 2,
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
        if (index == ordered.length + 1) {
          return _offset < _serverTotal
              ? TextButton(
                  onPressed: _pending ? null : _load,
                  child: Text(tr(context, 'Afficher la suite', 'Show more')),
                )
              : const SizedBox.shrink();
        }
        final fileIndex = index - 1;
        final file = ordered[fileIndex];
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
            () => Navigator.pop(context, (file, ordered)),
            note: _notes[file.id],
            matchedTag: _matchedTag(file),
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
  final label = [
    if (space.type == 'project') space.name,
    ...folders,
  ].join(' / ');
  return label.isEmpty ? null : label;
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
    this.title,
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

  /// Page title with `{name}` for the folder being browsed.
  final String? title;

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
      tile: (file, open, {note, matchedTag}) =>
          _row(file, open, search: true, note: note, matchedTag: matchedTag),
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
    final (order, down) = _nextOrder(_sort, _descending, choice);
    setState(() {
      _sort = order;
      _descending = down;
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

  Widget _row(
    CloudFile file,
    VoidCallback? open, {
    bool search = false,
    String? note,
    String? matchedTag,
  }) => _FileEntry(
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

  String _title(Space? space) {
    final pattern = widget.title;
    if (pattern == null || space == null || _trail.isEmpty) {
      return t('Sélection d’un dossier', 'Select a folder');
    }
    final name = _trail.length == 1 ? _spaceName(space) : _trail.last.$2;
    return pattern.replaceFirst('{name}', name);
  }

  /// The names of what is being moved, above the folders.
  Widget _moving() {
    final names = widget.selection.map((file) => file.name).toList();
    final count = widget.selectionCount ?? names.length;
    if (names.isEmpty && count == 0) return const SizedBox.shrink();
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
        child: Text(
          names.length == 1
              ? names.single
              : amount(context, count, 'élément', 'item'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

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
            leading: _trail.length > 1
                ? BackButton(onPressed: _back)
                : const CloseButton(),
            title: Text(_title(space)),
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
                  _moving(),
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
                      : dateTimeLabel(context, version.modified!),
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
