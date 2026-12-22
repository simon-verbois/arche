part of '../reader.dart';

class _TextReader extends StatefulWidget {
  const _TextReader({
    super.key,
    required this.source,
    required this.file,
    required this.storage,
    required this.preferences,
    required this.scrollPadding,
    required this.open,
    required this.positionKey,
    required this.remember,
  });
  final File source;
  final CloudFile file;
  final AccountStorage storage;
  final Preferences preferences;
  final EdgeInsets scrollPadding;
  final Future<void> Function(CloudFile) open;
  final String positionKey;
  final bool remember;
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

/// A pasted image is one line of base64 that fills several screens. Only its
/// size is shown in the source view.
String _shortenData(String line) => line.length < 300
    ? line
    : line.replaceAllMapped(
        RegExp(r'(data:[\w.+/-]+;base64,)[A-Za-z0-9+/=%]{200,}'),
        (match) {
          final kb = ((match[0]!.length - match[1]!.length) * 3 / 4 / 1024)
              .round();
          return '${match[1]}…[${kb < 1 ? '<1' : kb} Ko]';
        },
      );

List<String> _markdownHeadings(String source) {
  final document = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    blockSyntaxes: const [_HtmlBlockSyntax()],
  );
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
  List<TextPage>? _indexedPages;
  late final _pages = _document.pages.then((pages) => _indexedPages = pages);
  late final _markdownData = _loadMarkdown();
  // Where the reading stopped: the block, then how far down it, from 0 to 1.
  late final (int, double) _saved = _storedPosition();
  late Future<String> _text = _pages.then((pages) {
    _page = _saved.$1.clamp(0, pages.length - 1);
    return _document.read(pages[_page]);
  });
  final _scroll = ScrollController();
  Timer? _saveTimer;
  String? _position;
  bool _tracking = false, _restoring = false;
  ScaffoldMessengerState? _notice;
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

  (int, double) _storedPosition() {
    if (!widget.remember) return (0, 0);
    final parts = widget.preferences.value(widget.positionKey, '').split(':');
    if (parts.length != 2) return (0, 0);
    return (
      math.max(0, int.tryParse(parts[0]) ?? 0),
      (double.tryParse(parts[1]) ?? 0).clamp(0.0, 1.0),
    );
  }

  /// Only the view a document opens in is remembered: not its source, nor the
  /// results of a search.
  bool get _defaultView => !_search && !(_markdown && _source);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    if (!widget.remember || !_tracking || !_defaultView) return;
    final position = _scroll.position;
    final extent = position.maxScrollExtent;
    final fraction = extent > 0
        ? (position.pixels / extent).clamp(0.0, 1.0)
        : 0.0;
    _position = '$_page:${fraction.toStringAsFixed(4)}';
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), _savePosition);
  }

  void _savePosition() {
    final value = _position;
    if (!widget.remember || value == null) return;
    unawaited(widget.preferences.store.setString(widget.positionKey, value));
  }

  /// Scrolls to the remembered place once the text is laid out, then starts
  /// following the reading.
  void _restore() {
    if (_restoring || _tracking) return;
    final (_, fraction) = _saved;
    if (fraction <= 0) {
      _tracking = true;
      return;
    }
    _restoring = true;
    var attempts = 0;
    void apply() {
      if (!mounted) return;
      final ready = _scroll.hasClients && _scroll.position.maxScrollExtent > 0;
      if (!ready) {
        // Not laid out yet; a short document has nothing to scroll to.
        if (++attempts < 30) {
          WidgetsBinding.instance.addPostFrameCallback((_) => apply());
        } else {
          _tracking = true;
        }
        return;
      }
      _scroll.jumpTo(fraction * _scroll.position.maxScrollExtent);
      _tracking = true;
      _notice = _showResumeNotice(
        context,
        t('Reprise de la lecture', 'Resumed where you left off'),
        () {
          final pages = _indexedPages;
          if (pages != null && _page != 0) {
            _go(pages, 0);
          } else if (_scroll.hasClients) {
            unawaited(
              _scroll.animateTo(
                0,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutCubic,
              ),
            );
          }
        },
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => apply());
  }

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
    if (_saveTimer?.isActive ?? false) {
      _saveTimer!.cancel();
      _savePosition();
    }
    if (_notice case final messenger?) {
      scheduleMicrotask(messenger.hideCurrentSnackBar);
    }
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
      if (target == null || !_scroll.hasClients) return;
      _pendingHeading = null;
      Scrollable.ensureVisible(
        target,
        alignment:
            (.06 +
                    widget.scrollPadding.top /
                        _scroll.position.viewportDimension)
                .clamp(0.0, 1.0),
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
    _restore();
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
        padding:
            (_search
                ? widget.scrollPadding.copyWith(top: 0)
                : widget.scrollPadding) +
            const EdgeInsets.all(14),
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
                lines[line].isEmpty ? ' ' : _shortenData(lines[line]),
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
      _restore();
      return ListView(
        controller: _scroll,
        padding: widget.scrollPadding + const EdgeInsets.all(16),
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
      padding: widget.scrollPadding.copyWith(top: 0),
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

  List<SheetAction<String>> tools() {
    final pages = _indexedPages;
    if (pages == null) return const [];
    final render = _markdown && !_source && !_search;
    return [
      if (_markdown) ...[
        SheetAction(
          'source',
          _source ? LucideIcons.bookOpen : LucideIcons.code,
          _source ? t('Rendu', 'Rendered') : t('Code source', 'Source'),
        ),
        if (_headings.isNotEmpty)
          SheetAction('contents', LucideIcons.list, t('Sommaire', 'Contents')),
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
    ];
  }

  Future<void> runTool(String action) async {
    final pages = _indexedPages;
    if (!mounted || pages == null) return;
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
