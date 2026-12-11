import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive_io.dart';
import 'package:exif/exif.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:highlight/highlight.dart' as syntax;
import 'package:highlight/languages/all.dart' show allLanguages;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:pdfrx/pdfrx.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../cloud/media_stream.dart';
import '../cloud/opencloud.dart';
import '../cloud/storage.dart';
import '../platform.dart';
import 'audio.dart';
import 'overlay_menu.dart';
import 'preferences.dart';
import 'style.dart';
import 'text_document.dart';
import 'text_editor.dart';
import 'toast.dart';

class ReadmeCard extends StatefulWidget {
  const ReadmeCard({
    super.key,
    required this.file,
    required this.storage,
    required this.openLink,
    this.externalImages = false,
  });
  final CloudFile file;
  final AccountStorage storage;
  final Future<void> Function(CloudFile) openLink;
  final bool externalImages;
  @override
  State<ReadmeCard> createState() => _ReadmeCardState();
}

class _ReadmeCardState extends State<ReadmeCard> {
  static const _buttonHeight = 44.0;
  static const _floatMargin = 12.0;
  static const _previewFraction = .19;
  static const _previewChars = 4000;

  /// The first lines of a long README, cut at a line break.
  static String _head(String text) {
    final cut = text.lastIndexOf('\n', _previewChars);
    return text.substring(0, cut > 0 ? cut : _previewChars);
  }

  /// Recently opened READMEs by file and etag, so reopening a folder shows its
  /// README in the first frame instead of after a load.
  static final _cache = <String, String>{};

  late Future<String> _data = _load();
  late bool _instant = _cached() != null;
  bool _expanded = false;
  final _portal = OverlayPortalController();
  final _slot = GlobalKey();
  final _card = GlobalKey();
  final _floatTop = ValueNotifier<double?>(null);
  ScrollPosition? _position;

  String? get _key => widget.file.etag == null
      ? null
      : '${widget.file.uri}|${widget.file.etag}';

  String? _cached() => _key == null ? null : _cache[_key];

