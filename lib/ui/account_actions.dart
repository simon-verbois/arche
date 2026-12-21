part of 'home.dart';

extension _AccountActions on _HomeState {
  Future<bool> _addAccount({Account? account}) async {
    final result = await Navigator.of(context).push<Account>(
      MaterialPageRoute(
        builder: (context) => _SignInPage(
          sessions: widget.sessions,
          account: account,
          errorText: _message,
        ),
      ),
    );
    if (result == null || !mounted) return false;
    await _useSignedInAccount(result);
    return true;
  }

  Future<void> _useSignedInAccount(Account account) async {
    final outdated = _stores.remove(account.id);
    if (outdated != null) {
      _stopListeningToStore(outdated);
      await outdated.close();
    }
    if (mounted) await _activate();
  }

  Future<void> _activateAccount(Account account) async {
    await widget.sessions.select(account.id);
    if (mounted) await _activate();
  }

  Widget _accountRow(Account item, bool active, VoidCallback onTap) {
    final p = Palette.of(context);
    final words = item.name
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty);
    const size = 39.0;
    final initials = Text(
      words.take(2).map((word) => word.characters.first.toUpperCase()).join(),
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            AvatarRing(
              child: CircleAvatar(
                radius: size / 2,
                backgroundColor: p.soft,
                foregroundColor: p.accent,
                // Only the active account's photo is loaded.
                child: active && _avatar != null
                    ? FutureBuilder<Uint8List>(
                        future: _avatar,
                        builder: (context, snapshot) => snapshot.hasData
                            ? ClipOval(
                                child: Image.memory(
                                  snapshot.data!,
                                  width: size,
                                  height: size,
                                  cacheWidth:
                                      (size *
                                              MediaQuery.devicePixelRatioOf(
                                                context,
                                              ))
                                          .round(),
                                  fit: BoxFit.cover,
                                  // Initials stay until the photo is decoded.
                                  frameBuilder: (_, image, frame, sync) =>
                                      frame == null && !sync ? initials : image,
                                  errorBuilder: (_, _, _) => initials,
                                ),
                              )
                            : initials,
                      )
                    : initials,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.server.host,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: p.muted,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              active ? LucideIcons.check : LucideIcons.chevronRight,
              size: 21,
              color: active ? p.accent : p.muted,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _accounts() async {
    final account = _account;
    final choice = await archeSheet<Object>(
      context,
      t('Comptes et instances', 'Accounts and instances'),
      (sheetContext) {
        Widget action(
          Object value,
          IconData icon,
          String label, {
          bool danger = false,
        }) => ActionRow(
          icon: icon,
          label: label,
          danger: danger,
          onTap: () => Navigator.pop(sheetContext, value),
        );
        final accounts = widget.sessions.accounts;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 17),
              child: Panel(
                radius: 14,
                child: Column(
                  children: [
                    for (final item in accounts)
                      _accountRow(
                        item,
                        item.id == account?.id,
                        () => Navigator.pop(sheetContext, item),
                      ),
                  ],
                ),
              ),
            ),
            action(
              'add',
              LucideIcons.userPlus,
              t('Ajouter une instance', 'Add an instance'),
            ),
            if (account != null && _cloud != null)
              action('trash', LucideIcons.trash2, t('Corbeille', 'Trash')),
            action(
              'settings',
              LucideIcons.settings,
              t('Paramètres', 'Settings'),
            ),
          ],
        );
      },
    );
    if (!mounted) return;
    await _guard(() async {
      switch (choice) {
        case Account item:
          if (item.id != account?.id) await _activateAccount(item);
        case 'settings':
          await _settings();
        case 'add':
          await _addAccount();
        case 'trash':
          final cloud = _cloud;
          if (cloud == null) return;
          await Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => TrashPage(
                cloud: cloud,
                spaces: [_personal, ..._projects].whereType<Space>().toList(),
                errorText: _message,
              ),
            ),
          );
      }
    });
  }

  // Live updates from the server.

  void _stopEvents() {
    _liveTimer?.cancel();
    _liveTimer = null;
    unawaited(_events?.cancel());
    _events = null;
  }

  void _listenToEvents(OpenCloud cloud) {
    _stopEvents();
    unawaited(_refreshUnread(cloud));
    _events = cloud.serverEvents().listen(
      (event) => _onEvent(cloud, event),
      onError: (Object _) {},
      cancelOnError: false,
    );
  }

  Future<void> _refreshUnread(OpenCloud cloud) async {
    try {
      final items = await cloud.notifications();
      if (mounted && identical(cloud, _cloud)) _unread.value = items.length;
    } on Object {
      /* Notifications are not offered by this server. */
    }
  }

  void _onEvent(OpenCloud cloud, ServerEvent event) {
    if (!mounted || !identical(cloud, _cloud)) return;
    final type = event.type;
    if (type == 'userlog-notification') {
      unawaited(_refreshUnread(cloud));
      showToast(t('Nouvelle notification', 'New notification'));
    } else if (type.startsWith('share-') || type.startsWith('link-')) {
      _sharesChanged.value++;
    } else if (type.startsWith('space-')) {
      unawaited(_refreshSpacesQuietly(cloud));
    } else if (type.startsWith('file-') ||
        type.startsWith('item-') ||
        type.startsWith('folder-')) {
      // One reload for a burst of events, and none while the user is busy.
      _liveTimer?.cancel();
      _liveTimer = Timer(const Duration(seconds: 2), () {
        final store = _store;
        if (!mounted ||
            store == null ||
            !identical(cloud, store.cloud) ||
            _tab != TabPage.files ||
            _selection ||
            _loading ||
            store.hasActiveTransfers) {
          return;
        }
        unawaited(_loadFolder());
      });
    }
  }

  Future<void> _refreshSpacesQuietly(OpenCloud cloud) async {
    try {
      final drives = await cloud.spaces();
      if (mounted && identical(cloud, _cloud)) {
        _setSpaces(drives);
        _touch();
      }
    } on Object {
      /* The list stays as it was. */
    }
  }

  Future<void> _openNotifications() async {
    final cloud = _cloud;
    if (cloud == null) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => NotificationsPage(
          cloud: cloud,
          errorText: _message,
          onCount: (count) => _unread.value = count,
        ),
      ),
    );
    if (mounted) unawaited(_refreshUnread(cloud));
  }

  Future<void> _settings() => Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => SettingsPage(
        _prefs,
        updates: _updates,
        storage: _store,
        accountItems: [
          for (final item in widget.sessions.accounts)
            _accountRow(
              item,
              item.id == _account?.id,
              () => unawaited(
                _guard(() async {
                  if (item.id != _account?.id) await _activateAccount(item);
                  if (mounted) Navigator.of(context).pop();
                }),
              ),
            ),
        ],
        createSpace: _createSpaces ? () => _guard(_newSpace) : null,
        showStorage: _personal == null ? null : () => _showStorage(_personal!),
        addAccount: () => _guard(() async {
          if (await _addAccount() && mounted) Navigator.of(context).pop();
        }),
        reconnectAccount: () => _guard(() async {
          if (await _addAccount(account: _account) && mounted) {
            Navigator.of(context).pop();
          }
        }),
        removeAccount: () => _guard(_removeAccount),
      ),
    ),
  );

  Future<void> _removeAccount() async {
    final account = _account;
    if (account == null) return;
    final accepted = await confirm(
      context,
      t('Supprimer ce compte', 'Remove this account'),
      t(
        'Supprimer la session et ses données locales ?',
        'Remove the session and its local data?',
      ),
    );
    if (!accepted || !mounted) return;
    await ArcheAudio.stopAccount(account.id);
    final current = _stores.remove(account.id);
    await widget.sessions.remove(account.id);
    unawaited(Phone.documentsChanged());
    if (Platform.isAndroid) await DocumentsService.purgeCache(account.id);
    if (current != null) {
      _stopListeningToStore(current);
      await current.close(purge: true);
    } else {
      await AccountStorage.purge(account.id);
    }
    if (!mounted) return;
    await _activate();
    if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _checkIncoming() async {
    if (!Platform.isAndroid || _account == null) return;
    await _guard(() async {
      await _activation;
      if (!mounted || _account == null || _store == null) return;
      if (!await Phone.hasIncoming() || !mounted) return;
      final preparing = showToast(
        t('Préparation de l’import…', 'Preparing import…'),
        busy: true,
      );
      final incoming = await Phone.incoming().whenComplete(() {
        preparing.dismiss();
      });
      if (!mounted || incoming.isEmpty) return;
      try {
        if (!mounted) return;
        final accounts = widget.sessions.accounts;
        if (accounts.isEmpty) return;
        final account = accounts.length == 1
            ? accounts.single
            : await actionSheet(
                context,
                t('Compte de destination', 'Destination account'),
                [
                  for (final item in accounts)
                    SheetAction(
                      item,
                      LucideIcons.user,
                      item.name,
                      detail: item.server.host,
                    ),
                ],
              );
        if (account == null || !mounted) return;
        if (account.id != _account?.id) await _activateAccount(account);
        final store = _store;
        if (!mounted || store == null) return;
        final folder = await _chooseDestination(
          store,
          [_personal, ..._projects].whereType<Space>().toList(),
          selectionCount: incoming.length,
          confirmLabel: t('Importer ici', 'Import here'),
        );
        if (folder == null || !mounted || !identical(store, _store)) return;
        for (final item in incoming) {
          await store.queueUpload(
            folder,
            localName(item['name']!),
            File(item['path']!).openRead(),
          );
        }
        if (mounted) {
          _toast(
            t('Import ajouté aux transferts', 'Import added to transfers'),
          );
        }
      } finally {
        for (final item in incoming) {
          final file = File(item['path']!);
          if (await file.exists()) await file.parent.delete(recursive: true);
        }
      }
    });
  }

  Future<void> _showStorage(Space space) async {
    final used = (space.quota['used'] as num?)?.toInt();
    final total = (space.quota['total'] as num?)?.toInt();
    final limit = total != null && total > 0 ? total : null;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          limit == null
              ? t('Espace utilisé', 'Used storage')
              : t('Quota de stockage', 'Storage quota'),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (used == null)
              Text(
                t(
                  'Informations de stockage indisponibles',
                  'Storage information unavailable',
                ),
              )
            else
              Text(
                limit != null
                    ? '${units(context, used)} / ${units(context, limit)}'
                    : units(context, used),
              ),
            if (used != null && limit != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: LinearProgressIndicator(
                  value: (used / limit).clamp(0, 1),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(t('Fermer', 'Close')),
          ),
        ],
      ),
    );
  }

  Future<void> _newSpace() async {
    final cloud = _cloud;
    if (cloud == null) return;
    final name = await _fileName(t('Nouvel espace', 'New space'));
    if (name == null || !mounted) return;
    await _guard(() async {
      await cloud.graph(
        'POST',
        '/drives',
        data: {'name': name, 'driveType': 'project'},
      );
      if (mounted && identical(cloud, _cloud)) await _activate();
    });
  }

  Future<void> _spaceMenu(Space space) async {
    final cloud = _cloud;
    if (cloud == null) return;
    final route = cloud.itemPath(
      CloudFile(uri: space.root, name: space.name, folder: true),
      root: space,
    );
    Json rights = {};
    if (!space.disabled) {
      try {
        rights = await cloud.graph('GET', '$route/permissions', beta: true);
      } on DioException {
        /* The capabilities depend on the assigned space role. */
      }
    }
    if (!mounted || !identical(cloud, _cloud)) return;
    final actions =
        (rights['@libre.graph.permissions.actions.allowedValues'] as List? ??
                [])
            .whereType<String>();
    final admin = _permissions.contains('Drives.ReadWriteEnabled.all');
    final manage =
        admin || actions.contains('libre.graph/driveItem/permissions/delete');
    final canShare = actions.contains(
      'libre.graph/driveItem/permissions/create',
    );
    final path = '/drives/${Uri.encodeComponent(space.id)}';
    final choice = await actionSheet(context, space.name, [
      if (space.description.isNotEmpty)
        SheetAction(
          'info',
          LucideIcons.info,
          t('Description', 'Description'),
          detail: space.description,
        ),
      SheetAction('quota', LucideIcons.hardDrive, t('Stockage', 'Storage')),
      if (!space.disabled)
        SheetAction(
          'favorite',
          space.favorite ? LucideIcons.starOff : LucideIcons.star,
          space.favorite
              ? t('Retirer des favoris', 'Remove from favorites')
              : t('Ajouter aux favoris', 'Add to favorites'),
        ),
      if (!space.disabled && rights.isNotEmpty)
        SheetAction(
          'members',
          LucideIcons.users,
          t('Membres et permissions', 'Members and permissions'),
        ),
      if (manage && !space.disabled)
        SheetAction(
          'edit',
          LucideIcons.pencil,
          t('Modifier l’espace', 'Edit space'),
        ),
      if (manage && !space.disabled)
        SheetAction(
          'image',
          LucideIcons.image,
          t('Changer l’image', 'Change picture'),
        ),
      if (_createSpaces)
        SheetAction(
          'create',
          LucideIcons.plus,
          t('Créer un espace', 'Create space'),
        ),
      if (manage && !space.disabled)
        SheetAction(
          'disable',
          LucideIcons.archive,
          t('Désactiver l’espace', 'Disable space'),
          danger: true,
        ),
      if (space.disabled)
        SheetAction(
          'restore',
          LucideIcons.rotateCcw,
          t('Réactiver l’espace', 'Restore space'),
        ),
      if (space.disabled &&
          (admin || _permissions.contains('Drives.DeleteProject.all')))
        SheetAction(
          'delete',
          LucideIcons.trash2,
          t('Supprimer définitivement', 'Delete permanently'),
          danger: true,
        ),
    ]);
    if (!mounted || !identical(cloud, _cloud)) return;
    await _guard(() async {
      switch (choice) {
        case 'create':
          await _newSpace();
        case 'quota':
          await _showStorage(space);
        case 'favorite':
          final value = !space.favorite;
          await cloud.follow(space.rootId, value);
          space.favorite = value;
          if (mounted) _touch();
        case 'members':
          await Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => PermissionsPage(
                cloud: cloud,
                path: route,
                title: space.name,
                folder: true,
                isSpace: true,
                canShare: canShare,
                errorText: _message,
              ),
            ),
          );
        case 'info':
          await showDialog<void>(
            context: context,
            builder: (context) => AlertDialog(
              title: Text(space.name),
              content: Text(space.description),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(t('Fermer', 'Close')),
                ),
              ],
            ),
          );
        case 'edit':
          final name = await _fileName(
            t('Nom de l’espace', 'Space name'),
            initial: space.name,
          );
          if (name == null || !mounted) return;
          final description = await askText(
            context,
            t('Description de l’espace', 'Space description'),
            initial: space.description,
            allowEmpty: true,
          );
          if (!mounted) return;
          await cloud.graph(
            'PATCH',
            path,
            data: {'name': name, 'description': ?description},
          );
          if (mounted && identical(cloud, _cloud)) await _activate();
        case 'image':
          final picture = await pickEmbeddedImage();
          if (picture == null || !mounted) return;
          final png = await spaceImagePng(await picture.readAsBytes());
          if (png == null) {
            showToast(t('Image illisible.', 'This picture cannot be read.'));
            return;
          }
          await cloud.setSpaceImage(space, png);
          if (mounted && identical(cloud, _cloud)) await _activate();
        case 'restore':
          await cloud.request(
            'PATCH',
            cloud.url('/graph/v1.0$path'),
            data: <String, dynamic>{},
            headers: {'Restore': 'true'},
          );
          if (mounted && identical(cloud, _cloud)) await _activate();
        case 'disable' || 'delete':
          final purge = choice == 'delete';
          final go = await confirm(
            context,
            purge
                ? t('Supprimer définitivement', 'Delete permanently')
                : t('Désactiver l’espace', 'Disable space'),
            space.name,
          );
          if (!go) return;
          await cloud.request(
            'DELETE',
            cloud.url('/graph/v1.0$path'),
            headers: {if (purge) 'Purge': 'T'},
          );
          if (mounted && identical(cloud, _cloud)) await _activate();
      }
    });
  }
}

