import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show SemanticsRole;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../cloud/opencloud.dart';
import 'ambient.dart';
import 'glass.dart';
import 'localizations.dart';

export 'ambient.dart';
export 'glass.dart';

part 'overlay_menu.dart';

/// The typeface of the app: the phone's own (Roboto on Android, like the app
/// Arche mirrors), the bundled Inter elsewhere.
String? appFont = Platform.isAndroid ? null : 'Inter';

String tr(BuildContext context, String fr, String en) {
  final code = Localizations.localeOf(context).languageCode;
  return code == 'fr'
      ? fr
      : code == 'en'
      ? en
      : translate(code, en);
}

class Palette {
  const Palette(this.dark);
  static const _brandCyan = Color(0xff22c1e8);

  final bool dark;
  static Palette of(BuildContext context) =>
      Palette(Theme.of(context).brightness == Brightness.dark);
  // Deep navy behind the glass, the cyan of the logo on top.
  Color get bg => dark ? const Color(0xff070a12) : const Color(0xfff2f5fa);
  Color get surface => dark ? const Color(0xff111829) : Colors.white;
  Color get ink => dark ? const Color(0xfff5f8fd) : const Color(0xff0c1424);
  Color get muted => dark ? const Color(0xffa9b5ca) : const Color(0xff55627a);
  Color get line => dark ? const Color(0xff26324a) : const Color(0xffdbe2ee);
  Color get accent => dark ? const Color(0xff6fe6ee) : const Color(0xff08799c);
  Color get onAccent => dark ? const Color(0xff04222b) : Colors.white;
  Color get soft => dark ? const Color(0xff17283a) : const Color(0xffd8edf5);

  /// Side drawer, darker than the page.
  Color get drawer => dark ? const Color(0xff0a0f1c) : Colors.white;

  /// Chips and tracks: account card of the drawer, storage bar.
  Color get chip => dark ? const Color(0xff1c263c) : const Color(0xffe6ecf5);

  /// Confirmation message at the bottom of the screen.
  Color get positive => const Color(0xff7be495);
  Color get folder => const Color(0xfff7b23b);

  /// The logo gradient, for the main actions, with the logo's navy on top.
  LinearGradient get brandGradient => const LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [_brandCyan, Color(0xff7be495)],
  );
  Color get onBrand => const Color(0xff0b1b33);
  Color get lime => dark ? const Color(0xff7ad3b0) : const Color(0xff1b9a5a);
  Color get danger => dark ? const Color(0xffffa8ae) : const Color(0xffb3261e);

  ThemeData theme() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: dark ? Brightness.dark : Brightness.light,
        ).copyWith(
          primary: accent,
          onPrimary: onAccent,
          surface: surface,
          onSurface: ink,
          onSurfaceVariant: muted,
          outline: line,
          primaryContainer: soft,
          error: danger,
        );
    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      fontFamily: appFont,
      // The background is painted under each page, see AmbientBackground.
      scaffoldBackgroundColor: Colors.transparent,
      pageTransitionsTheme: PageTransitionsTheme(
        builders: {
          for (final MapEntry(:key, :value)
              in const PageTransitionsTheme().builders.entries)
            key: AmbientPageTransitions(value),
        },
      ),
      dividerColor: line,
      splashColor: soft.withValues(alpha: .45),
      highlightColor: soft.withValues(alpha: .35),
      hoverColor: soft,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: ink,
          fontFamily: appFont,
          fontSize: 17,
          fontWeight: FontWeight.w500,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(color: line),
        ),
        titleTextStyle: TextStyle(
          fontFamily: appFont,
          color: ink,
          fontSize: 19,
          fontWeight: FontWeight.w700,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        elevation: 0,
        color: surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: line),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: line,
        modalElevation: 12,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bg,
        isDense: true,
        contentPadding: const EdgeInsets.all(12),
        labelStyle: TextStyle(color: muted, fontSize: 12),
        hintStyle: TextStyle(color: muted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(18),
          borderSide: BorderSide(color: accent, width: 2),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: positive,
        contentTextStyle: TextStyle(
          fontFamily: appFont,
          color: const Color(0xff1b1a23),
          fontSize: 15,
        ),
        actionTextColor: const Color(0xff1b1a23),
        shape: const StadiumBorder(),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: const StadiumBorder()),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: muted,
        textColor: ink,
        titleTextStyle: TextStyle(
          fontFamily: appFont,
          color: ink,
          fontSize: 16,
        ),
        subtitleTextStyle: TextStyle(
          fontFamily: appFont,
          color: muted,
          fontSize: 14,
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        minTileHeight: 64,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: accent,
        linearTrackColor: line,
      ),
    );
  }
}

