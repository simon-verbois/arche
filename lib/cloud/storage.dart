import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'archive.dart';
import 'opencloud.dart';
import 'session.dart';

part 'archive_tasks.dart';

String localName(String name) {
  final clean = name.replaceAll(RegExp(r'[/\\\x00-\x1f]'), '_');
  return clean.isEmpty || clean == '.' || clean == '..' ? 'File' : clean;
}

String digest(String value) => sha256.convert(utf8.encode(value)).toString();

enum TransferStatus { waiting, running, paused, done, failed, canceled }

enum TransferKind { upload, offline, download, extract }

enum ArchivePhase { downloading, extracting, uploading, publishing }

class Transfer {
  Transfer(
    this.id,
    this.kind,
    this.uri,
    this.name,
    this.path, {
    this.source,
    this.etag,
    this.editingKey,
    this.textEdit = false,
    this.batch,
    this.archive,
  });
  factory Transfer.fromJson(Json json) {
    final transfer = Transfer(
      json['id'] as String,
      TransferKind.values.byName(json['kind'] as String),
      Uri.parse(json['uri'] as String),
      json['name'] as String,
      json['path'] as String,
      source: json['source'] as String?,
      etag: json['etag'] as String?,
      editingKey: json['editingKey'] as String?,
      textEdit: json['textEdit'] == true,
      batch: json['batch'] as String?,
      archive: json['archive'] is Json
          ? CloudFile.fromJson(json['archive'] as Json)
          : null,
    );
    transfer.archiveFolderId = json['archiveFolderId'] as String?;
    transfer.uploadSession = Uri.tryParse(
      json['uploadSession'] as String? ?? '',
    );
    if (transfer.uploadSession?.hasAuthority != true) {
      transfer.uploadSession = null;
    }
    transfer.lastFailureStatus = json['failureStatus'] as int?;
    transfer.attempts = json['attempts'] as int? ?? 0;
    transfer.retryAt = DateTime.tryParse(json['retryAt'] as String? ?? '');
    transfer.status = TransferStatus.values.byName(json['status'] as String);
    if (transfer.status == TransferStatus.running) {
      transfer.status = TransferStatus.waiting;
    }
    transfer.received = json['received'] as int? ?? 0;
    transfer.total = json['total'] as int? ?? -1;
    return transfer;
  }

  final String id, path;
  String name;
  final TransferKind kind;
  Uri uri;
  final String? source, editingKey, batch;
  final CloudFile? archive;
  String? archiveFolderId;
  ArchivePhase? archivePhase;
  bool _archiveCancelRequested = false;
  final bool textEdit;
  String? etag;
  Uri? uploadSession;
  int? lastFailureStatus;
  int attempts = 0;
  DateTime? retryAt;
  TransferStatus status = TransferStatus.waiting;
  int received = 0, total = -1;
  double speed = 0;
  Object? error;
  CancelToken? cancellation;
  int? get failureStatus => lastFailureStatus;
  bool get finished =>
      status == TransferStatus.done || status == TransferStatus.canceled;
  double? get progress => total > 0 ? (received / total).clamp(0, 1) : null;

  Json toJson() => {
    'id': id,
    'kind': kind.name,
    'uri': uri.toString(),
    'name': name,
    'path': path,
    'source': source,
    'etag': etag,
    'editingKey': editingKey,
    'textEdit': textEdit,
    'batch': batch,
    if (archive != null) 'archive': archive!.toJson(),
    if (archiveFolderId != null) 'archiveFolderId': archiveFolderId,
    'uploadSession': uploadSession?.toString(),
    'failureStatus': lastFailureStatus,
    'attempts': attempts,
    'retryAt': retryAt?.toIso8601String(),
    'status': status.name,
    'received': received,
    'total': total,
  };
}

class TransferBatch {
  const TransferBatch(this.items);
  final List<Transfer> items;

  String get id => items.first.id;
  String get name => items.first.batch ?? items.first.name;
  TransferKind get kind => items.first.kind;
  Transfer? get single => items.length == 1 ? items.first : null;
  bool get finished => items.every((item) => item.finished);
  double get speed => items.fold(0, (total, item) => total + item.speed);
  Object? get error => items
      .where((item) => item.status == TransferStatus.failed)
      .firstOrNull
      ?.error;
  int? get failureStatus => items
      .where((item) => item.status == TransferStatus.failed)
      .firstOrNull
      ?.failureStatus;
  DateTime? get retryAt => items
      .where((item) => item.status == TransferStatus.waiting)
      .firstOrNull
      ?.retryAt;
  TransferStatus get status {
    if (items.every((item) => item.status == TransferStatus.done)) {
      return TransferStatus.done;
    }
    if (items.every((item) => item.status == TransferStatus.canceled)) {
      return TransferStatus.canceled;
    }
    if (items.any((item) => item.status == TransferStatus.running)) {
      return TransferStatus.running;
    }
    if (items.any((item) => item.status == TransferStatus.waiting)) {
      return TransferStatus.waiting;
    }
    if (items.any((item) => item.status == TransferStatus.failed)) {
      return TransferStatus.failed;
    }
    if (items.any((item) => item.status == TransferStatus.paused)) {
      return TransferStatus.paused;
    }
    return TransferStatus.waiting;
  }

  double? get progress {
    if (items.every((item) => item.status == TransferStatus.done)) return 1;
    final total = items.fold<int>(
      0,
      (sum, item) => sum + (item.total > 0 ? item.total : 0),
    );
    if (total > 0) {
      final received = items.fold<int>(0, (sum, item) => sum + item.received);
      return (received / total).clamp(0, 1);
    }
    if (items.any((item) => item.status == TransferStatus.running)) return null;
    final complete = items.where((item) => item.finished).length;
    return complete / items.length;
  }
}

List<TransferBatch> groupTransfers(Iterable<Transfer> items) {
  final groups = <String, List<Transfer>>{};
  for (final item in items) {
    groups.putIfAbsent(item.batch ?? item.id, () => []).add(item);
  }
  return [for (final items in groups.values) TransferBatch(items)];
}

class AccountStorage extends ChangeNotifier {
  AccountStorage(this.cloud, this.directory);
  final OpenCloud cloud;
  final Directory directory;
  final transfers = <Transfer>[];
  final offline = <String, CloudFile>{};
  final _pins = <String>{};
  final _excluded = <String>{};
  int _pinRevision = 0;
  bool get hasPins => _pins.isNotEmpty;
  bool get hasActiveTransfers => transfers.any(
    (item) =>
        item.status == TransferStatus.waiting ||
        item.status == TransferStatus.running,
  );

