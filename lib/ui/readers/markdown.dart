part of '../reader.dart';

class ReadmeCard extends StatefulWidget {
  const ReadmeCard({
    super.key,
    required this.file,
    required this.storage,
    required this.openLink,
    this.externalImages = false,
    this.interactive = true,
  });
  final CloudFile file;
  final AccountStorage storage;
  final Future<void> Function(CloudFile) openLink;
  final bool externalImages;
  final bool interactive;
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

  late Future<String> _data = _loadPreview();
  bool _expanded = false;
  final _portal = OverlayPortalController();
  final _slot = GlobalKey();
  final _card = GlobalKey();
  final _floatTop = ValueNotifier<double?>(null);
  ScrollPosition? _position;

  String? get _key => widget.file.etag == null
      ? null
      : '${widget.storage.cloud.account.id}|${widget.file.uri}|${widget.file.etag}';

  String? _cached() => _key == null ? null : _cache[_key];

  Future<String> _loadPreview() {
    final cached = _cached();
    return cached == null ? _load() : SynchronousFuture(cached);
  }

  Future<String> _load({bool full = false}) async {
    final key = _key;
    final local = widget.storage.localCopy(widget.file);
    final String text;
    if (local == null) {
      text = await widget.storage.readmeText(widget.file);
    } else if (full) {
      text = await local.readAsString();
    } else {
      final end = math.min(await local.length(), _previewChars * 4);
      text = await local
          .openRead(0, end)
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();
    }
    if (!full && key != null) {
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
    if (widget.storage != oldWidget.storage ||
        widget.file.etag != oldWidget.file.etag ||
        widget.file.uri != oldWidget.file.uri) {
      _data = _expanded ? _load(full: true) : _loadPreview();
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
  bool _syncScheduled = false;

  void _onScroll() {
    // The scroll offset changes before the frame's layout: move the measured
    // positions by the same distance so the button swaps at the exact pixel
    // instead of one frame late.
    final position = _position;
    final slot = _slotTop, card = _cardTop, limit = _floatLimit;
    final base = _basePixels;
    if (widget.interactive &&
        _expanded &&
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
  void _resync() {
    if (_syncScheduled || (!_expanded && !_portal.isShowing)) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      _sync();
    });
  }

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
    if (widget.interactive &&
        _expanded &&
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
    setState(() {
      _expanded = !_expanded;
      if (widget.storage.localCopy(widget.file) != null) {
        _data = _load(full: _expanded);
      }
    });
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
          Widget markdown(String source) => IgnorePointer(
            ignoring: !widget.interactive,
            child: MarkdownContent(
              storage: widget.storage,
              file: widget.file,
              source: source,
              open: widget.openLink,
              externalImages: widget.externalImages,
              compact: true,
            ),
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
                    onTap: widget.interactive ? _toggle : null,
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
          return OverlayPortal(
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
                          onPressed: widget.interactive ? _toggle : null,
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
          );
        },
      ),
    );
  }
}

/// A light reading of the HTML that READMEs mix into Markdown: line breaks,
/// bold, italics, links, images, headings, rules and comments. Anything else
/// stays as text. Tags only change how text is shown; nothing is executed.
Map<String, String> _htmlAttributes(String tag) => {
  for (final match in RegExp(
    r'''([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''',
  ).allMatches(tag))
    match[1]!.toLowerCase(): match[2] ?? match[3] ?? '',
};

class _HtmlInlineSyntax extends md.InlineSyntax {
  _HtmlInlineSyntax()
    : super(
        r'<br\s*/?>|<img\b[^>]*>|<a\s[^>]*>.*?</a\s*>|'
        r'<(b|strong|i|em|s|del|strike|code|kbd|u|ins|mark|sub|sup|small|big|span|font|abbr)(?:\s[^>]*)?>.*?</\1\s*>',
        startCharacter: 0x3C,
        caseSensitive: false,
      );

