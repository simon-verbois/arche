// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';

import '../cloud/opencloud.dart';
import '../cloud/storage.dart';

class FoliraAudio extends BaseAudioHandler with QueueHandler, SeekHandler {
  FoliraAudio() {
    player.playbackEventStream.listen(
      (_) => _update(),
      onError: (Object _) => _update(),
    );
    player.currentIndexStream.listen((index) {
      final items = queue.value;
      if (index != null && index < items.length) mediaItem.add(items[index]);
    });
  }

  static Future<FoliraAudio>? _initializing;
  static Future<FoliraAudio> get instance =>
      _initializing ??= AudioService.init(
        builder: FoliraAudio.new,
        config: const AudioServiceConfig(
          androidNotificationChannelId: 'eu.folira.audio',
          androidNotificationChannelName: 'Folira · Audio',
          androidNotificationOngoing: true,
        ),
      );
  static Future<void> stopAccount(String id) async {
    if (_initializing == null) return;
    final handler = await _initializing!;
    if (handler.account == id) await handler.stop();
  }

  final player = AudioPlayer();
  String? account;
  List<String> _keys = [];
  Future<void> _loading = Future.value();

  Future<void> load(
    AccountStorage storage,
    List<CloudFile> files,
    CloudFile file,
  ) {
    final next = _loading.then((_) => _load(storage, files, file));
    _loading = next.catchError((Object _) {});
    return next;
  }

  Future<void> _load(
    AccountStorage storage,
    List<CloudFile> files,
    CloudFile file,
  ) async {
    final key = file.key;
    if (account == storage.cloud.account.id &&
        _keys.isNotEmpty &&
        _keys.contains(key)) {
      final index = _keys.indexOf(key);
      if (player.currentIndex != index) {
        await player.seek(Duration.zero, index: index);
      }
      return;
    }
    final tracks = files
        .where(
          (entry) =>
              entry.downloadable && entry.contentType.startsWith('audio/'),
        )
        .toList();
    if (!tracks.any((entry) => entry.key == key)) tracks.insert(0, file);
    final sources = <AudioSource>[];
    final items = <MediaItem>[];
    _keys = tracks.map((track) => track.key).toList();
    for (final track in tracks) {
      final item = MediaItem(id: track.key, title: track.name, album: 'Folira');
      items.add(item);
      final local = track.key == key
          ? await storage.fileFor(track)
          : storage.localCopy(track);
      sources.add(
        local == null
            ? _DeferredAudio(storage, track, item)
            : AudioSource.file(local.path, tag: item),
      );
    }
    account = storage.cloud.account.id;
    queue.add(items);
    final index = _keys.indexOf(key);
    mediaItem.add(items[index]);
    await player.setAudioSources(sources, initialIndex: index);
    _update();
  }

  void _update() {
    final waiting = player.processingState;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          player.playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.stop,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        playing: player.playing,
        updatePosition: player.position,
        bufferedPosition: player.bufferedPosition,
        speed: player.speed,
        queueIndex: player.currentIndex,
        processingState: switch (waiting) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
      ),
    );
  }

  @override
  Future<void> play() async {
    unawaited(player.play().catchError((Object _) {}));
  }

  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> stop() async {
    await player.stop();
    _keys = [];
    account = null;
    await super.stop();
  }

  @override
  Future<void> seek(Duration position) => player.seek(position);
  @override
  Future<void> skipToNext() => player.seekToNext();
  @override
  Future<void> skipToPrevious() => player.seekToPrevious();
  @override
  Future<void> skipToQueueItem(int index) =>
      player.seek(Duration.zero, index: index);
}

class _DeferredAudio extends StreamAudioSource {
  _DeferredAudio(this.storage, this.track, MediaItem item) : super(tag: item);
  final AccountStorage storage;
  final CloudFile track;
  Future<File>? _source;
  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final file = await (_source ??= storage.fileFor(track));
    final total = await file.length();
    final offset = start ?? 0;
    final stop = (end ?? total).clamp(offset, total);
    return StreamAudioResponse(
      sourceLength: total,
      contentLength: stop - offset,
      offset: offset,
      stream: file.openRead(offset, stop),
      contentType: track.contentType,
    );
  }
}