  final favorites = <String, CloudFile>{};
  final _pendingFavorites = <String, (CloudFile, bool)>{};
  bool _syncingFavorites = false;
  final _favoriteChanges = <String, bool>{};
  final _localFavorites = <String>{};
  final _recentFavorites = <String, DateTime>{};
  final _versions = <String, String?>{};
  final _working = <String, (CloudFile, String, String)>{};
  bool _checkingEdits = false;
  final _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _network;
  Future<void>? _syncing;
  Timer? _syncTimer, _retryTimer;
  bool _syncAgain = false;
  bool _wifiOnly = false, _closed = false;
  Future<void>? _runner;
  Future<void> _writing = Future.value();

  File _file(String name) => File('${directory.path}/$name');
  File _listing(Uri uri) =>
      _file('listings/${digest(OpenCloud.pathKey(uri))}.json');
  File offlineFile(CloudFile file) => _file('offline/${digest(file.key)}');
  bool available(CloudFile file) => offline.containsKey(file.key);
  File? localCopy(CloudFile file) {
    final copy = offlineFile(file);
    return available(file) && copy.existsSync() ? copy : null;
  }

  static Future<AccountStorage> load(
    OpenCloud cloud,
    bool wifiOnly, {
    bool start = true,
  }) async {
    final root = await getApplicationSupportDirectory();
    final storage = AccountStorage(
      cloud,
      Directory('${root.path}/accounts/${cloud.account.id}'),
    );
    storage._wifiOnly = wifiOnly;
    await storage.directory.create(recursive: true);
    final state = await storage._read(storage._file('state.json'));
    for (final item in (state?['transfers'] as List? ?? []).whereType<Json>()) {
      storage.transfers.add(Transfer.fromJson(item));
    }
    for (final entry in (state?['offline'] as Json? ?? {}).entries) {
      storage.offline[entry.key] = CloudFile.fromJson(entry.value as Json);
    }
    final pinned = state?['pins'] as List?;
    if (pinned != null) {
      storage._pins.addAll(pinned.whereType<String>());
    } else {
      final roots = storage.offline.values.where(
        (file) => !storage.offline.values.any(
          (parent) =>
              parent.folder &&
              file.uri.path.startsWith('${OpenCloud.pathKey(parent.uri)}/'),
        ),
      );
      storage._pins.addAll(roots.map((file) => file.key));
    }
    storage._excluded.addAll(
      (state?['excluded'] as List? ?? []).whereType<String>(),
    );
    for (final entry in (state?['favorites'] as Json? ?? {}).entries) {
      storage.favorites[entry.key] = CloudFile.fromJson(entry.value as Json);
    }
    storage._favoriteChanges.addAll(
      (state?['favoriteChanges'] as Json? ?? {}).cast<String, bool>(),
    );
    storage._localFavorites.addAll(
      (state?['localFavorites'] as List? ?? []).whereType<String>(),
    );
    for (final entry in (state?['pendingFavorites'] as Json? ?? {}).entries) {
      final item = entry.value as Json;
      storage._pendingFavorites[entry.key] = (
        CloudFile.fromJson(item['file'] as Json),
        item['value'] as bool,
      );
    }
    storage._versions.addAll(
      (state?['versions'] as Json? ?? {}).cast<String, String?>(),
    );
    for (final entry in (state?['working'] as Json? ?? {}).entries) {
      final item = entry.value as Json;
      storage._working[entry.key] = (
        CloudFile.fromJson(item['file'] as Json),
        item['path'] as String,
        item['digest'] as String,
      );
    }
    if (start) {
      storage._network = storage._connectivity.onConnectivityChanged.listen(
        storage._networkChanged,
      );
      storage._kick();
      storage._startSync();
      storage._syncTimer = Timer.periodic(const Duration(minutes: 5), (_) {
        storage._startSync();
        if (storage._indexRoots.isNotEmpty) {
          unawaited(
            storage.index(storage._indexRoots).catchError((Object _) {}),
          );
        }
      });
    }
    return storage;
  }

  Future<Json?> _read(File file) async {
    if (!await file.exists()) return null;
    return jsonDecode(await file.readAsString()) as Json;
  }

  Future<void> _write(File file, Object value) =>
      _writeText(file, jsonEncode(value));

  Future<void> _writeText(File file, String text) async {
    await file.parent.create(recursive: true);
    final stage = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await stage.writeAsString(text, flush: true);
    await stage.rename(file.path);
  }

  Future<void> _save() {
    final state = {
      'transfers': transfers.map((item) => item.toJson()).toList(),
      'offline': offline.map((key, file) => MapEntry(key, file.toJson())),
      'pins': _pins.toList(),
      'excluded': _excluded.toList(),
      'favorites': favorites.map((key, file) => MapEntry(key, file.toJson())),
      'pendingFavorites': _pendingFavorites.map(
        (key, change) =>
            MapEntry(key, {'file': change.$1.toJson(), 'value': change.$2}),
      ),
      'favoriteChanges': Map.of(_favoriteChanges),
      'localFavorites': _localFavorites.toList(),
      'versions': Map.of(_versions),
      'working': _working.map(
        (key, value) => MapEntry(key, {
          'file': value.$1.toJson(),
          'path': value.$2,
          'digest': value.$3,
        }),
      ),
    };
    final next = _writing.then((_) => _write(_file('state.json'), state));
    _writing = next.catchError((Object _) {});
    return next;
  }