class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 28});
  final double size;
  @override
  Widget build(BuildContext context) {
    final palette = Palette.of(context);
    return Text.rich(
      TextSpan(
        children: [
          const TextSpan(text: 'ARCHE'),
          TextSpan(
            text: '.',
            style: TextStyle(
              color: palette.dark ? palette.accent : Palette._brandCyan,
            ),
          ),
        ],
      ),
      semanticsLabel: 'Arche',
      style: TextStyle(
        fontSize: size,
        height: 1,
        fontWeight: FontWeight.w800,
        letterSpacing: size * .06,
        color: palette.ink,
      ),
    );
  }
}

String units(BuildContext context, int bytes) {
  final labels = ['o', 'Ko', 'Mo', 'Go', 'To'];
  final english = ['B', 'KB', 'MB', 'GB', 'TB'];
  var size = bytes.toDouble();
  var unit = 0;
  while (size >= 1024 && unit < labels.length - 1) {
    size /= 1024;
    unit++;
  }
  final code = Localizations.localeOf(context).languageCode;
  // Up to two decimals, without trailing zeros: "2,15 Mo", "827,82 Ko", "15 Go".
  final value = unit == 0
      ? size.toStringAsFixed(0)
      : size
            .toStringAsFixed(2)
            .replaceFirst(RegExp(r'0+$'), '')
            .replaceFirst(RegExp(r'\.$'), '');
  return '${code == 'en' ? value : value.replaceAll('.', ',')} ${code == 'fr' ? labels[unit] : english[unit]}';
}

const _frMonths = [
  'janv.',
  'févr.',
  'mars',
  'avr.',
  'mai',
  'juin',
  'juil.',
  'août',
  'sept.',
  'oct.',
  'nov.',
  'déc.',
];

DateTime _day(DateTime date) => DateTime(date.year, date.month, date.day);

/// A calendar date: "27 nov." this year, "27 nov. 2025" another year.
String dateLabel(BuildContext context, DateTime date) {
  final local = date.toLocal();
  final today = _day(DateTime.now());
  final day = _day(local);
  if (day == today) return tr(context, 'Aujourd’hui', 'Today');
  if (day == today.subtract(const Duration(days: 1))) {
    return tr(context, 'Hier', 'Yesterday');
  }
  if (Localizations.localeOf(context).languageCode != 'fr') {
    final dates = MaterialLocalizations.of(context);
    return local.year == today.year
        ? dates.formatShortMonthDay(local)
        : dates.formatShortDate(local);
  }
  final label = '${local.day} ${_frMonths[local.month - 1]}';
  return local.year == today.year ? label : '$label ${local.year}';
}

/// A plain calendar date, without "Today" or "Yesterday": "20 déc.", with the
/// year when it is not the current one.
String shortDateLabel(BuildContext context, DateTime date) {
  final local = date.toLocal();
  final thisYear = local.year == DateTime.now().year;
  if (Localizations.localeOf(context).languageCode != 'fr') {
    final dates = MaterialLocalizations.of(context);
    return thisYear
        ? dates.formatShortMonthDay(local)
        : dates.formatShortDate(local);
  }
  final label = '${local.day} ${_frMonths[local.month - 1]}';
  return thisYear ? label : '$label ${local.year}';
}

String _clock(BuildContext context, DateTime local) =>
    MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );

/// A full date with its time, for the places that have room for it.
String dateTimeLabel(BuildContext context, DateTime date) {
  final local = date.toLocal();
  final fr = Localizations.localeOf(context).languageCode == 'fr';
  final day = fr
      ? '${local.day} ${_frMonths[local.month - 1]} ${local.year}'
      : MaterialLocalizations.of(context).formatShortDate(local);
  return '$day, ${_clock(context, local)}';
}

/// How long ago something changed, the way chat and file apps show it:
/// "Just now", "27 min ago", "3 h ago", "Yesterday, 14:32", "3 d ago", then a
/// calendar date. The age is counted in elapsed time up to a day, in calendar
/// days after that.
String relativeDateLabel(
  BuildContext context,
  DateTime date, {
  DateTime? now,
  bool compact = false,
}) {
  final local = date.toLocal();
  final current = now ?? DateTime.now();
  final age = current.difference(local);
  String count(String fr, String en, int n) =>
      tr(context, fr, en).replaceFirst('{n}', '$n');
  // A clock a little ahead of the server's would otherwise show the future.
  if (age < const Duration(minutes: 1)) {
    return age < const Duration(minutes: -5)
        ? dateTimeLabel(context, local)
        : tr(context, 'À l’instant', 'Just now');
  }
  if (age < const Duration(hours: 1)) {
    return count('Il y a {n} min', '{n} min ago', age.inMinutes);
  }
  if (age < const Duration(hours: 24)) {
    return count('Il y a {n} h', '{n} h ago', age.inHours);
  }
  final days = _day(current).difference(_day(local)).inDays;
  if (days == 1) {
    final yesterday = tr(context, 'Hier', 'Yesterday');
    return compact ? yesterday : '$yesterday, ${_clock(context, local)}';
  }
  if (days < 7) return count('Il y a {n} j', '{n} d ago', days);
  return dateLabel(context, local);
}

