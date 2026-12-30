import 'dart:async';
import 'dart:math' as math;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:collection/collection.dart' show compareNatural;
import 'package:dio/dio.dart';
import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../cloud/collab.dart';
import '../cloud/documents.dart' show DocumentsService;
import '../cloud/opencloud.dart';
import '../cloud/recovery.dart';
import '../cloud/session.dart';
import '../cloud/storage.dart';
import '../platform.dart';
import "audio.dart";
import 'updates.dart';
import 'preferences.dart';
import 'preview_cache.dart';
import 'reader.dart';
import 'collab_pages.dart';
import 'illustrations.dart';
import 'image_embed.dart';
import 'nav_bar.dart';
import 'sharing.dart';
import 'style.dart';
import 'text_editor.dart';
import 'toast.dart';

part 'file_actions.dart';
part 'account_actions.dart';

enum TabPage { files, spaces, shares, favorites, transfers }

List<CloudFile> _orderFiles(
  Iterable<CloudFile> values,
  String order,
  bool descending,
) {
  final minus = descending ? -1 : 1;
  // Lowercase names and extensions are derived once per file, not once per
  // comparison.
  final entries = [
    for (final file in values)
      (
        file: file,
        lower: file.name.toLowerCase(),
        extension: order == 'type' ? file.extension : '',
      ),
  ];
  entries.sort((a, b) {
    if (a.file.folder != b.file.folder) return a.file.folder ? -1 : 1;
    final sorted = switch (order) {
      'size' => (a.file.size ?? 0).compareTo(b.file.size ?? 0),
      'date' => (a.file.modified?.millisecondsSinceEpoch ?? 0).compareTo(
        b.file.modified?.millisecondsSinceEpoch ?? 0,
      ),
      'type' => a.extension.compareTo(b.extension),
      _ => 0,
    };
    if (sorted != 0) return minus * sorted;
    final named = compareNatural(a.lower, b.lower);
    // Ties keep the names in alphabetical order, whatever the direction.
    final tie = named != 0 ? named : a.file.name.compareTo(b.file.name);
    return order == 'name' ? minus * tie : tie;
  });
  return [for (final entry in entries) entry.file];
}

