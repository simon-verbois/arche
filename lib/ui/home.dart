import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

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
  int _revision = 0, _favoriteFilter = 0, _shareFilter = 0, _transferFilter = 0;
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
  bool get _canAdd => _folder != null && _listing?.folder.allows('K') == true;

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
      _favoriteFilter = 0;
      _shareFilter = 0;
      _transferFilter = 0;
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
      ? t('Fichiers', 'Files')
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
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          margin: const EdgeInsets.fromLTRB(18, 0, 18, 13),
          duration: const Duration(milliseconds: 2600),
        ),
      );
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
        tooltip: t('Comptes', 'Accounts'),
        onPressed: _accounts,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints.tightFor(width: 39, height: 39),
        icon: Stack(
          clipBehavior: Clip.none,
          children: [
            CircleAvatar(
              radius: 19.5,
              backgroundColor: const Color(0xffc9e6d5),
              foregroundColor: const Color(0xff16543d),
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
    return ClipRect(
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: p.surface.withValues(alpha: .92),
            border: Border(
              top: BorderSide(color: p.line.withValues(alpha: .75)),
            ),
          ),
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 76,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (final tab in TabPage.values.where(
                          (tab) => tab != TabPage.spaces || _spacesTab,
                        ))
                          Expanded(child: _navButton(tab)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _navButton(TabPage tab) {
    final p = Palette.of(context);
    final active = _tab == tab;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    return Semantics(
      selected: active,
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => unawaited(_switch(tab)),
          borderRadius: BorderRadius.circular(14),
          hoverColor: Colors.transparent,
          child: SizedBox(
            height: 54,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedOpacity(
                    duration: duration,
                    opacity: active ? 1 : 0,
                    child: AnimatedSlide(
                      duration: duration,
                      offset: active ? Offset.zero : const Offset(0, .66),
                      child: AnimatedContainer(
                        duration: duration,
                        width: 18,
                        height: 3,
                        decoration: BoxDecoration(
                          color: active ? p.accent : Colors.transparent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  TweenAnimationBuilder<Color?>(
                    duration: duration,
                    tween: ColorTween(end: active ? p.accent : p.muted),
                    builder: (context, color, _) =>
                        Icon(_tabIcon(tab), size: 20, color: color),
                  ),
                  const SizedBox(height: 4),
                  AnimatedDefaultTextStyle(
                    duration: duration,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 11,
                      height: 1,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      color: active ? p.accent : p.muted,
                    ),
                    child: Text(
                      _tabName(tab),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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

  Widget _toolbar() {
    final p = Palette.of(context);
    Widget? controls;
    if ((_tab == TabPage.files || _tab == TabPage.spaces) && _folder != null) {
      controls = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_selection) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 16),
              child: Text(
                '${_selected.length}',
                textAlign: TextAlign.right,
                style: TextStyle(color: p.muted, fontSize: 12),
              ),
            ),
            const SizedBox(width: 5),
          ],
          ToolGroup(
            children: [
              FoliraIconButton(
                icon: LucideIcons.squareCheckBig,
                tooltip: t('Sélectionner', 'Select'),
                active: _selection,
                width: 32,
                height: 32,
                iconSize: 18,
                onPressed: () => setState(() {
                  _selection = !_selection;
                  _selected.clear();
                }),
              ),
              FoliraIconButton(
                icon: LucideIcons.listFilter,
                tooltip: t('Trier', 'Sort'),
                width: 32,
                height: 32,
                iconSize: 18,
                onPressed: _sort,
              ),
              FoliraIconButton(
                icon: _grid ? LucideIcons.list : LucideIcons.layoutGrid,
                tooltip: _grid
                    ? t('Passer en liste', 'Switch to list')
                    : t('Passer en grille', 'Switch to grid'),
                width: 32,
                height: 32,
                iconSize: 18,
                onPressed: () => _prefs.put('layout', _grid ? 'list' : 'grid'),
              ),
            ],
          ),
        ],
      );
    } else if (_tab == TabPage.shares) {
      controls = PageFilters(
        [
          t('Tous', 'All'),
          t('Reçus', 'Received'),
          t('Envoyés', 'Sent'),
          t('Liens', 'Links'),
        ],
        _shareFilter,
        (index) => setState(() => _shareFilter = index),
      );
    } else if (_tab == TabPage.favorites && _folder == null) {
      controls = PageFilters(
        [t('Tous', 'All'), t('Hors ligne', 'Offline')],
        _favoriteFilter,
        (index) => setState(() => _favoriteFilter = index),
      );
    } else if (_tab == TabPage.transfers) {
      controls = PageFilters(
        [
          t('Tous', 'All'),
          t('En cours', 'In progress'),
          t('Terminés', 'Completed'),
        ],
        _transferFilter,
        (index) => setState(() => _transferFilter = index),
      );
    }
    return PageHead(_title(), controls: controls);
  }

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
    final more = FoliraIconButton(
      tooltip: t('Actions pour ${file.name}', 'Actions for ${file.name}'),
      onPressed: menu ?? () => _fileMenu(file),
      icon: LucideIcons.ellipsisVertical,
      width: 32,
      height: 34,
      iconSize: 19,
      radius: 9,
    );
    final icon = TypeIcon(file, image: image, expand: grid);
    return Material(
      color: p.surface,
      child: InkWell(
        onTap: open ?? () => _selection ? _toggleSelected(file) : _open(file),
        onLongPress:
            menu ?? () => _selection ? _toggleSelected(file) : _fileMenu(file),
        hoverColor: p.soft,
        child: Padding(
          padding: grid
              ? const EdgeInsets.all(13)
              : const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
          child: grid
              ? Stack(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        icon,
                        const SizedBox(height: 8),
                        Padding(
                          padding: EdgeInsets.only(
                            right: !_selection || search ? 35 : 0,
                          ),
                          child: content,
                        ),
                      ],
                    ),
                    if (_selection && !search)
                      Positioned(
                        top: 5,
                        left: 5,
                        child: SelectionCheck(selected),
                      ),
                    if (!_selection || search)
                      Positioned(right: -5, bottom: -1, child: more),
                  ],
                )
              : ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 43),
                  child: Row(
                    children: [
                      if (_selection && !search) ...[
                        SelectionCheck(selected),
                        const SizedBox(width: 12),
                      ],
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
            padding: const EdgeInsets.only(top: 5, bottom: 12),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                children: [
                  for (var index = 0; index < _stack.length; index++) ...[
                    if (index > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 7),
                        child: Icon(
                          LucideIcons.chevronRight,
                          size: 13,
                          color: p.muted,
                        ),
                      ),
                    _crumb(index),
                  ],
                ],
              ),
            ),
          ),
        ),
      if (readme != null && !_selection && _store != null)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 17),
            child: ReadmeCard(
              key: ValueKey(readme.key),
              file: readme,
              storage: _store!,
              open: () => _open(readme),
              openLink: (file) => _open(file),
            ),
          ),
        ),
      if (_selection && _selected.isNotEmpty)
        SliverToBoxAdapter(child: _bulkChips()),
      if (files.isEmpty && !_loading && _error == null)
        SliverToBoxAdapter(
          child: EmptyNotice(
            t('Aucun fichier à afficher.', 'No files to display.'),
            icon: LucideIcons.folder,
          ),
        ),
      if (files.isNotEmpty && _grid)
        SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisExtent: 136,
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
            final side = BorderSide(color: p.line);
            return Container(
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(first ? 15 : 0),
                  bottom: Radius.circular(last ? 15 : 0),
                ),
                color: p.surface,
                border: Border(
                  top: first ? side : BorderSide.none,
                  bottom: side,
                  left: side,
                  right: side,
                ),
              ),
              child: _entry(files[index], grid: false),
            );
          },
        ),
      if (_tab != TabPage.favorites &&
          !_loading &&
          (_error == null || files.isNotEmpty))
        SliverToBoxAdapter(
          child: _count(
            t('${files.length} élément(s)', '${files.length} item(s)'),
          ),
        ),
    ];
  }

  Widget _crumb(int index) {
    final p = Palette.of(context);
    final last = index == _stack.length - 1;
    final label = _stack[index].$2.isEmpty
        ? t('Mes fichiers', 'My files')
        : _stack[index].$2;
    final text = Text(
      label,
      style: TextStyle(fontSize: 12, color: last ? p.muted : p.accent),
    );
    if (last) return text;
    return InkWell(
      onTap: () {
        final from = index + 1;
        setState(() => _stack.removeRange(from, _stack.length));
        unawaited(_loadFolder());
      },
      child: text,
    );
  }

  Widget _bulkChips() {
    final p = Palette.of(context);
    Widget chip(IconData icon, String label, String action) => Padding(
      padding: const EdgeInsets.only(right: 7),
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: p.line),
          borderRadius: BorderRadius.circular(999),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => unawaited(_bulk(action)),
          child: SizedBox(
            height: 36,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 21, color: p.ink),
                  const SizedBox(width: 5),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 17),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            chip(LucideIcons.download, t('Exporter', 'Export'), 'export'),
            chip(LucideIcons.share2, t('Partager', 'Share'), 'share'),
            chip(LucideIcons.trash2, t('Supprimer', 'Delete'), 'delete'),
          ],
        ),
      ),
    );
  }

  Widget _count(String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 3),
    child: Text(
      label,
      style: TextStyle(color: Palette.of(context).muted, fontSize: 12),
    ),
  );

  Widget _spaceIcon(Space space) {
    final icon = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: Palette.of(context).soft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        LucideIcons.users,
        color: Palette.of(context).accent,
        size: 20,
      ),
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
              for (var index = 0; index < _projects.length; index++)
                _spaceRow(_projects[index], index < _projects.length - 1),
            ],
          ),
        ),
      _count(amount(context, _projects.length, 'espace', 'space')),
    ],
  );

  Widget _spaceRow(Space space, bool divider) {
    final p = Palette.of(context);
    return Container(
      decoration: BoxDecoration(
        border: divider ? Border(bottom: BorderSide(color: p.line)) : null,
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        leading: _spaceIcon(space),
        title: Text(
          space.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        subtitle: space.description.isEmpty
            ? null
            : Text(
                space.description,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.muted, fontSize: 11.5),
              ),
        trailing: Icon(LucideIcons.chevronRight, size: 21, color: p.muted),
        onTap: () => space.disabled ? _spaceMenu(space) : _selectSpace(space),
        onLongPress: () => _spaceMenu(space),
      ),
    );
  }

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

  Widget _transferRow(Transfer item) {
    final p = Palette.of(context);
    final progress =
        item.progress ?? (item.status == TransferStatus.done ? 1.0 : 0.0);
    return InkWell(
      onTap: () => _transferMenu(item),
      child: Container(
        constraints: const BoxConstraints(minHeight: 65),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: p.soft,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                item.kind == TransferKind.upload
                    ? LucideIcons.upload
                    : LucideIcons.download,
                size: 20,
                color: p.accent,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    [
                      _transferStatus(item.status),
                      if (item.speed > 0)
                        '${units(context, item.speed.round())}/s',
                      if (item.status == TransferStatus.failed &&
                          item.error != null)
                        _message(item.error!),
                      if (item.status == TransferStatus.failed &&
                          item.error == null &&
                          [409, 412].contains(item.failureStatus))
                        t(
                          'Conflit de version ou de nom',
                          'Version or name conflict',
                        ),
                      if (item.status == TransferStatus.waiting &&
                          item.retryAt != null)
                        t('Nouvelle tentative prévue', 'Retry scheduled'),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.muted, fontSize: 11.5),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 9, bottom: 3),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(9),
                      child: LinearProgressIndicator(
                        value:
                            item.status == TransferStatus.running &&
                                item.progress == null
                            ? null
                            : progress,
                        minHeight: 5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text(
              '${(progress * 100).round()}%',
              style: TextStyle(color: p.muted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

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
    final p = Palette.of(context);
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
              padding: const EdgeInsets.only(bottom: 12),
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
                filter: _shareFilter,
              ),
            )
          else if (_tab == TabPage.transfers) ...[
            if (transfers.isEmpty)
              SliverToBoxAdapter(
                child: Panel(
                  child: EmptyNotice(t('Aucun transfert.', 'No transfers.')),
                ),
              )
            else
              SliverToBoxAdapter(
                child: Panel(
                  child: Column(
                    children: [
                      for (var index = 0; index < transfers.length; index++)
                        Container(
                          decoration: BoxDecoration(
                            border: index < transfers.length - 1
                                ? Border(bottom: BorderSide(color: p.line))
                                : null,
                          ),
                          child: _transferRow(transfers[index]),
                        ),
                    ],
                  ),
                ),
              ),
            if (_store?.transfers.any((item) => item.finished) == true)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton(
                    style: sheetSecondaryStyle(context),
                    onPressed: () => _guard(() => _store!.clearCompleted()),
                    child: Text(
                      t(
                        'Effacer les transferts terminés',
                        'Clear completed transfers',
                      ),
                    ),
                  ),
                ),
              ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 160)),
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
        extendBody: true,
        bottomNavigationBar: _nav(),
        floatingActionButton:
            _store == null || (_tab != TabPage.files && _tab != TabPage.spaces)
            ? null
            : Padding(
                padding: const EdgeInsets.only(right: 4),
                child: Transform.translate(
                  offset: const Offset(0, 3),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Tooltip(
                        message: t('Rechercher', 'Search'),
                        child: Material(
                          color: p.surface,
                          elevation: 2,
                          shadowColor: const Color(0x1817231f),
                          shape: CircleBorder(side: BorderSide(color: p.line)),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: _search,
                            customBorder: const CircleBorder(),
                            child: SizedBox(
                              width: 48,
                              height: 48,
                              child: Icon(
                                LucideIcons.search,
                                size: 22,
                                color: p.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_canAdd) ...[
                        const SizedBox(height: 12),
                        Tooltip(
                          message: t('Ajouter', 'Add'),
                          child: Material(
                            color: p.accent,
                            elevation: 4,
                            shadowColor: const Color(0x1517231f),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(17),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: _add,
                              child: SizedBox(
                                width: 53,
                                height: 53,
                                child: Icon(
                                  LucideIcons.plus,
                                  size: 25,
                                  color: p.onAccent,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
        body: SafeArea(
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 19),
                child: Column(
                  children: [
                    SizedBox(
                      height: 71,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 20, bottom: 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Row(
                                children: [
                                  if ((_tab == TabPage.files ||
                                          _tab == TabPage.spaces) &&
                                      _inside) ...[
                                    Transform.translate(
                                      offset: const Offset(-8, 0),
                                      child: FoliraIconButton(
                                        icon: LucideIcons.arrowLeft,
                                        tooltip: t('Retour', 'Back'),
                                        iconSize: 24,
                                        onPressed: _back,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                  ],
                                  const Wordmark(),
                                ],
                              ),
                            ),
                            _avatarButton(),
                          ],
                        ),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: _body(),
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
}
