part of '../reader.dart';

double? _initialZoom(
  PdfDocument document,
  PdfViewerController controller,
  double fitZoom,
  double coverZoom,
) => fitZoom;

/// How far a double tap zooms in.
const _doubleTapZoomScale = 2.5;

class _OfficePreview extends StatefulWidget {
  const _OfficePreview({
    required this.storage,
    required this.file,
    required this.zoom,
    required this.onTap,
    required this.onDoubleTap,
  });
  final AccountStorage storage;
  final CloudFile file;
  final TransformationController zoom;

  /// Taps on the picture itself (not on the "Open with" button).
  final VoidCallback onTap;
  final ValueChanged<Offset> onDoubleTap;
  @override
  State<_OfficePreview> createState() => _OfficePreviewState();
}

class _OfficePreviewState extends State<_OfficePreview> {
  late final _image = widget.storage.cloud.bytes(
    widget.file.uri.replace(
      queryParameters: {'preview': '1', 'x': '1024', 'y': '1024'},
    ),
  );
  bool _opening = false;

  Future<void> _open() async {
    setState(() => _opening = true);
    try {
      final local = await widget.storage.fileFor(widget.file);
      if (mounted)
        await Phone.document(local, widget.file.contentType, 'choose');
    } catch (_) {
      if (mounted) {
        showToast(
          tr(context, 'Impossible d’ouvrir le fichier', 'Could not open file'),
        );
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Widget _openButton(BuildContext context) => OutlinedButton.icon(
    onPressed: _opening ? null : _open,
    icon: _opening
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(LucideIcons.externalLink),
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
      return InstantTap(
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        child: pdfrx.InteractiveViewer(
          transformationController: widget.zoom,
          minScale: 1,
          scaleInertiaMaxExcursion: _scaleInertiaMaxExcursion,
          child: SizedBox.expand(
            child: Image.memory(
              snapshot.data!,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => EmptyNotice(
                tr(context, 'Aperçu indisponible', 'Preview unavailable'),
                action: _openButton(context),
              ),
            ),
          ),
        ),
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
    required this.padding,
  });
  final File file;

  /// What the toolbar and the system bars cover around the viewer.
  final EdgeInsets padding;
  final Preferences preferences;
  final String positionKey;
  final bool remember;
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

  /// The page the document was left on last time, when it is resumed there.
  late final int _resumedAt;
  ScaffoldMessengerState? _notice;

  @override
  void initState() {
    super.initState();
    _resumedAt = _page;
  }

  /// The zoom the document opened at (the page fitted to the screen).
  double? _baseZoom;

  // Built once: a new params object on every rebuild makes the viewer compare
  // and re-apply them while the user is scrolling.
  late final _params = PdfViewerParams(
    backgroundColor: const Color(0xffe9edeb),
    scaleInertiaMaxExcursion: _scaleInertiaMaxExcursion,
    underflowAnchor: PdfPageAnchor.center,
    // Every page fitted to the screen: a landscape page must not make the
    // document wider than the portrait pages around it.
    layoutStrategy: const SequentialPagesLayout(fitMode: PdfFitMode.fit),
    sizeDelegateProvider: const PdfViewerSizeDelegateProviderLegacy(
      // Open on the first page fitted to the screen. The default covers the
      // screen with the whole document, which zooms a short document (one page,
      // a landscape page) in until it overflows the width.
      calculateInitialZoom: _initialZoom,
    ),
    textSelectionParams: const PdfTextSelectionParams(),
    pagePaintCallbacks: [_search.pageTextMatchPaintCallback],
    pageOverlaysBuilder: (context, _, page) => [
      Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xff332d46),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                child: Text(
                  '${page.pageNumber} / ${_controller.pageCount}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ],
    // Cheaper on memory with no measurable cost in render time.
    limitRenderingCache: true,
    // About 20 screen-sized pages (7 MB each) instead of 14: long documents
    // full of photos keep the pages just scrolled past.
    maxImageBytesCachedOnMemory: 160 * 1024 * 1024,
    // The paint pass also loads selectable text in this region. Keep
    // prefetching nearby pages without processing a full screen on each side.
    verticalCacheExtent: 0.5,
    behaviorControlParams: const PdfViewerBehaviorControlParams(
      // The visible crop moves with every frame. Keep displaying the page
      // preview until the crop has settled long enough to render it sharply.
      partialImageLoadingDelay: Duration(milliseconds: 100),
    ),
    getPageRenderingScale: _renderingScale,
    normalizeMatrix: _normalize,
    onGeneralTap: (context, controller, details) {
      if (details.type == PdfViewerGeneralTapType.doubleTap) {
        // Zoom in where the finger is; a second double tap fits the page again.
        final base = _baseZoom ?? controller.currentZoom;
        final zoomed = controller.currentZoom > base * 1.1;
        unawaited(
          controller.zoomOnLocalPosition(
            localPosition: details.localPosition,
            newZoom: zoomed
                ? base
                : math.min(base * _doubleTapZoomScale, controller.maxScale),
          ),
        );
        return true;
      }
      return false;
    },
    onViewerReady: (document, controller) {
      _baseZoom = controller.currentZoom;
      if (mounted) setState(() => _total = document.pages.length);
      unawaited(_showPage(_page));
      if (_resumedAt > 1 && _resumedAt <= document.pages.length && mounted) {
        _notice = _showResumeNotice(
          context,
          '${tr(context, 'Reprise à la page', 'Resumed on page')} $_resumedAt',
          () => unawaited(
            _showPage(1, duration: const Duration(milliseconds: 200)),
          ),
        );
      }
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

  /// Keeps the document inside the view like pdfrx does, with room above the
  /// first page and below the last one for the toolbar and the system bars, and
  /// centred in the free space on the axis where it is smaller than that (zoomed
  /// out), so it never sticks to a side.
  Matrix4 _normalize(
    Matrix4 matrix,
    Size view,
    PdfPageLayout layout,
    PdfViewerController? controller,
  ) {
    final zoom = math.max(matrix.zoom, controller?.minScale ?? 0);
    final position = matrix.calcPosition(view);
    double axis(
      double at,
      double document,
      double extent,
      double before,
      double after,
    ) {
      final half = extent / 2 / zoom;
      final low = half - before / zoom;
      final high = document - half + after / zoom;
      return low >= high ? (low + high) / 2 : at.clamp(low, high);
    }

    // The search bar already sits below the toolbar.
    final top = _topInset;
    final x = axis(position.dx, layout.documentSize.width, view.width, 0, 0);
    final y = axis(
      position.dy,
      layout.documentSize.height,
      view.height,
      top,
      widget.padding.bottom,
    );
    return controller!.calcMatrixFor(Offset(x, y), zoom: zoom, viewSize: view);
  }

  double get _topInset => _searching ? 0.0 : widget.padding.top;

  /// Scrolls to the top of [page], just below the toolbar: pdfrx puts it at the
  /// very top of the view, under the toolbar.
  Future<void> _showPage(int page, {Duration duration = Duration.zero}) async {
    if (!_controller.isReady) return;
    final layouts = _controller.layout.pageLayouts;
    if (page < 1 || page > layouts.length) return;
    final view = _controller.viewSize;
    final zoom = _controller.currentZoom;
    final matrix = _controller.calcMatrixFor(
      Offset(
        _controller.visibleRect.center.dx,
        layouts[page - 1].top - _topInset / zoom + view.height / 2 / zoom,
      ),
      zoom: zoom,
      viewSize: view,
    );
    await _controller.goTo(
      _normalize(matrix, view, _controller.layout, _controller),
      duration: duration,
    );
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
    // The message belongs to this document: not to the screen shown after it.
    if (_notice case final messenger?) {
      scheduleMicrotask(messenger.hideCurrentSnackBar);
    }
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
      await _showPage(
        int.parse(value),
        duration: const Duration(milliseconds: 200),
      );
    }
  }

  List<SheetAction<String>> tools() {
    return [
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
    ];
  }

  Future<void> runTool(String action) async {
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

/// Tells a tap from a double tap without making the first one wait, unlike
/// Flutter's double-tap detector: [onTap] fires on the finger lifting, and a
/// second tap close to it in time and place calls [onDoubleTap] instead of
/// [onTap] again. It only watches the pointers, so the child keeps all its own
/// gestures (pan, pinch, buttons…).
class InstantTap extends StatefulWidget {
  const InstantTap({
    super.key,
    required this.onTap,
    required this.child,
    this.onDoubleTap,
  });
  final VoidCallback onTap;
  final ValueChanged<Offset>? onDoubleTap;
  final Widget child;

  @override
  State<InstantTap> createState() => _InstantTapState();
}

class _InstantTapState extends State<InstantTap> {
  final _pointers = <int>{};
  Offset? _down;
  bool _candidate = false;
  Offset? _lastTap;
  // A finger held down is a long press, not a tap; a tap is forgotten once a
  // second one can no longer count as its double.
  Timer? _holdTimer, _doubleTimer;

  void _pointerDown(PointerDownEvent event) {
    _pointers.add(event.pointer);
    _candidate = _pointers.length == 1;
    _down = event.position;
    _holdTimer?.cancel();
    _holdTimer = Timer(const Duration(milliseconds: 350), () {
      _candidate = false;
    });
  }

  void _pointerMove(PointerMoveEvent event) {
    if (_candidate && (event.position - _down!).distance > kTouchSlop) {
      _candidate = false;
    }
  }

  void _pointerUp(PointerUpEvent event) {
    _pointers.remove(event.pointer);
    _holdTimer?.cancel();
    final tap = _candidate;
    _candidate = false;
    if (!tap || _pointers.isNotEmpty) return;
    final previous = _lastTap;
    final isDouble =
        widget.onDoubleTap != null &&
        previous != null &&
        (event.position - previous).distance < 100;
    _doubleTimer?.cancel();
    if (isDouble) {
      _lastTap = null;
      widget.onDoubleTap!(event.localPosition);
    } else {
      _lastTap = event.position;
      _doubleTimer = Timer(const Duration(milliseconds: 300), () {
        _lastTap = null;
      });
      widget.onTap();
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _doubleTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _pointerDown,
    onPointerMove: _pointerMove,
    onPointerUp: _pointerUp,
    onPointerCancel: (event) {
      _pointers.remove(event.pointer);
      _candidate = false;
    },
    child: widget.child,
  );
}