class Home extends StatefulWidget {
  const Home(this.sessions, this.preferences, {super.key, this.updates});
  final Sessions sessions;
  final Preferences preferences;
  final UpdateController? updates;
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  late final _updates = widget.updates ?? UpdateController();
  final _loadingStores = <String, Future<AccountStorage>>{};
  Future<void> _activation = Future<void>.value();
  bool _storesRestored = false;
  (bool, bool, bool)? _recoverySchedule;
  final _stores = <String, AccountStorage>{};
  final _stack = <(Uri, String)>[];
  final _selected = <String>{};
  final _preview = PreviewCache();
  final _scroll = ScrollController();
  late final _viewportSlide =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 310),
        value: 1,
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed) setState(_clearViewportSlide);
      });
  final _viewportBoundary = GlobalKey();
  final _barsBoundary = GlobalKey();
  ui.Image? _previousViewport, _previousBars;

  /// A change of tab takes the title and its tabs along; a folder only the list.
  bool _barsSlide = false;

  /// The tabs under the title tuck away while a list is scrolled down.
  bool _toolbarAway = false;
  double _toolbarTravel = 0;
  double _viewportSlideDirection = 1;
  final _finishedUploads = <String>{};
  final _notices = TransferNotices();
  List<Space> _spaces = [], _projects = [];
  Space? _personal;
  Set<String> _permissions = {};

  // Live events from the server and the unread notifications they announce.
  StreamSubscription<ServerEvent>? _events;
  Timer? _liveTimer;
  final _unread = ValueNotifier<int>(0);

  /// Rebuilds after state held outside the widget changed.
  void _touch() => setState(() {});

  // Bumped when the server reports a change to a share.
  final _sharesChanged = ValueNotifier<int>(0);
  Json _capabilities = {};

  /// People without an account can be invited by e-mail.
  bool get _guestInvites =>
      asJson(_capabilities['files_sharing'])['guest_links'] != null &&
      asJson(
            asJson(_capabilities['files_sharing'])['guest_links'],
          )['enabled'] ==
          true &&
      _permissions.contains('Shares.GuestMailWrite.all');
  TabPage _tab = TabPage.files;
  (Uri, FolderListing)? _displayedFolder;
  AccountStorage? _store;
  Space? _space;
  String _serviceShown = '';
  bool _pickingPhotos = false;
  Future<void>? _photoRecovery;
  bool _loading = false, _online = false, _selection = false;
  int _revision = 0, _favoriteFilter = 0, _shareFilter = 0, _transferFilter = 0;
  int _transferLimit = 50;
  Object? _error;
  Future<Uint8List>? _avatar;

  String t(String fr, String en) => tr(context, fr, en);
  String _withName(String fr, String en, String name) =>
      t(fr, en).replaceFirst('{name}', name);

  Account? get _account => widget.sessions.current;
  OpenCloud? get _cloud => _store?.cloud;
  Preferences get _prefs => widget.preferences;
  bool get _createSpaces =>
      _permissions.contains('Drives.Create.all') &&
      asJson(_capabilities['spaces'])['projects'] != false;
  bool get _spacesTab =>
      _prefs.enabled('spaces', fallback: true) && _projects.isNotEmpty;
  TabPage get _homeTab => switch (_prefs.value('homeTab', 'files')) {
    'spaces' when _spacesTab => TabPage.spaces,
    'shares' => TabPage.shares,
    'favorites' => TabPage.favorites,
    _ => TabPage.files,
  };
  bool get _grid => _prefs.value('layout', 'list') == 'grid';
  Uri? get _folder => _stack.lastOrNull?.$1;
  FolderListing? get _listing =>
      _displayedFolder?.$1 == _folder ? _displayedFolder?.$2 : null;
  List<CloudFile> get _files => _listing?.files ?? const [];
  bool get _inside =>
      _stack.length > 1 ||
      (_stack.isNotEmpty && _tab == TabPage.favorites) ||
      (_tab == TabPage.spaces && _space != null && _projects.length > 1);
  bool get _canAdd => _listing?.folder.allows('K') == true;

  /// The "Available offline" page of the menu: the favorites tab filtered on
  /// what is stored on the phone, without the bottom bar.
  bool get _offlineView => _tab == TabPage.favorites && _favoriteFilter == 1;
  final _scaffold = GlobalKey<ScaffoldState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prefs.addListener(_preferenceChanged);
    _updates.addListener(_updateNotice);
    if (Platform.isAndroid) {
      Phone.channel.setMethodCallHandler((call) async {
        if (call.method == 'shareReady') await _checkIncoming();
        if (call.method == 'updateTapped') await _openUpdateFromNotice();
      });
    }
    final activation = _activate();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await activation;
      if (!mounted) return;
      unawaited(_restoreOtherStores());
      if (Platform.isAndroid) await _guard(_recoverPhotos);
      await _checkIncoming();
      final tapped =
          Platform.isAndroid &&
          await Phone.channel
                  .invokeMethod<bool>('takeUpdateTap')
                  .catchError((Object _) => false) ==
              true;
      if (tapped) {
        await _openUpdateFromNotice();
      } else {
        await _checkUpdate();
      }
    });
  }

  static const _updateNoticeId = 690000;
  UpdateStage _updateStage = UpdateStage.idle;
  int _updatePercent = -2;

  /// Mirrors the update download in a notification, so it can be followed, and
  /// found again, with Arche in the background. While downloading, the
  /// notification is the one of the foreground service (see [_syncService]):
  /// a second one would only repeat it. When the download ends, a notification
  /// of its own (channel "Updates") says what happened. Progress moves in steps
  /// of 5 % to spare the notification.
  void _updateNotice() {
    if (!Platform.isAndroid) return;
    final stage = _updates.stage;
    final before = _updateStage;
    _updateStage = stage;
    if (stage == UpdateStage.downloading && before != stage) {
      _updatePercent = -2;
    }
    _syncService();
    final release = _updates.release;
    if (release == null) return;
    final name = 'Arche ${release.version}';
    void post(String status, {int? progress, bool terminal = false}) =>
        unawaited(
          Phone.notifyDownload(
            id: _updateNoticeId,
            name: name,
            status: status,
            progress: progress,
            terminal: terminal,
            channel: 'updates',
          ).catchError((Object _) {}),
        );
    if (stage == UpdateStage.downloading) {
      final progress = _updates.progress;
      final percent = progress == null ? -1 : (progress * 100).floor() ~/ 5 * 5;
      if (before != UpdateStage.downloading) {
        unawaited(Phone.requestNotifications().catchError((Object _) {}));
      }
      if (percent == _updatePercent) return;
      _updatePercent = percent;
      _syncService();
    } else if (before == UpdateStage.downloading) {
      if (_updates.downloaded) {
        // In the foreground the installer is already on screen.
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          unawaited(
            Phone.cancelNotification(_updateNoticeId).catchError((Object _) {}),
          );
        } else {
          post(
            t(
              'Mise à jour téléchargée, touchez pour l’installer',
              'Update downloaded, tap to install it',
            ),
            progress: 100,
            terminal: true,
          );
        }
      } else if (stage == UpdateStage.failed) {
        post(t('Échec du téléchargement', 'Download failed'), terminal: true);
      } else {
        unawaited(
          Phone.cancelNotification(_updateNoticeId).catchError((Object _) {}),
        );
      }
    }
  }

  /// The "downloaded" notification was tapped: show the update window and start
  /// the installer right away. After a restart nothing is in memory, so the
  /// release is looked up again; its file is still there and is only checked.
  Future<void> _openUpdateFromNotice() async {
    if (!mounted) return;
    if (_updates.release == null) await _updates.check(quiet: true);
    if (!mounted || _updates.release == null) return;
    final shown = showUpdateDialog(context, _updates);
    if (_updates.stage != UpdateStage.downloading) {
      unawaited(_updates.install());
    }
    await shown;
  }

  /// At launch: look for a newer release, and offer it the first time only.
  Future<void> _checkUpdate() async {
    if (!_updates.supported || !_prefs.enabled('updateCheck', fallback: true)) {
      return;
    }
    final release = await _updates.check(quiet: true);
    if (release == null || !mounted) return;
    if (_prefs.value('updatePrompted', '') == release.version) return;
    await _prefs.put('updatePrompted', release.version);
    if (mounted) await showUpdatePrompt(context, _updates);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _prefs.removeListener(_preferenceChanged);
    _updates.removeListener(_updateNotice);
    _scroll.dispose();
    _clearViewportSlide();
    _viewportSlide.dispose();
    _stopEvents();
    _unread.dispose();
    _sharesChanged.dispose();
    if (widget.updates == null) _updates.dispose();
    if (Platform.isAndroid) Phone.channel.setMethodCallHandler(null);
    for (final storage in _stores.values) {
      _stopListeningToStore(storage);
      unawaited(storage.close());
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The live connection only runs while the app is on screen.
    if (state == AppLifecycleState.paused) _stopEvents();
    if (state != AppLifecycleState.resumed) return;
    if (_events == null && _store != null) _listenToEvents(_store!.cloud);
    unawaited(_checkIncoming());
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
        store.stateChanges.addListener(_storageChanged);
        store.addListener(_updateTransferNotices);
        return _stores[account.id] = store;
      } finally {
        _loadingStores.remove(account.id);
      }
    });
  }

  void _stopListeningToStore(AccountStorage store) {
    store.stateChanges.removeListener(_storageChanged);
    store.removeListener(_updateTransferNotices);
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
    _updateTransferNotices();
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
            (item.kind == TransferKind.upload ||
                item.kind == TransferKind.extract) &&
            item.status == TransferStatus.done,
      )) {
        if (!_finishedUploads.add(item.id) || folder == null) continue;
        refresh |= _belongsToFolder(item, folder);
      }
      if (refresh) {
        scheduleMicrotask(() {
          if (mounted && identical(storage, _store) && _folder == folder) {
            unawaited(_loadFolder(refresh: true));
          }
        });
      }
    }
    _syncService();
    setState(() {});
  }

  /// Keeps the process alive (a foreground service) while files are being
  /// transferred or an update is downloading.
  void _syncService() {
    if (!Platform.isAndroid) return;
    final updating = _updates.stage == UpdateStage.downloading;
    final active =
        updating ||
        _stores.values.any(
          (store) => store.transfers.any(
            (item) => item.status == TransferStatus.running,
          ),
        );
    final shown = !active
        ? ''
        : updating
        ? 'update $_updatePercent'
        : 'tasks';
    if (_serviceShown == shown) return;
    _serviceShown = shown;
    final release = _updates.release;
    unawaited(
      Phone.channel
          .invokeMethod<void>('transferService', {
            if (updating && release != null) ...{
              'title': 'Arche ${release.version}',
              'progress': _updatePercent < 0 ? -1 : _updatePercent,
              'update': true,
            },
            'label': !active
                ? null
                : updating
                ? t(
                    'Téléchargement de la mise à jour',
                    'Downloading the update',
                  )
                : t('Tâches en cours', 'Tasks in progress'),
          })
          .catchError((Object _) {
            _serviceShown = '';
          }),
    );
  }

  void _updateTransferNotices() {
    if (!mounted || !Platform.isAndroid || !_prefs.enabled('notifications')) {
      return;
    }
    _notices.update(
      _stores.values.expand((store) => store.transfers),
      Phone.channel,
      _transferStatus,
    );
  }

  Future<void> _activate() => _activation = _activateNow();

  Future<void> _activateNow() async {
    final account = _account;
    final revision = ++_revision;
    setState(() {
      _store = null;
      _avatar = null;
      _spaces = [];
      _projects = [];
      _personal = null;
      _space = null;
      _capabilities = {};
      _permissions = {};
      _unread.value = 0;
      _displayedFolder = null;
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
    _stopEvents();
    if (account == null) return;
    try {
      final store = await _getStore(account);
      if (!mounted || revision != _revision) return;
      _store = store;
      _listenToEvents(store.cloud);
      unawaited(store.syncEdits().catchError((Object _) {}));
      unawaited(_loadAvatar(store));
      unawaited(
        Future.wait([store.cloud.capabilities(), store.cloud.userPermissions()])
            .then((values) {
              if (!mounted || !identical(store, _store)) return;
              setState(() {
                _capabilities = values[0] as Json;
                _permissions = values[1] as Set<String>;
              });
            }, onError: (Object _) {}),
      );
      final restoring = _showCachedHome(store, revision);
      final drives = await store.cloud.spaces().whenComplete(() => restoring);
      if (!mounted || revision != _revision) return;
      setState(() {
        _setSpaces(drives);
        _online = true;
      });
      unawaited(store.rememberSpaces(drives).catchError((Object _) {}));
      if (_folder == null) throw StateError('OpenCloud drive');
      final root = _folder!;
      final listing = await _loadFolder();
      if (mounted && identical(store, _store) && _tab == TabPage.files) {
        // Open on the tab chosen in Settings, unless the user already left
        // the files while they were loading.
        final home = _homeTab;
        if (home != TabPage.files) unawaited(_switch(home));
      }
      if (mounted && identical(store, _store)) {
        // Index every folder in the background so browsing works offline.
        unawaited(
          store
              .index([
                for (final space in drives)
                  if (space.type == 'personal' ||
                      (space.type == 'project' && !space.disabled))
                    space.root,
              ], initial: listing == null ? null : (root, listing))
              .catchError((Object _) {}),
        );
      }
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

  void _setSpaces(List<Space> spaces) {
    _spaces = spaces;
    _personal = spaces.where((space) => space.type == 'personal').firstOrNull;
    _projects = spaces.where((space) => space.type == 'project').toList();
    _stack.clear();
    if (_personal case final personal?) _stack.add((personal.root, ''));
  }

  Future<void> _showCachedHome(AccountStorage store, int revision) async {
    final spaces = await store.cachedSpaces().catchError((Object _) => null);
    if (spaces == null || !mounted || revision != _revision) return;
    final root = spaces.where((space) => space.type == 'personal').firstOrNull;
    final cached = root == null ? null : await _readCached(store, root.root);
    if (!mounted || revision != _revision) return;
    setState(() {
      _setSpaces(spaces);
      if (root != null && cached != null) {
        _displayedFolder = (root.root, cached);
      }
    });
  }

  Future<FolderListing?> _readCached(AccountStorage store, Uri folder) =>
      store.cached(folder).catchError((Object _) => null);

  /// Shows the stored profile photo at once, then refreshes it from the server.
  Future<void> _loadAvatar(AccountStorage store) async {
    bool current() => mounted && identical(store, _store);
    Uint8List? shown;
    try {
      shown = await store.cachedAvatar();
    } catch (_) {}
    if (!current()) return;
    if (shown != null) {
      setState(() {
        _avatar = SynchronousFuture(shown!);
      });
    }
    try {
      final fresh = await store.cloud.bytes(
        store.cloud.url('/graph/v1.0/me/photo/\$value'),
        limit: 1024 * 1024,
      );
      if (!current() || listEquals(shown, fresh)) return;
      setState(() {
        _avatar = SynchronousFuture(fresh);
      });
      await store.rememberAvatar(fresh);
    } on DioException catch (error) {
      // No photo any more: forget the stored one. Other failures keep it.
      if (error.response?.statusCode == 404 && current()) {
        setState(() => _avatar = null);
        await store.rememberAvatar(null).catchError((Object _) {});
      }
    } catch (_) {}
  }

  Future<FolderListing?> _loadFolder({bool refresh = false}) async {
    final store = _store;
    final folder = _folder;
    if (store == null || folder == null) return null;
    final revision = ++_revision;
    if (_displayedFolder?.$1 != folder && _scroll.hasClients) {
      _scroll.jumpTo(0);
    }

    final seen = _listing ?? store.recent(folder);
    setState(() {
      _loading = true;
      _displayedFolder = seen == null ? null : (folder, seen);
      _error = null;
    });
    if (seen == null) {
      final stored = await _readCached(store, folder);
      if (!mounted || revision != _revision) return null;
      if (stored != null) {
        setState(() => _displayedFolder = (folder, stored));
      }
    }
    try {
      final listing = await store.list(folder);
      if (!mounted || revision != _revision) return null;
      setState(() {
        _displayedFolder = (folder, listing);
        _online = true;
        _loading = false;
      });
      unawaited(store.syncOffline(listing.files).catchError((Object _) {}));
      return listing;
    } catch (error) {
      if (!mounted || revision != _revision) return null;
      setState(() {
        _loading = false;
        final status = error is DioException
            ? error.response?.statusCode
            : null;
        if (status == null || status == 401 || status >= 500) _online = false;
        if (_listing == null) _error = error;
      });
      if (refresh && _listing != null) _toast(_message(error));
      return null;
    }
  }

  Future<void> _switch(TabPage tab) async {
    if (tab == TabPage.files && _personal == null) {
      if (_tab != tab || !_loading) await _activate();
      return;
    }
    if (_store == null) return;
    if (tab != TabPage.transfers) _beforeTasks = null;
    if (tab != _tab && tab != TabPage.transfers && _tab != TabPage.transfers) {
      _startViewportSlide(back: tab.index < _tab.index, bars: true);
    } else {
      _viewportSlide.stop();
      _clearViewportSlide();
    }
    if (_scroll.hasClients) _scroll.jumpTo(0);
    ++_revision;
    setState(() {
      _toolbarAway = false;
      _toolbarTravel = 0;
      _tab = tab;
      _space = null;
      _stack.clear();
      _error = null;
      _loading = false;
      _selection = false;
      _selected.clear();
      _favoriteFilter = 0;
      // "Shared with me" first, as in the reference app.
      _shareFilter = tab == TabPage.shares ? 1 : 0;
      _transferFilter = 0;
      _transferLimit = 50;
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
    } else if (_tab == TabPage.transfers) {
      await _closeTasks();
    } else if (_stack.length > 1) {
      _startViewportSlide(back: true);
      setState(_stack.removeLast);
      await _loadFolder();
    } else if (_inside) {
      await _switch(_tab);
    } else if (_offlineView) {
      await _switch(TabPage.files);
    }
  }

  Future<void> _openFolder(Uri folder, String name) async {
    _startViewportSlide();
    setState(() => _stack.add((folder, name)));
    await _loadFolder();
  }

  void _startViewportSlide({bool back = false, bool bars = false}) {
    _viewportSlide.stop();
    _clearViewportSlide();
    if (MediaQuery.disableAnimationsOf(context)) return;

    // Keep the frame already painted by the outgoing page, including its
    // scroll position, while the incoming page loads on the live viewport.
    final ratio = math.min(MediaQuery.devicePixelRatioOf(context), 2.0);
    ui.Image? capture(GlobalKey key) {
      final boundary = key.currentContext?.findRenderObject();
      return boundary is RenderRepaintBoundary &&
              boundary.hasSize &&
              !boundary.size.isEmpty &&
              !boundary.debugNeedsPaint
          ? boundary.toImageSync(pixelRatio: ratio)
          : null;
    }

    _previousViewport = capture(_viewportBoundary);
    if (bars) _previousBars = capture(_barsBoundary);
    _barsSlide = bars;
    _viewportSlideDirection = back ? -1 : 1;
    _viewportSlide.forward(from: 0);
  }

  void _clearViewportSlide() {
    _previousViewport?.dispose();
    _previousViewport = null;
    _previousBars?.dispose();
    _previousBars = null;
  }

  Route<void> _animatedPage(WidgetBuilder builder, {bool slide = false}) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!reduceMotion && Theme.of(context).platform == TargetPlatform.iOS) {
      return MaterialPageRoute<void>(builder: builder);
    }
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 240);
    return PageRouteBuilder<void>(
      transitionDuration: duration,
      reverseTransitionDuration: duration,
      pageBuilder: (context, _, _) =>
          AmbientBackground(child: Builder(builder: builder)),
      transitionsBuilder: (context, animation, _, child) {
        final progress = animation.drive(CurveTween(curve: Curves.easeInOut));
        return slide
            ? SlideTransition(
                textDirection: Directionality.of(context),
                position: progress.drive(
                  Tween(begin: const Offset(1, 0), end: Offset.zero),
                ),
                child: child,
              )
            : FadeTransition(opacity: progress, child: child);
      },
    );
  }

  Future<void> _open(CloudFile file, {List<CloudFile>? siblings}) async {
    final store = _store;
    if (store == null) return;
    if (file.folder) {
      await _openFolder(file.uri, file.name);
      return;
    }
    if (!store.hasContent(file) && !await store.reachable) {
      _toast(
        t(
          'Ce fichier n’est pas disponible hors ligne.',
          'This file is not available offline.',
        ),
      );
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
      _animatedPage(
        slide: file.contentType.startsWith('image/'),
        (context) => ReaderPage(
          file: file,
          storage: store,
          preferences: _prefs,
          siblings: siblings ?? _visibleFiles(),
          share: (file) => _runFileAction(store, file, 'share'),
          open: (file) => _open(file),
          fileMenu: (context, file, actions, onFileChanged) => _fileMenu(
            context,
            file,
            readerActions: actions,
            onFileChanged: onFileChanged,
          ),
        ),
      ),
    );
  }

  String _tabName(TabPage tab) => switch (tab) {
    TabPage.files => t('Fichiers', 'Files'),
    TabPage.spaces => t('Espaces', 'Spaces'),
    TabPage.shares => t('Partagé', 'Shares'),
    TabPage.favorites => t('Favoris', 'Favorites'),
    TabPage.transfers => t('Tâches', 'Tasks'),
  };

  IconData _tabIcon(TabPage tab) => switch (tab) {
    TabPage.files => LucideIcons.folder,
    TabPage.spaces => LucideIcons.layers,
    TabPage.shares => LucideIcons.users,
    TabPage.favorites => LucideIcons.star,
    TabPage.transfers => LucideIcons.arrowDownUp,
  };

  /// The tab's name, or the name of the folder being browsed in it.
  String _title() {
    final folder = _stack.lastOrNull?.$2;
    final browsing =
        _tab == TabPage.files ||
        _tab == TabPage.spaces ||
        _tab == TabPage.favorites;
    return browsing && folder != null && folder.isNotEmpty
        ? folder
        : _offlineView
        ? t('Disponible hors ligne', 'Available offline')
        : _tab == TabPage.files
        ? t('Mes fichiers', 'My files')
        : _tabName(_tab);
  }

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
    if (error is DioException && error.response == null) {
      return t(
        'Hors ligne : ce contenu n’a pas encore été enregistré sur le téléphone.',
        'Offline: this content has not been saved on the phone yet.',
      );
    }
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
    if (mounted) showToast(message);
  }

  Future<void> _guard(Future<void> Function() work) async {
    try {
      await work();
    } catch (error) {
      if (mounted) _toast(_message(error));
    }
  }

  // A transfer progress update leaves the current folder and its ordering unchanged.
  (List<CloudFile>, String, bool, bool)? _visibleKey;
  List<CloudFile> _visibleMemo = const [];

  List<CloudFile> _visibleFiles() {
    // Favorites and offline pins can change in place. Folder listings are replaced wholesale.
    if (_tab == TabPage.favorites && _folder == null) {
      return _sortedVisibleFiles();
    }
    final key = (
      _files,
      _prefs.value('sort', 'date'),
      _prefs.enabled('descending', fallback: true),
      _prefs.enabled('hidden'),
    );
    if (key != _visibleKey) {
      _visibleMemo = _sortedVisibleFiles();
      _visibleKey = key;
    }
    return _visibleMemo;
  }

  List<CloudFile> _sortedVisibleFiles() {
    final store = _store;
    final values = _tab != TabPage.favorites || _folder != null
        ? _files
        : _favoriteFilter == 1
        ? store?.offline.values ?? const <CloudFile>[]
        : store?.favorites.values ?? const <CloudFile>[];
    return _orderFiles(
      visibleCloudFiles(values, _prefs.enabled('hidden')),
      _prefs.value('sort', 'date'),
      _prefs.enabled('descending', fallback: true),
    );
  }

  bool get _hasAdd => _folder != null && _browsingFiles && !_offlineView;

  static const _addGap = 16.0;

  /// The add button, floating above the right end of the tab bar.
  Widget _addButton() => Builder(
    builder: (anchor) => OverlayButton(
      tooltip: t('Ajouter', 'Add'),
      icon: LucideIcons.plus,
      size: kTabBarHeight,
      onPressed: _canAdd ? () => unawaited(_add(anchor)) : null,
    ),
  );

  Widget _nav() {
    final tabs = [
      for (final tab in TabPage.values)
        if (tab != TabPage.transfers && (tab != TabPage.spaces || _spacesTab))
          tab,
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: GlassTabBar(
          tabs: [for (final tab in tabs) NavTab(_tabIcon(tab), _tabName(tab))],
          selected: _offlineView ? -1 : tabs.indexOf(_tab),
          onSelected: (index) => unawaited(_switch(tabs[index])),
        ),
      ),
    );
  }

  Widget _drawerAvatar() {
    final p = Palette.of(context);
    final words = (_account?.name ?? '')
        .trim()
        .split(RegExp(r'\s+'))
        .where((name) => name.isNotEmpty);
    return Container(
      width: 40,
      height: 40,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.accent,
        borderRadius: BorderRadius.circular(8),
      ),
      alignment: Alignment.center,
      child: FutureBuilder<Uint8List>(
        future: _avatar,
        builder: (context, snapshot) {
          if (snapshot.hasData) {
            return Image.memory(
              snapshot.data!,
              width: 40,
              height: 40,
              cacheWidth: (40 * MediaQuery.devicePixelRatioOf(context)).round(),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            );
          }
          return Text(
            words.isEmpty ? '?' : words.first.characters.first.toUpperCase(),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w500,
            ),
          );
        },
      ),
    );
  }

  Widget _drawerItem(
    IconData icon,
    String label,
    VoidCallback onTap, {
    Widget? badge,
  }) {
    final p = Palette.of(context);
    return InkWell(
      onTap: () {
        Navigator.of(context).pop();
        onTap();
      },
      child: SizedBox(
        height: 49,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Icon(icon, size: 24, color: p.muted),
              const SizedBox(width: 17),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16),
                ),
              ),
              ?badge,
            ],
          ),
        ),
      ),
    );
  }

  Widget _drawerSection(String label) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
    child: Text(
      label,
      style: TextStyle(color: Palette.of(context).muted, fontSize: 14),
    ),
  );

  Widget _drawerRule() => Divider(
    height: 1,
    thickness: 1,
    color: Palette.of(context).line.withValues(alpha: .9),
  );

  Widget _storageMeter() {
    final p = Palette.of(context);
    final quota = _personal?.quota ?? const {};
    final used = (quota['used'] as num?)?.toInt();
    final total = (quota['total'] as num?)?.toInt();
    if (used == null) return const SizedBox.shrink();
    final limit = total != null && total > 0 ? total : null;
    final share = limit == null ? null : (used / limit).clamp(0.0, 1.0);
    // A nearly full quota turns the card's cloud and bar red.
    final color = share != null && share >= .9 ? p.danger : p.accent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _drawerRule(),
        _drawerSection(t('Espace de stockage', 'Storage')),
        Padding(
          padding: const EdgeInsets.fromLTRB(9, 6, 9, 12),
          child: Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: p.chip,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(LucideIcons.cloud, size: 24, color: color),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            units(context, used),
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w700,
                              height: 1.2,
                            ),
                          ),
                          Text(
                            (limit == null
                                    ? t('utilisé', 'used')
                                    : t(
                                        'utilisé sur {limit}',
                                        'used of {limit}',
                                      ))
                                .replaceAll(
                                  '{limit}',
                                  limit == null ? '' : units(context, limit),
                                ),
                            style: TextStyle(color: p.muted, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    if (share != null)
                      Text(
                        '${(share * 100).round()} %',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
                if (share != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: share,
                        minHeight: 8,
                        color: color,
                        backgroundColor: p.drawer,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _drawer() {
    final p = Palette.of(context);
    final width = math.min(MediaQuery.sizeOf(context).width * .855, 360.0);
    final account = _account;
    return Drawer(
      width: width,
      backgroundColor: p.drawer,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(9, 8, 9, 0),
              child: Material(
                color: p.chip,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    Navigator.of(context).pop();
                    unawaited(_accounts());
                  },
                  child: Semantics(
                    value: account == null
                        ? null
                        : (_online
                              ? t('Connecté', 'Connected')
                              : t('Hors connexion', 'Offline')),
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: Row(
                        children: [
                          _drawerAvatar(),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  account?.name ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                Text(
                                  account?.server.host ?? '',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: p.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                children: [
                  _drawerItem(
                    LucideIcons.hardDrive,
                    t('Mes fichiers', 'My files'),
                    () => unawaited(_switch(TabPage.files)),
                  ),
                  if (_cloud != null)
                    _drawerItem(
                      LucideIcons.trash2,
                      t('Corbeille', 'Trash'),
                      () => unawaited(_openTrash()),
                    ),
                  if (_cloud != null)
                    ValueListenableBuilder<int>(
                      valueListenable: _unread,
                      builder: (_, count, _) => _drawerItem(
                        LucideIcons.bell,
                        t('Notifications', 'Notifications'),
                        () => unawaited(_openNotifications()),
                        badge: count > 0
                            ? Badge(
                                label: Text('$count'),
                                backgroundColor: p.accent,
                              )
                            : null,
                      ),
                    ),
                  _drawerItem(
                    LucideIcons.arrowDownToLine,
                    t('Disponible hors ligne', 'Available offline'),
                    () => unawaited(_openOffline()),
                  ),
                  if (_store != null)
                    ListenableBuilder(
                      listenable: _store!,
                      builder: (_, _) => _drawerItem(
                        LucideIcons.arrowDownUp,
                        _tabName(TabPage.transfers),
                        _openTasks,
                        badge: _store?.hasActiveTransfers == true
                            ? Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(
                                  color: p.accent,
                                  shape: BoxShape.circle,
                                ),
                              )
                            : null,
                      ),
                    ),
                  const SizedBox(height: 8),
                  _drawerRule(),
                  _drawerSection(t('Plus', 'More')),
                  _drawerItem(
                    LucideIcons.settings,
                    t('Paramètres', 'Settings'),
                    () => unawaited(_settings()),
                  ),
                  _drawerItem(
                    LucideIcons.logOut,
                    t('Se déconnecter', 'Sign out'),
                    () => unawaited(_guard(_removeAccount)),
                  ),
                  const SizedBox(height: 8),
                  _storageMeter(),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: FutureBuilder<String>(
                future: _updates.currentVersion(),
                builder: (context, snapshot) => Text(
                  'Arche ${snapshot.data ?? ''}'.trim(),
                  style: const TextStyle(
                    color: Color(0xff6f7b91),
                    fontSize: 13,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openOffline() async {
    await _switch(TabPage.favorites);
    if (mounted) setState(() => _favoriteFilter = 1);
  }

  Future<void> _openTrash() async {
    final cloud = _cloud;
    if (cloud == null) return;
    await _guard(
      () => Navigator.push(
        context,
        _animatedPage(
          (_) => TrashPage(
            cloud: cloud,
            spaces: [_personal, ..._projects].whereType<Space>().toList(),
            errorText: _message,
          ),
        ),
      ),
    );
  }

  bool get _browsingFiles =>
      _tab == TabPage.files ||
      _tab == TabPage.spaces ||
      _tab == TabPage.favorites;

  Widget _header() {
    final p = Palette.of(context);
    final visible = _selection ? _visibleFiles() : const <CloudFile>[];
    final allSelected =
        visible.isNotEmpty &&
        visible.every((file) => _selected.contains(file.key));
    final page = _inside || _selection || _tab == TabPage.transfers;
    final leading = [
      if (page || _offlineView)
        IconButton(
          tooltip: _selection ? t('Fermer', 'Close') : t('Retour', 'Back'),
          icon: Icon(_selection ? LucideIcons.x : LucideIcons.arrowLeft),
          onPressed: () => unawaited(_back()),
        )
      else
        Builder(
          builder: (context) => ListenableBuilder(
            listenable: _store ?? Listenable.merge(const []),
            builder: (context, _) => IconButton(
              tooltip: t('Menu', 'Menu'),
              icon: ValueListenableBuilder<int>(
                valueListenable: _unread,
                builder: (_, unread, _) => Badge(
                  isLabelVisible:
                      _store?.hasActiveTransfers == true || unread > 0,
                  smallSize: 9,
                  backgroundColor: p.accent,
                  child: const Icon(LucideIcons.menu),
                ),
              ),
              onPressed: () => Scaffold.of(context).openDrawer(),
            ),
          ),
        ),
    ];
    final actions = <Widget>[
      if (_selection) ...[
        IconButton(
          tooltip: allSelected
              ? t('Tout désélectionner', 'Select none')
              : t('Tout sélectionner', 'Select all'),
          icon: Icon(allSelected ? LucideIcons.listX : LucideIcons.checkCheck),
          onPressed: visible.isEmpty
              ? null
              : () => setState(() {
                  _selected.clear();
                  if (!allSelected) {
                    _selected.addAll(visible.map((file) => file.key));
                  }
                }),
        ),
        IconButton(
          tooltip: t('Actions sur la sélection', 'Actions on selection'),
          icon: const Icon(LucideIcons.ellipsisVertical),
          onPressed: _selected.isEmpty ? null : _bulk,
        ),
      ] else ...[
        if (_tab == TabPage.transfers)
          IconButton(
            tooltip: t('Effacer les tâches terminées', 'Clear completed tasks'),
            icon: const Icon(LucideIcons.trash2),
            onPressed: _store?.transfers.any((item) => item.finished) == true
                ? () => _guard(() => _store!.clearCompleted())
                : null,
          ),
        // Unfinished transfers stay one tap away in every folder.
        if (_tab != TabPage.transfers &&
            _store != null &&
            !_offlineView &&
            _inside)
          ListenableBuilder(
            listenable: _store!,
            builder: (_, _) =>
                _store?.transfers.any((item) => !item.finished) == true
                ? IconButton(
                    tooltip: _tabName(TabPage.transfers),
                    icon: Badge(
                      isLabelVisible: _store?.hasActiveTransfers == true,
                      backgroundColor: p.accent,
                      smallSize: 9,
                      child: const Icon(LucideIcons.arrowDownUp),
                    ),
                    onPressed: _openTasks,
                  )
                : const SizedBox.shrink(),
          ),
        if (_sortable) ...[
          Builder(
            builder: (anchor) => IconButton(
              tooltip: t('Trier', 'Sort'),
              icon: const Icon(LucideIcons.arrowUpDown),
              onPressed: () => _sort(anchor),
            ),
          ),
          IconButton(
            tooltip: _grid
                ? t('Passer en liste', 'Switch to list')
                : t('Passer en grille', 'Switch to grid'),
            icon: Icon(_grid ? LucideIcons.list : LucideIcons.layoutGrid),
            onPressed: () => _prefs.put('layout', _grid ? 'list' : 'grid'),
          ),
        ],
        if (_browsingFiles && _store != null && !_offlineView)
          IconButton(
            tooltip: t('Rechercher', 'Search'),
            icon: const Icon(LucideIcons.search),
            onPressed: _search,
          ),
      ],
    ];
    return SizedBox(
      height: _headerHeight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Row(
          children: [
            Expanded(
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: GlassSurface(
                  interactive: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(width: 2),
                      ...leading,
                      const SizedBox(width: 2),
                      Flexible(
                        child: Text(
                          _selection
                              ? _withName(
                                  _selected.length == 1
                                      ? '{name} sélectionné'
                                      : '{name} sélectionnés',
                                  '{name} selected',
                                  '${_selected.length}',
                                )
                              : _title(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).appBarTheme.titleTextStyle
                              ?.copyWith(
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                      const SizedBox(width: 20),
                    ],
                  ),
                ),
              ),
            ),
            if (actions.isNotEmpty) ...[
              const SizedBox(width: 8),
              // Empty while there are no transfers to show.
              GlassSurface(
                interactive: true,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Row(mainAxisSize: MainAxisSize.min, children: actions),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static const _headerHeight = 60.0;

  /// Whether the page is a list of files that can be sorted and laid out.
  bool get _sortable =>
      _browsingFiles &&
      !_offlineView &&
      !_selection &&
      (_folder != null ||
          (_tab == TabPage.favorites && _visibleFiles().isNotEmpty));

  ({
    TabPage tab,
    Space? space,
    List<(Uri, String)> trail,
    Account? account,
    int favorites,
    int shares,
    double offset,
  })?
  _beforeTasks;

  void _openTasks() {
    _beforeTasks = (
      tab: _tab,
      space: _space,
      trail: [..._stack],
      account: _account,
      favorites: _favoriteFilter,
      shares: _shareFilter,
      offset: _scroll.hasClients ? _scroll.offset : 0,
    );
    unawaited(_switch(TabPage.transfers));
  }

  Future<void> _closeTasks() async {
    final previous = _beforeTasks;
    _beforeTasks = null;
    if (previous == null || previous.account != _account) {
      await _switch(TabPage.files);
      return;
    }
    setState(() {
      _tab = previous.tab;
      _space = previous.space;
      _stack
        ..clear()
        ..addAll(previous.trail);
      _favoriteFilter = previous.favorites;
      _shareFilter = previous.shares;
    });
    final folder = _folder;
    if (folder != null) {
      await _loadFolder();
    } else if (_tab == TabPage.favorites) {
      await _loadFavorites();
    }
    if (!mounted || _tab != previous.tab || _folder != folder) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _scroll.hasClients &&
          _tab == previous.tab &&
          _folder == folder) {
        _scroll.jumpTo(
          previous.offset.clamp(0, _scroll.position.maxScrollExtent),
        );
      }
    });
  }

  /// Tabs or filters floating under the header, when the page has some.
  Widget? _toolbar() {
    Widget? controls;
    if (_tab == TabPage.shares) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: GlassTabBar(
          height: 48,
          tabs: [
            NavTab(null, t('Partagé avec moi', 'Shared with me')),
            NavTab(null, t('Partagé par moi', 'Shared by me')),
          ],
          selected: _shareFilter == 2 ? 1 : 0,
          onSelected: (index) => setState(() => _shareFilter = index + 1),
        ),
      );
    } else if (_tab == TabPage.transfers) {
      controls = PageFilters(
        title: _title(),
        options: [
          (LucideIcons.list, t('Toutes', 'All')),
          (LucideIcons.clock, t('En cours', 'In progress')),
          (LucideIcons.circleCheck, t('Terminées', 'Completed')),
        ],
        selected: _transferFilter,
        onSelect: (index) => setState(() {
          _transferFilter = index;
          _transferLimit = 50;
        }),
      );
    }
    if (controls == null) return null;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: GlassSurface(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: controls,
          ),
        ),
      ),
    );
  }

  /// Preview of an image or document, when thumbnails are enabled.
  Widget? _thumbnail(CloudFile file, {bool grid = false}) {
    final store = _store;
    if (!file.preview ||
        file.folder ||
        !_prefs.enabled('thumbnails', fallback: true) ||
        store == null) {
      return null;
    }
    return FutureBuilder<Uint8List>(
      future: _preview.get(
        '${file.key}:${file.etag}',
        () => store.loadImage(
          '${file.key}:${file.etag}',
          () => store.cloud.bytes(
            store.cloud.previewUri(file),
            limit: 1024 * 1024,
          ),
          network: _online,
        ),
      ),
      builder: (context, snapshot) => snapshot.hasData
          ? Image.memory(
              snapshot.data!,
              fit: grid ? BoxFit.contain : BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _entry(
    CloudFile file, {
    required bool grid,
    VoidCallback? open,
    bool search = false,
    String? note,
    String? matchedTag,
  }) {
    final store = _store;
    final selected = _selected.contains(file.key) && !search;
    final showCheckbox = _selection && !search;
    final image = _thumbnail(file, grid: grid);
    final more = Builder(
      builder: (anchor) => ArcheIconButton(
        tooltip: t('Actions pour ${file.name}', 'Actions for ${file.name}'),
        onPressed: () => _fileMenu(anchor, file),
        icon: LucideIcons.ellipsisVertical,
        width: 48,
        height: 48,
        iconSize: 20,
        radius: 24,
      ),
    );
    return _FileEntry(
      file: file,
      store: store,
      grid: grid,
      selected: selected,
      image: image,
      location: search ? _locationLabel(file.uri, _spaces) : null,
      note: note,
      matchedTag: matchedTag,
      trailing: showCheckbox
          ? SizedBox.square(
              dimension: 48,
              child: Center(child: SelectionCheck(selected)),
            )
          : more,
      onTap: open ?? () => _selection ? _toggleSelected(file) : _open(file),
      // A long press starts selection. The more button opens a file's actions.
      onLongPress: search
          ? null
          : () {
              if (_selection) return _toggleSelected(file);
              unawaited(HapticFeedback.selectionClick());
              setState(() {
                _selection = true;
                _selected
                  ..clear()
                  ..add(file.key);
              });
            },
    );
  }

  void _clearSelection() => setState(() {
    _selection = false;
    _selected.clear();
  });

  void _jumpTo(TabPage tab, Space space, Uri folder) => setState(() {
    _tab = tab;
    _space = tab == TabPage.spaces ? space : null;
    final trail = _folderTrail(space, folder);
    if (tab != TabPage.spaces) trail[0] = (space.root, '');
    _stack
      ..clear()
      ..addAll(trail);
  });

  void _toggleSelected(CloudFile file) => setState(() {
    if (!_selected.remove(file.key)) _selected.add(file.key);
  });

  CloudFile? _readmeOf(List<CloudFile> files) =>
      _prefs.enabled('readme', fallback: true) && _folder != null
      ? files
            .where(
              (file) =>
                  !file.folder &&
                  file.downloadable &&
                  AccountStorage.readmeName.hasMatch(file.name),
            )
            .firstOrNull
      : null;

  List<Widget> _fileSlivers() {
    final files = _visibleFiles();
    final waitingForListing = _loading && _listing == null;
    final readme = _readmeOf(files);
    final store = _store;
    final folder = _folder;
    return [
      if (store != null && folder != null) _folderUploads(store, folder),
      if (readme != null && store != null)
        SliverToBoxAdapter(
          child: Padding(
            // Its text has no row inset of its own to clear the header.
            padding: const EdgeInsets.only(top: 14, bottom: 17),
            child: ReadmeCard(
              key: ValueKey(readme.key),
              file: readme,
              storage: store,
              openLink: (file) => _open(file),
              externalImages: _prefs.enabled('externalImages'),
              interactive: !_selection,
            ),
          ),
        ),
      if (waitingForListing)
        const SliverToBoxAdapter(child: LinearProgressIndicator(minHeight: 2)),
      if (files.isEmpty && !waitingForListing && _error == null)
        if (folder != null && _listing != null)
          SliverFillRemaining(hasScrollBody: false, child: _emptyFolder())
        else if (_offlineView)
          SliverFillRemaining(
            hasScrollBody: false,
            child: IllustratedEmpty(
              illustration: Illustration.offline,
              title: t(
                'Rien n’est disponible hors ligne',
                'Nothing is available offline',
              ),
              message: t(
                'Rendez les fichiers importants toujours disponibles, même quand vous n’avez pas de connexion internet.',
                'Keep important files always available, even when you have no internet connection.',
              ),
            ),
          )
        else
          SliverToBoxAdapter(
            child: EmptyNotice(
              t('Aucun fichier à afficher.', 'No files to display.'),
              icon: LucideIcons.folder,
            ),
          ),
      if (files.isNotEmpty && _grid)
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          sliver: SliverGrid.builder(
            // As many columns as fit: two on a phone, more on a tablet.
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              mainAxisExtent: 108 + MediaQuery.textScalerOf(context).scale(24),
              mainAxisSpacing: 16,
              crossAxisSpacing: 14,
            ),
            itemCount: files.length,
            itemBuilder: (context, index) => _entry(files[index], grid: true),
          ),
        )
      else if (files.isNotEmpty)
        SliverList.builder(
          itemCount: files.length,
          itemBuilder: (context, index) => _entry(files[index], grid: false),
        ),
    ];
  }

  Widget _emptyFolder() {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      child: Column(
        children: [
          const Spacer(),
          ExcludeSemantics(
            child: Transform.rotate(
              angle: .16,
              child: Icon(LucideIcons.files, size: 108, color: p.soft),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            t('Ce dossier est vide', 'This folder is empty'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleLarge,
          ),
          if (_canAdd) ...[
            const SizedBox(height: 8),
            Text(
              t(
                'Importez un fichier ou créez un dossier.',
                'Upload a file or create a folder.',
              ),
              textAlign: TextAlign.center,
              style: TextStyle(color: p.muted),
            ),
          ],
          const Spacer(),
          if (_canAdd)
            Builder(
              builder: (anchor) => FilledButton(
                style: sheetPrimaryStyle(context),
                onPressed: () => unawaited(_add(anchor)),
                child: Text(t('Importer', 'Upload')),
              ),
            ),
        ],
      ),
    );
  }

  bool _belongsToFolder(Transfer item, Uri folder) {
    return OpenCloud.pathKey(_transferFolder(item)) ==
        OpenCloud.pathKey(folder);
  }

  Widget _folderUploads(AccountStorage store, Uri folder) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final items = store.transfers
          .where(
            (item) =>
                item.kind == TransferKind.upload &&
                !item.finished &&
                _belongsToFolder(item, folder),
          )
          .toList();
      if (items.isEmpty) {
        return const SliverToBoxAdapter(child: SizedBox.shrink());
      }
      final p = Palette.of(context);
      return SliverMainAxisGroup(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 2),
              child: Text(
                t('Chargement en cours', 'Uploads in progress'),
                style: TextStyle(color: p.muted),
              ),
            ),
          ),
          SliverList.builder(
            itemCount: items.length,
            itemBuilder: (anchor, index) {
              final item = items[index];
              final active =
                  item.status == TransferStatus.running ||
                  item.status == TransferStatus.waiting;
              final percent = ((item.progress ?? 0) * 100).floor().clamp(
                0,
                100,
              );
              final status = switch (item.status) {
                TransferStatus.waiting => t(
                  'En attente du chargement',
                  'Waiting to upload',
                ),
                TransferStatus.running => t(
                  'Progression de l’import : {percent} %',
                  'Upload progress: {percent}%',
                ).replaceFirst('{percent}', '$percent'),
                TransferStatus.failed when item.error != null =>
                  '${_transferStatus(item.status)} · ${_message(item.error!)}',
                _ => _transferStatus(item.status),
              };
              return Padding(
                key: ValueKey(item.id),
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    border: Border.all(color: p.line),
                    borderRadius: BorderRadius.circular(22),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: ColoredBox(
                      color: p.surface,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _FileEntry(
                            file: CloudFile(
                              uri: item.uri,
                              name: item.name,
                              folder: false,
                            ),
                            status: status,
                            background: p.surface,
                            onTap: () =>
                                _transferMenu(anchor, TransferBatch([item])),
                            trailing: ArcheIconButton(
                              icon: LucideIcons.x,
                              tooltip: t(
                                'Annuler le transfert',
                                'Cancel transfer',
                              ),
                              width: 44,
                              height: 44,
                              iconSize: 19,
                              radius: 22,
                              onPressed: () => _guard(
                                () => store.setStatus(
                                  item,
                                  TransferStatus.canceled,
                                ),
                              ),
                            ),
                          ),
                          if (active)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(18, 0, 18, 9),
                              child: GlowProgress(value: item.progress ?? 0),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      );
    },
  );

  Widget _count(String label) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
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
    final store = _store;
    final cloud = store?.cloud;
    if (image == null || store == null || !cloud!.trusted(image)) return icon;
    return FutureBuilder<Uint8List>(
      future: _preview.get(
        'space:${space.id}:$image',
        () => store.loadImage(
          'space:${space.id}:$image',
          () => cloud.bytes(
            image.replace(
              queryParameters: {'preview': '1', 'x': '128', 'y': '128'},
            ),
            limit: 1024 * 1024,
          ),
          network: _online,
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
      for (final project in _projects) _spaceRow(project),
      _count(amount(context, _projects.length, 'espace', 'space')),
    ],
  );

  Widget _spaceRow(Space space) {
    final p = Palette.of(context);
    return ListTile(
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
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (space.favorite) Icon(LucideIcons.star, size: 16, color: p.accent),
          IconButton(
            tooltip: t('Actions', 'Actions'),
            icon: const Icon(LucideIcons.ellipsisVertical),
            onPressed: () => _spaceMenu(space),
          ),
        ],
      ),
      onTap: () => space.disabled ? _spaceMenu(space) : _selectSpace(space),
      onLongPress: () => _spaceMenu(space),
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

  List<TransferBatch> get _filteredTransfers => groupTransfers(
    (_store?.transfers ?? const <Transfer>[]).where(
      (item) =>
          _transferFilter == 0 ||
          (_transferFilter == 1 && !item.finished) ||
          (_transferFilter == 2 && item.finished),
    ),
  );

  Widget _transferRow(BuildContext anchor, TransferBatch item) {
    final p = Palette.of(context);
    final archive = item.kind == TransferKind.extract ? item.single : null;
    final progress =
        item.progress ?? (item.status == TransferStatus.done ? 1.0 : 0.0);
    return InkWell(
      onTap: () => archive == null
          ? _transferMenu(anchor, item)
          : _archiveProgress(_store!, archive),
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
                switch (item.kind) {
                  TransferKind.extract => LucideIcons.archiveRestore,
                  TransferKind.upload => LucideIcons.upload,
                  _ => LucideIcons.download,
                },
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
                      if (archive != null)
                        t('Décompression', 'Archive extraction'),
                      archive == null
                          ? _transferStatus(item.status)
                          : _archiveStatus(archive),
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
                          item.retryAt != null &&
                          archive == null)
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

  Uri _transferFolder(Transfer item) => item.uri.replace(
    pathSegments: item.uri.pathSegments.take(item.uri.pathSegments.length - 1),
  );

  Future<void> _transferMenu(BuildContext anchor, TransferBatch batch) async {
    final store = _store!;
    final single = batch.single;
    final destination = single?.kind == TransferKind.upload
        ? _transferFolder(single!)
        : null;
    final space = destination == null ? null : _spaceFor(destination, _spaces);
    final action = await anchoredActions(anchor, [
      if (space != null && !space.disabled)
        SheetAction(
          'folder',
          LucideIcons.folderOpen,
          t('Ouvrir le dossier', 'Open folder'),
        ),
      if (batch.status == TransferStatus.running ||
          batch.status == TransferStatus.waiting)
        SheetAction('pause', LucideIcons.pause, t('Mettre en pause', 'Pause')),
      if (batch.status == TransferStatus.paused ||
          batch.status == TransferStatus.failed)
        SheetAction(
          'resume',
          LucideIcons.play,
          batch.status == TransferStatus.paused
              ? t('Reprendre', 'Resume')
              : t('Relancer', 'Retry'),
        ),
      if (single != null &&
          single.kind == TransferKind.upload &&
          single.status == TransferStatus.failed &&
          [409, 412].contains(single.failureStatus))
        SheetAction(
          'rename',
          LucideIcons.pencil,
          t('Importer sous un autre nom', 'Upload under another name'),
        ),
      if (batch.items.any((item) => !item.finished))
        SheetAction(
          'cancel',
          LucideIcons.x,
          t('Annuler le transfert', 'Cancel transfer'),
          danger: true,
        ),
      if (single != null &&
          single.status == TransferStatus.done &&
          single.kind == TransferKind.download)
        SheetAction(
          'save',
          LucideIcons.download,
          t('Enregistrer sur le téléphone', 'Save to device'),
        ),
    ], besideRow: true);
    if (action == null || !mounted || !identical(store, _store)) return;
    await _guard(() async {
      switch (action) {
        case 'folder':
          _beforeTasks = null;
          _jumpTo(
            space!.type == 'project' && _spacesTab
                ? TabPage.spaces
                : TabPage.files,
            space,
            destination!,
          );
          await _loadFolder();
        case 'pause':
          for (final item in batch.items.where(
            (item) =>
                item.status == TransferStatus.running ||
                item.status == TransferStatus.waiting,
          )) {
            await store.setStatus(item, TransferStatus.paused);
          }
        case 'resume':
          for (final item in batch.items.where(
            (item) =>
                item.status == TransferStatus.paused ||
                item.status == TransferStatus.failed,
          )) {
            await store.setStatus(item, TransferStatus.waiting);
          }
        case 'rename':
          final name = await _fileName(
            t('Importer sous un autre nom', 'Upload under another name'),
            initial: single!.name,
          );
          if (name != null) await store.resolveUploadConflict(single, name);
        case 'cancel':
          for (final item in batch.items.where((item) => !item.finished)) {
            await store.setStatus(item, TransferStatus.canceled);
          }
        case 'save':
          await Phone.document(
            File(single!.path),
            CloudFile(
              uri: single.uri,
              name: single.name,
              folder: false,
            ).contentType,
            'export',
          );
      }
    });
  }

  Widget _body(List<TransferBatch> transfers, EdgeInsets insets) {
    final cloud = _cloud;
    final store = _store;
    final canRefresh =
        _folder != null ||
        _tab == TabPage.files ||
        _tab == TabPage.spaces ||
        _tab == TabPage.favorites;
    return IgnorePointer(
      ignoring: _loading && _listing == null,
      child: NotificationListener<OverscrollIndicatorNotification>(
        onNotification: (notification) {
          if (notification.depth == 0 &&
              _scroll.hasClients &&
              _scroll.position.minScrollExtent ==
                  _scroll.position.maxScrollExtent) {
            notification.disallowIndicator();
          }
          return false;
        },
        child: RefreshIndicator(
          edgeOffset: insets.top,
          notificationPredicate: (notification) =>
              canRefresh && defaultScrollNotificationPredicate(notification),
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
            controller: _scroll,
            physics: canRefresh ? const _FolderScrollPhysics() : null,
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: insets.top)),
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
              if (_folder != null ||
                  _tab == TabPage.favorites ||
                  (_tab == TabPage.files && _loading)) ...[
                ..._fileSlivers(),
              ] else if (_tab == TabPage.spaces)
                SliverToBoxAdapter(child: _spaceList())
              else if (_tab == TabPage.shares && cloud != null)
                SharesPanel(
                  key: ObjectKey(cloud),
                  cloud: cloud,
                  open: (file) => _open(file),
                  errorText: _message,
                  filter: _shareFilter,
                  showHidden: _prefs.enabled('hidden'),
                  guests: _guestInvites,
                  refresh: _sharesChanged,
                )
              else if (_tab == TabPage.transfers) ...[
                if (transfers.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyNotice(
                      t('Aucune tâche.', 'No tasks.'),
                      icon: LucideIcons.arrowDownUp,
                    ),
                  )
                else
                  SliverList.builder(
                    itemCount: transfers.length.clamp(0, _transferLimit),
                    itemBuilder: (context, index) => ListenableBuilder(
                      listenable: store!,
                      builder: (anchor, _) =>
                          _transferRow(anchor, transfers[index]),
                    ),
                  ),
                if (transfers.length > _transferLimit)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: OutlinedButton(
                        style: sheetSecondaryStyle(context),
                        onPressed: () => setState(() => _transferLimit += 50),
                        child: Text(t('Afficher la suite', 'Show more')),
                      ),
                    ),
                  ),
              ],
              SliverToBoxAdapter(child: SizedBox(height: insets.bottom)),
            ],
          ),
        ),
      ),
    );
  }

  // No background of its own: folders slide side by side over the page's.
  Widget _viewport(Widget body) =>
      Material(type: MaterialType.transparency, child: body);

  Widget _animatedViewport(List<TransferBatch> transfers) => _sliding(
    _viewport(
      Builder(
        builder: (context) => _body(transfers, MediaQuery.paddingOf(context)),
      ),
    ),
    previous: () => _previousViewport,
  );

  /// [child] coming in as [previous] leaves, side by side.
  Widget _sliding(
    Widget child, {
    required ui.Image? Function() previous,
    bool bars = false,
  }) => AnimatedBuilder(
    animation: _viewportSlide,
    child: child,
    builder: (context, child) {
      final image = previous();
      final sliding = _viewportSlide.isAnimating && (!bars || _barsSlide);
      final direction = Directionality.of(context) == TextDirection.ltr
          ? _viewportSlideDirection
          : -_viewportSlideDirection;
      final progress = Curves.easeInOut.transform(_viewportSlide.value);
      return ClipRect(
        clipBehavior: sliding ? Clip.hardEdge : Clip.none,
        child: Stack(
          fit: StackFit.expand,
          children: [
            FractionalTranslation(
              translation: Offset(sliding ? direction * (1 - progress) : 0, 0),
              child: child,
            ),
            if (image != null)
              FractionalTranslation(
                translation: Offset(-direction * progress, 0),
                child: IgnorePointer(
                  child: RawImage(image: image, fit: BoxFit.fill),
                ),
              ),
          ],
        ),
      );
    },
  );

  /// Sends the tabs under the title away on the way down, back on the way up.
  bool _retreatToolbar(ScrollUpdateNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    // The bounce at the ends is not the user going back.
    if (notification.metrics.outOfRange) return false;
    final moved = notification.scrollDelta ?? 0;
    if (moved * _toolbarTravel < 0) _toolbarTravel = 0;
    _toolbarTravel += moved;
    if (_toolbarTravel.abs() > 24) {
      final away = _toolbarTravel > 0;
      if (away != _toolbarAway) setState(() => _toolbarAway = away);
    }
    return false;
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
    final transfers = _tab == TabPage.transfers
        ? _filteredTransfers
        : const <TransferBatch>[];
    return PopScope(
      canPop:
          !_selection && !_inside && !_offlineView && _tab != TabPage.transfers,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_back());
      },
      child: Scaffold(
        key: _scaffold,
        resizeToAvoidBottomInset: false,
        drawer: _drawer(),
        drawerEnableOpenDragGesture:
            !_selection &&
            !_inside &&
            !_offlineView &&
            _tab != TabPage.transfers,
        drawerScrimColor: const Color(0x99000000),
        // The page goes on behind the floating bars.
        extendBody: true,
        bottomNavigationBar: Visibility(
          visible: !_selection && !_offlineView,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: _nav(),
        ),
        body: Builder(
          builder: (context) {
            final media = MediaQuery.of(context);
            final toolbar = _toolbar();
            final top = media.padding.top + _headerHeight;
            // What the lists keep clear, so that their ends stay reachable.
            // Its room is kept while selecting, or the list would jump.
            final hasAdd = _hasAdd;
            final insets = media.padding.copyWith(
              top: top + (toolbar == null ? 0 : 56),
              bottom:
                  media.padding.bottom + (hasAdd ? kTabBarHeight + _addGap : 0),
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                NotificationListener<ScrollUpdateNotification>(
                  onNotification: _retreatToolbar,
                  child: RepaintBoundary(
                    key: _viewportBoundary,
                    child: MediaQuery(
                      data: media.copyWith(padding: insets),
                      child: _animatedViewport(transfers),
                    ),
                  ),
                ),
                const Positioned(top: 0, left: 0, right: 0, child: _TopFade()),
                const Positioned(
                  bottom: 0,
                  left: 0,
                  right: 0,
                  child: _BottomFade(),
                ),
                // Title and tabs slide with their page, see _barsSlide.
                _sliding(
                  RepaintBoundary(
                    key: _barsBoundary,
                    child: Stack(
                      children: [
                        if (toolbar != null)
                          Positioned(
                            top: top,
                            left: 0,
                            right: 0,
                            child: _Retreat(
                              away: _toolbarAway,
                              distance: 56,
                              child: toolbar,
                            ),
                          ),
                        Positioned(
                          top: media.padding.top,
                          left: 0,
                          right: 0,
                          child: _header(),
                        ),
                      ],
                    ),
                  ),
                  previous: () => _previousBars,
                  bars: true,
                ),
                if (hasAdd && !_selection)
                  Positioned(
                    right: media.padding.right + 12,
                    bottom: media.padding.bottom + _addGap,
                    child: _addButton(),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Tucks its child away behind what is above, on the same spring as in Shokz
/// Filler.
class _Retreat extends StatefulWidget {
  const _Retreat({
    required this.away,
    required this.distance,
    required this.child,
  });
  final bool away;
  final double distance;
  final Widget child;

  @override
  State<_Retreat> createState() => _RetreatState();
}

class _RetreatState extends State<_Retreat>
    with SingleTickerProviderStateMixin {
  static final _spring = SpringDescription.withDampingRatio(
    mass: 1,
    stiffness: 500,
  );
  late final _gone = AnimationController.unbounded(
    vsync: this,
    value: widget.away ? 1 : 0,
  );

  @override
  void didUpdateWidget(_Retreat old) {
    super.didUpdateWidget(old);
    if (old.away == widget.away) return;
    final target = widget.away ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _gone.value = target;
    } else {
      _gone.animateWith(
        SpringSimulation(
          _spring,
          _gone.value,
          target,
          _gone.velocity,
          snapToEnd: true,
        ),
      );
    }
  }

  @override
  void dispose() {
    _gone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _gone,
    child: widget.child,
    builder: (context, child) {
      final t = _gone.value.clamp(0.0, 1.0);
      return IgnorePointer(
        ignoring: t > .5,
        child: Transform.translate(
          offset: Offset(0, -t * widget.distance),
          child: Opacity(opacity: 1 - t, child: child),
        ),
      );
    },
  );
}

/// Keeps the status bar readable over the content scrolling behind it.
class _TopFade extends StatelessWidget {
  const _TopFade();

  @override
  Widget build(BuildContext context) => AmbientFade(
    height: MediaQuery.paddingOf(context).top + 24,
    stops: const [0, 1],
    opacities: const [1, 0],
  );
}

/// Dims the content passing under the tab bar, so that its text does not
/// compete with the labels.
class _BottomFade extends StatelessWidget {
  const _BottomFade();

  @override
  Widget build(BuildContext context) => AmbientFade(
    height: MediaQuery.paddingOf(context).bottom + 8,
    stops: const [0, .4, 1],
    opacities: const [0, .82, .94],
    bottom: true,
  );
}

class _FolderScrollPhysics extends AlwaysScrollableScrollPhysics {
  const _FolderScrollPhysics({super.parent});

  @override
  _FolderScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _FolderScrollPhysics(parent: buildParent(ancestor));

  @override
  double applyBoundaryConditions(ScrollMetrics position, double value) {
    // Let RefreshIndicator receive the overscroll without moving a short list.
    if (position.minScrollExtent == position.maxScrollExtent) {
      return const ClampingScrollPhysics().applyBoundaryConditions(
        position,
        value,
      );
    }
    return super.applyBoundaryConditions(position, value);
  }
}

class _FileEntry extends StatelessWidget {
  const _FileEntry({
    super.key,
    required this.file,
    required this.onTap,
    this.store,
    this.grid = false,
    this.selected = false,
    this.image,
    this.trailing,
    this.onLongPress,
    this.location,
    this.status,
    this.note,
    this.matchedTag,
    this.background,
  });

  final CloudFile file;

  /// The color behind the row, when it is not the page's.
  final Color? background;

  /// The text around a search match, under the name.
  final String? note;

  /// A tag of the file that the search matched.
  final String? matchedTag;

  /// Replaces the size and date line (an upload in progress, for instance).
  final String? status;
  final String? location;
  final AccountStorage? store;
  final bool grid, selected;
  final Widget? image, trailing;
  final VoidCallback? onTap, onLongPress;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    String t(String fr, String en) => tr(context, fr, en);
    final meta = grid || status != null
        ? ''
        : fileMeta(context, file, showModifiedLabel: true);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                file.name,
                maxLines: grid ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: grid ? 13 : 14.5,
                  fontWeight: FontWeight.w400,
                  height: 1.25,
                ),
              ),
            ),
            if (file.locked)
              Padding(
                padding: const EdgeInsets.only(left: 5),
                child: Tooltip(
                  message: file.lock!.isEmpty
                      ? t('Verrouillé', 'Locked')
                      : _withLock(
                          t('Verrouillé par {name}', 'Locked by {name}'),
                          file.lock!,
                        ),
                  child: Icon(LucideIcons.lock, size: 13, color: p.muted),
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
        if (location != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              location!,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: TextStyle(fontSize: 13, color: p.accent),
            ),
          ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              note!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: p.muted,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
        if (!grid && file.tags.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text.rich(
              TextSpan(
                children: [
                  for (final (index, tag) in file.tags.indexed) ...[
                    if (index > 0) const TextSpan(text: '  '),
                    TextSpan(
                      text: '#$tag',
                      style: tag == matchedTag
                          ? const TextStyle(fontWeight: FontWeight.w700)
                          : null,
                    ),
                    // What the search matched is marked with a check.
                    if (tag == matchedTag)
                      const WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Padding(
                          padding: EdgeInsets.only(left: 3),
                          child: Icon(LucideIcons.check, size: 12),
                        ),
                      ),
                  ],
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: p.accent),
            ),
          ),
        if (status != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              status!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: p.muted),
            ),
          ),
        if (meta.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            // Keeps "27 min ago" counting while the list stays open.
            child: LiveDate(
              date: file.modified,
              builder: (context) => Text(
                fileMeta(context, file, showModifiedLabel: true),
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style: TextStyle(fontSize: 12.5, color: p.muted),
              ),
            ),
          ),
      ],
    );
    final icon = TypeIcon(
      file,
      image: image,
      expand: grid,
      size: 48,
      previewHeight: 104,
      favorite: store?.isFavorite(file) == true,
    );
    return _FileEntrySurface(
      key: ValueKey(file.key),
      selected: selected,
      background: background,
      child: Semantics(
        selected: selected ? true : null,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          hoverColor: Colors.transparent,
          child: Padding(
            padding: grid
                ? const EdgeInsets.all(2)
                : const EdgeInsetsDirectional.fromSTEB(19, 8, 9, 8),
            child: grid
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Stack(
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              border: Border.all(color: p.line),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            position: DecorationPosition.foreground,
                            child: icon,
                          ),
                          if (trailing != null)
                            PositionedDirectional(
                              top: 0,
                              end: 0,
                              child: trailing!,
                            ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      content,
                    ],
                  )
                : ConstrainedBox(
                    // As tall as the actions button: the rows keep their height when the
                    // selection starts and its checkbox replaces that button.
                    constraints: const BoxConstraints(minHeight: 62),
                    child: Row(
                      children: [
                        icon,
                        const SizedBox(width: 19),
                        Expanded(child: content),
                        ?trailing,
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

String _withLock(String text, String name) => text.replaceFirst('{name}', name);

class _FileEntrySurface extends StatefulWidget {
  const _FileEntrySurface({
    required super.key,
    required this.child,
    required this.selected,
    this.background,
  });

  final Widget child;
  final bool selected;
  final Color? background;

  @override
  State<_FileEntrySurface> createState() => _FileEntrySurfaceState();
}

class _FileEntrySurfaceState extends State<_FileEntrySurface> {
  bool _mouseHover = false;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    // A stylus can stay in Flutter's hover tracker after its scroll ends.
    return MouseRegion(
      onEnter: (event) {
        if (event.kind == ui.PointerDeviceKind.mouse) {
          setState(() => _mouseHover = true);
        }
      },
      onExit: (event) {
        if (event.kind == ui.PointerDeviceKind.mouse) {
          setState(() => _mouseHover = false);
        }
      },
      child: Material(
        color: widget.selected
            ? p.accent.withValues(alpha: .13)
            : _mouseHover
            ? p.soft
            : widget.background ?? Colors.transparent,
        child: widget.child,
      ),
    );
  }
}