/// The next moment [relativeDateLabel] changes its text, or null when it is a
/// plain date that no longer moves.
Duration? relativeDateRefresh(DateTime date, {DateTime? now}) {
  final local = date.toLocal();
  final current = now ?? DateTime.now();
  final age = current.difference(local);
  if (age < Duration.zero) return const Duration(minutes: 1);
  const minute = Duration(minutes: 1), hour = Duration(hours: 1);
  if (age < hour)
    return minute -
        Duration(microseconds: age.inMicroseconds % minute.inMicroseconds);
  if (age < const Duration(hours: 24)) {
    return hour -
        Duration(microseconds: age.inMicroseconds % hour.inMicroseconds);
  }
  if (_day(current).difference(_day(local)).inDays >= 7) return null;
  final midnight = DateTime(current.year, current.month, current.day + 1);
  return midnight.difference(current);
}

/// Rebuilds [builder] when the relative age of [date] changes, so "27 min ago"
/// keeps counting while the list stays open.
class LiveDate extends StatefulWidget {
  const LiveDate({super.key, required this.date, required this.builder});
  final DateTime? date;
  final WidgetBuilder builder;

  @override
  State<LiveDate> createState() => _LiveDateState();
}

class _LiveDateState extends State<LiveDate> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(LiveDate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.date != widget.date) _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    final date = widget.date;
    final delay = date == null ? null : relativeDateRefresh(date);
    if (delay == null) return;
    _timer = Timer(delay + const Duration(milliseconds: 500), () {
      if (!mounted) return;
      setState(() {});
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// The date a file changed for its row: "27 min ago", "Yesterday"… for the
/// last week, then the short date.
String modifiedLabel(BuildContext context, DateTime modified, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final recent =
      relativeDateRefresh(modified, now: current) != null &&
      current.difference(modified.toLocal()) > const Duration(minutes: -5);
  if (!recent) return shortDateLabel(context, modified);
  final label = relativeDateLabel(
    context,
    modified,
    now: current,
    compact: true,
  );
  // It follows "Modified: ", so it reads as a phrase, not a sentence.
  return label.isEmpty ? label : label[0].toLowerCase() + label.substring(1);
}

String fileMeta(
  BuildContext context,
  CloudFile file, {
  bool showModifiedLabel = false,
}) => [
  if (file.folder && file.count != null && !showModifiedLabel)
    amount(context, file.count!, 'élément', 'item'),
  if (!file.folder && file.size != null) units(context, file.size!),
  if (file.modified case final modified?)
    showModifiedLabel
        ? tr(
            context,
            'Modification : {date}',
            'Modified: {date}',
          ).replaceFirst('{date}', modifiedLabel(context, modified))
        : relativeDateLabel(context, modified),
].join(showModifiedLabel ? ', ' : ' · ');

const _amountSingular = {
  'item': {
    'de': 'Element',
    'es': 'elemento',
    'it': 'elemento',
    'nl': 'item',
    'pt': 'item',
  },
  'space': {
    'de': 'Bereich',
    'es': 'espacio',
    'it': 'spazio',
    'nl': 'ruimte',
    'pt': 'espaço',
  },
  'matching line': {
    'de': 'passende Zeile',
    'es': 'línea coincidente',
    'it': 'riga corrispondente',
    'nl': 'overeenkomende regel',
    'pt': 'linha correspondente',
  },
};
const _amountPlural = {
  'item': {
    'de': 'Elemente',
    'es': 'elementos',
    'it': 'elementi',
    'nl': 'items',
    'pt': 'itens',
  },
  'space': {
    'de': 'Bereiche',
    'es': 'espacios',
    'it': 'spazi',
    'nl': 'ruimten',
    'pt': 'espaços',
  },
  'matching line': {
    'de': 'passende Zeilen',
    'es': 'líneas coincidentes',
    'it': 'righe corrispondenti',
    'nl': 'overeenkomende regels',
    'pt': 'linhas correspondentes',
  },
};

String amount(BuildContext context, int count, String fr, String en) {
  final code = Localizations.localeOf(context).languageCode;
  if (code == 'fr') return '$count $fr${count == 1 ? '' : 's'}';
  if (code == 'en') return '$count $en${count == 1 ? '' : 's'}';
  final labels = count == 1 ? _amountSingular : _amountPlural;
  return '$count ${labels[en]?[code] ?? translate(code, en)}';
}

class TypeIcon extends StatelessWidget {
  const TypeIcon(
    this.file, {
    super.key,
    this.image,
    this.expand = false,
    this.favorite = false,
    this.size = 40,
    this.previewHeight = 60,
  });
  final CloudFile file;
  final Widget? image;
  final bool expand, favorite;
  final double size, previewHeight;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final type = file.contentType;
    if (file.folder) {
      final glyph = FolderGlyph(
        width: expand ? 44 : size * 44 / 48,
        color: p.folder,
      );
      return SizedBox(
        width: expand ? double.infinity : size,
        height: expand ? previewHeight : size,
        child: Align(
          alignment: expand
              ? Alignment.center
              : AlignmentDirectional.centerStart,
          child: favorite ? _favoriteStar(context, glyph) : glyph,
        ),
      );
    }
    final (icon, bg, ink) = switch ((file.folder, file.extension)) {
      (_, 'pdf') => (
        LucideIcons.fileText,
        const Color(0xfffae4e2),
        const Color(0xffb24c49),
      ),
      (_, 'md' || 'markdown') => (
        LucideIcons.fileText,
        const Color(0xffe9e6f4),
        const Color(0xff7663a5),
      ),
      (_, 'zip' || '7z' || 'tar' || 'gz') => (
        LucideIcons.fileArchive,
        const Color(0xfff5ebd7),
        const Color(0xff987327),
      ),
      _ when type.startsWith('image/') => (
        LucideIcons.image,
        const Color(0xffe3e9fa),
        const Color(0xff576bb7),
      ),
      _ when type.startsWith('video/') => (
        LucideIcons.video,
        const Color(0xfff5e3ef),
        const Color(0xffa64e88),
      ),
      _ when type.startsWith('audio/') => (
        LucideIcons.music,
        const Color(0xfff5e3ef),
        const Color(0xffa64e88),
      ),
      _ => (
        LucideIcons.fileText,
        const Color(0xffe5eefa),
        const Color(0xff4076ac),
      ),
    };
    // In dark mode the pastel tiles become a tint of their own hue.
    final tint = p.dark && !file.folder;
    final tile = Container(
      width: expand ? double.infinity : size,
      height: expand ? previewHeight : size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: tint ? ink.withValues(alpha: .2) : bg,
        borderRadius: BorderRadius.circular(
          expand
              ? 9
              : size > 40
              ? 18
              : 10,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Icon(
              icon,
              size: expand || file.folder || size > 40 ? 34 : 21,
              color: tint ? Color.lerp(ink, Colors.white, .45) : ink,
            ),
          ),
          ?image,
        ],
      ),
    );
    return favorite ? _favoriteStar(context, tile, inset: expand) : tile;
  }

  Widget _favoriteStar(
    BuildContext context,
    Widget icon, {
    bool inset = false,
  }) {
    final p = Palette.of(context);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        icon,
        PositionedDirectional(
          top: inset ? 3 : -3,
          start: inset ? 3 : null,
          end: inset ? null : -3,
          child: Tooltip(
            message: tr(context, 'Favori', 'Favorite'),
            child: DecoratedBox(
              decoration: BoxDecoration(color: p.soft, shape: BoxShape.circle),
              child: SizedBox.square(
                dimension: 19,
                child: Center(
                  child: Icon(
                    LucideIcons.star,
                    size: 13,
                    color: p.dark ? Color.lerp(p.accent, p.ink, .38) : p.accent,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The orange folder of the reference app: a rounded body with a tab.
class FolderGlyph extends StatelessWidget {
  const FolderGlyph({super.key, required this.width, required this.color});
  final double width;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size(width, width * 36 / 44),
    painter: _FolderPainter(color),
  );
}

class _FolderPainter extends CustomPainter {
  _FolderPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.width / 44;
    RRect box(double l, double t, double r, double b, double radius) =>
        RRect.fromLTRBR(
          l * unit,
          t * unit,
          r * unit,
          b * unit,
          Radius.circular(radius * unit),
        );
    final path = Path()
      ..addRRect(box(0, 0, 19, 14, 3.5))
      ..addRRect(box(0, 4, 44, 36, 4));
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_FolderPainter old) => old.color != color;
}

/// A hairline ring drawn over a round profile picture, so a light photo keeps
/// its outline on a light background.
class AvatarRing extends StatelessWidget {
  const AvatarRing({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(
        color: Palette.of(context).ink.withValues(alpha: .16),
        width: .75,
      ),
    ),
    child: child,
  );
}

/// A rounded progress bar filled with the logo's gradient.
class GlowProgress extends StatelessWidget {
  const GlowProgress({super.key, required this.value});
  final double value;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Semantics(
      value: '${(value * 100).round()}%',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: ColoredBox(
          color: p.chip,
          child: SizedBox(
            width: double.infinity,
            height: 5,
            child: FractionallySizedBox(
              alignment: AlignmentDirectional.centerStart,
              widthFactor: value.clamp(0, 1),
              child: DecoratedBox(
                decoration: BoxDecoration(gradient: p.brandGradient),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.radius = 0});
  final Widget child;
  final double radius;
  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Material(
      color: p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.line),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: child,
    );
  }
}

class ListSurface extends StatelessWidget {
  const ListSurface({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Material(
      color: p.surface,
      child: Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.line)),
        ),
        child: child,
      ),
    );
  }
}

class ArcheIconButton extends StatelessWidget {
  const ArcheIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.active = false,
    this.width = 44,
    this.height = 44,
    this.iconSize = 21,
    this.radius = 11,
    this.inset = 0,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool active;
  final double width, height, iconSize, radius, inset;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onPressed,
          hoverColor: p.soft,
          child: AnimatedContainer(
            // Fade in when selected, but drop instantly when deselected so two
            // neighbouring filters are never highlighted at the same time.
            duration: active ? duration : Duration.zero,
            width: width - 2 * inset,
            height: height - 2 * inset,
            margin: EdgeInsets.all(inset),
            decoration: BoxDecoration(
              color: active ? p.soft : Colors.transparent,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: Icon(
              icon,
              size: iconSize,
              color: onPressed == null
                  ? p.muted.withValues(alpha: .45)
                  : active
                  ? p.accent
                  : p.ink,
            ),
          ),
        ),
      ),
    );
  }
}

