part of 'home.dart';

extension _FileActions on _HomeState {
  Future<void> _add() async {
    final folder = _folder;
    final store = _store;
    if (folder == null || store == null) return;
    final action = await actionSheet(context, t('Ajouter', 'Add'), [
      SheetAction(
        'folder',
        LucideIcons.folderPlus,
        t('Nouveau dossier', 'New folder'),
      ),
      SheetAction(
        'files',
        LucideIcons.upload,
        t('Importer des fichiers', 'Import files'),
      ),
      SheetAction(
        'photos',
        LucideIcons.image,
        t('Importer des photos et vidéos', 'Import photos and videos'),
      ),
    ]);
    if (!mounted || !identical(store, _store)) return;
    await _guard(() async {
      if (action == 'folder') {
        final name = await _fileName(t('Nouveau dossier', 'New folder'));
        if (name == null) return;
        await store.cloud.mkdir(folder, name);
        if (mounted && identical(store, _store) && _folder == folder) {
          await _loadFolder(refresh: true);
        }
      } else if (action == 'files' || action == 'photos') {
        final result = await FilePicker.pickFiles(
          type: action == 'photos' ? FileType.media : FileType.any,
        );
        if (result.isEmpty || !mounted || !identical(store, _store)) return;
        for (final file in result) {
          final stream = file.readAsByteStream();
          await store.queueUpload(folder, _safeName(file.name), stream);
        }
        if (mounted) {
          _toast(
            t('Import ajouté aux transferts', 'Import added to transfers'),
          );
        }
      }
    });
  }

  String _safeName(String name) {
    return localName(name);
  }

  Future<String?> _fileName(String title, {String initial = ''}) => askText(
    context,
    title,
    initial: initial,
    label: t('Nom', 'Name'),
    validate: (name) =>
        name.isEmpty ||
            name == '.' ||
            name == '..' ||
            name.contains('/') ||
            name.contains('\\')
        ? t('Nom invalide', 'Invalid name')
        : null,
  );

