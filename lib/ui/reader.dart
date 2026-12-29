import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive_io.dart';
import 'package:exif/exif.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:highlight/highlight.dart' as syntax;
import 'package:highlight/languages/all.dart' show allLanguages;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:pdfrx/pdfrx.dart';
// Use the same bounded pinch inertia as the PDF reader.
// ignore: implementation_imports
import 'package:pdfrx/src/widgets/interactive_viewer.dart' as pdfrx;
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../cloud/media_stream.dart';
import '../cloud/opencloud.dart';
import '../cloud/storage.dart';
import '../platform.dart';
import 'audio.dart';
import 'preferences.dart';
import 'style.dart';
import 'text_document.dart';
import 'text_editor.dart';
import 'toast.dart';

part 'readers/archive.dart';
part 'readers/markdown.dart';
part 'readers/media.dart';
part 'readers/pdf.dart';
part 'readers/text.dart';

/// Tells that a document was reopened where the reading stopped, with a way to
/// start over from the beginning. Returns the messenger to hide the message
/// when the reader closes.
ScaffoldMessengerState _showResumeNotice(
  BuildContext context,
  String message,
  VoidCallback startOver,
) {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: tr(context, 'Depuis le début', 'Start over'),
          textColor: Palette.of(context).surface,
          onPressed: startOver,
        ),
      ),
    );
  return messenger;
}

const _scaleInertiaMaxExcursion = 0.05;
const _readerToolbarHeight = 56.0;

