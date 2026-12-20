part of '../reader.dart';

String _duration(Duration value) =>
    '${value.inMinutes}:${(value.inSeconds % 60).toString().padLeft(2, '0')}';

class _VideoReader extends StatefulWidget {
  const _VideoReader({
    required this.file,
    required this.storage,
    required this.subtitles,
    required this.preferences,
    required this.positionKey,
  });
  final CloudFile file;
  final AccountStorage storage;
  final List<CloudFile> subtitles;
  final Preferences preferences;
  final String positionKey;
  @override
  State<_VideoReader> createState() => _VideoReaderState();
}

class _VideoReaderState extends State<_VideoReader> {
  VideoPlayerController? _player;
  MediaStream? _stream;
  late final _ready = _load();

  Future<ClosedCaptionFile>? _subtitles() {
    final point = widget.file.name.lastIndexOf('.');
    final name =
        (point < 0 ? widget.file.name : widget.file.name.substring(0, point))
            .toLowerCase();
    final tracks = widget.subtitles
        .where(
          (file) =>
              file.downloadable &&
              file.name.toLowerCase().startsWith('$name.') &&
              ['srt', 'vtt'].contains(file.extension),
        )
        .toList();
    if (tracks.isEmpty) return null;
    final track = tracks.first;
    return (() async {
      final file = await widget.storage.fileFor(track);
      final text = utf8.decode(await file.readAsBytes(), allowMalformed: true);
      return track.extension == 'vtt'
          ? WebVTTCaptionFile(text)
          : SubRipCaptionFile(text);
    })();
  }

  Future<void> _load() async {
    final local = widget.storage.localCopy(widget.file);
    if (local == null && Platform.isAndroid) {
      final stream = await MediaStream.open(widget.storage.cloud, widget.file);
      if (!mounted) {
        await stream.close();
        return;
      }
      _stream = stream;
      _player = VideoPlayerController.networkUrl(
        stream.uri,
        closedCaptionFile: _subtitles(),
      );
      try {
        await _player!.initialize();
      } catch (_) {
        await _player?.dispose();
        _player = null;
        await stream.close();
        _stream = null;
      }
    }
    if (!mounted) return;
    if (_player == null) {
      final file = await widget.storage.fileFor(widget.file);
      if (!mounted) return;
      _player = VideoPlayerController.file(
        file,
        closedCaptionFile: _subtitles(),
      );
      await _player!.initialize();
    }
    final controller = _player!;
    if (!mounted ||
        !widget.preferences.enabled('rememberReading', fallback: true)) {
      return;
    }
    final value =
        int.tryParse(widget.preferences.value(widget.positionKey, '0')) ?? 0;
    if (value > 0 && value < controller.value.duration.inMilliseconds) {
      await controller.seekTo(Duration(milliseconds: value));
    }
  }

