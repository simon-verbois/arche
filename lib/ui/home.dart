import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../cloud/opencloud.dart';
import '../cloud/recovery.dart';
import '../cloud/session.dart';
import '../cloud/storage.dart';
import '../platform.dart';
import "audio.dart";
import 'preferences.dart';
import 'reader.dart';
import 'sharing.dart';
import 'style.dart';
import 'text_editor.dart';

part 'file_actions.dart';
part 'account_actions.dart';

enum TabPage { files, spaces, shares, favorites, transfers }

class Home extends StatefulWidget {
  const Home(this.sessions, this.preferences, {super.key});
  final Sessions sessions;
  final Preferences preferences;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  final _loadingStores = <String, Future<AccountStorage>>{};
  bool _storesRestored = false;
  (bool, bool, bool)? _recoverySchedule;
  final _stores = <String, AccountStorage>{};
  final _stack = <(Uri, String)>[];
  final _selected = <String>{};
  final _preview = <String, Future<Uint8List>>{};
  final _finishedUploads = <String>{};
  final _notices = TransferNotices();
  List<Space> _spaces = [];
  Set<String> _permissions = {};
  Json _capabilities = {};
  List<CloudFile> _files = [];
  TabPage _tab = TabPage.files;
  FolderListing? _listing;
  AccountStorage? _store;
  Space? _space;
  bool _transferService = false;
  bool _loading = false, _online = false, _selection = false;
  int _revision = 0, _favoriteFilter = 0, _transferFilter = 0;
  Object? _error;
  Future<Uint8List>? _avatar;