typedef ReaderFileMenu = Future<void> Function(
  BuildContext context,
  CloudFile file,
  List<SheetAction<Future<void> Function()>> readerActions,
  ValueChanged<CloudFile> onFileChanged,
);

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.file,
    required this.storage,
    required this.preferences,
    required this.siblings,
    required this.share,
    required this.open,
    this.fileMenu,
  });
  final CloudFile file;
  final AccountStorage storage;
  final Preferences preferences;
  final List<CloudFile> siblings;
  final Future<void> Function(CloudFile) share;
  final Future<void> Function(CloudFile) open;
  final ReaderFileMenu? fileMenu;
  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage>
    with SingleTickerProviderStateMixin {
  late CloudFile _file = widget.file;
  late Future<File> _document = _readerFile();
  Future<File> _readerFile() {
    if (_isImage && _photoIndex >= 0) return _loadPhoto(_photoIndex);
    return isEditableText(_file.extension)
        ? widget.storage.readerSource(_file)
        : widget.storage.fileFor(_file);
  }

  late final List<CloudFile> _photos = widget.siblings
      .where(
        (file) => file.downloadable && file.contentType.startsWith('image/'),
      )
      .toList();
  late int _photoIndex = _photos.indexWhere(
    (file) => file.key == widget.file.key,
  );
  final _photoLoads = <int, Future<File>>{};
  int? _displayedPhoto;
  int _photoDirection = 1;
  bool _preloadingPhotos = false;
  final _zoom = TransformationController();
  late final _zoomAnimation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
  );
  Offset _doubleTapAt = Offset.zero;
  VoidCallback? _zoomStep;
  final _pdfKey = GlobalKey<_PdfReaderState>();
  final _textKey = GlobalKey<_TextReaderState>();
  final _readerPointers = <int>{};
  bool _multiTouch = false;
  Offset? _swipeStart;
  final _chrome = ValueNotifier(true);
  Size? _windowSize;
  late EdgeInsets _readingInsets;
  int _rotation = 0;
  bool get _isImage => _file.contentType.startsWith('image/');
  bool get _isVideo => _file.contentType.startsWith('video/');
  bool get _isAudio => _file.contentType.startsWith('audio/');
  bool get _isOffice => switch (categoryFor(_file.extension)) {
    'documents' || 'sheets' || 'slides' => true,
    _ => false,
  };
  bool get _remember =>
      widget.preferences.enabled('rememberReading', fallback: true);

  /// Where the reading stopped is only valid for the version of the file it was
  /// read in: once the file has changed, page or time no longer mean the same
  /// thing, so the key follows the version and a new one starts from the top.
  String get _positionKey =>
      'reading.${widget.storage.cloud.account.id}.'
      '${digest('${_file.key}:${_file.etag ?? _file.modified}')}';

  String t(String fr, String en) => tr(context, fr, en);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final size = MediaQuery.sizeOf(context);
    final insets = MediaQuery.viewPaddingOf(context);
    // Keep the scroll padding stable while the system bars are hidden.
    if (_windowSize != size) {
      _windowSize = size;
      _readingInsets = insets;
    }
  }

  EdgeInsets get _scrollPadding =>
      _readingInsets +
      const EdgeInsets.only(top: _readerToolbarHeight, bottom: 16);

  /// A double tap on a picture zooms in where the finger is; the next one
  /// brings it back to the whole picture.
  void _doubleTapZoom(Offset at) {
    _doubleTapAt = at;
    final zoomed = _zoom.value.getMaxScaleOnAxis() > 1.02;
    final end = Matrix4.identity();
    if (!zoomed) {
      const scale = _doubleTapZoomScale;
      end
        ..translateByDouble(
          -_doubleTapAt.dx * (scale - 1),
          -_doubleTapAt.dy * (scale - 1),
          0,
          1,
        )
        ..scaleByDouble(scale, scale, 1, 1);
    }
    final tween = Matrix4Tween(begin: _zoom.value.clone(), end: end);
    final curve = CurvedAnimation(
      parent: _zoomAnimation,
      curve: Curves.easeOutCubic,
    );
    final previous = _zoomStep;
    if (previous != null) _zoomAnimation.removeListener(previous);
    void step() => _zoom.value = tween.evaluate(curve);
    _zoomStep = step;
    _zoomAnimation.addListener(step);
    unawaited(
      _zoomAnimation.forward(from: 0).whenComplete(() {
        if (_zoomStep == step) _zoom.value = end;
      }),
    );
  }

  void _showChrome(bool visible) {
    _chrome.value = visible;
    unawaited(Phone.readerFullscreen(!visible));
  }

  void _toggleChrome() {
    if (_multiTouch ||
        _pdfKey.currentState?._searching == true ||
        _textKey.currentState?._search == true) {
      return;
    }
    _showChrome(!_chrome.value);
  }

  Future<void> _openLink(CloudFile file) {
    if (!_chrome.value) _showChrome(true);
    return widget.open(file);
  }

  Future<File> _loadPhoto(int index) => _photoLoads.putIfAbsent(
    index,
    () => widget.storage
        .fileFor(index == _photoIndex ? _file : _photos[index])
        .then(
          (file) {
            if (mounted && (_photoIndex - index).abs() <= 1) {
              _photoLoads[index] = SynchronousFuture(file);
            } else {
              _photoLoads.remove(index);
            }
            return file;
          },
          onError: (Object error, StackTrace stack) {
            _photoLoads.remove(index);
            Error.throwWithStackTrace(error, stack);
          },
        ),
  );

  void _photoDisplayed(int index) {
    if (index < 0 || index != _photoIndex || _displayedPhoto == index) return;
    _displayedPhoto = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_preloadPhotos());
    });
  }

  Future<void> _preloadPhotos() async {
    if (_preloadingPhotos) return;
    _preloadingPhotos = true;
    try {
      while (mounted && _displayedPhoto == _photoIndex) {
        final index = _photoIndex;
        for (final neighbor in [
          index + _photoDirection,
          index - _photoDirection,
        ]) {
          if (!mounted || index != _photoIndex) break;
          if (neighbor < 0 || neighbor >= _photos.length) continue;
          try {
            final file = await _loadPhoto(neighbor);
            if (mounted && (_photoIndex - neighbor).abs() <= 1) {
              await precacheImage(FileImage(file), context, onError: (_, _) {});
            }
          } catch (_) {
            // A failed preload can be retried by opening the image.
          }
        }
        if (index == _photoIndex) break;
      }
    } finally {
      _preloadingPhotos = false;
    }
  }

  void _navigatePhoto(int delta) {
    final next = _photoIndex + delta;
    if (_photoIndex < 0 || next < 0 || next >= _photos.length) return;
    setState(() {
      _photoIndex = next;
      _photoDirection = delta;
      _file = _photos[next];
      _photoLoads.removeWhere(
        (index, load) =>
            (index - next).abs() > 1 && load is SynchronousFuture<File>,
      );
      _document = _loadPhoto(next);
      _rotation = 0;
      _zoom.value = Matrix4.identity();
    });
  }

  @override
  void dispose() {
    if (!_chrome.value) unawaited(Phone.readerFullscreen(false));
    _chrome.dispose();
    _zoomAnimation.dispose();
    _zoom.dispose();
    super.dispose();
  }

  Future<void> _imageInfo() async {
    final document = await _document;
    Map<String, IfdTag> meta;
    if (await document.length() > 25 * 1024 * 1024) {
      meta = {};
    } else {
      try {
        meta = await readExifFromBytes(await document.readAsBytes());
      } catch (_) {
        meta = {};
      }
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(t('Métadonnées', 'Metadata')),
        content: SizedBox(
          width: 350,
          child: ListView(
            shrinkWrap: true,
            children: [
              if (meta.isEmpty)
                Text(
                  t('Aucune donnée EXIF disponible', 'No EXIF data available'),
                ),
              for (final item
                  in meta.entries
                      .where((tag) => !tag.key.contains('MakerNote'))
                      .take(65))
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('${item.key}\n${item.value.printable}'),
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
  }

  Future<List<SheetAction<Future<void> Function()>>> _menu({
    required bool includeShare,
  }) async {
    final collabora =
        _isOffice && await widget.storage.cloud.hasCollabora(_file);
    if (!mounted) return const [];
    final editable = canEditText(_file);
    final pdf = _pdfKey.currentState;
    final text = _textKey.currentState;
    final file = _file;
    final entries = <SheetAction<String>>[
      if (editable)
        SheetAction(
          'editText',
          LucideIcons.pencil,
          t('Modifier le texte', 'Edit text'),
        ),
      if (_isImage) ...[
        if (_photos.length > 1) ...[
          SheetAction(
            'previous',
            LucideIcons.chevronLeft,
            t('Image précédente', 'Previous image'),
          ),
          SheetAction(
            'next',
            LucideIcons.chevronRight,
            t('Image suivante', 'Next image'),
          ),
        ],
        SheetAction('rotate', LucideIcons.rotateCw, t('Rotation', 'Rotate')),
        SheetAction(
          'exif',
          LucideIcons.info,
          t('Métadonnées EXIF', 'EXIF metadata'),
        ),
      ],
      if (collabora)
        SheetAction(
          'office',
          LucideIcons.externalLink,
          t('Ouvrir dans Collabora', 'Open in Collabora'),
        ),
    ];
    SheetAction<Future<void> Function()> bind(
      SheetAction<String> entry,
      Future<void> Function(String) run,
    ) => SheetAction(
      () async {
        try {
          await run(entry.value);
        } catch (_) {
          if (mounted) {
            showToast(t('Action indisponible', 'Action unavailable'));
          }
        }
      },
      entry.icon,
      entry.label,
      danger: entry.danger,
    );
    return [
      for (final entry in entries) bind(entry, _run),
      if (pdf != null)
        for (final entry in pdf.tools()) bind(entry, pdf.runTool),
      if (text != null)
        for (final entry in text.tools()) bind(entry, text.runTool),
      if (includeShare && file.downloadable)
        bind(
          SheetAction('share', LucideIcons.share2, t('Partager', 'Share')),
          (_) => widget.share(file),
        ),
    ];
  }

  Future<void> _run(String option) async {
    switch (option) {
      case 'editText':
        final current = await widget.storage.editableVersion(_file);
        if (!mounted) return;
        if (!canEditText(current)) throw StateError('Edit permissions');
        final saved = await editTextFile(context, widget.storage, current);
        if (saved && mounted) {
          setState(() {
            _file = current;
            _document = _readerFile();
          });
          showToast(
            t(
              'Modification ajoutée aux transferts',
              'Change added to transfers',
            ),
          );
        }

      case 'previous':
        _navigatePhoto(-1);
      case 'next':
        _navigatePhoto(1);
      case 'rotate':
        setState(() => _rotation = (_rotation + 1) % 4);
      case 'exif':
        await _imageInfo();
      case 'office':
        final cloud = widget.storage.cloud;
        final endpoint = cloud
            .url('/app/open-with-web')
            .replace(
              queryParameters: {'file_id': _file.id, 'app_name': 'Collabora'},
            );
        final result = await cloud.request<Map<String, dynamic>>(
          'POST',
          endpoint,
        );
        final uri = Uri.tryParse(result.data?['uri'] as String? ?? '');
        if (uri == null ||
            uri.scheme != 'https' ||
            !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          throw StateError('Collabora');
        }
    }
  }

  Widget _body(File file) {
    final category = categoryFor(_file.extension);
    if (_isImage) {
      final index = _photoIndex;
      return pdfrx.InteractiveViewer(
        key: ValueKey(_file.key),
        transformationController: _zoom,
        minScale: 1,
        maxScale: 6,
        scaleInertiaMaxExcursion: _scaleInertiaMaxExcursion,
        child: SizedBox.expand(
          child: RotatedBox(
            quarterTurns: _rotation,
            child: Image.file(
              file,
              fit: BoxFit.contain,
              frameBuilder: (context, child, frame, _) {
                if (frame != null) _photoDisplayed(index);
                return child;
              },
              errorBuilder: (_, _, _) =>
                  EmptyNotice(t('Image indisponible', 'Image unavailable')),
            ),
          ),
        ),
      );
    }
    return switch (category) {
      'pdf' => _PdfReader(
        key: _pdfKey,
        file: file,
        preferences: widget.preferences,
        positionKey: _positionKey,
        remember: _remember,
        padding: _scrollPadding,
      ),
      'markdown' || 'text' => _TextReader(
        key: _textKey,
        source: file,
        file: _file,
        storage: widget.storage,
        preferences: widget.preferences,
        scrollPadding: _scrollPadding,
        open: _openLink,
        positionKey: _positionKey,
        remember: _remember,
      ),
      'archives' when _file.extension == 'zip' => _ArchiveReader(
        file: file,
        padding: _scrollPadding,
      ),
      _ when _file.contentType.startsWith('text/') => _TextReader(
        key: _textKey,
        source: file,
        file: _file,
        storage: widget.storage,
        preferences: widget.preferences,
        scrollPadding: _scrollPadding,
        open: _openLink,
        positionKey: _positionKey,
        remember: _remember,
      ),
      _ => EmptyNotice(
        t('Aperçu indisponible', 'Preview unavailable'),
        icon: LucideIcons.fileText,
        action: FilledButton(
          onPressed: () async {
            try {
              await Phone.document(file, _file.contentType, 'choose');
            } catch (_) {
              if (mounted) {
                showToast(
                  t('Aucune application compatible', 'No compatible app'),
                );
              }
            }
          },
          child: Text(t('Ouvrir avec', 'Open with')),
        ),
      ),
    };
  }

  PreferredSizeWidget _toolbar() {
    final p = Palette.of(context);
    final size = _file.size;
    final visualReader = _isImage || categoryFor(_file.extension) == 'pdf';
    final fileMenu = visualReader ? widget.fileMenu : null;
    // Floating capsules: the document goes on behind them.
    Widget actions(List<Widget> children) => GlassSurface(
      interactive: true,
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
    return AppBar(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      toolbarHeight: _readerToolbarHeight,
      leadingWidth: 60,
      titleSpacing: 6,
      leading: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Center(
          child: GlassSurface(
            interactive: true,
            child: ArcheIconButton(
              icon: LucideIcons.arrowLeft,
              tooltip: t('Retour', 'Back'),
              radius: 24,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ),
      ),
      actions: [
        actions([
          if (visualReader && _file.downloadable)
            IconButton(
              tooltip: t('Ouvrir dans…', 'Open in…'),
              icon: const Icon(LucideIcons.externalLink),
              onPressed: _openExternally,
            ),
          IconButton(
            tooltip: t('Actions', 'Actions'),
            icon: const Icon(LucideIcons.ellipsisVertical),
            onPressed: () async {
              final file = _file;
              final entries = await _menu(includeShare: fileMenu == null);
              if (!mounted ||
                  !_chrome.value ||
                  _file != file ||
                  ModalRoute.of(context)?.isCurrent != true) {
                return;
              }
              if (fileMenu != null) {
                var current = file;
                await fileMenu(context, file, entries, (updated) {
                  if (!mounted || _file != current) return;
                  setState(() {
                    if (_isImage && _photoIndex >= 0) {
                      _photos[_photoIndex] = updated;
                    }
                    _file = updated;
                    current = updated;
                  });
                });
                return;
              }
              final action = await actionSheet(context, file.name, entries);
              if (mounted && action != null) await action();
            },
          ),
        ]),
        const SizedBox(width: 12),
      ],
      title: GlassSurface(
        interactive: true,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _file.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (size != null && !_isVideo && !visualReader)
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    units(context, size),
                    style: TextStyle(fontSize: 11.5, color: p.muted),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openExternally() async {
    final file = _file;
    try {
      final local = await widget.storage.fileFor(file);
      if (mounted &&
          _file == file &&
          ModalRoute.of(context)?.isCurrent == true) {
        await Phone.document(local, file.contentType, 'choose');
      }
    } catch (_) {
      if (mounted) {
        showToast(t('Impossible d’ouvrir le fichier', 'Could not open file'));
      }
    }
  }

  Widget _documentContent() {
    if (!_isImage && _isOffice && _file.preview) {
      return KeyedSubtree(
        key: const Key('readingDocument'),
        child: _OfficePreview(
          storage: widget.storage,
          file: _file,
          zoom: _zoom,
          onTap: _toggleChrome,
          onDoubleTap: _doubleTapZoom,
        ),
      );
    }
    return FutureBuilder(
      future: _document,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return EmptyNotice(
            t('Impossible d’ouvrir le fichier', 'Could not open file'),
            action: TextButton(
              onPressed: () => setState(() => _document = _readerFile()),
              child: Text(t('Réessayer', 'Retry')),
            ),
          );
        }
        // Pictures and PDFs react to the very first tap (no wait for a double
        // tap that may follow); text keeps the usual detector so that selecting
        // a word still works.
        final instant = _isImage || categoryFor(_file.extension) == 'pdf';
        return GestureDetector(
          key: const Key('readingDocument'),
          behavior: HitTestBehavior.deferToChild,
          onTap: instant ? null : _toggleChrome,
          child: Listener(
            onPointerDown: (event) {
              _multiTouch = _readerPointers.isNotEmpty;
              _readerPointers.add(event.pointer);
              _swipeStart =
                  _isImage &&
                      !_multiTouch &&
                      _zoom.value.getMaxScaleOnAxis() < 1.02
                  ? event.position
                  : null;
            },
            onPointerCancel: (event) {
              _readerPointers.remove(event.pointer);
              _swipeStart = null;
            },
            onPointerUp: (event) {
              _readerPointers.remove(event.pointer);
              final start = _swipeStart;
              _swipeStart = null;
              if (start == null || _zoom.value.getMaxScaleOnAxis() >= 1.02) {
                return;
              }
              final delta = event.position - start;
              if (delta.dx.abs() > 55 &&
                  delta.dx.abs() > 1.5 * delta.dy.abs()) {
                _navigatePhoto(delta.dx < 0 ? 1 : -1);
              }
            },
            child: instant
                ? InstantTap(
                    onTap: _toggleChrome,
                    // A PDF zooms by itself; the double tap only must not hide the bar again.
                    onDoubleTap: _isImage ? _doubleTapZoom : (_) {},
                    child: _body(snapshot.data!),
                  )
                : _body(snapshot.data!),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaPlayer = _isAudio || _isVideo;
    final toolbar = _toolbar();
    return Scaffold(
      // A keyboard in a reader tool must keep the document geometry stable.
      resizeToAvoidBottomInset: false,
      backgroundColor: Palette.of(context).bg,
      appBar: mediaPlayer ? toolbar : null,
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (mediaPlayer)
            SafeArea(
              top: false,
              child: _isAudio
                  ? _AudioReader(
                      file: _file,
                      siblings: widget.siblings,
                      storage: widget.storage,
                    )
                  : _VideoReader(
                      file: _file,
                      storage: widget.storage,
                      subtitles: widget.siblings,
                      positionKey: _positionKey,
                      preferences: widget.preferences,
                    ),
            )
          else
            _documentContent(),
          if (!mediaPlayer)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _ReaderOverlay(visible: _chrome, child: toolbar),
            ),
        ],
      ),
    );
  }
}

class _ReaderOverlay extends StatelessWidget {
  const _ReaderOverlay({required this.visible, required this.child});
  final ValueListenable<bool> visible;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: visible,
    child: child,
    builder: (context, shown, child) => IgnorePointer(
      ignoring: !shown,
      child: ExcludeSemantics(
        excluding: !shown,
        child: ExcludeFocus(
          excluding: !shown,
          child: AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 160),
            child: shown ? child : const SizedBox.shrink(),
          ),
        ),
      ),
    ),
  );
}

class _ReaderSearch extends StatelessWidget {
  const _ReaderSearch({required this.onChange, required this.close});
  final ValueChanged<String> onChange;
  final VoidCallback close;
  @override
  Widget build(BuildContext context) {
    final insets = MediaQuery.viewPaddingOf(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        8 + insets.left,
        _readerToolbarHeight + insets.top + 8,
        8 + insets.right,
        8,
      ),
      child: TextField(
        autofocus: true,
        onChanged: onChange,
        decoration: InputDecoration(
          labelText: tr(context, 'Rechercher dans le fichier', 'Find in file'),
          prefixIcon: const Icon(LucideIcons.search, size: 18),
          suffixIcon: IconButton(
            tooltip: tr(context, 'Fermer', 'Close'),
            onPressed: close,
            icon: const Icon(LucideIcons.x, size: 18),
          ),
        ),
      ),
    );
  }
}
