part of 'storage.dart';

extension ArchiveTasks on AccountStorage {
  Future<Transfer?> queueArchive(CloudFile file, Uri destination) async {
    if (_closed) return null;
    final baseName = file.name.replaceFirst(
      RegExp(r'\.zip$', caseSensitive: false),
      '',
    );
    final target = childUri(destination, [
      baseName.isEmpty ? 'Archive' : localName(baseName),
    ]);
    final id = digest('${DateTime.now().microsecondsSinceEpoch}:$target');
    final item = Transfer(
      id,
      TransferKind.extract,
      target,
      file.name,
      '',
      archive: file,
    )..total = 100;
    transfers.insert(0, item);
    try {
      await _changed();
    } catch (_) {
      transfers.remove(item);
      rethrow;
    }
    _kick();
    return item;
  }

  Future<void> cancelArchive(Transfer item) async {
    if (item.status == TransferStatus.running) {
      if (item.archivePhase == ArchivePhase.publishing) return;
      item._archiveCancelRequested = true;
      item.cancellation?.cancel();
      _notify();
    } else if (item.status == TransferStatus.waiting) {
      item.status = TransferStatus.canceled;
      item.retryAt = null;
      await _changed();
    }
  }

  Future<void> _runArchive(Transfer item, CancelToken cancel) async {
    void checkCancellation() {
      if (cancel.isCancelled) throw cancel.cancelError!;
    }

    void update(ArchivePhase phase, int percent) {
      if (cancel.isCancelled) return;
      if (item.archivePhase == phase && item.received >= percent) return;
      item.archivePhase = phase;
      item.received = percent;
      _notifyTransferProgress();
    }

    final parent = item.uri.replace(
      pathSegments: item.uri.pathSegments.take(
        item.uri.pathSegments.length - 1,
      ),
    );
    final stageName = '.arche-extract-${item.id}';
    final stage = childUri(parent, [stageName]);
    Future<CloudFile?> lookup(Uri uri) async {
      try {
        return (await cloud.propfind(
          uri,
          depth: '0',
          cancel: cancel,
        )).firstOrNull;
      } on DioException catch (error) {
        if (error.response?.statusCode != 404) rethrow;
        return null;
      }
    }

    // A previous MOVE may have succeeded before its response reached Arche.
    final publishedId = item.archiveFolderId;
    if (publishedId != null && (await lookup(item.uri))?.id == publishedId) {
      return;
    }
    checkCancellation();
    final temporary = await Directory.systemTemp.createTemp('arche-unzip-');
    var stageTouched = false;
    var published = false;
    try {
      final archive = item.archive!;
      final source = await _fileFor(
        archive,
        cancel: cancel,
        progress: (received, total) {
          final size = total > 0 ? total : (archive.size ?? 0);
          if (size > 0) {
            update(
              ArchivePhase.downloading,
              (received * 25 ~/ size).clamp(0, 25),
            );
          }
        },
      );
      checkCancellation();
      update(ArchivePhase.extracting, 25);
      final result = await extractZipInBackground(
        source.path,
        temporary.path,
        cancel,
        (progress) =>
            update(ArchivePhase.extracting, 25 + (progress * 25).floor()),
      );
      if (result.files.isEmpty && result.directories.isEmpty) {
        throw const FormatException('Empty archive');
      }
      update(ArchivePhase.uploading, 50);
      if (await lookup(item.uri) != null) {
        final options = RequestOptions(
          path: item.uri.toString(),
          method: 'MOVE',
        );
        throw DioException.badResponse(
          statusCode: 412,
          requestOptions: options,
          response: Response(requestOptions: options, statusCode: 412),
        );
      }
      if (await lookup(stage) != null) {
        await cloud.delete(stage);
      }
      checkCancellation();
      stageTouched = true;
      await cloud.mkdir(parent, stageName);

      // Each directory precedes its children when sorted by path.
      final directories = result.directories.toList()..sort();
      final total = result.files.fold(
        directories.length,
        (sum, entry) => sum + entry.size + 1,
      );
      var completed = 0;
      void uploadProgress([int sent = 0]) =>
          update(ArchivePhase.uploading, 50 + (completed + sent) * 49 ~/ total);

      for (final directory in directories) {
        checkCancellation();
        final parts = directory.split('/');
        final folder = childUri(stage, parts.take(parts.length - 1));
        await cloud.mkdir(folder, parts.last);
        completed++;
        uploadProgress();
      }
      for (final entry in result.files) {
        checkCancellation();
        final parts = entry.name.split('/');
        final target = childUri(stage, [
          ...parts.take(parts.length - 1),
          localName(parts.last),
        ]);
        await cloud.upload(
          target,
          File(entry.path),
          cancel,
          (sent, _) => uploadProgress(sent.clamp(0, entry.size)),
          rememberSession: (_) async {},
        );
        completed += entry.size + 1;
        uploadProgress();
      }

      final folder = await lookup(stage);
      if (folder != null && folder.id.isNotEmpty) {
        item.archiveFolderId = folder.id;
        await _save();
      }
      checkCancellation();
      update(ArchivePhase.publishing, 99);
      await cloud.relocate(stage, item.uri);
      published = true;
    } finally {
      try {
        if (stageTouched && !published) {
          await cloud.delete(stage).catchError((Object _) {});
        }
      } finally {
        // The result of the remote operation takes precedence over local cleanup.
        await temporary
            .delete(recursive: true)
            .catchError((Object _) => temporary);
      }
    }
  }
}