class ToolGroup extends StatelessWidget {
  const ToolGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: const Offset(4.75, 0),
      child: SizedBox(
        height: 44,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < children.length; index++) ...[
              if (index > 0) const SizedBox(width: 4),
              children[index],
            ],
          ],
        ),
      ),
    );
  }
}

class PageHead extends StatelessWidget {
  const PageHead(this.title, {super.key, this.controls, this.onBack});
  final String title;
  final Widget? controls;

  /// Goes up one folder: shows a small arrow before the title.
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 44,
    child: Row(
      children: [
        if (onBack != null)
          Tooltip(
            message: tr(context, 'Dossier parent', 'Parent folder'),
            child: InkResponse(
              onTap: onBack,
              radius: 22,
              child: SizedBox(
                width: 32,
                height: 44,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Icon(
                    Directionality.of(context) == TextDirection.ltr
                        ? LucideIcons.arrowLeft
                        : LucideIcons.arrowRight,
                    size: 21,
                    color: Palette.of(context).muted,
                  ),
                ),
              ),
            ),
          ),
        Expanded(
          child: Padding(
            // Optical alignment: the "F" stem lines up with the "A" of the
            // ARCHE wordmark and the README title below.
            padding: const EdgeInsets.only(left: 1),
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 22,
                height: 1.15,
                fontWeight: FontWeight.w800,
                letterSpacing: -1.1,
              ),
            ),
          ),
        ),
        if (controls != null) ...[
          const SizedBox(width: 8),
          Transform.translate(offset: const Offset(0, 1), child: controls!),
        ],
      ],
    ),
  );
}