class _SignInPage extends StatefulWidget {
  const _SignInPage({
    required this.sessions,
    required this.errorText,
    this.account,
    this.onSignedIn,
  });
  final Sessions sessions;
  final Account? account;
  final String Function(Object) errorText;
  final Future<void> Function(Account)? onSignedIn;
  @override
  State<_SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<_SignInPage> {
  late final _url = TextEditingController(text: widget.account?.server.origin);
  final _user = TextEditingController();
  final _token = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _appToken = false, _loading = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _token.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_loading || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final account = await widget.sessions.signIn(
        _url.text,
        username: _appToken ? _user.text.trim() : null,
        appToken: _appToken ? _token.text.trim() : null,
      );
      unawaited(Phone.documentsChanged());
      if (mounted) {
        setState(() => _loading = false);
        final onSignedIn = widget.onSignedIn;
        if (onSignedIn == null) {
          Navigator.pop(context, account);
        } else {
          await onSignedIn(account);
        }
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = widget.errorText(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String fr, String en) => tr(context, fr, en);
    String? required(String? text) =>
        text?.trim().isNotEmpty == true ? null : t('Champ requis', 'Required');
    return PopScope(
      canPop: !_loading,
      child: Scaffold(
        appBar: AppBar(
          leading: _loading ? const SizedBox.shrink() : null,
          title: Text(
            widget.onSignedIn == null
                ? t('Ajouter un compte', 'Add account')
                : t('Se connecter', 'Sign in'),
          ),
        ),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
              padding: const EdgeInsets.all(24),
              shrinkWrap: true,
              children: [
                const Wordmark(size: 36),
                const SizedBox(height: 22),
                Text(
                  t(
                    'Adresse de l’instance OpenCloud',
                    'OpenCloud instance address',
                  ),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                Form(
                  key: _form,
                  child: AutofillGroup(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        TextFormField(
                          controller: _url,
                          enabled: !_loading,
                          keyboardType: TextInputType.url,
                          textInputAction: _appToken
                              ? TextInputAction.next
                              : TextInputAction.go,
                          autocorrect: false,
                          decoration: const InputDecoration(
                            labelText: 'URL OpenCloud',
                            hintText: 'https://cloud.example.org',
                          ),
                          validator: required,
                          onFieldSubmitted: _appToken ? null : (_) => _submit(),
                        ),
                        if (_appToken) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _user,
                            enabled: !_loading,
                            autofillHints: const [AutofillHints.username],
                            decoration: InputDecoration(
                              labelText: t('Nom d’utilisateur', 'Username'),
                            ),
                            validator: required,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _token,
                            enabled: !_loading,
                            obscureText: true,
                            decoration: InputDecoration(
                              labelText: t('Jeton d’application', 'App token'),
                            ),
                            validator: required,
                            onFieldSubmitted: (_) => _submit(),
                          ),
                        ],
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              _error!,
                              style: TextStyle(
                                color: Palette.of(context).danger,
                              ),
                            ),
                          ),
                        const SizedBox(height: 16),
                        if (_loading)
                          const Center(child: CircularProgressIndicator())
                        else ...[
                          FilledButton(
                            onPressed: _submit,
                            child: Text(
                              _appToken
                                  ? t('Se connecter', 'Sign in')
                                  : t(
                                      'Continuer dans le navigateur',
                                      'Continue in browser',
                                    ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => setState(() {
                              _appToken = !_appToken;
                              _error = null;
                            }),
                            child: Text(
                              _appToken
                                  ? t('Utiliser le navigateur', 'Use browser')
                                  : t(
                                      'Utiliser un jeton d’application',
                                      'Use an app token',
                                    ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TrashPage extends StatefulWidget {
  const TrashPage({
    super.key,
    required this.cloud,
    required this.spaces,
    required this.errorText,
  });
  final OpenCloud cloud;
  final List<Space> spaces;
  final String Function(Object) errorText;
  @override
  State<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends State<TrashPage> {
  int index = 0;
  final selected = <String>{};
  bool busy = false;
  Space get space => widget.spaces[index];
  List<CloudFile> loaded = const [];
  late Future<List<CloudFile>> files = _load();

  Future<List<CloudFile>> _load() async {
    loaded = const [];
    if (widget.spaces.isEmpty) return [];
    final items = await widget.cloud.entries(widget.cloud.trash(space));
    loaded = items;
    // The select-all button in the app bar depends on the loaded entries.
    if (mounted) setState(() {});
    return items;
  }

  void _toggleAll() => setState(() {
    final all =
        loaded.isNotEmpty && loaded.every((f) => selected.contains(f.key));
    if (all) {
      selected.clear();
    } else {
      selected.addAll(loaded.map((file) => file.key));
    }
  });

  Future<void> _apply(List<CloudFile> items, {required String mode}) async {
    String t(String fr, String en) => tr(context, fr, en);
    if (busy) return;
    if (mode != 'restore' &&
        !await confirm(
          context,
          t('Suppression définitive', 'Delete permanently'),
          t(
            'Supprimer définitivement les éléments sélectionnés ?',
            'Permanently delete selected items?',
          ),
          confirmLabel: t('Supprimer', 'Delete'),
        )) {
      return;
    }
    if (!mounted) return;
    setState(() => busy = true);
    try {
      for (final file in items) {
        if (mode == 'restore') {
          final original = file.original;
          if (original == null) continue;
          final parts = original
              .split('/')
              .where((part) => part.isNotEmpty)
              .toList();
          if (parts.any((part) => part == '..' || part == '.')) continue;
          final root = widget.cloud.url(
            '/dav/spaces/${Uri.encodeComponent(space.id)}',
          );
          await widget.cloud.relocate(file.uri, childUri(root, parts));
        } else {
          await widget.cloud.delete(file.uri);
        }
      }
    } catch (error) {
      if (mounted) {
        showToast(widget.errorText(error));
      }
    } finally {
      if (mounted) {
        setState(() {
          selected.clear();
          busy = false;
          files = _load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String fr, String en) => tr(context, fr, en);
    final p = Palette.of(context);
    final everything =
        loaded.isNotEmpty && loaded.every((f) => selected.contains(f.key));
    final batch = loaded.where((file) => selected.contains(file.key)).toList();
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Text(
          batch.isEmpty
              ? t('Corbeille', 'Trash')
              : t(
                  '{name} sélectionné(s)',
                  '{name} selected',
                ).replaceFirst('{name}', '${batch.length}'),
        ),
        actions: [
          if (loaded.isNotEmpty)
            PopupMenuButton<String>(
              tooltip: t('Plus d’actions', 'More actions'),
              enabled: !busy,
              icon: const Icon(LucideIcons.ellipsisVertical),
              onSelected: (_) => _toggleAll(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'all',
                  child: Text(
                    everything
                        ? t('Tout désélectionner', 'Select none')
                        : t('Tout sélectionner', 'Select all'),
                  ),
                ),
              ],
            ),
        ],
      ),
      bottomNavigationBar: batch.isEmpty
          ? null
          : SafeArea(
              minimum: const EdgeInsets.all(12),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      style: sheetSecondaryStyle(context).copyWith(
                        foregroundColor: WidgetStatePropertyAll(p.danger),
                      ),
                      onPressed: busy
                          ? null
                          : () => _apply(batch, mode: 'delete'),
                      child: Text(t('Supprimer', 'Delete')),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton(
                      style: sheetPrimaryStyle(context),
                      onPressed: busy
                          ? null
                          : () => _apply(batch, mode: 'restore'),
                      child: Text(t('Restaurer', 'Restore')),
                    ),
                  ),
                ],
              ),
            ),
      body: Column(
        children: [
          if (widget.spaces.length > 1)
            UnderlineTabs(
              labels: [
                for (final entry in widget.spaces)
                  entry.type == 'personal'
                      ? t('Mes fichiers', 'My files')
                      : entry.name,
              ],
              index: index,
              onSelect: (next) {
                if (busy || index == next) return;
                setState(() {
                  index = next;
                  selected.clear();
                  files = _load();
                });
              },
            ),
          Expanded(
            child: FutureBuilder(
              future: files,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return EmptyNotice(widget.errorText(snapshot.error!));
                }
                final items = snapshot.data ?? [];
                if (items.isEmpty) {
                  return EmptyNotice(
                    t('Corbeille vide', 'Trash is empty'),
                    icon: LucideIcons.trash2,
                  );
                }
                return Column(
                  children: [
                    Expanded(
                      child: ListView.builder(
                        padding: const EdgeInsets.only(bottom: 12),
                        itemCount: items.length,
                        itemBuilder: (context, index) {
                          final file = items[index];
                          return CheckboxListTile(
                            value: selected.contains(file.key),
                            controlAffinity: ListTileControlAffinity.trailing,
                            contentPadding: const EdgeInsetsDirectional.only(
                              start: 19,
                              end: 9,
                            ),
                            minTileHeight: 78,
                            horizontalTitleGap: 19,
                            title: Text(
                              file.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 14.5),
                            ),
                            secondary: TypeIcon(file, size: 48),
                            subtitle: Text(
                              fileMeta(context, file, showModifiedLabel: true),
                              style: TextStyle(fontSize: 12.5, color: p.muted),
                            ),
                            onChanged: busy
                                ? null
                                : (value) => setState(() {
                                    if (value == true) {
                                      selected.add(file.key);
                                    } else {
                                      selected.remove(file.key);
                                    }
                                  }),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