  @override
  void dispose() {
    final controller = _player;
    if (controller != null &&
        controller.value.isInitialized &&
        widget.preferences.enabled('rememberReading', fallback: true)) {
      unawaited(
        widget.preferences.store.setString(
          widget.positionKey,
          '${controller.value.position.inMilliseconds}',
        ),
      );
    }
    unawaited(controller?.dispose());
    unawaited(_stream?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _ready,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return EmptyNotice(
          tr(context, 'Vidéo illisible', 'Could not play video'),
        );
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(
                minHeight: 2,
                semanticsLabel: tr(
                  context,
                  'Chargement de la vidéo',
                  'Loading video',
                ),
              ),
            ),
            Icon(
              Icons.video_file_rounded,
              size: 96,
              color: Palette.of(context).muted,
            ),
          ],
        );
      }
      final controller = _player!;
      return Column(
        children: [
          Expanded(
            child: Center(
              child: AspectRatio(
                aspectRatio: controller.value.aspectRatio,
                child: Stack(
                  alignment: Alignment.bottomCenter,
                  children: [
                    VideoPlayer(controller),
                    ValueListenableBuilder(
                      valueListenable: controller,
                      builder: (context, value, _) =>
                          ClosedCaption(text: value.caption.text),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ValueListenableBuilder(
            valueListenable: controller,
            builder: (context, value, _) => Column(
              children: [
                VideoProgressIndicator(
                  controller,
                  allowScrubbing: true,
                  padding: const EdgeInsets.all(10),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      onPressed: value.isPlaying
                          ? controller.pause
                          : controller.play,
                      tooltip: value.isPlaying
                          ? tr(context, 'Pause', 'Pause')
                          : tr(context, 'Lire', 'Play'),
                      icon: Icon(
                        value.isPlaying ? LucideIcons.pause : LucideIcons.play,
                      ),
                    ),
                    Text(
                      '${_duration(value.position)} / ${_duration(value.duration)}',
                    ),
                    Builder(
                      builder: (anchor) => ArcheIconButton(
                        tooltip: tr(context, 'Vitesse', 'Speed'),
                        icon: LucideIcons.gauge,
                        width: 48,
                        height: 48,
                        onPressed: () async {
                          final speed = await anchoredActions<double>(anchor, [
                            for (final speed in [.5, 1.0, 1.25, 1.5, 2.0])
                              SheetAction(
                                speed,
                                speed == value.playbackSpeed
                                    ? LucideIcons.check
                                    : LucideIcons.gauge,
                                '$speed×',
                              ),
                          ]);
                          if (speed != null && anchor.mounted) {
                            await controller.setPlaybackSpeed(speed);
                          }
                        },
                      ),
                    ),
                    IconButton(
                      tooltip: tr(context, 'Plein écran', 'Full screen'),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (context) => Scaffold(
                            backgroundColor: Colors.black,
                            body: SafeArea(
                              child: Stack(
                                children: [
                                  Center(
                                    child: AspectRatio(
                                      aspectRatio: value.aspectRatio,
                                      child: Stack(
                                        alignment: Alignment.bottomCenter,
                                        children: [
                                          VideoPlayer(controller),
                                          ValueListenableBuilder(
                                            valueListenable: controller,
                                            builder: (context, value, _) =>
                                                ClosedCaption(
                                                  text: value.caption.text,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  const BackButton(color: Colors.white),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      icon: const Icon(LucideIcons.maximize),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

class _AudioReader extends StatefulWidget {
  const _AudioReader({
    required this.file,
    required this.siblings,
    required this.storage,
  });
  final CloudFile file;
  final List<CloudFile> siblings;
  final AccountStorage storage;
  @override
  State<_AudioReader> createState() => _AudioReaderState();
}

class _AudioReaderState extends State<_AudioReader> {
  late final _audio = _load();
  Future<ArcheAudio> _load() async {
    final audio = await ArcheAudio.instance;
    await audio.load(widget.storage, widget.siblings, widget.file);
    return audio;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _audio,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return EmptyNotice(
          tr(context, 'Audio illisible', 'Could not play audio'),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final audio = snapshot.data!;
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  LucideIcons.audioLines,
                  size: 60,
                  color: Palette.of(context).accent,
                ),
                const SizedBox(height: 16),
                StreamBuilder(
                  stream: audio.mediaItem.stream,
                  builder: (context, snapshot) => Text(
                    snapshot.data?.title ?? widget.file.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                StreamBuilder(
                  stream: audio.player.positionStream,
                  builder: (context, snapshot) {
                    final position = snapshot.data ?? Duration.zero;
                    final total = audio.player.duration ?? Duration.zero;
                    return Column(
                      children: [
                        Slider(
                          value: position.inMilliseconds
                              .clamp(0, total.inMilliseconds)
                              .toDouble(),
                          max: math.max(1, total.inMilliseconds).toDouble(),
                          onChanged: total == Duration.zero
                              ? null
                              : (value) => audio.seek(
                                  Duration(milliseconds: value.round()),
                                ),
                        ),
                        Text('${_duration(position)} / ${_duration(total)}'),
                      ],
                    );
                  },
                ),
                StreamBuilder(
                  stream: audio.playbackState.stream,
                  builder: (context, snapshot) => Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        onPressed: audio.skipToPrevious,
                        tooltip: tr(
                          context,
                          'Piste précédente',
                          'Previous track',
                        ),
                        icon: const Icon(LucideIcons.skipBack),
                      ),
                      IconButton(
                        onPressed: snapshot.data?.playing == true
                            ? audio.pause
                            : audio.play,
                        tooltip: snapshot.data?.playing == true
                            ? tr(context, 'Pause', 'Pause')
                            : tr(context, 'Lire', 'Play'),
                        icon: Icon(
                          snapshot.data?.playing == true
                              ? LucideIcons.pause
                              : LucideIcons.play,
                        ),
                      ),
                      IconButton(
                        onPressed: audio.skipToNext,
                        tooltip: tr(context, 'Piste suivante', 'Next track'),
                        icon: const Icon(LucideIcons.skipForward),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