class ChipStrip extends StatelessWidget {
  const ChipStrip(
    this.labels,
    this.selected,
    this.onSelect, {
    super.key,
    this.compact = false,
  });
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.widthOf(context) <= 390;
    final gap = compact ? (narrow ? 4.0 : 5.0) : 8.0;
    final horizontal = compact ? (narrow ? 6.0 : 8.0) : 14.0;
    final fontSize = compact ? (narrow ? 10.5 : 11.0) : 12.0;
    return SizedBox(
      height: compact ? 44 : 48,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.zero,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var index = 0; index < labels.length; index++) ...[
              if (index > 0) SizedBox(width: gap),
              _chip(context, index, horizontal, fontSize),
            ],
          ],
        ),
      ),
    );
  }

  Widget _chip(
    BuildContext context,
    int index,
    double horizontal,
    double fontSize,
  ) {
    final p = Palette.of(context);
    final active = selected == index;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    return Semantics(
      selected: active,
      button: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => onSelect(index),
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: 44,
            child: Center(
              child: AnimatedContainer(
                duration: duration,
                height: compact ? 34 : 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active ? p.soft : p.surface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: active ? p.accent.withValues(alpha: .45) : p.line,
                  ),
                ),
                padding: EdgeInsets.symmetric(horizontal: horizontal),
                child: AnimatedDefaultTextStyle(
                  duration: duration,
                  style: TextStyle(
                    fontFamily: appFont,
                    fontSize: fontSize,
                    fontWeight: FontWeight.w600,
                    color: active ? p.accent : p.ink,
                  ),
                  child: Text(labels[index]),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class PageFilters extends StatelessWidget {
  const PageFilters({
    super.key,
    required this.title,
    required this.options,
    required this.selected,
    required this.onSelect,
  });

  final String title;
  final List<(IconData, String)> options;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final compact =
        (options.length > 3 && MediaQuery.widthOf(context) <= 360) ||
        MediaQuery.textScalerOf(context).scale(28) > 32;
    if (compact) {
      final (icon, label) = options[selected];
      return ToolGroup(
        children: [
          Builder(
            builder: (anchor) => ArcheIconButton(
              icon: selected == 0 ? LucideIcons.listFilter : icon,
              tooltip: '$title · $label',
              active: selected != 0,
              iconSize: 16,
              inset: 5,
              onPressed: () async {
                final filter = await anchoredActions(anchor, [
                  for (var index = 0; index < options.length; index++)
                    SheetAction(
                      index,
                      index == selected ? LucideIcons.check : options[index].$1,
                      options[index].$2,
                    ),
                ]);
                if (filter != null && anchor.mounted) onSelect(filter);
              },
            ),
          ),
        ],
      );
    }

    return ToolGroup(
      children: [
        for (var index = 0; index < options.length; index++)
          Semantics(
            selected: selected == index,
            child: ArcheIconButton(
              icon: options[index].$1,
              tooltip: options[index].$2,
              active: selected == index,
              iconSize: 16,
              inset: 5,
              onPressed: () => onSelect(index),
            ),
          ),
      ],
    );
  }
}

class SelectionCheck extends StatelessWidget {
  const SelectionCheck(this.selected, {super.key});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 160),
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        color: selected ? p.accent : Colors.transparent,
        border: selected ? null : Border.all(color: p.muted),
        shape: BoxShape.circle,
      ),
      child: selected
          ? Icon(LucideIcons.check, size: 15, color: p.onAccent)
          : null,
    );
  }
}