  Future<String> _load() async {
    final key = _key;
    final local = widget.storage.localCopy(widget.file);
    final text = local != null
        ? await local.readAsString()
        : await widget.storage.readmeText(widget.file);
    if (key != null) {
      _cache.remove(key);
      _cache[key] = text;
      while (_cache.length > 8) {
        _cache.remove(_cache.keys.first);
      }
    }
    return text;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_onScroll);
      _position = position?..addListener(_onScroll);
    }
  }

  @override
  void didUpdateWidget(covariant ReadmeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.file.etag != oldWidget.file.etag ||
        widget.file.uri != oldWidget.file.uri) {
      _instant = _cached() != null;
      _data = _load();
    }
  }

  @override
  void dispose() {
    _position?.removeListener(_onScroll);
    _floatTop.dispose();
    super.dispose();
  }

  // Last measured positions, to follow the scroll without waiting for layout.
  double? _slotTop, _cardTop, _floatLimit, _basePixels;

  void _onScroll() {
    // The scroll offset changes before the frame's layout: move the measured
    // positions by the same distance so the button swaps at the exact pixel
    // instead of one frame late.
    final position = _position;
    final slot = _slotTop, card = _cardTop, limit = _floatLimit;
    final base = _basePixels;
    if (_expanded &&
        mounted &&
        position != null &&
        slot != null &&
        card != null &&
        limit != null &&
        base != null &&
        SchedulerBinding.instance.schedulerPhase !=
            SchedulerPhase.persistentCallbacks) {
      final delta = position.pixels - base;
      _apply(slot - delta, card - delta, limit);
    }
    _resync();
  }

  // Positions are only exact after the frame's layout.
  void _resync() =>
      WidgetsBinding.instance.addPostFrameCallback((_) => _sync());

  void _apply(double slotTop, double cardTop, double floatTop) {
    final top = slotTop > floatTop && cardTop < floatTop ? floatTop : null;
    if (top != null && !_portal.isShowing) _portal.show();
    if (top == null && _portal.isShowing) _portal.hide();
    _floatTop.value = top;
  }

  /// Floats the "Show less" button above the bottom bar while the README is
  /// expanded and its own button is still below the fold; once the README's
  /// end scrolls into view the button settles back into place.
  void _sync() {
    if (!mounted) return;
    final scrollable = Scrollable.maybeOf(context)?.context.findRenderObject();
    final slot = _slot.currentContext?.findRenderObject();
    final card = _card.currentContext?.findRenderObject();
    if (_expanded &&
        scrollable is RenderBox &&
        slot is RenderBox &&
        card is RenderBox &&
        scrollable.attached &&
        slot.attached &&
        card.attached) {
      final viewport = scrollable.localToGlobal(Offset.zero) & scrollable.size;
      // The page extends under the bottom bar: stay above it (and the system inset).
      final inset = MediaQuery.paddingOf(context).bottom;
      _floatLimit = viewport.bottom - inset - _floatMargin - _buttonHeight;
      _slotTop = slot.localToGlobal(Offset.zero).dy;
      _cardTop = card.localToGlobal(Offset.zero).dy;
      _basePixels = _position?.pixels;
      _apply(_slotTop!, _cardTop!, _floatLimit!);
    } else {
      _slotTop = _cardTop = _floatLimit = _basePixels = null;
      _apply(0, 0, 0);
    }
  }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    if (!_expanded) {
      final position = _position;
      if (position != null && position.pixels > 0) {
        unawaited(
          position.animateTo(
            0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          ),
        );
      }
    }
  }

  Widget _label(Palette p) => Text(
    _expanded
        ? tr(context, 'Réduire', 'Show less')
        : tr(context, 'Afficher la suite', 'Show more'),
    style: TextStyle(color: p.accent, fontWeight: FontWeight.w600),
  );

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    _resync();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.5),
      child: FutureBuilder<String>(
        future: _data,
        initialData: _cached(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Text(
              tr(context, 'README indisponible', 'README unavailable'),
              style: TextStyle(color: p.muted, fontSize: 13),
            );
          }
          // Reserve the space of the closed README while it loads, so the files
          // below don't jump when it appears.
          if (!snapshot.hasData) {
            return SizedBox(
              height:
                  MediaQuery.sizeOf(context).height * _previewFraction +
                  _buttonHeight,
            );
          }
          MarkdownContent markdown(String source) => MarkdownContent(
            storage: widget.storage,
            file: widget.file,
            source: source,
            open: widget.openLink,
            externalImages: widget.externalImages,
            compact: true,
          );
          final content = markdown(snapshot.data!);
          // The closed preview only shows the top: build the head of a long
          // README, not the thousands of widgets of the whole document.
          final head = snapshot.data!.length > _previewChars
              ? markdown(_head(snapshot.data!))
              : content;
          final duration = MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 200);
          final floating = ValueListenableBuilder<double?>(
            valueListenable: _floatTop,
            builder: (context, top, _) => Positioned(
              left: 0,
              right: 0,
              top: top ?? 0,
              height: _buttonHeight,
              child: Center(
                child: Material(
                  color: p.surface,
                  elevation: 4,
                  shadowColor: const Color(0x2617231f),
                  shape: StadiumBorder(side: BorderSide(color: p.line)),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _toggle,
                    child: SizedBox(
                      height: 38,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        child: Center(widthFactor: 1, child: _label(p)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          return TweenAnimationBuilder<double>(
            tween: Tween(begin: _instant ? 1.0 : 0.0, end: 1.0),
            duration: _instant || MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            builder: (context, value, child) =>
                Opacity(opacity: value, child: child),
            child: OverlayPortal(
              controller: _portal,
              overlayChildBuilder: (_) => floating,
              child: NotificationListener<SizeChangedLayoutNotification>(
                onNotification: (_) {
                  _resync();
                  return false;
                },
                child: SizeChangedLayoutNotifier(
                  child: Column(
                    key: _card,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AnimatedSize(
                        duration: duration,
                        alignment: Alignment.topCenter,
                        child: _expanded
                            ? content
                            : LayoutBuilder(
                                builder: (context, constraints) => SizedBox(
                                  key: const ValueKey('readme-preview'),
                                  height:
                                      MediaQuery.sizeOf(context).height *
                                      _previewFraction,
                                  // Fade the content itself to transparent: nothing can
                                  // peek out at the bottom whatever the background is.
                                  child: ShaderMask(
                                    blendMode: BlendMode.dstIn,
                                    shaderCallback: (bounds) =>
                                        const LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [
                                            Color(0xFFFFFFFF),
                                            Color(0xFFFFFFFF),
                                            Color(0x00FFFFFF),
                                          ],
                                          stops: [0, .5, 1],
                                        ).createShader(bounds),
                                    child: ClipRect(
                                      child: OverflowBox(
                                        alignment: Alignment.topLeft,
                                        minHeight: 0,
                                        maxHeight: double.infinity,
                                        child: SizedBox(
                                          width: constraints.maxWidth,
                                          child: head,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      ValueListenableBuilder<double?>(
                        valueListenable: _floatTop,
                        builder: (context, top, child) => Visibility(
                          visible: top == null,
                          maintainSize: true,
                          maintainAnimation: true,
                          maintainState: true,
                          child: child!,
                        ),
                        child: SizedBox(
                          key: _slot,
                          height: _buttonHeight,
                          child: TextButton(
                            onPressed: _toggle,
                            style: TextButton.styleFrom(
                              alignment: Alignment.center,
                              minimumSize: const Size(44, _buttonHeight),
                              padding: EdgeInsets.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: _label(p),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class MarkdownContent extends StatelessWidget {
  const MarkdownContent({
    super.key,
    required this.storage,
    required this.file,
    required this.source,
    this.open,
    this.headings,
    this.onAnchor,
    this.compact = false,
    this.externalImages = false,
  });
  final AccountStorage storage;
  final CloudFile file;
  final String source;
  final Future<void> Function(CloudFile)? open;
  final List<GlobalKey>? headings;
  final ValueChanged<String>? onAnchor;
  final bool compact;
  final bool externalImages;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final headingBuilder = headings == null ? null : _HeadingBuilder(headings!);
    return MarkdownBody(
      data: source,
      selectable: true,
      extensionSet: md.ExtensionSet.gitHubFlavored,
      builders: {
        'code': _CodeBlock(p),
        if (headingBuilder != null)
          for (var level = 1; level <= 6; level++) 'h$level': headingBuilder,
      },
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
        a: TextStyle(color: p.accent, decoration: TextDecoration.underline),
        p: compact
            ? TextStyle(color: p.muted, fontSize: 13, height: 1.55)
            : null,
        h1: compact
            ? const TextStyle(
                fontSize: 17,
                height: 1.35,
                fontWeight: FontWeight.w700,
              )
            : null,
        h2: compact
            ? const TextStyle(
                fontSize: 17,
                height: 1.35,
                fontWeight: FontWeight.w700,
              )
            : null,
        h3: compact
            ? const TextStyle(
                fontSize: 17,
                height: 1.35,
                fontWeight: FontWeight.w700,
              )
            : null,
        listBullet: compact
            ? TextStyle(color: p.ink, fontSize: 13, height: 1.7)
            : null,
        codeblockDecoration: BoxDecoration(
          color: p.soft,
          borderRadius: BorderRadius.circular(9),
        ),
      ),
      imageBuilder: (uri, title, alt) {
        final target = file.uri.resolveUri(uri);
        if (!storage.cloud.trusted(target)) {
          final label =
              alt ?? title ?? tr(context, 'Image externe', 'External image');
          if (target.scheme != 'https' || target.userInfo.isNotEmpty) {
            return Text(label);
          }
          if (!externalImages) {
            return Text(
              '${tr(context, 'Image externe bloquée', 'External image blocked')} · $label',
            );
          }
          return Image.network(
            target.toString(),
            semanticLabel: label,
            errorBuilder: (_, _, _) => Text(label),
          );
        }
        return _MarkdownImage(storage, target, alt ?? title);
      },
      onTapLink: (text, href, title) async {
        if (href == null) return;
        if (href.startsWith('#')) {
          onAnchor?.call(href.substring(1));
          return;
        }
        try {
          final uri = file.uri.resolve(href);
          if (storage.cloud.trusted(uri) &&
              uri.path.contains('/dav/') &&
              open != null) {
            final result = await storage.cloud.propfind(uri, depth: '0');
            if (result.isNotEmpty) await open!(result.first);
          } else if (['https', 'http', 'mailto'].contains(uri.scheme)) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        } catch (_) {
          if (context.mounted) {
            showToast(tr(context, 'Lien indisponible', 'Link unavailable'));
          }
        }
      },
    );
  }
}

class _MarkdownImage extends StatefulWidget {
  const _MarkdownImage(this.storage, this.uri, this.alt);
  final AccountStorage storage;
  final Uri uri;
  final String? alt;
  @override
  State<_MarkdownImage> createState() => _MarkdownImageState();
}

class _MarkdownImageState extends State<_MarkdownImage> {
  late Future<Uint8List> _image = _load();

  Future<Uint8List> _load() async {
    const limit = 12 * 1024 * 1024;
    final path = OpenCloud.pathKey(widget.uri);
    final entry = widget.storage.offline.values
        .where((file) => !file.folder && OpenCloud.pathKey(file.uri) == path)
        .firstOrNull;
    final copy = entry == null ? null : widget.storage.localCopy(entry);
    if (copy != null && await copy.length() <= limit) return copy.readAsBytes();
    return widget.storage.cloud.bytes(widget.uri, limit: limit);
  }

  @override
  void didUpdateWidget(covariant _MarkdownImage old) {
    super.didUpdateWidget(old);
    if (old.uri != widget.uri || old.storage != widget.storage) {
      _image = _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _image,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Text(
          widget.alt ?? tr(context, 'Image indisponible', 'Image unavailable'),
        );
      }
      if (!snapshot.hasData) {
        return const SizedBox(
          height: 32,
          width: 32,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
      }
      return Image.memory(
        snapshot.data!,
        semanticLabel: widget.alt,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => Text(
          widget.alt ?? tr(context, 'Image indisponible', 'Image unavailable'),
        ),
      );
    },
  );
}

class _CodeBlock extends MarkdownElementBuilder {
  _CodeBlock(this.palette);
  final Palette palette;

  @override
  Widget? visitElementAfter(md.Element element, TextStyle? preferredStyle) {
    final language = (element.attributes['class'] ?? '').replaceFirst(
      'language-',
      '',
    );
    if (language.isEmpty && !element.textContent.contains('\n')) return null;
    return SizedBox(
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SelectableText.rich(
          TextSpan(
            style: TextStyle(
              fontFamily: 'monospace',
              color: palette.ink,
              fontSize: 13,
            ),
            children: _highlight(
              element.textContent.trimRight(),
              language,
              palette,
            ),
          ),
        ),
      ),
    );
  }
}

String _language(String extension) =>
    const {
      'js': 'javascript',
      'ts': 'typescript',
      'yml': 'yaml',
      'sh': 'bash',
      'py': 'python',
      'html': 'xml',
      'svg': 'xml',
      'kt': 'kotlin',
      'rb': 'ruby',
      'rs': 'rust',
    }.entries.where((entry) => entry.key == extension).firstOrNull?.value ??
    extension;

List<TextSpan> _highlight(String value, String language, Palette palette) {
  if (language.isEmpty || !allLanguages.containsKey(language)) {
    return [TextSpan(text: value)];
  }
  TextSpan span(syntax.Node node) => TextSpan(
    text: node.value,
    children: node.children?.map(span).toList(),
    style: TextStyle(
      color: switch (node.className) {
        'comment' => palette.muted,
        'string' || 'regexp' || 'addition' => palette.accent,
        'keyword' || 'selector-tag' || 'built_in' =>
          palette.dark ? const Color(0xffc7adff) : const Color(0xff6945a0),
        'number' || 'literal' || 'attribute' =>
          palette.dark ? const Color(0xffffc98a) : const Color(0xff865211),
        'deletion' => palette.danger,
        _ => null,
      },
    ),
  );
  return syntax.highlight
          .parse(value, language: language)
          .nodes
          ?.map(span)
          .toList() ??
      [TextSpan(text: value)];
}

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.file,
    required this.storage,
    required this.preferences,
    required this.siblings,
    required this.onMenu,
    required this.open,
  });
  final CloudFile file;
  final AccountStorage storage;
  final Preferences preferences;
  final List<CloudFile> siblings;
  final Future<void> Function(CloudFile) onMenu, open;
  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  late CloudFile _file = widget.file;
  late Future<File> _document = _readerFile();
  Future<File> _readerFile() {
    if (_isImage && _photoIndex >= 0) return _loadPhoto(_photoIndex);
    return _file.extension == 'txt'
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
  final _pdfKey = GlobalKey<_PdfReaderState>();
  final _textKey = GlobalKey<_TextReaderState>();
  final _photoPointers = <int>{};
  Offset? _swipeStart;
  bool _chrome = true;
  int _rotation = 0;
  bool get _isImage => _file.contentType.startsWith('image/');
  bool get _isVideo => _file.contentType.startsWith('video/');
  bool get _isAudio => _file.contentType.startsWith('audio/');
  bool get _remember =>
      widget.preferences.enabled('rememberReading', fallback: true);
  String get _positionKey =>
      'reading.${widget.storage.cloud.account.id}.${digest(_file.key)}';

  String t(String fr, String en) => tr(context, fr, en);

  void _showChrome(bool visible) {
    setState(() => _chrome = visible);
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        visible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
      ),
    );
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
    if (!_chrome) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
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

  Future<List<SheetAction<String>>> _menu() async {
    final office = [
      'documents',
      'sheets',
      'slides',
    ].contains(categoryFor(_file.extension));
    final collabora = office && await widget.storage.cloud.hasCollabora(_file);
    if (!mounted) return const [];
    final editable = canEditText(_file);
    final category = categoryFor(_file.extension);
    final readerTools =
        ['pdf', 'markdown', 'text'].contains(category) ||
        _file.contentType.startsWith('text/');
    if (!_isImage && !collabora && !editable && !readerTools) {
      await widget.onMenu(_file);
      return const [];
    }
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
      if (readerTools)
        SheetAction(
          'readerTools',
          LucideIcons.slidersHorizontal,
          t('Outils de lecture', 'Reading tools'),
        ),
      if (collabora)
        SheetAction(
          'office',
          LucideIcons.externalLink,
          t('Ouvrir dans Collabora', 'Open in Collabora'),
        ),
      SheetAction(
        'file',
        LucideIcons.ellipsis,
        t('Actions du fichier', 'File actions'),
      ),
    ];
    return entries;
  }

  Future<void> _run(String option) async {
    final category = categoryFor(_file.extension);
    try {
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
        case 'readerTools':
          if (category == 'pdf') {
            await _pdfKey.currentState?.showTools();
          } else {
            await _textKey.currentState?.showTools();
          }
        case 'file':
          await widget.onMenu(_file);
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
    } catch (_) {
      if (mounted) {
        showToast(t('Action indisponible', 'Action unavailable'));
      }
    }
  }

  Widget _body(File file) {
    final category = categoryFor(_file.extension);
    if (_isImage) {
      final index = _photoIndex;
      return Stack(
        fit: StackFit.expand,
        children: [
          Listener(
            onPointerDown: (event) {
              _photoPointers.add(event.pointer);
              _swipeStart =
                  _photoPointers.length == 1 &&
                      _zoom.value.getMaxScaleOnAxis() < 1.02
                  ? event.position
                  : null;
            },
            onPointerCancel: (event) {
              _photoPointers.remove(event.pointer);
              _swipeStart = null;
            },
            onPointerUp: (event) {
              final start = _swipeStart;
              _photoPointers.remove(event.pointer);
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
            child: SizedBox.expand(
              child: InteractiveViewer(
                key: ValueKey(_file.key),
                transformationController: _zoom,
                alignment: Alignment.center,
                minScale: 1,
                maxScale: 6,
                panEnabled: true,
                child: RotatedBox(
                  quarterTurns: _rotation,
                  child: Image.file(
                    file,
                    fit: BoxFit.contain,
                    frameBuilder: (context, child, frame, _) {
                      if (frame != null) _photoDisplayed(index);
                      return child;
                    },
                    errorBuilder: (_, _, _) => EmptyNotice(
                      t('Image indisponible', 'Image unavailable'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
    return switch (category) {
      'pdf' => _PdfReader(
        key: _pdfKey,
        file: file,
        preferences: widget.preferences,
        positionKey: _positionKey,
        remember: _remember,
        onTap: () => _showChrome(!_chrome),
      ),
      'markdown' || 'text' => _TextReader(
        key: _textKey,
        source: file,
        file: _file,
        storage: widget.storage,
        preferences: widget.preferences,
        open: widget.open,
      ),
      'documents' || 'sheets' || 'slides' when _file.preview => _OfficePreview(
        cloud: widget.storage.cloud,
        file: _file,
        local: file,
      ),
      'archives' when _file.extension == 'zip' => _ArchiveReader(file: file),
      _ when _file.contentType.startsWith('text/') => _TextReader(
        key: _textKey,
        source: file,
        file: _file,
        storage: widget.storage,
        preferences: widget.preferences,
        open: widget.open,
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

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final size = _file.size;
    return Scaffold(
      // The keyboard of the go-to-page sheet or of the search field must not
      // resize the document behind it.
      resizeToAvoidBottomInset: false,
      backgroundColor: p.bg,
      appBar: _chrome
          ? AppBar(
              backgroundColor: p.surface,
              toolbarHeight: 66,
              leadingWidth: 48,
              titleSpacing: 0,
              shape: Border(bottom: BorderSide(color: p.line)),
              leading: Padding(
                padding: const EdgeInsets.only(left: 10),
                child: ArcheIconButton(
                  icon: LucideIcons.arrowLeft,
                  tooltip: t('Retour', 'Back'),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
              title: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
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
                  if (size != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        units(context, size),
                        style: TextStyle(fontSize: 11.5, color: p.muted),
                      ),
                    ),
                ],
              ),
            )
          : null,
      body: SafeArea(
        top: !_chrome,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _isAudio
                ? _AudioReader(
                    file: _file,
                    siblings: widget.siblings,
                    storage: widget.storage,
                  )
                : _isVideo
                ? _VideoReader(
                    file: _file,
                    storage: widget.storage,
                    subtitles: widget.siblings,
                    positionKey: _positionKey,
                    preferences: widget.preferences,
                  )
                : FutureBuilder(
                    future: _document,
                    builder: (context, snapshot) {
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return EmptyNotice(
                          t(
                            'Impossible d’ouvrir le fichier',
                            'Could not open file',
                          ),
                          action: TextButton(
                            onPressed: () =>
                                setState(() => _document = _readerFile()),
                            child: Text(t('Réessayer', 'Retry')),
                          ),
                        );
                      }
                      return GestureDetector(
                        key: const Key('readingDocument'),
                        behavior: HitTestBehavior.deferToChild,
                        onTap: () => _showChrome(!_chrome),
                        child: _body(snapshot.data!),
                      );
                    },
                  ),
            // The actions of every reader: the standard overlay button, which
            // turns into the menu. It hides with the bar in full screen.
            if (_chrome)
              OverlayMenuButton<String>(
                tooltip: t('Actions', 'Actions'),
                icon: LucideIcons.ellipsis,
                entries: _menu,
                onSelected: (option) => unawaited(_run(option)),
              ),
          ],
        ),
      ),
    );
  }
}

class _OfficePreview extends StatefulWidget {
  const _OfficePreview({
    required this.cloud,
    required this.file,
    required this.local,
  });
  final OpenCloud cloud;
  final CloudFile file;
  final File local;
  @override
  State<_OfficePreview> createState() => _OfficePreviewState();
}

class _OfficePreviewState extends State<_OfficePreview> {
  late final _image = widget.cloud.bytes(
    widget.file.uri.replace(
      queryParameters: {'preview': '1', 'x': '1024', 'y': '1024'},
    ),
  );
  Widget _openButton(BuildContext context) => OutlinedButton.icon(
    onPressed: () async {
      try {
        await Phone.document(widget.local, widget.file.contentType, 'choose');
      } catch (_) {
        if (context.mounted) {
          showToast(
            tr(context, 'Aucune application compatible', 'No compatible app'),
          );
        }
      }
    },
    icon: const Icon(LucideIcons.externalLink),
    label: Text(tr(context, 'Ouvrir avec', 'Open with')),
  );

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _image,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return EmptyNotice(
          tr(context, 'Aperçu indisponible', 'Preview unavailable'),
          action: _openButton(context),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      return Column(
        children: [
          Expanded(
            child: Center(
              child: InteractiveViewer(
                child: Image.memory(
                  snapshot.data!,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => EmptyNotice(
                    tr(context, 'Aperçu indisponible', 'Preview unavailable'),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class _PdfReader extends StatefulWidget {
  const _PdfReader({
    super.key,
    required this.file,
    required this.preferences,
    required this.positionKey,
    required this.remember,
    required this.onTap,
  });
  final File file;
  final Preferences preferences;
  final String positionKey;
  final bool remember;

  /// A tap on the document (not on a link or a selection): shows or hides the
  /// bar.
  final VoidCallback onTap;
  @override
  State<_PdfReader> createState() => _PdfReaderState();
}

class _PdfReaderState extends State<_PdfReader> {
  final _controller = PdfViewerController();
  late final _search = PdfTextSearchSession(_controller);
  late int _page = widget.remember
      ? int.tryParse(widget.preferences.value(widget.positionKey, '1')) ?? 1
      : 1;
  int _total = 0;
  bool _searching = false;
  Timer? _saveTimer;

  // Built once: a new params object on every rebuild makes the viewer compare
  // and re-apply them while the user is scrolling.
  late final _params = PdfViewerParams(
    backgroundColor: const Color(0xffe9edeb),
    underflowAnchor: PdfPageAnchor.center,
    textSelectionParams: const PdfTextSelectionParams(),
    pagePaintCallbacks: [_search.pageTextMatchPaintCallback],
    // Cheaper on memory with no measurable cost in render time.
    limitRenderingCache: true,
    // About 20 screen-sized pages (7 MB each) instead of 14: long documents
    // full of photos keep the pages just scrolled past.
    maxImageBytesCachedOnMemory: 160 * 1024 * 1024,
    getPageRenderingScale: _renderingScale,
    normalizeMatrix: _normalize,
    onGeneralTap: (context, controller, details) {
      // The viewer's own gestures win over a detector placed around it.
      if (details.type == PdfViewerGeneralTapType.tap &&
          details.tapOn == PdfViewerPart.background) {
        widget.onTap();
        return true;
      }
      return false;
    },
    onViewerReady: (document, controller) {
      if (mounted) setState(() => _total = document.pages.length);
    },
    onPageChanged: (page) {
      if (page == null || page == _page) return;
      // Nothing on screen shows the page number: no rebuild while scrolling.
      _page = page;
      if (widget.remember) {
        _saveTimer?.cancel();
        _saveTimer = Timer(const Duration(milliseconds: 800), _savePage);
      }
    },
  );

  /// Keeps the document inside the view like pdfrx does, but centred on the
  /// axis where it is smaller than the view (zoomed out), so it never sticks to
  /// a side.
  Matrix4 _normalize(
    Matrix4 matrix,
    Size view,
    PdfPageLayout layout,
    PdfViewerController? controller,
  ) {
    final zoom = math.max(matrix.zoom, controller?.minScale ?? 0);
    final position = matrix.calcPosition(view);
    double axis(double at, double document, double extent) {
      final half = extent / 2 / zoom;
      return document <= half * 2
          ? document / 2
          : at.clamp(half, document - half);
    }

    final x = axis(position.dx, layout.documentSize.width, view.width);
    final y = axis(position.dy, layout.documentSize.height, view.height);
    return controller!.calcMatrixFor(Offset(x, y), zoom: zoom, viewSize: view);
  }

  /// pdfrx renders every page at 200 dpi (2.8×) in one pass, far beyond what a
  /// phone shows: on a page full of images that is ~2× the pixels to decode,
  /// convert and keep, and the memory budget then holds half as many pages, so
  /// scrolling back re-renders them. Fit the page to the screen instead; zoomed
  /// views still get a sharp render of the visible part.
  double _renderingScale(
    BuildContext context,
    PdfPage page,
    PdfViewerController controller,
    double estimatedScale,
  ) {
    final media = MediaQuery.of(context);
    final fit = media.size.width * media.devicePixelRatio / page.width;
    final scale = math.min(estimatedScale, math.max(fit * 1.1, 1.0));
    // pdfrx's own guard for pages that are huge in points.
    final longest = math.max(page.width, page.height) * scale;
    return longest > 2000 ? scale * 2000 / longest : scale;
  }

  void _savePage() {
    if (!widget.remember) return;
    unawaited(widget.preferences.store.setString(widget.positionKey, '$_page'));
  }

  @override
  void dispose() {
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      _savePage();
    }
    _search.dispose();
    super.dispose();
  }

  Future<void> _jump() async {
    final value = await askText(
      context,
      tr(context, 'Aller à la page', 'Go to page'),
      initial: '$_page',
      validate: (text) {
        final number = int.tryParse(text) ?? 0;
        return number > 0 && number <= _total ? null : '1–$_total';
      },
    );
    if (value != null && mounted) {
      await _controller.goToPage(pageNumber: int.parse(value));
    }
  }

  Future<void> showTools() async {
    final action = await actionSheet(
      context,
      tr(context, 'Outils de lecture', 'Reading tools'),
      [
        SheetAction(
          'search',
          LucideIcons.search,
          tr(context, 'Rechercher dans le fichier', 'Find in file'),
        ),
        if (_total > 0)
          SheetAction(
            'jump',
            LucideIcons.fileText,
            '${tr(context, 'Aller à la page', 'Go to page')} · $_page / $_total',
          ),
        if (_searching && _search.matches.isNotEmpty) ...[
          SheetAction(
            'previous',
            LucideIcons.chevronUp,
            tr(context, 'Résultat précédent', 'Previous result'),
          ),
          SheetAction(
            'next',
            LucideIcons.chevronDown,
            tr(context, 'Résultat suivant', 'Next result'),
          ),
        ],
      ],
    );
    if (!mounted) return;
    switch (action) {
      case 'search':
        setState(() => _searching = !_searching);
        if (!_searching) _search.resetTextSearch();
      case 'jump':
        await _jump();
      case 'previous':
        await _search.goToPrevMatch();
      case 'next':
        await _search.goToNextMatch();
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (_searching)
        _ReaderSearch(
          onChange: _search.startTextSearch,
          close: () {
            _search.resetTextSearch();
            setState(() => _searching = false);
          },
        ),
      Expanded(
        child: PdfViewer.file(
          widget.file.path,
          controller: _controller,
          initialPageNumber: _page,
          params: _params,
        ),
      ),
    ],
  );
}

class _ReaderSearch extends StatelessWidget {
  const _ReaderSearch({required this.onChange, required this.close});
  final ValueChanged<String> onChange;
  final VoidCallback close;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(8),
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

class _TextReader extends StatefulWidget {
  const _TextReader({
    super.key,
    required this.source,
    required this.file,
    required this.storage,
    required this.preferences,
    required this.open,
  });
  final File source;
  final CloudFile file;
  final AccountStorage storage;
  final Preferences preferences;
  final Future<void> Function(CloudFile) open;
  @override
  State<_TextReader> createState() => _TextReaderState();
}

class _HeadingBuilder extends MarkdownElementBuilder {
  _HeadingBuilder(this.keys);
  final List<GlobalKey> keys;
  int _index = 0;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final key = _index < keys.length ? keys[_index++] : null;
    final sheet = MarkdownStyleSheet.fromTheme(Theme.of(context));
    final style = switch (element.tag) {
      'h1' => sheet.h1,
      'h2' => sheet.h2,
      'h3' => sheet.h3,
      'h4' => sheet.h4,
      'h5' => sheet.h5,
      _ => sheet.h6,
    };
    return Semantics(
      key: key,
      header: true,
      child: SelectableText(
        element.textContent,
        style: preferredStyle ?? style,
      ),
    );
  }
}

List<String> _markdownHeadings(String source) {
  final document = md.Document(extensionSet: md.ExtensionSet.gitHubFlavored);
  final headings = <String>[];
  void visit(md.Node node) {
    if (node is! md.Element) return;
    if (RegExp(r'^h[1-6]$').hasMatch(node.tag)) headings.add(node.textContent);
    for (final child in node.children ?? <md.Node>[]) {
      visit(child);
    }
  }

  for (final node in document.parseLines(
    const LineSplitter().convert(source),
  )) {
    visit(node);
  }
  return headings;
}

class _TextReaderState extends State<_TextReader> {
  late final _document = TextDocument(widget.source);
  late final _pages = _document.pages;
  late final _markdownData = _loadMarkdown();
  late Future<String> _text = _pages.then(
    (pages) => _document.read(pages.first),
  );
  final _scroll = ScrollController();
  List<GlobalKey> _headingKeys = [];
  List<String> _headings = [];
  Timer? _searchDelay;
  TextMatches? _matches;
  Object? _searchError;
  int _searchRevision = 0, _page = 0, _firstVisibleLine = 0;
  int? _pendingHeading;
  bool get _markdown => categoryFor(widget.file.extension) == 'markdown';
  bool _source = false, _search = false, _finding = false;
  String _query = '';
  double _font = 14;

  Future<String> _loadMarkdown() async {
    final content = utf8.decode(
      await widget.source.readAsBytes(),
      allowMalformed: true,
    );
    _headings = await compute(_markdownHeadings, content);
    _headingKeys = List.generate(_headings.length, (_) => GlobalKey());
    return content;
  }

  String t(String fr, String en) => tr(context, fr, en);

  void _go(List<TextPage> pages, int index, {int? line}) {
    if (index < 0 || index >= pages.length) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {
      _page = index;
      _firstVisibleLine = math.max(
        0,
        (line ?? pages[index].firstLine) - pages[index].firstLine,
      );
      _text = _document.read(pages[index]);
    });
  }

  void _searchFor(String query) {
    _searchDelay?.cancel();
    final revision = ++_searchRevision;
    final term = query.trim();
    setState(() {
      _query = term;
      _matches = null;
      _searchError = null;
      _finding = term.isNotEmpty;
    });
    if (term.isEmpty) return;
    _searchDelay = Timer(const Duration(milliseconds: 220), () async {
      try {
        final found = await _document.find(
          term,
          canceled: () => !mounted || revision != _searchRevision,
        );
        if (mounted && revision == _searchRevision) {
          setState(() => _matches = found);
        }
      } catch (error) {
        if (mounted && revision == _searchRevision) {
          setState(() => _searchError = error);
        }
      } finally {
        if (mounted && revision == _searchRevision) {
          setState(() => _finding = false);
        }
      }
    });
  }

  void _toggleSearch() {
    _searchFor('');
    setState(() => _search = !_search);
  }

  @override
  void dispose() {
    _searchRevision++;
    _searchDelay?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _heading(int index) {
    if (index < 0 || index >= _headingKeys.length) return;
    setState(() {
      _source = false;
      _search = false;
      _pendingHeading = index;
    });
  }

  void _revealHeading() {
    final index = _pendingHeading;
    if (index == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _pendingHeading != index) return;
      final target = _headingKeys[index].currentContext;
      if (target == null) return;
      _pendingHeading = null;
      Scrollable.ensureVisible(
        target,
        alignment: .06,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
      );
    });
  }

  Future<void> _contents() async {
    final choice = await actionSheet(context, t('Sommaire', 'Contents'), [
      for (var index = 0; index < _headings.length; index++)
        SheetAction(index, LucideIcons.hash, _headings[index]),
    ]);
    if (choice == null || !mounted) return;
    _searchFor('');
    setState(() {
      _source = false;
      _search = false;
    });
    _heading(choice);
  }

  Widget _plain(String text, TextPage page) {
    final p = Palette.of(context);
    final lines = text.split('\n');
    if (lines.length > 1 &&
        lines.last.isEmpty &&
        lines.length > page.lastLine - page.firstLine + 1) {
      lines.removeLast();
    }
    final start = _firstVisibleLine.clamp(0, lines.length - 1);
    final style = TextStyle(
      fontFamily: 'monospace',
      fontSize: _font,
      height: 1.5,
      color: p.ink,
    );
    final wrap = widget.preferences.enabled('wrap', fallback: true);
    final numbered = widget.preferences.enabled('lines', fallback: true);
    final language = _language(widget.file.extension);
    return SelectionArea(
      child: ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.all(14),
        itemCount: lines.length - start,
        itemBuilder: (context, index) {
          final line = start + index;
          final value = TextSpan(
            style: style,
            children: [
              if (numbered)
                TextSpan(
                  text: '${(page.firstLine + line).toString().padLeft(4)}  ',
                  style: TextStyle(color: p.muted),
                ),
              ..._highlight(
                lines[line].isEmpty ? ' ' : lines[line],
                language,
                p,
              ),
            ],
          );
          final child = Text.rich(value);
          return wrap
              ? child
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: child,
                );
        },
      ),
    );
  }

  Widget _markdownBody() => FutureBuilder(
    future: _markdownData,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return EmptyNotice(t('Lecture impossible', 'Could not read the file'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      _revealHeading();
      return ListView(
        controller: _scroll,
        padding: const EdgeInsets.all(16),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: MarkdownContent(
                  storage: widget.storage,
                  file: widget.file,
                  source: snapshot.data!,
                  open: widget.open,
                  externalImages: widget.preferences.enabled('externalImages'),
                  headings: _headingKeys,
                  compact: true,
                  onAnchor: (anchor) {
                    final String key;
                    try {
                      key = Uri.decodeComponent(anchor).toLowerCase();
                    } on FormatException {
                      return;
                    }
                    final index = _headings.indexWhere(
                      (heading) =>
                          heading
                              .toLowerCase()
                              .replaceAll(
                                RegExp(r'[^\p{L}\p{N} _-]', unicode: true),
                                '',
                              )
                              .replaceAll(' ', '-') ==
                          key,
                    );
                    _heading(index);
                  },
                ),
              ),
            ),
          ),
        ],
      );
    },
  );

  Widget _results(List<TextPage> pages) {
    if (_finding) return const Center(child: CircularProgressIndicator());
    if (_searchError != null) {
      return EmptyNotice(
        t('Recherche impossible', 'Could not search the file'),
      );
    }
    final matches = _matches;
    if (matches == null || matches.total == 0) {
      return EmptyNotice(t('Aucun résultat', 'No results'));
    }
    return ListView.builder(
      itemCount: matches.items.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return ListTile(
            title: Text(
              amount(context, matches.total, 'ligne trouvée', 'matching line'),
            ),
            subtitle: matches.total > matches.items.length
                ? Text(
                    t(
                      '500 premières lignes affichées',
                      'Showing the first 500 matching lines',
                    ),
                  )
                : null,
          );
        }
        final match = matches.items[index - 1];
        return ListTile(
          leading: Text(
            '${match.line}',
            style: TextStyle(color: Palette.of(context).muted),
          ),
          title: Text(
            match.excerpt,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: () {
            _toggleSearch();
            setState(() => _source = true);
            _go(pages, match.page, line: match.line);
          },
        );
      },
    );
  }

  Future<void> showTools() async {
    final pages = await _pages;
    if (!mounted) return;
    final render = _markdown && !_source && !_search;
    final action = await actionSheet(
      context,
      t('Outils de lecture', 'Reading tools'),
      [
        if (_markdown) ...[
          SheetAction(
            'source',
            _source ? LucideIcons.bookOpen : LucideIcons.code,
            _source ? t('Rendu', 'Rendered') : t('Code source', 'Source'),
          ),
          if (_headings.isNotEmpty)
            SheetAction(
              'contents',
              LucideIcons.list,
              t('Sommaire', 'Contents'),
            ),
        ],
        SheetAction('search', LucideIcons.search, t('Rechercher', 'Search')),
        if (!render && !_search) ...[
          SheetAction(
            'smaller',
            LucideIcons.minus,
            t('Réduire le texte', 'Smaller text'),
          ),
          SheetAction(
            'larger',
            LucideIcons.plus,
            t('Agrandir le texte', 'Larger text'),
          ),
        ],
        if (pages.length > 1 || _firstVisibleLine > 0) ...[
          SheetAction(
            'previous',
            LucideIcons.chevronLeft,
            t('Bloc précédent', 'Previous block'),
          ),
          SheetAction(
            'go',
            LucideIcons.fileText,
            '${t('Aller au bloc', 'Go to block')} · ${_page + 1} / ${pages.length}',
          ),
          SheetAction(
            'next',
            LucideIcons.chevronRight,
            t('Bloc suivant', 'Next block'),
          ),
        ],
      ],
    );
    if (!mounted) return;
    switch (action) {
      case 'source':
        _searchFor('');
        setState(() {
          _source = !_source;
          _search = false;
        });
      case 'contents':
        await _contents();
      case 'search':
        _toggleSearch();
      case 'smaller':
        if (_font > 10) setState(() => _font -= 1);
      case 'larger':
        if (_font < 25) setState(() => _font += 1);
      case 'previous':
        _go(pages, _page - 1);
      case 'next':
        _go(pages, _page + 1);
      case 'go':
        final value = await askText(
          context,
          t('Aller au bloc', 'Go to block'),
          initial: '${_page + 1}',
          validate: (text) {
            final index = int.tryParse(text) ?? 0;
            return index > 0 && index <= pages.length
                ? null
                : '1–${pages.length}';
          },
        );
        if (mounted && value != null) _go(pages, int.parse(value) - 1);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _pages,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return EmptyNotice(t('Lecture impossible', 'Could not read the file'));
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final pages = snapshot.data!;
      final render = _markdown && !_source && !_search;
      return Column(
        children: [
          if (_search)
            _ReaderSearch(onChange: _searchFor, close: _toggleSearch),
          Expanded(
            child: _search && _query.isNotEmpty
                ? _results(pages)
                : render
                ? _markdownBody()
                : FutureBuilder(
                    future: _text,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return EmptyNotice(
                          t('Lecture impossible', 'Could not read the file'),
                        );
                      }
                      if (snapshot.connectionState != ConnectionState.done ||
                          !snapshot.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      return _plain(snapshot.data!, pages[_page]);
                    },
                  ),
          ),
        ],
      );
    },
  );
}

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
        return const Center(child: CircularProgressIndicator());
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
                    PopupMenuButton<double>(
                      tooltip: tr(context, 'Vitesse', 'Speed'),
                      onSelected: controller.setPlaybackSpeed,
                      itemBuilder: (context) => [
                        for (final speed in [.5, 1.0, 1.25, 1.5, 2.0])
                          PopupMenuItem(value: speed, child: Text('$speed×')),
                      ],
                      child: const Padding(
                        padding: EdgeInsets.all(12),
                        child: Icon(LucideIcons.gauge),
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

List<(String, int)> _archiveContents(String path) {
  final input = InputFileStream(path);
  try {
    final zip = ZipDecoder().decodeStream(input);
    return zip.files
        .where((file) => file.isFile && !file.isSymbolicLink)
        .map((file) => (file.name, file.size))
        .toList();
  } finally {
    input.closeSync();
  }
}

void _extract((String, String, String) inputs) {
  final input = InputFileStream(inputs.$1);
  try {
    final zip = ZipDecoder().decodeStream(input);
    final entry = zip.files
        .where(
          (file) =>
              file.name == inputs.$2 && file.isFile && !file.isSymbolicLink,
        )
        .first;
    if (entry.size > 2 * 1024 * 1024 * 1024) {
      throw const FormatException('Archive member size');
    }
    final output = OutputFileStream(inputs.$3);
    try {
      entry.writeContent(output);
    } finally {
      output.closeSync();
    }
  } finally {
    input.closeSync();
  }
}

class _ArchiveReader extends StatefulWidget {
  const _ArchiveReader({required this.file});
  final File file;
  @override
  State<_ArchiveReader> createState() => _ArchiveReaderState();
}

class _ArchiveReaderState extends State<_ArchiveReader> {
  late final _files = compute(_archiveContents, widget.file.path);
  bool _busy = false;
  Future<void> _export(String path) async {
    setState(() => _busy = true);
    final root = await Directory.systemTemp.createTemp('arche-zip-');
    try {
      final name = path.split(RegExp(r'[/\\]')).last;
      if (name.isEmpty || name == '.' || name == '..') return;
      final file = File('${root.path}/$name');
      await compute(_extract, (widget.file.path, path, file.path));
      await Phone.document(
        file,
        CloudFile(
          uri: Uri.file(file.path),
          name: name,
          folder: false,
        ).contentType,
        'export',
      );
    } catch (_) {
      if (mounted) {
        showToast(tr(context, 'Export impossible', 'Could not export file'));
      }
    } finally {
      await root.delete(recursive: true);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _files,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return EmptyNotice(
          tr(context, 'Archive illisible', 'Could not read archive'),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final entries = snapshot.data!;
      if (entries.isEmpty) {
        return EmptyNotice(tr(context, 'Archive vide', 'Empty archive'));
      }
      return ListView.builder(
        itemCount: entries.length,
        itemBuilder: (context, index) {
          final (name, size) = entries[index];
          return ListTile(
            title: Text(name),
            subtitle: Text(units(context, size)),
            trailing: IconButton(
              onPressed: _busy ? null : () => _export(name),
              icon: const Icon(LucideIcons.download),
              tooltip: tr(context, 'Exporter', 'Export'),
            ),
          );
        },
      );
    },
  );
}
