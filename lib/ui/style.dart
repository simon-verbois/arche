import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../cloud/opencloud.dart';

String tr(BuildContext context, String fr, String en) =>
    Localizations.localeOf(context).languageCode == 'fr' ? fr : en;

class Palette {
  const Palette(this.dark);
  final bool dark;
  static Palette of(BuildContext context) =>
      Palette(Theme.of(context).brightness == Brightness.dark);
  Color get bg => dark ? const Color(0xff161e1c) : const Color(0xfff7f8fa);
  Color get surface => dark ? const Color(0xff202b27) : Colors.white;
  Color get ink => dark ? const Color(0xffeef5f0) : const Color(0xff17231f);
  Color get muted => dark ? const Color(0xffa4b2aa) : const Color(0xff5d6b66);
  Color get line => dark ? const Color(0xff35443d) : const Color(0xffe4e9e6);
  Color get accent => dark ? const Color(0xff9ee1bb) : const Color(0xff17694f);
  Color get onAccent => dark ? const Color(0xff17231f) : Colors.white;
  Color get soft => dark ? const Color(0xff314e3e) : const Color(0xffe1f1e8);
  Color get danger => dark ? const Color(0xffffa2a2) : const Color(0xffa33333);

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
      fontFamily: 'Inter',
      scaffoldBackgroundColor: bg,
      dividerColor: line,
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: ink,
        surfaceTintColor: Colors.transparent,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: line,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: bg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: line),
        ),
      ),
    );
  }
}

class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 26});
  final double size;
  @override
  Widget build(BuildContext context) => Text.rich(
    const TextSpan(
      children: [
        TextSpan(text: 'folira'),
        TextSpan(
          text: '.',
          style: TextStyle(color: Color(0xff6b5cff)),
        ),
      ],
    ),
    semanticsLabel: 'Folira',
    style: TextStyle(
      fontSize: size,
      height: 1.05,
      fontWeight: FontWeight.w800,
      letterSpacing: -size * .055,
      color: Palette.of(context).ink,
    ),
  );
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
  final f = Localizations.localeOf(context).languageCode == 'fr';
  final value = size.toStringAsFixed(unit == 0 || size >= 10 ? 0 : 1);
  return '${f ? value.replaceAll('.', ',') : value} ${f ? labels[unit] : english[unit]}';
}

String dateLabel(BuildContext context, DateTime date) =>
    MaterialLocalizations.of(context).formatShortDate(date.toLocal());

String fileMeta(BuildContext context, CloudFile file) => [
  if (file.folder && file.count != null)
    amount(context, file.count!, 'élément', 'item'),
  if (!file.folder && file.size != null) units(context, file.size!),
  if (file.modified != null) dateLabel(context, file.modified!),
].join(' · ');

String amount(BuildContext context, int count, String fr, String en) =>
    '$count ${tr(context, fr, en)}${count > 1 ? 's' : ''}';

class TypeIcon extends StatelessWidget {
  const TypeIcon(this.file, {super.key, this.image, this.expand = false});
  final CloudFile file;
  final Widget? image;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    final type = file.contentType;
    final (icon, bg, ink) = switch ((file.folder, file.extension)) {
      (true, _) => (LucideIcons.folder, p.soft, p.accent),
      (_, 'pdf') => (
        LucideIcons.fileText,
        const Color(0xfffae4e2),
        const Color(0xffa34240),
      ),
      (_, 'md' || 'markdown') => (
        LucideIcons.fileText,
        const Color(0xffe9e6f4),
        const Color(0xff69558f),
      ),
      (_, 'zip' || '7z' || 'tar' || 'gz') => (
        LucideIcons.archive,
        const Color(0xfff5ebd7),
        const Color(0xff806018),
      ),
      _ when type.startsWith('image/') => (
        LucideIcons.image,
        const Color(0xffe3e9fa),
        const Color(0xff495d9f),
      ),
      _ when type.startsWith('video/') => (
        LucideIcons.video,
        const Color(0xfff5e3ef),
        const Color(0xff934674),
      ),
      _ when type.startsWith('audio/') => (
        LucideIcons.music,
        const Color(0xfff5e3ef),
        const Color(0xff934674),
      ),
      _ => (
        LucideIcons.fileText,
        const Color(0xffe5eefa),
        const Color(0xff366895),
      ),
    };
    return Container(
      width: expand ? double.infinity : 40,
      height: expand ? 68 : 40,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Icon(icon, size: expand ? 26 : 20, color: ink),
          ),
          ?image,
        ],
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Material(
      color: p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: p.line),
        borderRadius: BorderRadius.circular(15),
      ),
      child: child,
    );
  }
}

class ChipStrip extends StatelessWidget {
  const ChipStrip(this.labels, this.selected, this.onSelect, {super.key});
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return SizedBox(
      height: 48,
      child: ListView.separated(
        padding: EdgeInsets.zero,
        scrollDirection: Axis.horizontal,
        itemCount: labels.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final active = selected == index;
          return Semantics(
            selected: active,
            button: true,
            child: InkWell(
              onTap: () => onSelect(index),
              borderRadius: BorderRadius.circular(24),
              child: Center(
                child: AnimatedContainer(
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  decoration: BoxDecoration(
                    color: active ? p.soft : p.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: active ? p.soft : p.line),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 8,
                  ),
                  child: Text(
                    labels[index],
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: active ? p.accent : p.ink,
                    ),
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

Future<T?> actionSheet<T>(
  BuildContext context,
  String title,
  List<SheetAction<T>> actions,
) => showModalBottomSheet<T>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .76,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 8, 8),
            child: Text(
              title,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
          ),
          for (final action in actions)
            ListTile(
              leading: Icon(
                action.icon,
                size: 20,
                color: action.danger ? Palette.of(context).danger : null,
              ),
              title: Text(
                action.label,
                style: TextStyle(
                  color: action.danger ? Palette.of(context).danger : null,
                ),
              ),
              subtitle: action.detail == null ? null : Text(action.detail!),
              onTap: () => Navigator.pop(context, action.value),
            ),
        ],
      ),
    ),
  ),
);

Future<String?> askText(
  BuildContext context,
  String title, {
  String initial = '',
  String? label,
  bool obscure = false,
  bool allowEmpty = false,
  String? Function(String)? validate,
}) async {
  final controller = TextEditingController(text: initial);
  final form = GlobalKey<FormState>();
  final result = await showDialog<String>(
    context: context,
    builder: (context) {
      void submit() {
        if (form.currentState!.validate()) {
          Navigator.pop(context, controller.text.trim());
        }
      }

      return AlertDialog(
        title: Text(title),
        content: Form(
          key: form,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            obscureText: obscure,
            decoration: InputDecoration(labelText: label ?? title),
            validator: (value) =>
                validate?.call(value?.trim() ?? '') ??
                (!allowEmpty && (value?.trim().isEmpty ?? true)
                    ? tr(context, 'Champ requis', 'Required')
                    : null),
            onFieldSubmitted: (_) => submit(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr(context, 'Annuler', 'Cancel')),
          ),
          FilledButton(
            onPressed: submit,
            child: Text(tr(context, 'Valider', 'Confirm')),
          ),
        ],
      );
    },
  );
  // The dialog keeps its children alive during the reverse transition.
  Future<void>.delayed(const Duration(seconds: 1), controller.dispose);
  return result;
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String description,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr(context, 'Annuler', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr(context, 'Confirmer', 'Confirm')),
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
    padding: const EdgeInsets.symmetric(vertical: 38, horizontal: 20),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 29, color: Palette.of(context).muted),
            const SizedBox(height: 12),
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