/// The round radio mark of the reference app: a ring, filled with an accent
/// dot when chosen.
class ArcheRadio extends StatelessWidget {
  const ArcheRadio(this.selected, {super.key});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? p.accent : const Color(0xff8d8b99),
          width: 2,
        ),
      ),
      child: selected
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: p.accent,
                shape: BoxShape.circle,
              ),
              child: const SizedBox.square(dimension: 12),
            )
          : null,
    );
  }
}

/// A short list of choices in a centred dialog, with radio marks and a Cancel
/// button. Returns the chosen key, or null.
Future<String?> choiceDialog(
  BuildContext context,
  String title,
  Map<String, String> options,
  String selected,
) {
  final p = Palette.of(context);
  return showDialog<String>(
    context: context,
    builder: (context) => Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
              child: Text(
                title,
                style: Theme.of(context).dialogTheme.titleTextStyle,
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final option in options.entries)
                      InkWell(
                        onTap: () => Navigator.pop(context, option.key),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              ArcheRadio(option.key == selected),
                              const SizedBox(width: 20),
                              Expanded(
                                child: Text(
                                  option.value,
                                  style: const TextStyle(fontSize: 16),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    tr(context, 'Annuler', 'Cancel'),
                    style: TextStyle(
                      color: p.accent,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A full-screen choice with an icon per option and a radio mark on the right.
/// Choosing closes the page and returns the key.
class ChoicePage extends StatelessWidget {
  const ChoicePage({
    super.key,
    required this.title,
    required this.options,
    required this.icons,
    required this.selected,
  });
  final String title;
  final Map<String, String> options;
  final Map<String, IconData> icons;
  final String selected;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title, maxLines: 1)),
    body: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: 8),
          children: [
            for (final option in options.entries)
              ListTile(
                minTileHeight: 58,
                leading: Icon(icons[option.key], size: 22),
                title: Text(option.value),
                trailing: ArcheRadio(option.key == selected),
                onTap: () => Navigator.pop(context, option.key),
              ),
          ],
        ),
      ),
    ),
  );
}