  Future<void> _changed() async {
    await _save();
    _notify();
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  Future<List<Space>?> cachedSpaces() async {
    final data = await _read(_file('spaces.json'));
    return (data?['spaces'] as List?)
        ?.whereType<Json>()
        .map((item) => Space(item, cloud.account.server))
        .toList();
  }

  Future<void> rememberSpaces(List<Space> spaces) => _write(
    _file('spaces.json'),
    {'spaces': spaces.map((space) => space.data).toList()},
  );

  // Folders already opened this session, newest last. Reopening or going back
  // to one shows it instantly (no disk read, no JSON decode) while the server
  // refreshes it.
  static const _memoryListings = 24;
  final _recent = <String, FolderListing>{};

  void _remember(Uri uri, FolderListing listing) {
    final key = OpenCloud.pathKey(uri);
    _recent
      ..remove(key)
      ..[key] = listing;
    if (_recent.length > _memoryListings) _recent.remove(_recent.keys.first);
  }

  /// The listing of [uri] seen earlier in this session, if any.
  FolderListing? recent(Uri uri) => _recent[OpenCloud.pathKey(uri)];

  Future<FolderListing?> cached(Uri uri) async {
    final known = recent(uri);
    if (known != null) return known;
    final file = _listing(uri);
    if (!await file.exists()) return null;
    final text = await file.readAsString();
    // Decoding a big folder takes long enough to drop frames on the UI isolate.
    final listing = text.length < 128 * 1024
        ? FolderListing.fromJson(jsonDecode(text) as Json)
        : await Isolate.run(
            () => FolderListing.fromJson(jsonDecode(text) as Json),
          );
    _remember(uri, listing);
    return listing;
  }

  Future<FolderListing> list(Uri uri) async {
    final listing = await cloud.list(uri);
    _remember(uri, listing);
    _noteListing(uri, listing);
    // The cache is only a fallback: show the listing without waiting for the
    // disk (encoding and fsync), and ignore a failed write.
    unawaited(
      _write(_listing(uri), listing.toJson()).catchError((Object _) {}),
    );
    return listing;
  }

  // Folder index: every folder reachable from the roots is listed once and
  // kept on disk, so the whole tree can be browsed without the network.
  // Folder etags propagate up the tree on the server, so a folder whose etag
  // is the one recorded when its subtree was last completed is skipped whole:
  // a refresh costs one request per root unless something changed.
  static const _indexLimit = 5000;
  List<Uri> _indexRoots = const [];
  Map<String, String>? _indexed;
  bool _indexing = false;
  File get _indexFile => _file('index.json');

  Future<void> index(Iterable<Uri> roots) async {
    _indexRoots = roots.toList();
    if (_indexing || _closed) return;
    _indexing = true;
    try {
      final stored = await _read(_indexFile).catchError((Object _) => null);
      final done = _indexed ??= {
        for (final entry in (stored ?? {}).entries)
          if (entry.value is String) entry.key: entry.value as String,
      };
      var budget = _indexLimit;
      Future<void> visit(Uri uri, String? etag) async {
        if (budget <= 0) return;
        final key = OpenCloud.pathKey(uri);
        if (etag != null && done[key] == etag && await _listing(uri).exists()) {
          return;
        }
        if (_closed ||
            !_allowedNetwork(await _connectivity.checkConnectivity())) {
          throw const _IndexStopped();
        }
        budget--;
        final FolderListing listing;
        try {
          listing = await cloud.list(uri);
        } on DioException catch (error) {
          // A folder the server refuses is skipped; a lost connection ends the run.
          if (error.response != null) return;
          throw const _IndexStopped();
        }
        final json = listing.toJson();
        final text = listing.files.length < 400
            ? jsonEncode(json)
            : await Isolate.run(() => jsonEncode(json));
        await _writeText(_listing(uri), text);
        if (_recent.containsKey(key)) _remember(uri, listing);
        _noteListing(uri, listing);
        for (final file in listing.files.where(
          (file) => !file.folder && readmeName.hasMatch(file.name),
        )) {
          await _prefetchReadme(file);
        }
        for (final child in listing.files.where((file) => file.folder)) {
          await visit(child.uri, child.etag);
        }
        final tag = listing.folder.etag;
        if (tag != null && budget > 0) done[key] = tag;
      }

      try {
        for (final root in _indexRoots) {
          await visit(root, null);
        }
      } on _IndexStopped {
        // Offline or closed: resume at the next opportunity.
      }
      if (!_closed) await _write(_indexFile, done);
    } finally {
      _indexing = false;
    }
  }

  // READMEs shown above a folder are part of what it displays, so they are
  // kept on disk (by path, with the etag they were read at) and work offline.
  static final readmeName = RegExp(
    r'^readme\.(md|markdown|mdown|mkd)$',
    caseSensitive: false,
  );
  static const _readmeLimit = 1024 * 1024;

  File _readmeFile(CloudFile file) =>
      _file('readmes/${digest(OpenCloud.pathKey(file.uri))}.json');

  Future<({String? etag, String text})?> _storedReadme(CloudFile file) async {
    try {
      final data = await _read(_readmeFile(file));
      final text = data?['text'];
      return text is String
          ? (etag: data?['etag'] as String?, text: text)
          : null;
    } on Object {
      return null;
    }
  }

  /// The text of [file], from disk while its etag is still current, else from
  /// the server (and kept). Offline, the last text kept is used.
  Future<String> readmeText(CloudFile file) async {
    final stored = await _storedReadme(file);
    if (stored != null && file.etag != null && stored.etag == file.etag) {
      return stored.text;
    }
    final String text;
    try {
      text = utf8.decode(
        await cloud.bytes(file.uri, limit: _readmeLimit),
        allowMalformed: true,
      );
    } on DioException catch (error) {
      if (stored != null && error.response == null) return stored.text;
      rethrow;
    }
    if (!_closed) {
      unawaited(
        _write(_readmeFile(file), {
          'etag': file.etag,
          'text': text,
        }).catchError((Object _) {}),
      );
    }
    return text;
  }

  Future<void> _prefetchReadme(CloudFile file) async {
    final stored = await _storedReadme(file);
    if (stored != null && file.etag != null && stored.etag == file.etag) return;
    try {
      await readmeText(file);
    } on Object {
      // The card will try again when the folder is opened.
    }
  }

  // Search over the index. Every listing on disk is held as one map (folder
  // path -> entries), built on the first search and then kept current by each
  // listing written, so a query is a scan of memory, not of the disk.
  Map<String, List<CloudFile>>? _corpus;
  Future<Map<String, List<CloudFile>>>? _corpusLoading;
  final _corpusPending = <String, List<CloudFile>>{};
  final _folded = Expando<String>('folded name');

  void _noteListing(Uri uri, FolderListing listing) {
    final key = OpenCloud.pathKey(uri);
    final corpus = _corpus;
    if (corpus == null) {
      if (_corpusLoading != null) _corpusPending[key] = listing.files;
      return;
    }
    final previous = corpus[key];
    corpus[key] = listing.files;
    if (previous == null) return;
    // Folders that vanished from this one take their own listings with them.
    final kept = {
      for (final file in listing.files)
        if (file.folder) OpenCloud.pathKey(file.uri),
    };
    for (final file in previous.where((file) => file.folder)) {
      final gone = OpenCloud.pathKey(file.uri);
      if (kept.contains(gone)) continue;
      for (final other in corpus.keys.toList()) {
        if (other != gone && !other.startsWith('$gone/')) continue;
        corpus.remove(other);
        _indexed?.remove(other);
        unawaited(
          _file('listings/${digest(other)}.json')
              .delete()
              .catchError((Object _) => File('')),
        );
      }
    }
  }

  // Static, so the isolate's closure does not capture the storage itself.
  static Future<List<FolderListing>> _scan(List<String> paths) =>
      Isolate.run(() {
        final found = <FolderListing>[];
        for (final path in paths) {
          try {
            found.add(
              FolderListing.fromJson(
                jsonDecode(File(path).readAsStringSync()) as Json,
              ),
            );
          } on Object {
            // A half-written or foreign file is not part of the index.
          }
        }
        return found;
      });

  Future<Map<String, List<CloudFile>>> _loadCorpus() =>
      _corpusLoading ??= () async {
        final directory = Directory('${this.directory.path}/listings');
        final paths = directory.existsSync()
            ? [
                for (final item in directory.listSync())
                  if (item is File && item.path.endsWith('.json')) item.path,
              ]
            : <String>[];
        final listings = await _scan(paths);
        final corpus = <String, List<CloudFile>>{
          for (final listing in listings)
            OpenCloud.pathKey(listing.folder.uri): listing.files,
          ..._corpusPending,
        };
        _corpusPending.clear();
        return _corpus = corpus;
      }();

  /// Whether a search can be answered from the index: plain words only, the
  /// server's own operators (`is:favorite`, `name:*`, quotes) are its business.
  static bool indexable(String query) =>
      query.trim().isNotEmpty && !RegExp(r'[:*"]').hasMatch(query);

  static const _accents = {
    'àáâãäå': 'a',
    'ç': 'c',
    'èéêë': 'e',
    'ìíîï': 'i',
    'ñ': 'n',
    'òóôõö': 'o',
    'ùúûü': 'u',
    'ýÿ': 'y',
  };

  static String fold(String text) {
    var value = text.toLowerCase();
    for (final entry in _accents.entries) {
      value = value.replaceAll(RegExp('[${entry.key}]'), entry.value);
    }
    return value;
  }

  /// Whether the last indexing covered every root, i.e. the index can be
  /// trusted to hold everything. It is also trusted offline, as the best there is.
  Future<bool> _indexComplete() async {
    final stored =
        _indexed ??
        {
          for (final entry
              in ((await _read(_indexFile).catchError((Object _) => null)) ??
                      {})
                  .entries)
            if (entry.value is String) entry.key: entry.value as String,
        };
    _indexed ??= stored;
    if (_indexRoots.isEmpty) return stored.isNotEmpty;
    return _indexRoots.every(
      (root) => stored.containsKey(OpenCloud.pathKey(root)),
    );
  }

  /// Names matching every word of [query], from the index; null when the index
  /// cannot answer (not built yet, still partial while the server is reachable).
  Future<SearchResults?> searchIndex(
    String query, {
    int offset = 0,
    int limit = 100,
    required bool online,
  }) async {
    if (!indexable(query)) return null;
    if (online && !await _indexComplete()) return null;
    final corpus = await _loadCorpus();
    if (corpus.isEmpty) return null;
    final words = fold(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final matches = <(int, CloudFile)>[];
    for (final files in corpus.values) {
      for (final file in files) {
        final name = _folded[file] ??= fold(file.name);
        if (!words.every(name.contains)) continue;
        matches.add((name.startsWith(words.first) ? 0 : 1, file));
      }
    }
    matches.sort((a, b) {
      if (a.$1 != b.$1) return a.$1.compareTo(b.$1);
      if (a.$2.folder != b.$2.folder) return a.$2.folder ? -1 : 1;
      return (_folded[a.$2] ?? '').compareTo(_folded[b.$2] ?? '');
    });
    final page = matches.skip(offset).take(limit).map((match) => match.$2);
    return SearchResults(page.toList(), matches.length);
  }

  // Small images (thumbnails, space illustrations, profile photo) are kept on
  // disk so they show up at launch without waiting for the network. Keys carry
  // the etag, so an entry never goes stale; the folder is size-bounded.
  static const _imageBudget = 96 * 1024 * 1024;
  int _imageWrites = 0;
  Directory get _imageDirectory => Directory('${directory.path}/thumbs');
  File get _avatarFile => _file('avatar');

  Future<Uint8List?> _readImage(File file) async {
    try {
      final bytes = await file.readAsBytes();
      unawaited(file.setLastModified(DateTime.now()).catchError((Object _) {}));
      return bytes;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _writeImage(File file, Uint8List bytes) async {
    await file.parent.create(recursive: true);
    final stage = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await stage.writeAsBytes(bytes, flush: true);
    await stage.rename(file.path);
  }

  /// The image stored under [key], else [fetch]ed and stored. When [network]
  /// is false only the disk is consulted, so nothing is requested while offline.
  Future<Uint8List> loadImage(
    String key,
    Future<Uint8List> Function() fetch, {
    bool network = true,
  }) async {
    final file = File('${_imageDirectory.path}/${digest(key)}');
    final stored = await _readImage(file);
    if (stored != null) return stored;
    if (!network) throw StateError('Offline');
    final bytes = await fetch();
    if (!_closed) {
      unawaited(
        _writeImage(file, bytes)
            .then((_) => ++_imageWrites % 50 == 0 ? _pruneImages() : null)
            .catchError((Object _) {}),
      );
    }
    return bytes;
  }

  Future<void> _pruneImages() async {
    final dir = _imageDirectory;
    if (!await dir.exists()) return;
    final entries = <(File, int, DateTime)>[];
    var total = 0;
    await for (final item in dir.list(followLinks: false)) {
      if (item is! File) continue;
      final stat = await item.stat();
      total += stat.size;
      entries.add((item, stat.size, stat.modified));
    }
    entries.sort((a, b) => a.$3.compareTo(b.$3));
    for (final (file, size, _) in entries) {
      if (total <= _imageBudget) break;
      try {
        await file.delete();
      } on FileSystemException {
        continue;
      }
      total -= size;
    }
  }

  Future<Uint8List?> cachedAvatar() => _readImage(_avatarFile);

  Future<void> rememberAvatar(Uint8List? bytes) async {
    if (bytes == null) {
      if (await _avatarFile.exists()) await _avatarFile.delete();
    } else {
      await _writeImage(_avatarFile, bytes);
    }
  }

  bool isFavorite(CloudFile file) =>
      _favoriteChanges[file.key] ??
      (file.favorite || favorites.containsKey(file.key));

  Future<void> changeFavorite(CloudFile file) async {
    final value = !isFavorite(file);
    var local = file.id.isEmpty;
    if (file.id.isNotEmpty) {
      try {
        await cloud.favorite(file, value);
        _pendingFavorites.remove(file.key);
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        if (status == null) {
          _pendingFavorites[file.key] = (file, value);
        } else if ([404, 405, 501].contains(status)) {
          local = true;
        } else {
          rethrow;
        }
      } on UnsupportedError {
        local = true;
      }
    }
    if (local) {
      _localFavorites.add(file.key);
    } else {
      _localFavorites.remove(file.key);
    }
    _recentFavorites[file.key] = DateTime.now();
    _favoriteChanges[file.key] = value;
    if (value) {
      favorites[file.key] = file;
    } else {
      favorites.remove(file.key);
    }
    await _changed();
  }

  Future<void> _syncFavorites() async {
    if (_syncingFavorites || _pendingFavorites.isEmpty || _closed) return;
    _syncingFavorites = true;
    try {
      for (final (file, value) in _pendingFavorites.values.toList()) {
        if (_closed) return;
        try {
          await cloud.favorite(file, value);
          if (_pendingFavorites[file.key]?.$2 == value) {
            _pendingFavorites.remove(file.key);
            _recentFavorites[file.key] = DateTime.now();
          }
        } on DioException catch (error) {
          if (error.response == null) break;
          if ([404, 405, 501].contains(error.response?.statusCode)) {
            _pendingFavorites.remove(file.key);
            _localFavorites.add(file.key);
          }
        } on UnsupportedError {
          _pendingFavorites.remove(file.key);
          _localFavorites.add(file.key);
        }
      }
      if (!_closed) await _changed();
    } finally {
      _syncingFavorites = false;
    }
  }

  Future<void> rememberFavorites(List<CloudFile> files) async {
    if (_closed) return;
    final remote = {for (final file in files) file.key: file};
    final settledBefore = DateTime.now().subtract(const Duration(seconds: 30));
    _recentFavorites.removeWhere((_, time) => time.isBefore(settledBefore));
    bool keepLocal(String key) =>
        _pendingFavorites.containsKey(key) ||
        _localFavorites.contains(key) ||
        _recentFavorites.containsKey(key);
    _favoriteChanges.removeWhere((key, _) => !keepLocal(key));
    favorites.removeWhere(
      (key, _) => !remote.containsKey(key) && !keepLocal(key),
    );
    for (final file in remote.values) {
      if (_favoriteChanges[file.key] != false) favorites[file.key] = file;
    }
    await _changed();
  }

  Future<void> queueUpload(
    Uri directory,
    String name,
    Stream<List<int>> contents, {
    CloudFile? replacement,
    String? editingKey,
    bool textEdit = false,
    String? batch,
  }) async {
    if (_closed) return;
    final uri = replacement?.uri ?? childUri(directory, [name]);
    name = localName(name);
    final id = digest('${DateTime.now().microsecondsSinceEpoch}:$uri');
    final source = _file('uploads/$id/$name');
    await source.parent.create(recursive: true);
    try {
      final sink = source.openWrite();
      try {
        await sink.addStream(contents);
      } finally {
        await sink.close();
      }
    } catch (_) {
      await source.parent.delete(recursive: true);
      rethrow;
    }
    if (_closed) {
      if (await source.parent.exists()) {
        await source.parent.delete(recursive: true);
      }
      return;
    }
    Transfer? superseded;
    TransferStatus? previousStatus;
    if (textEdit) {
      superseded = _pendingText(replacement!);
      if (superseded != null &&
          (![
                TransferStatus.waiting,
                TransferStatus.paused,
              ].contains(superseded.status) ||
              superseded.cancellation != null ||
              superseded.uploadSession != null ||
              superseded.etag != replacement.etag)) {
        await source.parent.delete(recursive: true);
        throw StateError('Pending edit');
      }
      previousStatus = superseded?.status;
      if (superseded != null) superseded.status = TransferStatus.canceled;
    }
    final upload = Transfer(
      id,
      TransferKind.upload,
      uri,
      name,
      '',
      source: source.path,
      etag: replacement?.etag,
      editingKey: editingKey,
      textEdit: textEdit,
      batch: batch,
    );
    upload.total = await source.length();
    transfers.insert(0, upload);
    try {
      await _changed();
    } catch (_) {
      transfers.remove(upload);
      if (superseded != null) superseded.status = previousStatus!;
      await source.parent.delete(recursive: true);
      rethrow;
    }
    if (superseded?.source case final String previous) {
      final staged = File(previous);
      if (await staged.exists()) await staged.parent.delete(recursive: true);
    }
    _kick();
  }

  Transfer? _pendingText(CloudFile file) => transfers
      .where(
        (item) =>
            item.textEdit && item.editingKey == file.key && !item.finished,
      )
      .firstOrNull;

  Future<File> editorSource(CloudFile file) async {
    final pending = _pendingText(file);
    if (pending == null) return fileFor(file, allowStale: false);
    if (![
          TransferStatus.waiting,
          TransferStatus.paused,
        ].contains(pending.status) ||
        pending.cancellation != null ||
        pending.uploadSession != null) {
      throw StateError('Pending edit');
    }
    return File(pending.source!);
  }

  Future<File> readerSource(CloudFile file) async {
    final pending = _pendingText(file);
    if (pending == null) {
      final last = transfers
          .where(
            (item) =>
                item.textEdit &&
                item.editingKey == file.key &&
                item.status == TransferStatus.done &&
                item.etag == file.etag,
          )
          .firstOrNull;
      if (last != null) {
        final copy = _textPreview(last);
        if (await copy.exists()) return copy;
      }
      return fileFor(file);
    }
    final staged = File(pending.source!);
    final copy = _textPreview(pending);
    try {
      if (!await copy.exists()) {
        await copy.parent.create(recursive: true);
        await staged.copy(copy.path);
      }
      return copy;
    } on FileSystemException {
      return fileFor(file);
    }
  }

  File _textPreview(Transfer item) =>
      _file('view/${digest(item.id)}/${localName(item.name)}');

  Future<CloudFile> editableVersion(CloudFile file) async {
    if (_pendingText(file) != null) return file;
    try {
      final current = await cloud.locate(file);
      if (current != null) return current;
    } on DioException catch (error) {
      if (error.response != null) rethrow;
      return file;
    }
    throw StateError('File no longer exists');
  }

  Future<void> queueTextEdit(CloudFile file, List<int> bytes) async {
    if (_closed || file.etag?.isNotEmpty != true || !file.allows('W')) {
      throw StateError('Edit permissions');
    }
    final pending = _pendingText(file);
    if (pending != null &&
        (pending.etag != file.etag || pending.uploadSession != null)) {
      throw StateError('Pending edit');
    }
    await queueUpload(
      file.uri,
      file.name,
      Stream.value(bytes),
      replacement: file,
      editingKey: file.key,
      textEdit: true,
    );
  }

  Future<void> queueOffline(CloudFile file) async {
    if (_closed) return;
    _pinRevision++;
    _syncAgain = _syncing != null;
    _pins.add(file.key);
    _excluded.remove(file.key);
    offline[file.key] = file;
    if (!file.folder) await _enqueueOffline(file);
    await _changed();
    _kick();
    _startSync();
  }

  Future<void> _enqueueOffline(CloudFile file) async {
    if (!file.downloadable) return;
    if (_versions[file.key] ==
            (file.etag ?? file.modified?.toIso8601String()) &&
        await offlineFile(file).exists()) {
      return;
    }
    final queued = transfers
        .where(
          (item) =>
              item.kind == TransferKind.offline &&
              item.source == file.key &&
              !item.finished,
        )
        .firstOrNull;
    if (queued != null && queued.uri == file.uri && queued.etag == file.etag) {
      return;
    }
    final id = digest('${DateTime.now().microsecondsSinceEpoch}:${file.uri}');
    if (queued != null) await _cancelOfflineTransfer(queued);
    transfers.insert(
      0,
      Transfer(
        id,
        TransferKind.offline,
        file.uri,
        file.name,
        offlineFile(file).path,
        source: file.key,
        etag: file.etag,
      ),
    );
  }

  Future<void> syncOffline(Iterable<CloudFile> files) async {
    if (_closed) return;
    if (files.any((file) => offline.containsKey(file.key))) _startSync();
  }

  Future<void> _cancelOfflineTransfer(Transfer item) async {
    item.status = TransferStatus.canceled;
    item.cancellation?.cancel();
    if (item.cancellation != null) return;
    final part = File('${item.path}.${item.id}.part');
    if (await part.exists()) await part.delete();
  }

  Future<void> _dropOffline(CloudFile target) async {
    offline.remove(target.key);
    _versions.remove(target.key);
    for (final item in transfers.where(
      (item) =>
          item.kind == TransferKind.offline &&
          item.source == target.key &&
          !item.finished,
    )) {
      await _cancelOfflineTransfer(item);
    }
    final copy = offlineFile(target);
    if (await copy.exists()) await copy.delete();
    if (target.folder) {
      final listing = _listing(target.uri);
      if (await listing.exists()) await listing.delete();
    }
  }

  Future<void> removeOffline(CloudFile file) async {
    _pinRevision++;
    _syncAgain = _syncing != null;
    final prefix = '${OpenCloud.pathKey(file.uri)}/';
    final targets = offline.values
        .where(
          (entry) =>
              entry.key == file.key ||
              (file.folder && entry.uri.path.startsWith(prefix)),
        )
        .toList();
    for (final target in targets) {
      _pins.remove(target.key);
      await _dropOffline(target);
    }
    _excluded.add(file.key);
    await _changed();
  }

  Future<File> fileFor(CloudFile file, {bool allowStale = true}) =>
      _fileFor(file, allowStale: allowStale);

  File _viewFile(CloudFile file) => _file(
    'view/${digest('${file.key}:${file.etag ?? file.modified}')}/${localName(file.name)}',
  );

  /// Whether the content of [file] is already on this phone (kept offline or
  /// opened before), so it opens without the network.
  bool hasContent(CloudFile file) =>
      localCopy(file) != null || _viewFile(file).existsSync();

  /// Whether the phone has any network at all.
  Future<bool> get reachable async => !(await _connectivity.checkConnectivity())
      .contains(ConnectivityResult.none);

  Future<File> _fileFor(
    CloudFile file, {
    bool allowStale = true,
    CancelToken? cancel,
    ProgressCallback? progress,
  }) async {
    final offline = localCopy(file);
    final path = _viewFile(file);
    if (offline != null &&
        (_versions[file.key] == file.etag || file.etag == null)) {
      if (!await path.exists()) {
        await path.parent.create(recursive: true);
        await offline.copy(path.path);
      }
      return path;
    }
    if (!await path.exists()) {
      await path.parent.create(recursive: true);
      final stage = File(
        '${path.path}.${DateTime.now().microsecondsSinceEpoch}.part',
      );
      try {
        try {
          await cloud.download(
            file.uri,
            stage,
            cancel ?? CancelToken(),
            progress ?? (_, _) {},
          );
          await stage.rename(path.path);
        } on DioException catch (error) {
          if (!allowStale ||
              offline == null ||
              error.response != null ||
              CancelToken.isCancel(error)) {
            rethrow;
          }
          return offline;
        }
      } finally {
        if (await stage.exists()) await stage.delete();
      }
    }
    return path;
  }

  Future<File> workingCopy(CloudFile file) async {
    final work = _working[file.key];
    if (work != null) {
      final copy = File(work.$2);
      if (await copy.exists()) return copy;
    }
    final original = await fileFor(file);
    final copy = _file('working/${digest(file.key)}/${localName(file.name)}');
    await copy.parent.create(recursive: true);
    await original.copy(copy.path);
    final fingerprint = await sha256.bind(copy.openRead()).first;
    _working[file.key] = (file, copy.path, fingerprint.toString());
    await _save();
    return copy;
  }

  Future<void> syncEdits() async {
    if (_checkingEdits || _closed) return;
    _checkingEdits = true;
    try {
      for (final (file, path, previous) in _working.values.toList()) {
        if (_closed) return;
        if (transfers.any(
          (item) => item.editingKey == file.key && !item.finished,
        )) {
          continue;
        }
        final local = File(path);
        if (!await local.exists()) continue;
        final fingerprint = (await sha256.bind(local.openRead()).first)
            .toString();
        if (fingerprint == previous) continue;
        await queueUpload(
          file.uri,
          file.name,
          local.openRead(),
          replacement: file,
          editingKey: file.key,
        );
        if (_closed) return;
        _working[file.key] = (file, path, fingerprint);
        await _save();
      }
    } finally {
      _checkingEdits = false;
    }
  }

  Future<void> queueDownload(CloudFile file) async {
    final id = digest('${DateTime.now().microsecondsSinceEpoch}:${file.uri}');
    transfers.insert(
      0,
      Transfer(
        id,
        TransferKind.download,
        file.uri,
        file.name,
        _file('downloads/$id/${localName(file.name)}').path,
        etag: file.etag,
      ),
    );
    await _changed();
    _kick();
  }

  bool _allowedNetwork(List<ConnectivityResult> network) =>
      !_closed &&
      !network.contains(ConnectivityResult.none) &&
      (!_wifiOnly ||
          network.contains(ConnectivityResult.wifi) ||
          network.contains(ConnectivityResult.ethernet));

  void _networkChanged(List<ConnectivityResult> network) {
    if (_closed) return;
    if (_allowedNetwork(network)) {
      _kick();
      _startSync();
      unawaited(_syncFavorites().catchError((Object _) {}));
      if (_indexRoots.isNotEmpty) {
        unawaited(index(_indexRoots).catchError((Object _) {}));
      }
    } else {
      for (final item in transfers.where(
        (item) => item.status == TransferStatus.running,
      )) {
        item.status = TransferStatus.waiting;
        item.cancellation?.cancel();
      }
    }
  }

  void updateWifi(bool value) {
    if (_wifiOnly == value) return;
    _wifiOnly = value;
    unawaited(_connectivity.checkConnectivity().then(_networkChanged));
  }

  Future<void> refreshOffline() async {
    _startSync();
    await _syncing;
  }

  void _startSync() {
    if (_syncing != null || _closed || offline.isEmpty) return;
    _syncing = _syncPinned().whenComplete(() {
      _syncing = null;
      if (_syncAgain) {
        _syncAgain = false;
        _startSync();
      }
    });
    unawaited(_syncing!.catchError((Object _) {}));
  }

  Future<void> _syncPinned() async {
    if (!_allowedNetwork(await _connectivity.checkConnectivity())) return;
    final revision = _pinRevision;
    final roots = _pins
        .map((key) => offline[key])
        .whereType<CloudFile>()
        .toList();
    final live = <String, CloudFile>{};
    final absent = <String>{};
    final listings = <FolderListing>[];
    final protected = <String>{};

    Future<void> scan(
      CloudFile file,
      Map<String, CloudFile> tree,
      List<FolderListing> folders,
    ) async {
      if (_closed || revision != _pinRevision || tree.containsKey(file.key)) {
        return;
      }
      if (_excluded.contains(file.key) && !_pins.contains(file.key)) return;
      if (!file.folder && !file.downloadable) return;
      tree[file.key] = file;
      if (!file.folder) return;
      final listing = await cloud.list(file.uri);
      folders.add(
        FolderListing(
          listing.folder,
          listing.files
              .where(
                (child) =>
                    !_excluded.contains(child.key) || _pins.contains(child.key),
              )
              .toList(),
        ),
      );
      for (final child in listing.files) {
        await scan(child, tree, folders);
      }
    }

    for (final root in roots) {
      if (_closed || revision != _pinRevision) return;
      try {
        final current = await cloud.locate(root);
        if (current == null) {
          absent.add(root.key);
          continue;
        }
        final tree = <String, CloudFile>{};
        final folders = <FolderListing>[];
        await scan(current, tree, folders);
        live.addAll(tree);
        listings.addAll(folders);
      } catch (_) {
        final prefix = '${OpenCloud.pathKey(root.uri)}/';
        protected.addAll(
          offline.values
              .where(
                (file) =>
                    file.key == root.key || file.uri.path.startsWith(prefix),
              )
              .map((file) => file.key),
        );
      }
    }
    if (_closed || revision != _pinRevision) return;
    _pins.removeAll(absent);
    final obsolete = offline.values
        .where(
          (file) =>
              !live.containsKey(file.key) && !protected.contains(file.key),
        )
        .toList();
    for (final file in obsolete) {
      if (_closed || revision != _pinRevision) return;
      await _dropOffline(file);
    }
    for (final file in live.values) {
      if (_closed || revision != _pinRevision) return;
      final previous = offline[file.key];
      if (previous?.folder == true && previous?.uri.path != file.uri.path) {
        final old = _listing(previous!.uri);
        if (await old.exists()) await old.delete();
      }
      offline[file.key] = file;
      await _enqueueOffline(file);
    }
    for (final listing in listings) {
      if (_closed || revision != _pinRevision) return;
      await _write(_listing(listing.folder.uri), listing.toJson());
    }
    await _changed();
    _kick();
  }

  Future<void> runRecovery() async {
    if (_closed || !_allowedNetwork(await _connectivity.checkConnectivity())) {
      return;
    }
    await refreshOffline();
    if (_closed) return;
    _kick();
    await _runner;
  }

  Future<void> resolveUploadConflict(Transfer item, String name) async {
    if (item.kind != TransferKind.upload ||
        item.status != TransferStatus.failed) {
      return;
    }
    final parts = item.uri.pathSegments.toList();
    parts[parts.length - 1] = localName(name);
    item.uri = item.uri.replace(pathSegments: parts);
    item.name = parts.last;
    if (item.etag != null) item.uploadSession = null;
    item.etag = null;
    await setStatus(item, TransferStatus.waiting);
  }

  Future<void> setStatus(Transfer transfer, TransferStatus status) async {
    if (transfer.kind == TransferKind.extract &&
        status == TransferStatus.canceled) {
      await cancelArchive(transfer);
      return;
    }
    transfer.status = status;
    transfer.error = null;
    transfer.lastFailureStatus = null;
    transfer.attempts = 0;
    transfer.retryAt = null;
    if (status != TransferStatus.waiting) transfer.cancellation?.cancel();
    if (status == TransferStatus.canceled) {
      final stage = transfer.kind == TransferKind.upload
          ? transfer.source
          : '${transfer.path}.${transfer.id}.part';
      if (stage != null && transfer.cancellation == null) {
        final file = File(stage);
        if (await file.exists()) await file.delete();
      }
      if (transfer.kind == TransferKind.upload &&
          transfer.etag == null &&
          transfer.cancellation == null) {
        await cloud.discardUpload(transfer.uri, transfer.id);
      }
    }
    await _changed();
    _kick();
  }

  Future<void> clearCompleted() async {
    final complete = transfers.where((item) => item.finished).toList();
    for (final item in complete.where(
      (item) => item.kind == TransferKind.download,
    )) {
      final file = File(item.path);
      if (await file.exists()) await file.parent.delete(recursive: true);
    }
    transfers.removeWhere((item) => item.finished);
    await _changed();
  }

  Future<int> size({bool pinned = false}) async {
    var total = 0;
    for (final name in pinned ? ['offline'] : ['view', 'thumbs']) {
      final target = Directory('${directory.path}/$name');
      if (!await target.exists()) continue;
      await for (final item in target.list(
        recursive: true,
        followLinks: false,
      )) {
        if (item is File) total += await item.length();
      }
    }
    return total;
  }

  Future<void> clearCache() async {
    for (final name in ['view', 'thumbs']) {
      final target = Directory('${directory.path}/$name');
      if (await target.exists()) await target.delete(recursive: true);
    }
  }

  void _kick() {
    if (_closed || _runner != null) return;
    _runner = _run().whenComplete(() => _runner = null);
    unawaited(
      _runner!.catchError((Object error, StackTrace stack) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stack),
        );
      }),
    );
  }

  Future<void> _run() async {
    while (!_closed) {
      final network = await _connectivity.checkConnectivity();
      if (!_allowedNetwork(network)) return;
      final now = DateTime.now();
      final waiting = transfers.reversed.where(
        (transfer) => transfer.status == TransferStatus.waiting,
      );
      final item = waiting
          .where((transfer) => transfer.retryAt?.isAfter(now) != true)
          .firstOrNull;
      if (item == null) {
        _retryTimer?.cancel();
        final retries =
            waiting.map((item) => item.retryAt).whereType<DateTime>().toList()
              ..sort();
        if (retries.isNotEmpty) {
          _retryTimer = Timer(retries.first.difference(now), _kick);
        }
        return;
      }
      await _runTransfer(item);
    }
  }

  Future<void> _runTransfer(Transfer item) async {
    final cancel = CancelToken();
    item.status = TransferStatus.running;
    item.cancellation = cancel;
    item.error = null;
    item.retryAt = null;
    if (item.kind == TransferKind.extract) {
      item.received = 0;
      item.archivePhase = ArchivePhase.downloading;
    }
    final stopwatch = Stopwatch()..start();
    var lastUpdate = 0, lastAmount = 0;
    void tick(int amount, int total) {
      item.received = amount;
      item.total = total;
      final elapsed = stopwatch.elapsedMilliseconds;
      if (elapsed - lastUpdate < 150 || _closed) return;
      item.speed =
          (amount - lastAmount).clamp(0, amount) *
          1000 /
          (elapsed - lastUpdate);
      lastUpdate = elapsed;
      lastAmount = amount;
      notifyListeners();
    }

    File? stage;
    try {
      await _changed();
      if (item.kind == TransferKind.extract) {
        await _runArchive(item, cancel);
        item.received = item.total;
        item.status = TransferStatus.done;
      } else if (item.kind == TransferKind.upload) {
        final source = File(item.source!);
        await cloud.upload(
          item.uri,
          source,
          cancel,
          tick,
          replaceEtag: item.etag,
          resumeKey: item.id,
          uploadSession: item.uploadSession,
          rememberSession: item.textEdit
              ? null
              : (session) {
                  item.uploadSession = session;
                  return _save();
                },
        );
        item.uploadSession = null;
        final key = item.editingKey;
        final working = key == null ? null : _working[key];
        if (key != null && item.etag != null && working != null) {
          try {
            final updated = (await cloud.propfind(
              item.uri,
              depth: '0',
            )).firstOrNull;
            if (updated != null) {
              _working[key] = (updated, working.$2, working.$3);
            }
          } on DioException {
            /* A later edit can be resolved as a conflict. */
          }
        }
        if (item.textEdit && await source.exists()) {
          final preview = _textPreview(item);
          try {
            await preview.parent.create(recursive: true);
            await source.copy(preview.path);
          } on FileSystemException {
            // The server already committed the edit.
          }
        }
        item.status = TransferStatus.done;
        await _save();
        if (await source.exists()) await source.parent.delete(recursive: true);
        if (key != null && offline.containsKey(key)) _startSync();
      } else {
        final dest = File(item.path);
        await dest.parent.create(recursive: true);
        stage = File('${dest.path}.${item.id}.part');
        await cloud.download(
          item.uri,
          stage,
          cancel,
          tick,
          resumeEtag: item.etag,
        );
        if (cancel.isCancelled || item.status != TransferStatus.running) return;
        await stage.rename(dest.path);
        if (item.kind == TransferKind.offline) {
          _versions[item.source!] =
              item.etag ?? offline[item.source]?.modified?.toIso8601String();
        }
      }
      if (item.status == TransferStatus.running) {
        item.status = TransferStatus.done;
      }
    } catch (error) {
      if (item._archiveCancelRequested) {
        item.status = TransferStatus.canceled;
      } else if (item.status == TransferStatus.running) {
        item.error = error;
        item.lastFailureStatus = error is DioException
            ? error.response?.statusCode
            : null;
        final temporary =
            error is SocketException ||
            error is TimeoutException ||
            [408, 429, 500, 502, 503, 504].contains(item.lastFailureStatus) ||
            error is DioException &&
                [
                  DioExceptionType.connectionError,
                  DioExceptionType.connectionTimeout,
                  DioExceptionType.sendTimeout,
                  DioExceptionType.receiveTimeout,
                ].contains(error.type);
        if (temporary && item.attempts < 5) {
          item.attempts++;
          item.retryAt = DateTime.now().add(
            Duration(seconds: 5 * (1 << item.attempts)),
          );
          item.status = TransferStatus.waiting;
        } else {
          item.status = TransferStatus.failed;
        }
      }
    } finally {
      if (stage != null &&
          (item.finished || item.etag == null) &&
          await stage.exists()) {
        await stage.delete();
      }
      if (item.status == TransferStatus.canceled &&
          item.kind == TransferKind.upload) {
        final source = File(item.source!);
        if (await source.exists()) await source.parent.delete(recursive: true);
        if (item.etag == null) await cloud.discardUpload(item.uri, item.id);
      }
      item.cancellation = null;
      item.archivePhase = null;
      item._archiveCancelRequested = false;
      item.speed = 0;
      await _changed();
    }
  }

  static Future<void> purge(String id) async {
    final root = await getApplicationSupportDirectory();
    final directory = Directory("${root.path}/accounts/$id");
    if (await directory.exists()) await directory.delete(recursive: true);
  }

  Future<void> close({
    bool purge = false,
    bool terminateNetwork = false,
  }) async {
    _closed = true;
    _syncTimer?.cancel();
    _retryTimer?.cancel();
    await _network?.cancel();
    for (final item in transfers) {
      if (item.status == TransferStatus.running) {
        item.status = TransferStatus.waiting;
        item.cancellation?.cancel();
      }
    }
    if (terminateNetwork) cloud.terminate();
    await _runner?.catchError((Object _) {});
    await _syncing?.catchError((Object _) {});
    await _writing;
    if (purge && await directory.exists()) {
      await directory.delete(recursive: true);
    }
    dispose();
  }
}

class _IndexStopped implements Exception {
  const _IndexStopped();
}