  String t(String fr, String en) => tr(context, fr, en);
  Account? get _account => widget.sessions.current;
  OpenCloud? get _cloud => _store?.cloud;
  Preferences get _prefs => widget.preferences;
  Space? get _personal =>
      _spaces.where((space) => space.type == 'personal').firstOrNull;
  List<Space> get _projects =>
      _spaces.where((space) => space.type == 'project').toList();
  bool get _createSpaces =>
      _permissions.contains('Drives.Create.all') &&
      asJson(_capabilities['spaces'])['projects'] != false;
  bool get _spacesTab =>
      _prefs.enabled('spaces', fallback: true) && _projects.isNotEmpty;
  bool get _grid => _prefs.value('layout', 'list') == 'grid';
  Uri? get _folder => _stack.lastOrNull?.$1;
  bool get _inside =>
      _stack.length > 1 ||
      (_stack.isNotEmpty && _tab == TabPage.favorites) ||
      (_tab == TabPage.spaces && _space != null && _projects.length > 1);
  bool get _canAdd =>
      !_selection && _folder != null && _listing?.folder.allows('K') == true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prefs.addListener(_preferenceChanged);
    if (Platform.isAndroid) {
      Phone.channel.setMethodCallHandler((call) async {
        if (call.method == 'shareReady') await _checkIncoming();
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _activate();
      if (!mounted) return;
      unawaited(_restoreOtherStores());
      await _checkIncoming();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _prefs.removeListener(_preferenceChanged);
    if (Platform.isAndroid) Phone.channel.setMethodCallHandler(null);
    for (final storage in _stores.values) {
      storage.removeListener(_storageChanged);
      unawaited(storage.close());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    for (final store in _stores.values) {
      unawaited(store.syncEdits().catchError((Object _) {}));
    }
  }

  Future<AccountStorage> _getStore(Account account) async {
    final existing = _stores[account.id];
    if (existing != null) return existing;
    return _loadingStores.putIfAbsent(account.id, () async {
      try {
        final store = await AccountStorage.load(
          OpenCloud(widget.sessions, account),
          _prefs.enabled('wifiOnly'),
        );
        if (!mounted) {
          await store.close(terminateNetwork: true);
          return store;
        }
        store.addListener(_storageChanged);
        return _stores[account.id] = store;
      } finally {
        _loadingStores.remove(account.id);
      }
    });
  }

  Future<void> _restoreOtherStores() async {
    for (final account in widget.sessions.accounts.toList()) {
      if (!mounted) return;
      if (!widget.sessions.accounts.contains(account)) continue;
      try {
        await _getStore(account);
      } catch (_) {
        // Other accounts remain independently accessible.
      }
    }
    if (!mounted) return;
    _storesRestored = true;
    _storageChanged();
  }

  void _scheduleRecovery() {
    if (!Platform.isAndroid || !_storesRestored) return;
    final next = (
      _stores.values.any((store) => store.hasActiveTransfers),
      _stores.values.any((store) => store.hasPins),
      _prefs.enabled('wifiOnly'),
    );
    if (_recoverySchedule == next) return;
    _recoverySchedule = next;
    unawaited(
      Phone.channel
          .invokeMethod<void>('scheduleTransferRecovery', {
            'pending': next.$1,
            'offline': next.$2,
            'wifi': next.$3,
          })
          .catchError((Object _) {
            if (_recoverySchedule == next) _recoverySchedule = null;
          }),
    );
  }

  void _preferenceChanged() {
    for (final store in _stores.values) {
      store.updateWifi(_prefs.enabled('wifiOnly'));
    }
    _scheduleRecovery();
    if (!_spacesTab && _tab == TabPage.spaces) {
      unawaited(_switch(TabPage.files));
    } else if (mounted) {
      setState(() {});
    }
  }

  void _storageChanged() {
    if (!mounted) return;
    _scheduleRecovery();
    final storage = _store;
    final folder = _folder;
    if (storage != null) {
      var refresh = false;
      for (final item in storage.transfers.where(
        (item) =>
            item.kind == TransferKind.upload &&
            item.status == TransferStatus.done,
      )) {
        if (!_finishedUploads.add(item.id) || folder == null) continue;
        final parent = item.uri.replace(
          pathSegments: item.uri.pathSegments.take(
            item.uri.pathSegments.length - 1,
          ),
        );
        refresh |= OpenCloud.pathKey(parent) == OpenCloud.pathKey(folder);
      }
      if (refresh) {
        scheduleMicrotask(() {
          if (mounted && identical(storage, _store) && _folder == folder) {
            unawaited(_loadFolder(refresh: true));
          }
        });
      }
    }
    if (Platform.isAndroid) {
      final active = _stores.values.any(
        (store) => store.transfers.any(
          (item) => item.status == TransferStatus.running,
        ),
      );
      if (_transferService != active) {
        _transferService = active;
        unawaited(
          Phone.channel
              .invokeMethod<void>('transferService', {
                'label': active
                    ? t('Transferts en cours', 'Transfers in progress')
                    : null,
              })
              .catchError((Object _) {
                _transferService = false;
              }),
        );
      }
    }
    if (_prefs.enabled('notifications') && Platform.isAndroid) {
      _notices.update(
        _stores.values.expand((store) => store.transfers),
        Phone.channel,
        _transferStatus,
      );
    }
    setState(() {});
  }

  Future<void> _activate() async {
    final account = _account;
    final revision = ++_revision;
    setState(() {
      _store = null;
      _avatar = null;
      _spaces = [];
      _space = null;
      _capabilities = {};
      _permissions = {};
      _files = [];
      _listing = null;
      _tab = TabPage.files;
      _stack.clear();
      _selected.clear();
      _preview.clear();
      _selection = false;
      _error = null;
      _online = false;
      _loading = account != null;
    });
    _scheduleRecovery();
    if (account == null) return;
    try {
      final store = await _getStore(account);
      if (!mounted || revision != _revision) return;
      _store = store;
      unawaited(store.syncEdits().catchError((Object _) {}));
      unawaited(
        Future.wait([store.cloud.capabilities(), store.cloud.userPermissions()])
            .then((values) {
              if (!mounted || !identical(store, _store)) return;
              setState(() {
                _capabilities = values[0] as Json;
                _permissions = values[1] as Set<String>;
              });
            }),
      );
      final cached = await store.cachedSpaces();
      if (!mounted || revision != _revision) return;
      if (cached != null) {
        setState(() {
          _spaces = cached;
          final personal = _personal;
          if (personal != null) _stack.add((personal.root, ''));
        });
      }
      final spaces = await store.cloud.spaces();
      if (!mounted || revision != _revision) return;
      await store.rememberSpaces(spaces);
      if (!mounted || revision != _revision) return;
      setState(() {
        _spaces = spaces;
        _online = true;
        _stack.clear();
        final personal = _personal;
        if (personal != null) _stack.add((personal.root, ''));
        _avatar = store.cloud.bytes(
          store.cloud.url('/graph/v1.0/me/photo/\$value'),
          limit: 1024 * 1024,
        );
        unawaited(_avatar!.then<void>((_) {}, onError: (Object _) {}));
      });
      if (_folder == null) throw StateError('OpenCloud drive');
      await _loadFolder();
    } catch (error) {
      if (!mounted || revision != _revision) return;
      if (_folder != null) {
        await _loadFolder();
      } else {
        setState(() {
          _loading = false;
          _error = error;
        });
      }
    }
  }

  Future<void> _loadFolder({bool refresh = false}) async {
    final store = _store;
    final folder = _folder;
    if (store == null || folder == null) return;
    final revision = ++_revision;
    setState(() {
      _loading = true;
      _error = null;
      if (!refresh) {
        _listing = null;
        _files = [];
      }
      _preview.clear();
    });
    try {
      final listing = await store.list(folder);
      if (!mounted || revision != _revision) return;
      setState(() {
        _listing = listing;
        _files = listing.files;
        _online = true;
      });
      unawaited(store.syncOffline(listing.files).catchError((Object _) {}));
    } catch (error) {
      final cached = await store.cached(folder);
      if (!mounted || revision != _revision) return;
      setState(() {
        _listing = cached;
        _files = cached?.files ?? [];
        final status = error is DioException
            ? error.response?.statusCode
            : null;
        if (status == null || status == 401 || status >= 500) _online = false;
        if (cached == null || refresh) _error = error;
      });
    } finally {
      if (mounted && revision == _revision) setState(() => _loading = false);
    }
  }

  Future<void> _switch(TabPage tab) async {
    ++_revision;
    setState(() {
      _tab = tab;
      _space = null;
      _stack.clear();
      _listing = null;
      _files = [];
      _error = null;
      _loading = false;
      _selection = false;
      _selected.clear();
      if (tab == TabPage.files && _personal != null) {
        _stack.add((_personal!.root, ''));
      }
      if (tab == TabPage.spaces &&
          _projects.length == 1 &&
          !_projects.single.disabled) {
        _space = _projects.single;
        _stack.add((_space!.root, _space!.name));
      }
    });
    if (_folder != null) await _loadFolder();
    if (tab == TabPage.favorites) await _loadFavorites();
  }

  Future<void> _selectSpace(Space space) async {
    setState(() {
      _space = space;
      _stack.add((space.root, space.name));
    });
    await _loadFolder();
  }

  Future<void> _loadFavorites() async {
    final store = _store;
    if (store == null) return;
    try {
      final found = await store.cloud.search('is:favorite');
      final files = [...found.files];
      while (files.isNotEmpty && files.length < found.total) {
        final page = await store.cloud.search(
          'is:favorite',
          offset: files.length,
        );
        if (page.files.isEmpty) return;
        files.addAll(page.files);
      }
      await store.rememberFavorites(files);
    } catch (_) {
      // The account's local favorites remain accessible offline.
    }
  }

  Future<void> _back() async {
    if (_selection) {
      setState(() {
        _selection = false;
        _selected.clear();
      });
    } else if (_stack.length > 1) {
      setState(_stack.removeLast);
      await _loadFolder();
    } else if (_inside) {
      await _switch(_tab);
    }
  }

  Future<void> _open(CloudFile file, {List<CloudFile>? siblings}) async {
    final store = _store;
    if (store == null) return;
    if (file.folder) {
      setState(() => _stack.add((file.uri, file.name)));
      await _loadFolder();
      return;
    }
    if (!file.downloadable) {
      _toast(
        t(
          'Lecture restreinte par le serveur.',
          'Reading is restricted by the server.',
        ),
      );
      return;
    }
    var association = _prefs.appFor(file);
    if (association.startsWith('app:')) {
      final id = association.substring(4);
      final apps = await Phone.apps(file.contentType);
      if (!apps.any((app) => app['id'] == id)) association = 'choose';
    }
    if (!mounted || !identical(store, _store)) return;
    if (association != 'internal') {
      await _guard(
        () async => Phone.document(
          await store.fileFor(file),
          file.contentType,
          association.startsWith('app:') ? 'system' : association,
          app: association.startsWith('app:') ? association.substring(4) : null,
        ),
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ReaderPage(
          file: file,
          storage: store,
          preferences: _prefs,
          siblings: siblings ?? _visibleFiles(),
          onMenu: (file) => _fileMenu(file, reader: true),
          open: (file) => _open(file),
        ),
      ),
    );
  }

  String _tabName(TabPage tab) => switch (tab) {
    TabPage.files => t('Fichiers', 'Files'),
    TabPage.spaces => t('Espaces', 'Spaces'),
    TabPage.shares => t('Partages', 'Shares'),
    TabPage.favorites => t('Favoris', 'Favorites'),
    TabPage.transfers => t('Transferts', 'Transfers'),
  };

  IconData _tabIcon(TabPage tab) => switch (tab) {
    TabPage.files => LucideIcons.folder,
    TabPage.spaces => LucideIcons.users,
    TabPage.shares => LucideIcons.share2,
    TabPage.favorites => LucideIcons.star,
    TabPage.transfers => LucideIcons.arrowDownUp,
  };

  String _title() => _stack.lastOrNull?.$2.isNotEmpty == true
      ? _stack.last.$2
      : _tab == TabPage.files
      ? t('Mes fichiers', 'My files')
      : _tabName(_tab);

  String _message(Object error) {
    if (error is FlutterAppAuthUserCancelledException) {
      return t(
        'La connexion a été interrompue. Réessayez dans le navigateur.',
        'Sign-in was interrupted. Try again in the browser.',
      );
    }
    if (error is FlutterAppAuthPlatformException) {
      return switch (error.platformErrorDetails.error) {
        'access_denied' => t(
          'Autorisation refusée.',
          'Authorization was denied.',
        ),
        'invalid_client' || 'unauthorized_client' => t(
          'Cette instance n’autorise pas le client mobile OpenCloud.',
          'This server does not authorize the OpenCloud mobile client.',
        ),
        _ => t(
          'La connexion OpenCloud n’a pas abouti. Réessayez.',
          'OpenCloud sign-in could not finish. Try again.',
        ),
      };
    }
    if (error is FormatException && error.message == 'HTTPS') {
      return t(
        'Saisissez l’URL HTTPS de votre instance.',
        'Enter your instance’s HTTPS URL.',
      );
    }
    final status = error is DioException ? error.response?.statusCode : null;
    return switch (status) {
      401 => t('Reconnectez ce compte.', 'Reconnect this account.'),
      403 => t('Accès refusé par le serveur.', 'Access denied by the server.'),
      404 => t(
        'Élément ou service indisponible.',
        'Item or service unavailable.',
      ),
      405 || 501 => t(
        'Action indisponible sur cette instance.',
        'Action unavailable on this instance.',
      ),
      409 || 412 => t(
        'Le nom existe déjà ou la destination a changé.',
        'The name already exists or the destination changed.',
      ),
      423 => t('Le fichier est verrouillé.', 'The file is locked.'),
      507 => t('Quota de stockage atteint.', 'Storage quota reached.'),
      _ => t('L’opération a échoué.', 'The operation failed.'),
    };
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _guard(Future<void> Function() work) async {
    try {
      await work();
    } catch (error) {
      if (mounted) _toast(_message(error));
    }
  }

  List<CloudFile> _visibleFiles() {
    final store = _store;
    final values = _tab != TabPage.favorites || _folder != null
        ? _files
        : _favoriteFilter == 1
        ? store?.offline.values ?? const <CloudFile>[]
        : store?.favorites.values ?? const <CloudFile>[];
    final files = values.toList();
    final order = _prefs.value('sort', 'name');
    final minus = _prefs.enabled('descending') ? -1 : 1;
    files.sort((a, b) {
      if (a.folder != b.folder) return a.folder ? -1 : 1;
      final sorted = switch (order) {
        'size' => (a.size ?? 0).compareTo(b.size ?? 0),
        'date' => (a.modified?.millisecondsSinceEpoch ?? 0).compareTo(
          b.modified?.millisecondsSinceEpoch ?? 0,
        ),
        'type' => a.extension.compareTo(b.extension),
        _ => 0,
      };
      return minus *
          (sorted != 0
              ? sorted
              : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    });
    return files;
  }

  Widget _avatarButton() {
    final p = Palette.of(context);
    final words = (_account?.name ?? '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((name) => name.isNotEmpty);
    return Semantics(
      value: _account == null
          ? null
          : (_online
                ? t('Connecté', 'Connected')
                : t('Hors connexion', 'Offline')),
      child: IconButton(
        tooltip: t('Profil et comptes', 'Profile and accounts'),
        onPressed: _accounts,
        icon: Stack(
          clipBehavior: Clip.none,
          children: [
            CircleAvatar(
              radius: 19.5,
              backgroundColor: p.soft,
              foregroundColor: p.accent,
              child: FutureBuilder<Uint8List>(
                future: _avatar,
                builder: (context, snapshot) {
                  if (snapshot.hasData) {
                    return ClipOval(
                      child: Image.memory(
                        snapshot.data!,
                        height: 39,
                        width: 39,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(LucideIcons.user, size: 18),
                      ),
                    );
                  }
                  return words.isEmpty
                      ? const Icon(LucideIcons.user, size: 19)
                      : Text(
                          words
                              .take(2)
                              .map(
                                (word) => word.characters.first.toUpperCase(),
                              )
                              .join(),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        );
                },
              ),
            ),
            if (_account != null)
              Positioned(
                bottom: 0,
                right: -1,
                child: Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                    border: Border.all(color: p.bg, width: 2),
                    shape: BoxShape.circle,
                    color: _online ? const Color(0xff269b6b) : p.muted,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _nav() {
    final p = Palette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.surface,
        border: Border(top: BorderSide(color: p.line)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 65,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Row(
                children: [
                  for (final tab in TabPage.values.where(
                    (tab) => tab != TabPage.spaces || _spacesTab,
                  ))
                    Expanded(
                      child: Semantics(
                        selected: _tab == tab,
                        button: true,
                        child: InkWell(
                          onTap: () {
                            if (_tab != tab || _inside) unawaited(_switch(tab));
                          },
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              AnimatedContainer(
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : const Duration(milliseconds: 150),
                                width: 55,
                                height: 30,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(20),
                                  color: _tab == tab
                                      ? p.soft
                                      : Colors.transparent,
                                ),
                                child: Icon(
                                  _tabIcon(tab),
                                  size: 20,
                                  color: _tab == tab ? p.accent : p.muted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                child: Text(
                                  _tabName(tab),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: _tab == tab ? p.accent : p.muted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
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

  Widget _toolbar() => Row(
    children: [
      if (_inside || _selection)
        IconButton(
          onPressed: _back,
          tooltip: t('Retour', 'Back'),
          icon: Icon(_selection ? LucideIcons.x : LucideIcons.arrowLeft),
        ),
      Expanded(
        child: Text(
          _selection
              ? amount(context, _selected.length, 'élément', 'item')
              : _title(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 28,
            height: 1.18,
            fontWeight: FontWeight.w800,
            letterSpacing: -1.1,
          ),
        ),
      ),
      if (_selection) ...[
        IconButton(
          tooltip: t('Tout sélectionner', 'Select all'),
          onPressed: () => setState(
            () => _selected.addAll(_visibleFiles().map((file) => file.key)),
          ),
          icon: const Icon(LucideIcons.listChecks),
        ),
        IconButton(
          tooltip: t('Actions groupées', 'Bulk actions'),
          onPressed: _selected.isEmpty ? null : _bulk,
          icon: const Icon(LucideIcons.ellipsis),
        ),
      ] else if (_folder != null || _tab == TabPage.favorites) ...[
        if (_space != null && _stack.length == 1)
          IconButton(
            tooltip: t('Informations de l’espace', 'Space information'),
            onPressed: () => _spaceMenu(_space!),
            icon: const Icon(LucideIcons.info, size: 20),
          ),
        IconButton(
          tooltip: t('Trier', 'Sort'),
          onPressed: _sort,
          icon: const Icon(LucideIcons.arrowDownUp, size: 20),
        ),
        IconButton(
          tooltip: _grid ? t('Liste', 'List') : t('Grille', 'Grid'),
          onPressed: () => _prefs.put('layout', _grid ? 'list' : 'grid'),
          icon: Icon(
            _grid ? LucideIcons.list : LucideIcons.layoutGrid,
            size: 20,
          ),
        ),
      ] else if (_tab == TabPage.spaces && _createSpaces)
        IconButton(
          tooltip: t('Créer un espace', 'Create space'),
          onPressed: _newSpace,
          icon: const Icon(LucideIcons.plus),
        ),
      if (_tab == TabPage.transfers &&
          _store?.transfers.any((item) => item.finished) == true)
        IconButton(
          tooltip: t(
            'Effacer les transferts terminés',
            'Clear completed transfers',
          ),
          onPressed: () => _guard(() => _store!.clearCompleted()),
          icon: const Icon(LucideIcons.trash2, size: 20),
        ),
    ],
  );

  Widget _entry(
    CloudFile file, {
    required bool grid,
    VoidCallback? open,
    VoidCallback? menu,
    bool search = false,
  }) {
    final store = _store;
    final p = Palette.of(context);
    final selected = _selected.contains(file.key) && !search;
    Widget? image;
    if (file.preview &&
        !file.folder &&
        _online &&
        _prefs.enabled('thumbnails', fallback: true) &&
        store != null) {
      image = FutureBuilder<Uint8List>(
        future: _preview.putIfAbsent(
          '${file.key}:${file.etag}',
          () => store.cloud.bytes(
            store.cloud.previewUri(file),
            limit: 1024 * 1024,
          ),
        ),
        builder: (context, snapshot) => snapshot.hasData
            ? Image.memory(
                snapshot.data!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              )
            : const SizedBox.shrink(),
      );
    }
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                file.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (file.shared)
              Padding(
                padding: const EdgeInsets.only(left: 5),
                child: Tooltip(
                  message: t('Partagé', 'Shared'),
                  child: Icon(LucideIcons.users, size: 13, color: p.accent),
                ),
              ),
            if (store?.isFavorite(file) == true)
              Padding(
                padding: const EdgeInsets.only(left: 5),
                child: Tooltip(
                  message: t('Favori', 'Favorite'),
                  child: Icon(LucideIcons.star, size: 13, color: p.accent),
                ),
              ),
            if (store?.available(file) == true)
              Padding(
                padding: const EdgeInsets.only(left: 5),
                child: Tooltip(
                  message: (file.folder || store?.localCopy(file) != null)
                      ? t('Disponible hors ligne', 'Available offline')
                      : t('Synchronisation en attente', 'Waiting to sync'),
                  child: Icon(
                    LucideIcons.arrowDownToLine,
                    size: 13,
                    color: p.accent,
                  ),
                ),
              ),
          ],
        ),
        if (fileMeta(context, file).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              fileMeta(context, file),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: TextStyle(fontSize: 11.5, color: p.muted),
            ),
          ),
      ],
    );
    final more = IconButton(
      tooltip: t('Actions pour ${file.name}', 'Actions for ${file.name}'),
      onPressed: menu ?? () => _fileMenu(file),
      icon: const Icon(LucideIcons.ellipsis, size: 19),
    );
    final icon = TypeIcon(file, image: image, expand: grid);
    return Material(
      color: selected ? p.soft : p.surface,
      child: InkWell(
        onTap: open ?? () => _selection ? _toggleSelected(file) : _open(file),
        onLongPress:
            menu ?? () => _selection ? _toggleSelected(file) : _fileMenu(file),
        child: Padding(
          padding: EdgeInsets.fromLTRB(10, grid ? 10 : 8, 3, grid ? 4 : 8),
          child: grid
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    icon,
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(child: content),
                          if (!_selection || search) more,
                        ],
                      ),
                    ),
                  ],
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      if (_selection && !search)
                        Checkbox(
                          value: selected,
                          onChanged: (_) => _toggleSelected(file),
                        )
                      else
                        icon,
                      const SizedBox(width: 12),
                      Expanded(child: content),
                      if (!_selection || search) more,
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  void _selectItems(Iterable<String> keys) => setState(() {
    _selection = true;
    _selected.addAll(keys);
  });
  void _clearSelection() => setState(() {
    _selection = false;
    _selected.clear();
  });

  void _jumpTo(TabPage tab, Space space, CloudFile file) => setState(() {
    _tab = tab;
    _space = tab == TabPage.spaces ? space : null;
    final tail = file.uri.pathSegments
        .where((part) => part.isNotEmpty)
        .skip(space.root.pathSegments.where((part) => part.isNotEmpty).length)
        .toList();
    _stack
      ..clear()
      ..add((space.root, tab == TabPage.spaces ? space.name : ""));
    for (var index = 0; index < tail.length; index++) {
      _stack.add((childUri(space.root, tail.take(index + 1)), tail[index]));
    }
  });

  void _toggleSelected(CloudFile file) => setState(() {
    if (!_selected.remove(file.key)) _selected.add(file.key);
  });

  List<Widget> _fileSlivers() {
    final files = _visibleFiles();
    final p = Palette.of(context);
    final readme = _prefs.enabled('readme', fallback: true) && _folder != null
        ? files
              .where(
                (file) =>
                    !file.folder &&
                    file.downloadable &&
                    RegExp(
                      r'^readme\.(md|markdown|mdown|mkd)$',
                      caseSensitive: false,
                    ).hasMatch(file.name),
              )
              .firstOrNull
        : null;
    return [
      if (_inside && _stack.length > 1)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                children: [
                  for (var index = 0; index < _stack.length; index++) ...[
                    if (index > 0)
                      Icon(LucideIcons.chevronRight, size: 13, color: p.muted),
                    TextButton(
                      onPressed: index == _stack.length - 1
                          ? null
                          : () {
                              final from = index + 1;
                              setState(
                                () => _stack.removeRange(from, _stack.length),
                              );
                              unawaited(_loadFolder());
                            },
                      child: Text(
                        _stack[index].$2.isEmpty
                            ? _tabName(_tab)
                            : _stack[index].$2,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      if (readme != null && !_selection && _store != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: ReadmeCard(
              key: ValueKey(readme.key),
              file: readme,
              storage: _store!,
              open: () => _open(readme),
              openLink: (file) => _open(file),
            ),
          ),
        ),
      if (files.isEmpty && !_loading && _error == null)
        SliverToBoxAdapter(
          child: EmptyNotice(
            t('Aucun élément', 'No items'),
            icon: LucideIcons.folderOpen,
          ),
        ),
      if (files.isNotEmpty && _grid)
        SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 235,
            mainAxisExtent: 133,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
          ),
          itemCount: files.length,
          itemBuilder: (context, index) =>
              Panel(child: _entry(files[index], grid: true)),
        )
      else if (files.isNotEmpty)
        SliverList.builder(
          itemCount: files.length,
          itemBuilder: (context, index) {
            final first = index == 0;
            final last = index == files.length - 1;
            final radius = BorderRadius.vertical(
              top: Radius.circular(first ? 15 : 0),
              bottom: Radius.circular(last ? 15 : 0),
            );
            return Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: radius,
                color: p.surface,
                border: Border.all(color: p.line),
              ),
              child: _entry(files[index], grid: false),
            );
          },
        ),
      if (!_loading && (_error == null || files.isNotEmpty))
        SliverToBoxAdapter(
          child: _count(amount(context, files.length, 'élément', 'item')),
        ),
    ];
  }

  Widget _count(String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 3),
    child: Text(
      label,
      style: TextStyle(color: Palette.of(context).muted, fontSize: 12),
    ),
  );

  Widget _spaceIcon(Space space) {
    final icon = Icon(
      LucideIcons.users,
      color: Palette.of(context).accent,
      size: 20,
    );
    final image = space.illustration;
    final cloud = _cloud;
    if (image == null || cloud == null || !cloud.trusted(image) || !_online) {
      return icon;
    }
    return FutureBuilder(
      future: _preview.putIfAbsent(
        'space:${space.id}:$image',
        () => cloud.bytes(
          image.replace(
            queryParameters: {'preview': '1', 'x': '128', 'y': '128'},
          ),
          limit: 1024 * 1024,
        ),
      ),
      builder: (context, snapshot) => snapshot.hasData
          ? ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Image.memory(
                snapshot.data!,
                width: 40,
                height: 40,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => icon,
              ),
            )
          : icon,
    );
  }

  Widget _spaceList() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (_projects.isNotEmpty)
        Panel(
          child: Column(
            children: [
              for (final space in _projects)
                ListTile(
                  leading: _spaceIcon(space),
                  title: Text(space.name),
                  subtitle: space.description.isEmpty
                      ? null
                      : Text(
                          space.description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                  trailing: IconButton(
                    icon: const Icon(LucideIcons.ellipsis),
                    tooltip: t('Actions', 'Actions'),
                    onPressed: () => _spaceMenu(space),
                  ),
                  onTap: () =>
                      space.disabled ? _spaceMenu(space) : _selectSpace(space),
                ),
            ],
          ),
        ),
      _count(amount(context, _projects.length, 'espace', 'space')),
    ],
  );

  String _transferStatus(TransferStatus status) => switch (status) {
    TransferStatus.waiting => t('En attente', 'Queued'),
    TransferStatus.running => t('En cours', 'In progress'),
    TransferStatus.paused => t('En pause', 'Paused'),
    TransferStatus.done => t('Terminé', 'Completed'),
    TransferStatus.failed => t('Échec', 'Failed'),
    TransferStatus.canceled => t('Annulé', 'Canceled'),
  };

  List<Transfer> get _transfers => (_store?.transfers ?? const <Transfer>[])
      .where(
        (item) =>
            _transferFilter == 0 ||
            (_transferFilter == 1 && !item.finished) ||
            (_transferFilter == 2 && item.finished),
      )
      .toList();

  Widget _transferRow(Transfer item) => ListTile(
    leading: Icon(
      item.kind == TransferKind.upload
          ? LucideIcons.upload
          : LucideIcons.download,
      size: 20,
      color: Palette.of(context).accent,
    ),
    title: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [
            _transferStatus(item.status),
            if (item.speed > 0) '${units(context, item.speed.round())}/s',
            if (item.status == TransferStatus.failed && item.error != null)
              _message(item.error!),
            if (item.status == TransferStatus.failed &&
                item.error == null &&
                [409, 412].contains(item.failureStatus))
              t('Conflit de version ou de nom', 'Version or name conflict'),
            if (item.status == TransferStatus.waiting && item.retryAt != null)
              t('Nouvelle tentative prévue', 'Retry scheduled'),
          ].join(' · '),
        ),
        if (item.status == TransferStatus.running)
          Padding(
            padding: const EdgeInsets.only(top: 7),
            child: LinearProgressIndicator(value: item.progress),
          ),
      ],
    ),
    trailing: IconButton(
      tooltip: t('Actions', 'Actions'),
      icon: const Icon(LucideIcons.ellipsis),
      onPressed: () => _transferMenu(item),
    ),
  );

  Future<void> _transferMenu(Transfer item) async {
    final store = _store!;
    final action = await actionSheet(context, item.name, [
      if (item.status == TransferStatus.running ||
          item.status == TransferStatus.waiting)
        SheetAction('pause', LucideIcons.pause, t('Mettre en pause', 'Pause')),
      if (item.status == TransferStatus.paused ||
          item.status == TransferStatus.failed)
        SheetAction(
          'resume',
          LucideIcons.play,
          item.status == TransferStatus.paused
              ? t('Reprendre', 'Resume')
              : t('Relancer', 'Retry'),
        ),
      if (item.kind == TransferKind.upload &&
          item.status == TransferStatus.failed &&
          [409, 412].contains(item.failureStatus))
        SheetAction(
          'rename',
          LucideIcons.pencil,
          t('Importer sous un autre nom', 'Upload under another name'),
        ),
      if (!item.finished)
        SheetAction(
          'cancel',
          LucideIcons.x,
          t('Annuler le transfert', 'Cancel transfer'),
          danger: true,
        ),
      if (item.status == TransferStatus.done &&
          item.kind == TransferKind.download)
        SheetAction(
          'save',
          LucideIcons.download,
          t('Enregistrer sur le téléphone', 'Save to device'),
        ),
    ]);
    if (!mounted) return;
    await _guard(() async {
      switch (action) {
        case 'pause':
          await store.setStatus(item, TransferStatus.paused);
        case 'resume':
          await store.setStatus(item, TransferStatus.waiting);
        case 'rename':
          final name = await _fileName(
            t('Importer sous un autre nom', 'Upload under another name'),
            initial: item.name,
          );
          if (name != null) await store.resolveUploadConflict(item, name);
        case 'cancel':
          await store.setStatus(item, TransferStatus.canceled);
        case 'save':
          await Phone.document(
            File(item.path),
            CloudFile(
              uri: item.uri,
              name: item.name,
              folder: false,
            ).contentType,
            'export',
          );
      }
    });
  }

  Widget _body() {
    final cloud = _cloud;
    final transfers = _tab == TabPage.transfers
        ? _transfers
        : const <Transfer>[];
    return RefreshIndicator(
      onRefresh: () async {
        if (_folder != null) {
          await _loadFolder(refresh: true);
        } else if (_tab == TabPage.favorites) {
          if (_favoriteFilter == 1) {
            await _store?.refreshOffline();
          } else {
            await _loadFavorites();
          }
        } else if (_tab == TabPage.files || _tab == TabPage.spaces) {
          await _activate();
        }
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 11),
              child: _toolbar(),
            ),
          ),
          if (_loading)
            const SliverToBoxAdapter(
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_error != null)
            SliverToBoxAdapter(
              child: EmptyNotice(
                _message(_error!),
                icon: LucideIcons.cloudOff,
                action: TextButton(
                  onPressed: _folder == null
                      ? _activate
                      : () => _loadFolder(refresh: true),
                  child: Text(t('Réessayer', 'Retry')),
                ),
              ),
            ),
          if (_folder != null || _tab == TabPage.favorites) ...[
            if (_tab == TabPage.favorites && _folder == null)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: ChipStrip(
                    [t('Tous', 'All'), t('Hors ligne', 'Offline')],
                    _favoriteFilter,
                    (index) => setState(() => _favoriteFilter = index),
                  ),
                ),
              ),
            ..._fileSlivers(),
          ] else if (_tab == TabPage.spaces)
            SliverToBoxAdapter(child: _spaceList())
          else if (_tab == TabPage.shares && cloud != null)
            SliverToBoxAdapter(
              child: SharesPanel(
                key: ValueKey(cloud.account.id),
                cloud: cloud,
                open: (file) => _open(file),
                errorText: _message,
              ),
            )
          else if (_tab == TabPage.transfers) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 9),
                child: ChipStrip(
                  [
                    t('Tous', 'All'),
                    t('En cours', 'In progress'),
                    t('Terminés', 'Completed'),
                  ],
                  _transferFilter,
                  (index) => setState(() => _transferFilter = index),
                ),
              ),
            ),
            if (transfers.isEmpty)
              SliverToBoxAdapter(
                child: EmptyNotice(
                  t('Aucun transfert', 'No transfers'),
                  icon: LucideIcons.arrowDownUp,
                ),
              ),
            SliverList.builder(
              itemCount: transfers.length,
              itemBuilder: (context, index) =>
                  Panel(child: _transferRow(transfers[index])),
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 120)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = _account;
    if (account == null) {
      return _SignInPage(
        sessions: widget.sessions,
        errorText: _message,
        onSignedIn: (account) => _guard(() async {
          await _useSignedInAccount(account);
          if (mounted) await _checkIncoming();
        }),
      );
    }
    final p = Palette.of(context);
    return PopScope(
      canPop: !_selection && !_inside,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        bottomNavigationBar: _nav(),
        floatingActionButton: _store == null || _selection
            ? null
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    button: true,
                    child: FloatingActionButton(
                      heroTag: 'search',
                      tooltip: t('Rechercher', 'Search'),
                      onPressed: _search,
                      shape: CircleBorder(side: BorderSide(color: p.line)),
                      backgroundColor: p.surface,
                      foregroundColor: p.accent,
                      elevation: 2,
                      child: const Icon(LucideIcons.search, size: 23),
                    ),
                  ),
                  if (_canAdd) ...[
                    const SizedBox(height: 9),
                    FloatingActionButton(
                      heroTag: 'add',
                      tooltip: t('Ajouter', 'Add'),
                      onPressed: _add,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(17),
                      ),
                      backgroundColor: p.accent,
                      foregroundColor: p.onAccent,
                      elevation: 2,
                      child: const Icon(LucideIcons.plus),
                    ),
                  ],
                ],
              ),
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 19),
                child: Column(
                  children: [
                    SizedBox(
                      height: 62,
                      child: Row(
                        children: [
                          const Wordmark(),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Text(
                              account.server.host,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: p.muted, fontSize: 12),
                            ),
                          ),
                          _avatarButton(),
                        ],
                      ),
                    ),
                    Expanded(child: _body()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