  static final _anchor = RegExp(
    r'^(<a\s[^>]*>)(.*?)</a\s*>$',
    caseSensitive: false,
  );
  static final _pair = RegExp(
    r'^<(\w+)(?:\s[^>]*)?>(.*?)</\1\s*>$',
    caseSensitive: false,
  );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final text = match[0]!;
    final lower = text.toLowerCase();
    List<md.Node> parse(String inner) =>
        md.InlineParser(inner, parser.document).parse();
    if (lower.startsWith('<br')) {
      parser.addNode(md.Element.empty('br'));
    } else if (lower.startsWith('<img')) {
      final attributes = _htmlAttributes(text);
      final source = attributes['src'];
      if (source == null || source.isEmpty) {
        parser.addNode(md.Text(text));
      } else {
        parser.addNode(
          md.Element.empty('img')
            ..attributes['src'] = source
            ..attributes['alt'] = attributes['alt'] ?? ''
            ..attributes['title'] = attributes['title'] ?? '',
        );
      }
    } else if (RegExp(r'^<a\s').hasMatch(lower)) {
      final parts = _anchor.firstMatch(text)!;
      final href = _htmlAttributes(parts[1]!)['href'];
      final children = parse(parts[2]!);
      if (href == null) {
        children.forEach(parser.addNode);
      } else {
        parser.addNode(md.Element('a', children)..attributes['href'] = href);
      }
    } else {
      final parts = _pair.firstMatch(text)!;
      final inner = parts[2]!;
      switch (parts[1]!.toLowerCase()) {
        case 'code' || 'kbd':
          parser.addNode(md.Element.text('code', inner));
        case 'b' || 'strong':
          parser.addNode(md.Element('strong', parse(inner)));
        case 'i' || 'em':
          parser.addNode(md.Element('em', parse(inner)));
        case 's' || 'del' || 'strike':
          parser.addNode(md.Element('del', parse(inner)));
        default:
          parse(inner).forEach(parser.addNode);
      }
    }
    return true;
  }
}

/// Whole lines of HTML: `<h1>`…`<h6>`, `<hr>`, comments, and the containers
/// (`<p>`, `<div>`, `<center>`, `<details>`…) whose tags are simply dropped.
class _HtmlBlockSyntax extends md.BlockSyntax {
  const _HtmlBlockSyntax();

  static const _containers =
      'p|div|center|section|details|summary|picture|source|figure|figcaption|article|header|footer|main|nav|aside';
  static final _start = RegExp(
    '^ {0,3}(?:<!--|<(?:/?(?:$_containers)|h[1-6]|hr)\\b)',
    caseSensitive: false,
  );
  static final _heading = RegExp(
    r'^\s*<h([1-6])(?:\s[^>]*)?>(.*)</h\1\s*>\s*$',
    caseSensitive: false,
  );
  static final _rule = RegExp(r'^\s*<hr\b[^>]*>\s*$', caseSensitive: false);
  static final _tags = RegExp(
    '</?(?:$_containers)(?:\\s[^>]*)?>',
    caseSensitive: false,
  );

  @override
  RegExp get pattern => _start;

  @override
  md.Node? parse(md.BlockParser parser) {
    final line = parser.current.content;
    if (line.trimLeft().startsWith('<!--')) {
      // A comment ends at the line holding `-->`.
      while (!parser.isDone) {
        final done = parser.current.content.contains('-->');
        parser.advance();
        if (done) break;
      }
      return null;
    }
    parser.advance();
    final heading = _heading.firstMatch(line);
    if (heading != null) {
      return md.Element('h${heading[1]}', [
        md.UnparsedContent(heading[2]!.trim()),
      ]);
    }
    if (_rule.hasMatch(line)) return md.Element.empty('hr');
    final rest = line.replaceAll(_tags, '').trim();
    // A line holding only a container tag (or a stray `<hr>`/`<h1>`) is dropped.
    if (rest.isEmpty || RegExp(r'^</?(?:hr|h[1-6])\b').hasMatch(rest)) {
      return null;
    }
    return md.Element('p', [md.UnparsedContent(rest)]);
  }
}

/// Images written inline as `data:image/...;base64,...` (screenshots pasted
/// into a README, mostly): decoded on the spot, with no network involved.
Uint8List? _inlineImage(Uri uri) {
  if (uri.scheme != 'data') return null;
  const limit = 12 * 1024 * 1024;
  try {
    final data = UriData.fromUri(uri);
    if (!data.mimeType.startsWith('image/') ||
        data.mimeType == 'image/svg+xml' ||
        uri.toString().length > limit * 4 / 3 + 100) {
      return null;
    }
    return data.contentAsBytes();
  } on FormatException {
    return null;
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
      inlineSyntaxes: [_HtmlInlineSyntax()],
      blockSyntaxes: const [_HtmlBlockSyntax()],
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
        if (uri.scheme == 'data') {
          final bytes = _inlineImage(uri);
          final label = alt ?? title ?? tr(context, 'Image', 'Image');
          return bytes == null
              ? Text(label)
              : Image.memory(
                  bytes,
                  semanticLabel: label,
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => Text(label),
                );
        }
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