class ArcheSwitch extends StatelessWidget {
  const ArcheSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    return Semantics(
      toggled: value,
      button: true,
      child: InkWell(
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(20),
        child: AnimatedContainer(
          duration: duration,
          width: 52,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(
            color: value ? p.accent : Colors.transparent,
            border: Border.all(
              color: value ? p.accent : const Color(0xff8d8b99),
              width: 2,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: AnimatedAlign(
            duration: duration,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: AnimatedContainer(
              duration: duration,
              width: value ? 22 : 16,
              height: value ? 22 : 16,
              decoration: BoxDecoration(
                color: value ? Colors.white : const Color(0xff8d8b99),
                shape: BoxShape.circle,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class SheetAction<T> {
  const SheetAction(
    this.value,
    this.icon,
    this.label, {
    this.danger = false,
    this.detail,
  });
  final T value;
  final IconData icon;
  final String label;
  final bool danger;
  final String? detail;
}

Future<T?> archeSheet<T>(
  BuildContext context,
  String title,
  Widget Function(BuildContext) body, {
  Widget? header,
}) {
  final p = Palette.of(context);
  // Flutter removes the top padding inside a sheet that ignores the safe area,
  // so the status bar height is read here.
  final statusBar = MediaQuery.viewPaddingOf(context).top;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: false,
    // The surface (color, rounded top) is drawn by _SheetFrame, which squares
    // the corners once the sheet fills the screen.
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x99000000),
    elevation: 0,
    builder: (context) => _SheetFrame(
      surface: p.surface,
      line: p.line,
      statusBar: statusBar,
      header:
          header ??
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 0),
            child: SizedBox(
              height: 68,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
      child: body(context),
    ),
  );
}

/// The sheet grows with its content up to the full screen height, and only then
/// scrolls. The title stays outside the scrolling part, above a full-width
/// rule. Once the sheet reaches the top of the screen it sits below the status
/// bar and its corners are squared.
class _SheetFrame extends StatefulWidget {
  const _SheetFrame({
    required this.surface,
    required this.line,
    required this.statusBar,
    required this.header,
    required this.child,
  });
  final Color surface, line;
  final double statusBar;
  final Widget header, child;
  @override
  State<_SheetFrame> createState() => _SheetFrameState();
}

class _SheetFrameState extends State<_SheetFrame> {
  static const _head = 69.0, _bottom = 8.0;
  final _content = GlobalKey();
  bool _full = false;

  void _measure() {
    if (!mounted) return;
    final box = _content.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final media = MediaQuery.of(context);
    final total =
        box.size.height +
        _bottom +
        _head +
        media.viewPadding.bottom +
        widget.statusBar;
    final full = total >= media.size.height;
    if (full != _full) setState(() => _full = full);
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final inner = SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_full) SizedBox(height: widget.statusBar),
          widget.header,
          Divider(height: 1, thickness: 1, color: widget.line),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, _bottom),
              child: KeyedSubtree(key: _content, child: widget.child),
            ),
          ),
        ],
      ),
    );
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _full ? 0 : 32),
      duration: const Duration(milliseconds: 150),
      builder: (context, radius, child) => GlassSurface(
        borderRadius: BorderRadius.vertical(top: Radius.circular(radius)),
        tint: widget.surface.withValues(
          alpha: Theme.of(context).brightness == Brightness.dark ? .72 : .9,
        ),
        blur: 14,
        shadow: false,
        child: child!,
      ),
      child: inner,
    );
  }
}

class ActionRow extends StatelessWidget {
  const ActionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.detail,
    this.danger = false,
    this.trailing,
  });
  final IconData icon;
  final String label;
  final String? detail;
  final VoidCallback onTap;
  final bool danger;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    // The reference app keeps every action in the text color, destructive
    // ones included.
    final color = p.ink;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(minHeight: 57),
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            crossAxisAlignment: detail == null
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: detail == null ? 0 : 1),
                child: Icon(icon, size: 24, color: color),
              ),
              const SizedBox(width: 23),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: TextStyle(color: color, fontSize: 16)),
                    if (detail != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          detail!,
                          style: TextStyle(color: p.muted, fontSize: 12.5),
                        ),
                      ),
                  ],
                ),
              ),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// Thin rule between the groups of a long action sheet.
class SheetDivider extends StatelessWidget {
  const SheetDivider({super.key});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Divider(height: 1, thickness: 1, color: Palette.of(context).line),
  );
}

ButtonStyle sheetPrimaryStyle(BuildContext context) {
  final p = Palette.of(context);
  return FilledButton.styleFrom(
    backgroundColor: p.accent,
    foregroundColor: p.onAccent,
    minimumSize: const Size.fromHeight(45),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
    shape: const StadiumBorder(),
    textStyle: TextStyle(fontFamily: appFont, fontWeight: FontWeight.w500),
  );
}

ButtonStyle sheetSecondaryStyle(BuildContext context) {
  final p = Palette.of(context);
  return OutlinedButton.styleFrom(
    foregroundColor: p.ink,
    side: BorderSide(color: p.line),
    minimumSize: const Size.fromHeight(44),
    padding: const EdgeInsets.all(12),
    shape: const StadiumBorder(),
  );
}