  Future<void> _fileMenu(CloudFile file, {bool reader = false}) async {
    final store = _store;
    if (store == null) return;
    final action = await actionSheet(context, file.name, [
      if (!reader)
        SheetAction('open', LucideIcons.externalLink, t('Ouvrir', 'Open')),
      if (file.downloadable)
        SheetAction(
          'choose',
          LucideIcons.appWindow,
          t('Ouvrir avec', 'Open with'),
        ),
      if (file.id.isNotEmpty &&
          file.allows('R') &&
          asJson(_capabilities['files_sharing'])['api_enabled'] != false) ...[
        SheetAction(
          'permissions',
          LucideIcons.users,
          t('Gérer les accès', 'Manage access'),
        ),
        if (asJson(
              asJson(_capabilities['files_sharing'])['public'],
            )['enabled'] !=
            false)
          SheetAction(
            'link',
            LucideIcons.link,
            t('Créer un lien de partage', 'Create sharing link'),
          ),
      ],
      if (file.downloadable) ...[
        SheetAction(
          'share',
          LucideIcons.share2,
          t('Partager vers une application', 'Share to an app'),
        ),
        SheetAction(
          'export',
          LucideIcons.download,
          t('Enregistrer sur le téléphone', 'Save to device'),
        ),
        SheetAction(
          'download',
          LucideIcons.arrowDownToLine,
          t('Télécharger', 'Download'),
        ),
      ],
      if (file.folder || file.downloadable)
        SheetAction(
          'offline',
          LucideIcons.cloudDownload,
          store.available(file)
              ? t('Retirer la copie hors ligne', 'Remove offline copy')
              : t('Disponible hors ligne', 'Make available offline'),
        ),
      SheetAction(
        'favorite',
        LucideIcons.star,
        store.isFavorite(file)
            ? t('Retirer des favoris', 'Remove from favorites')
            : t('Ajouter aux favoris', 'Add to favorites'),
      ),
      if (!reader && canEditText(file))
        SheetAction(
          'editText',
          LucideIcons.pencil,
          t('Modifier le texte', 'Edit text'),
        ),
      if (Platform.isAndroid &&
          file.downloadable &&
          file.allows('W') &&
          file.etag != null)
        SheetAction(
          'editExternal',
          LucideIcons.squarePen,
          t('Modifier dans une application', 'Edit in an app'),
        ),
      if (!file.folder && file.allows('W') && file.etag != null)
        SheetAction(
          'replace',
          LucideIcons.upload,
          t('Importer une nouvelle version', 'Import a new version'),
        ),
      if (file.allows('N'))
        SheetAction('rename', LucideIcons.pencil, t('Renommer', 'Rename')),
      if (file.allows('V'))
        SheetAction('move', LucideIcons.folderInput, t('Déplacer', 'Move')),
      if (file.downloadable || file.folder)
        SheetAction('copy', LucideIcons.copy, t('Copier', 'Copy')),
      if (!reader)
        SheetAction(
          'select',
          LucideIcons.listChecks,
          t('Sélectionner', 'Select'),
        ),
      if (!file.folder && file.id.isNotEmpty && file.downloadable)
        SheetAction(
          'versions',
          LucideIcons.history,
          t('Historique des versions', 'Version history'),
        ),
      SheetAction('info', LucideIcons.info, t('Informations', 'Information')),
      if (file.allows('D'))
        SheetAction(
          'delete',
          LucideIcons.trash2,
          t('Supprimer', 'Delete'),
          danger: true,
        ),
    ]);
    if (!mounted || !identical(store, _store)) return;
    await _guard(() async {
      switch (action) {
        case 'open':
          await _open(file);
        case 'choose' || 'share' || 'export':
          await Phone.document(
            await store.fileFor(file),
            file.contentType,
            action!,
          );
        case 'download':
          await store.queueDownload(file);
        case 'editText':
          final saved = await editTextFile(context, store, file);
          if (saved && mounted) {
            _toast(
              t(
                'Modification ajoutée aux transferts',
                'Change added to transfers',
              ),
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
            _toast(
              t('Version ajoutée aux transferts', 'Version added to transfers'),
            );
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
        case 'select':
          _select(file);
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

  void _select(CloudFile file) => _selectItems([file.key]);

  Future<void> _fileInfo(CloudFile file) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(t('Informations', 'Information')),
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              file.name,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (fileMeta(context, file).isNotEmpty)
              Text(fileMeta(context, file)),
            if (!file.folder) Text(file.contentType),
            const SizedBox(height: 10),
            SelectableText(
              file.uri.pathSegments
                  .skipWhile((part) => part != 'spaces')
                  .skip(2)
                  .join('/'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('Fermer', 'Close')),
        ),
      ],
    ),
  );

  Future<void> _refreshAfter(AccountStorage store) async {
    if (!mounted || !identical(store, _store)) return;
    _clearSelection();
    if (_folder != null) await _loadFolder(refresh: true);
  }

  Future<void> _deleteFiles(AccountStorage store, List<CloudFile> files) async {
    if (!await confirm(
      context,
      t('Supprimer', 'Delete'),
      t(
        'Déplacer ${files.length} élément(s) vers la corbeille ?',
        'Move ${files.length} item(s) to trash?',
      ),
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
  }) => Navigator.push<Uri>(
    context,
    MaterialPageRoute(
      builder: (_) => DestinationPage(
        store: store,
        spaces: spaces,
        exclude: exclude,
        errorText: _message,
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

  Future<void> _bulk() async {
    final store = _store;
    if (store == null) return;
    final files = _visibleFiles()
        .where((file) => _selected.contains(file.key))
        .toList();
    final action = await actionSheet(
      context,
      amount(context, files.length, 'élément', 'item'),
      [
        if (files.every((file) => file.downloadable))
          SheetAction(
            'download',
            LucideIcons.download,
            t('Télécharger', 'Download'),
          ),
        if (files.every((file) => file.downloadable || file.folder))
          SheetAction(
            'offline',
            LucideIcons.cloudDownload,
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

  Future<void> _sort() async {
    final values = {
      'name': t('Nom', 'Name'),
      'date': t('Date', 'Date'),
      'size': t('Taille', 'Size'),
      'type': t('Type', 'Type'),
    };
    final choice = await actionSheet(
      context,
      t('Trier les fichiers', 'Sort files'),
      [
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
      ],
    );
    if (choice == null) return;
    if (choice == 'descending') {
      await _prefs.put('descending', !_prefs.enabled('descending'));
    } else {
      await _prefs.put('sort', choice);
    }
  }

  Future<void> _search() async {
    final cloud = _cloud;
    if (cloud == null) return;
    final result = await showGeneralDialog<(CloudFile, List<CloudFile>)>(
      context: context,
      barrierDismissible: true,
      barrierLabel: t('Fermer la recherche', 'Close search'),
      barrierColor: Colors.black38,
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 180),
      pageBuilder: (context, _, _) => _SearchOverlay(
        cloud: cloud,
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
    required this.cloud,
    required this.errorText,
    required this.tile,
  });
  final OpenCloud cloud;
  final String Function(Object) errorText;
  final Widget Function(CloudFile, VoidCallback) tile;
  @override
  State<_SearchOverlay> createState() => _SearchOverlayState();
}

class _SearchOverlayState extends State<_SearchOverlay> {
  final _query = TextEditingController();
  Timer? _timer;
  CancelToken? _cancel;
  List<CloudFile> _results = [];
  int _total = 0;
  Object? _error;
  bool _pending = false;

  @override
  void dispose() {
    _timer?.cancel();
    _cancel?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _schedule(String value) {
    _timer?.cancel();
    _cancel?.cancel();
    setState(() {
      _error = null;
      _total = 0;
      _results = [];
      _pending = value.trim().isNotEmpty;
    });
    if (!_pending) return;
    _timer = Timer(const Duration(milliseconds: 260), _load);
  }

  Future<void> _load() async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    final token = CancelToken();
    _cancel = token;
    setState(() => _pending = true);
    try {
      final result = await widget.cloud.search(
        query,
        offset: _results.length,
        cancel: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _results = [..._results, ...result.files];
        _total = result.files.isEmpty ? _results.length : result.total;
      });
    } catch (error) {
      if (mounted && !token.isCancelled) setState(() => _error = error);
    } finally {
      if (mounted && !token.isCancelled) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Align(
      alignment: Alignment.topCenter,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          14,
          14,
          14,
          MediaQuery.viewInsetsOf(context).bottom + 14,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 670),
          child: Material(
            color: Palette.of(context).surface,
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: tr(context, 'Fermer', 'Close'),
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(LucideIcons.arrowLeft, size: 20),
                      ),
                      Expanded(
                        child: TextField(
                          controller: _query,
                          autofocus: true,
                          onChanged: _schedule,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            labelText: tr(context, 'Rechercher', 'Search'),
                            prefixIcon: const Icon(
                              LucideIcons.search,
                              size: 20,
                            ),
                            suffixIcon: _query.text.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(LucideIcons.x, size: 18),
                                    tooltip: tr(context, 'Effacer', 'Clear'),
                                    onPressed: () {
                                      _query.clear();
                                      _schedule('');
                                    },
                                  ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_pending) const LinearProgressIndicator(minHeight: 2),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(widget.errorText(_error!)),
                  ),
                if (!_pending &&
                        _error == null &&
                        _query.text.trim().isNotEmpty ||
                    _results.isNotEmpty)
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _results.length + 2,
                      itemBuilder: (context, index) {
                        if (index == 0) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                            child: Text(
                              amount(context, _total, 'résultat', 'result'),
                              style: TextStyle(
                                color: Palette.of(context).muted,
                                fontSize: 12,
                              ),
                            ),
                          );
                        }
                        if (index == _results.length + 1) {
                          return _results.length < _total
                              ? TextButton(
                                  onPressed: _pending ? null : _load,
                                  child: Text(
                                    tr(
                                      context,
                                      'Afficher la suite',
                                      'Show more',
                                    ),
                                  ),
                                )
                              : const SizedBox(height: 12);
                        }
                        final file = _results[index - 1];
                        return widget.tile(
                          file,
                          () => Navigator.pop(context, (file, _results)),
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class DestinationPage extends StatefulWidget {
  const DestinationPage({
    super.key,
    required this.store,
    required this.spaces,
    required this.exclude,
    required this.errorText,
  });
  final AccountStorage store;
  final List<Space> spaces;
  final List<CloudFile> exclude;
  final String Function(Object) errorText;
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

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: stack.isEmpty,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && stack.isNotEmpty) back();
    },
    child: Scaffold(
      appBar: AppBar(
        leading: stack.isEmpty ? null : BackButton(onPressed: back),
        title: Text(
          stack.lastOrNull?.$2 ?? tr(context, 'Destination', 'Destination'),
        ),
      ),
      body: FutureBuilder(
        future: listing,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return EmptyNotice(widget.errorText(snapshot.error!));
          }
          if (stack.isNotEmpty &&
              snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data;
          if (stack.isEmpty) {
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final space in widget.spaces)
                  ListTile(
                    leading: const Icon(LucideIcons.folder),
                    title: Text(
                      space.type == 'personal'
                          ? tr(context, 'Mes fichiers', 'My files')
                          : space.name,
                    ),
                    trailing: const Icon(LucideIcons.chevronRight),
                    onTap: () => open(
                      space.root,
                      space.type == 'personal'
                          ? tr(context, 'Mes fichiers', 'My files')
                          : space.name,
                    ),
                  ),
              ],
            );
          }
          final folders = (data?.files ?? const <CloudFile>[])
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
              .toList();
          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final file in folders)
                      ListTile(
                        leading: TypeIcon(file),
                        title: Text(file.name),
                        trailing: const Icon(LucideIcons.chevronRight),
                        onTap: () => open(file.uri, file.name),
                      ),
                  ],
                ),
              ),
              if (data?.folder.allows('K') == true)
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: FilledButton(
                      onPressed: () => Navigator.pop(context, stack.last.$1),
                      child: Text(
                        tr(context, 'Choisir ce dossier', 'Choose this folder'),
                      ),
                    ),
                  ),
                ),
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
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(widget.errorText(error)),
                                ),
                              );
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
