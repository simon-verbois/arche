part of 'storage.dart';

extension SearchIndex on AccountStorage {
  // Folder index: every folder reachable from the roots is listed once and
  // kept on disk, so the whole tree can be browsed without the network.
  // Folder etags propagate up the tree on the server, so a folder whose etag
  // is the one recorded when its subtree was last completed is skipped whole:
  // a refresh costs one request per root unless something changed.
  File get _indexFile => _file('index.json');

  Future<void> index(
    Iterable<Uri> roots, {
    (Uri, FolderListing)? initial,
  }) async {
    _indexRoots = roots.toList();
    if (_indexing || _closed) return;
    _indexing = true;
    try {
      final stored = await _read(_indexFile).catchError((Object _) => null);
      final done = _indexed ??= {
        for (final entry in (stored ?? {}).entries)
          if (entry.value is String) entry.key: entry.value as String,
      };
      var budget = AccountStorage._indexLimit;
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
        if (initial case (final root, final current) when root == uri) {
          // The foreground request already cached and indexed this listing.
          listing = current;
        } else {
          try {
            listing = await cloud.list(uri);
          } on DioException catch (error) {
            // A folder the server refuses is skipped; a lost connection ends the run.
            if (error.response != null) return;
            throw const _IndexStopped();
          }
          if (_recent.containsKey(key)) _remember(uri, listing);
          _noteListing(uri, listing);
          await _writeListing(uri, listing);
        }
        for (final file in listing.files.where(
          (file) =>
              !file.folder && AccountStorage.readmeName.hasMatch(file.name),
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

  // Search over the index. Every listing on disk is held as one map (folder
  // path -> entries), built on the first search and then kept current by each
  // listing written, so a query is a scan of memory, not of the disk.

  void _noteListing(Uri uri, FolderListing listing) {
    _lastQuery = null;
    _lastMatches = const [];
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
          for (final entry in _recent.entries) entry.key: entry.value.files,
          ..._corpusPending,
        };
        // Old cache files can outlive a folder removed before the first search.
        final children = {
          for (final entry in corpus.entries)
            entry.key: {
              for (final file in entry.value)
                if (file.folder) OpenCloud.pathKey(file.uri),
            },
        };
        bool reachable(String key) {
          var child = key;
          while (child.lastIndexOf('/') > 0) {
            final parent = child.substring(0, child.lastIndexOf('/'));
            if (children[parent] case final known?
                when !known.contains(child)) {
              return false;
            }
            child = parent;
          }
          return true;
        }

        corpus.removeWhere((key, _) => !reachable(key));
        _corpusPending.clear();
        return _corpus = corpus;
      }();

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
    if (!AccountStorage.indexable(query)) return null;
    if (online && !await _indexComplete()) return null;
    final corpus = await _loadCorpus();
    if (corpus.isEmpty) return null;
    final normalized = AccountStorage.fold(query.trim());
    if (_lastQuery == normalized) {
      return SearchResults(
        _lastMatches.skip(offset).take(limit).toList(),
        _lastMatches.length,
      );
    }
    final words = normalized.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    final matches = <(int, CloudFile)>[];
    for (final files in corpus.values) {
      for (final file in files) {
        final name = _folded[file] ??= AccountStorage.fold(file.name);
        if (!words.every(name.contains)) continue;
        matches.add((name.startsWith(words.first) ? 0 : 1, file));
      }
    }
    matches.sort((a, b) {
      if (a.$1 != b.$1) return a.$1.compareTo(b.$1);
      if (a.$2.folder != b.$2.folder) return a.$2.folder ? -1 : 1;
      return (_folded[a.$2] ?? '').compareTo(_folded[b.$2] ?? '');
    });
    _lastMatches = [for (final match in matches) match.$2];
    _lastQuery = normalized;
    return SearchResults(
      _lastMatches.skip(offset).take(limit).toList(),
      _lastMatches.length,
    );
  }
}