Future<T?> actionSheet<T>(
  BuildContext context,
  String title,
  List<SheetAction<T>> actions,
) => archeSheet<T>(
  context,
  title,
  (context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final action in actions)
        ActionRow(
          icon: action.icon,
          label: action.label,
          detail: action.detail,
          danger: action.danger,
          onTap: () => Navigator.pop(context, action.value),
        ),
    ],
  ),
);

Future<String?> askText(
  BuildContext context,
  String title, {
  String initial = '',
  int? selectionEnd,
  String? label,
  String? submitLabel,
  bool obscure = false,
  bool allowEmpty = false,
  bool popup = false,
  Future<void> Function(String)? save,
  String Function(Object)? errorText,
  String? Function(String)? validate,
}) async {
  final controller = TextEditingController(text: initial);
  if (selectionEnd != null) {
    controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: selectionEnd,
    );
  }
  final form = GlobalKey<FormState>();
  final result = popup
      ? await showDialog<String>(
          context: context,
          barrierDismissible: save == null,
          builder: (context) {
            var saving = false;
            String? failure;
            return StatefulBuilder(
              builder: (context, update) {
                Future<void> submit() async {
                  if (saving || !form.currentState!.validate()) return;
                  final value = controller.text.trim();
                  if (save == null) {
                    Navigator.pop(context, value);
                    return;
                  }
                  update(() {
                    saving = true;
                    failure = null;
                  });
                  try {
                    await save(value);
                    if (context.mounted) Navigator.pop(context, value);
                  } catch (error) {
                    if (context.mounted) {
                      update(() {
                        saving = false;
                        failure =
                            errorText?.call(error) ??
                            tr(
                              context,
                              'L’opération a échoué.',
                              'The operation failed.',
                            );
                      });
                    }
                  }
                }

                return PopScope(
                  canPop: !saving,
                  child: AlertDialog(
                    title: Text(title),
                    content: Form(
                      key: form,
                      child: TextFormField(
                        controller: controller,
                        autofocus: true,
                        readOnly: saving,
                        obscureText: obscure,
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          labelText: label ?? title,
                          errorText: failure,
                        ),
                        validator: (value) =>
                            validate?.call(value?.trim() ?? '') ??
                            (!allowEmpty && (value?.trim().isEmpty ?? true)
                                ? tr(context, 'Champ requis', 'Required')
                                : null),
                        onChanged: (_) {
                          if (failure != null) update(() => failure = null);
                        },
                        onFieldSubmitted: (_) => submit(),
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: saving ? null : () => Navigator.pop(context),
                        child: Text(tr(context, 'Annuler', 'Cancel')),
                      ),
                      if (saving)
                        const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      else
                        TextButton(
                          onPressed: submit,
                          child: Text(
                            submitLabel ?? tr(context, 'Valider', 'Confirm'),
                          ),
                        ),
                    ],
                  ),
                );
              },
            );
          },
        )
      : await archeSheet<String>(context, title, (context) {
          void submit() {
            if (form.currentState!.validate()) {
              Navigator.pop(context, controller.text.trim());
            }
          }

          return Form(
            key: form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  label ?? title,
                  style: TextStyle(
                    color: Palette.of(context).muted,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 6),
                TextFormField(
                  controller: controller,
                  autofocus: true,
                  obscureText: obscure,
                  validator: (value) =>
                      validate?.call(value?.trim() ?? '') ??
                      (!allowEmpty && (value?.trim().isEmpty ?? true)
                          ? tr(context, 'Champ requis', 'Required')
                          : null),
                  onFieldSubmitted: (_) => submit(),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  style: sheetPrimaryStyle(context),
                  onPressed: submit,
                  child: Text(submitLabel ?? tr(context, 'Valider', 'Confirm')),
                ),
              ],
            ),
          );
        });
  // Keep the controller alive until the reverse sheet transition completes.
  Future<void>.delayed(const Duration(seconds: 1), controller.dispose);
  return result;
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String description, {
  String? confirmLabel,
}) async =>
    await archeSheet<bool>(
      context,
      title,
      (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(description),
          const SizedBox(height: 12),
          FilledButton(
            style: sheetPrimaryStyle(context),
            onPressed: () => Navigator.pop(context, true),
            child: Text(confirmLabel ?? tr(context, 'Confirmer', 'Confirm')),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: sheetSecondaryStyle(context),
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr(context, 'Annuler', 'Cancel')),
          ),
        ],
      ),
    ) ??
    false;

class EmptyNotice extends StatelessWidget {
  const EmptyNotice(this.message, {super.key, this.icon, this.action});
  final String message;
  final IconData? icon;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 35, horizontal: 20),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 21, color: Palette.of(context).muted),
            const SizedBox(height: 14),
          ],
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(color: Palette.of(context).muted),
          ),
          if (action != null) ...[const SizedBox(height: 12), action!],
        ],
      ),
    ),
  );
}
