import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../cloud/collab.dart';
import '../cloud/opencloud.dart';
import 'illustrations.dart';
import 'style.dart';
import 'toast.dart';

/// The tags a user can type: not empty and without the comma that separates
/// them on the server.
String? tagProblem(BuildContext context, String tag) {
  if (tag.trim().isEmpty) return null;
  if (tag.contains(',') || tag.contains('"')) {
    return tr(
      context,
      'Une étiquette ne peut pas contenir de virgule ni de guillemet.',
      'A tag cannot contain a comma or a quote.',
    );
  }
  return null;
}

/// Opens the tags of [file] in a sheet. Every change is sent at once; the
/// resulting tags are returned when the sheet closes.
Future<List<String>> editTags(
  BuildContext context,
  OpenCloud cloud,
  CloudFile file, {
  required String Function(Object) errorText,
  required bool canEdit,
}) async {
  final tags = ValueNotifier<List<String>>([...file.tags]);
  await archeSheet<void>(
    context,
    tr(context, 'Étiquettes', 'Tags'),
    (sheet) => _TagsEditor(
      cloud: cloud,
      file: file,
      tags: tags,
      errorText: errorText,
      canEdit: canEdit,
    ),
  );
  final result = tags.value;
  tags.dispose();
  return result;
}

class _TagsEditor extends StatefulWidget {
  const _TagsEditor({
    required this.cloud,
    required this.file,
    required this.tags,
    required this.errorText,
    required this.canEdit,
  });
  final OpenCloud cloud;
  final CloudFile file;
  final ValueNotifier<List<String>> tags;
  final String Function(Object) errorText;
  final bool canEdit;

  @override
  State<_TagsEditor> createState() => _TagsEditorState();
}

class _TagsEditorState extends State<_TagsEditor> {
  final _input = TextEditingController();
  late final Future<List<String>> _known = widget.cloud.allTags().catchError(
    (Object _) => <String>[],
  );
  bool _busy = false;

  List<String> get _tags => widget.tags.value;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _change(String tag, {required bool add}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (add) {
        await widget.cloud.assignTags(widget.file, [tag]);
        if (!_tags.contains(tag)) widget.tags.value = [..._tags, tag];
        _input.clear();
      } else {
        await widget.cloud.unassignTags(widget.file, [tag]);
        widget.tags.value = [
          for (final current in _tags)
            if (current != tag) current,
        ];
      }
    } catch (error) {
      if (mounted) showToast(widget.errorText(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit() async {
    final tag = _input.text.trim();
    if (tag.isEmpty || tagProblem(context, tag) != null) return;
    await _change(tag, add: true);
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    String t(String fr, String en) => tr(context, fr, en);
    final typed = _input.text.trim();
    final problem = tagProblem(context, typed);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        const SizedBox(height: 14),
        if (_tags.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              t('Aucune étiquette.', 'No tags.'),
              style: TextStyle(color: p.muted),
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final tag in _tags)
                InputChip(
                  label: Text(tag),
                  onDeleted: widget.canEdit && !_busy
                      ? () => _change(tag, add: false)
                      : null,
                  deleteButtonTooltipMessage: t('Retirer', 'Remove'),
                ),
            ],
          ),
        if (widget.canEdit) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _input,
            enabled: !_busy,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(
              hintText: t('Ajouter une étiquette', 'Add a tag'),
              errorText: problem,
              suffixIcon: IconButton(
                tooltip: t('Ajouter', 'Add'),
                icon: const Icon(LucideIcons.plus),
                onPressed: typed.isEmpty || problem != null || _busy
                    ? null
                    : _submit,
              ),
            ),
          ),
          FutureBuilder(
            future: _known,
            builder: (context, snapshot) {
              final fold = typed.toLowerCase();
              final suggestions = [
                for (final tag in snapshot.data ?? const <String>[])
                  if (!_tags.contains(tag) &&
                      (fold.isEmpty || tag.toLowerCase().contains(fold)))
                    tag,
              ].take(12).toList();
              if (suggestions.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t('Étiquettes existantes', 'Existing tags'),
                      style: TextStyle(color: p.muted, fontSize: 12.5),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final tag in suggestions)
                          ActionChip(
                            label: Text(tag),
                            onPressed: _busy
                                ? null
                                : () => _change(tag, add: true),
                          ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}

/// What happened to a file or folder: who shared it, changed it, restored it…
class ActivityPage extends StatefulWidget {
  const ActivityPage({
    super.key,
    required this.cloud,
    required this.file,
    required this.errorText,
  });
  final OpenCloud cloud;
  final CloudFile file;
  final String Function(Object) errorText;

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  late Future<List<Activity>> _activities = widget.cloud.activities(
    widget.file,
  );

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(tr(context, 'Activité', 'Activity'))),
      body: FutureBuilder(
        future: _activities,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return EmptyNotice(
              widget.errorText(snapshot.error!),
              action: TextButton(
                onPressed: () => setState(
                  () => _activities = widget.cloud.activities(widget.file),
                ),
                child: Text(tr(context, 'Réessayer', 'Retry')),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final items = snapshot.data!;
          if (items.isEmpty) {
            return EmptyNotice(
              tr(context, 'Aucune activité.', 'No activity.'),
              icon: LucideIcons.activity,
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 8),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              final user = item.user;
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: p.surface,
                  foregroundColor: p.accent,
                  child: user == null
                      ? const Icon(LucideIcons.activity, size: 20)
                      : Text(user.characters.first.toUpperCase()),
                ),
                title: Text(item.textFor(tr(context, 'Quelqu’un', 'Someone'))),
                subtitle: item.time == null
                    ? null
                    : Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          relativeDateLabel(context, item.time!),
                          style: TextStyle(color: p.muted, fontSize: 12.5),
                        ),
                      ),
              );
            },
          );
        },
      ),
    );
  }
}

/// The server's notifications (new shares, access changes…).
class NotificationsPage extends StatefulWidget {
  const NotificationsPage({
    super.key,
    required this.cloud,
    required this.errorText,
    this.onCount,
  });
  final OpenCloud cloud;
  final String Function(Object) errorText;

  /// Called with how many notifications are left once they are read.
  final ValueChanged<int>? onCount;

  @override
  State<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<NotificationsPage> {
  late Future<List<AppNotification>> _items = _load();
  final _gone = <String>{};
  final _busy = <String>{};

  Future<List<AppNotification>> _load() async {
    final items = await widget.cloud.notifications();
    widget.onCount?.call(items.length);
    return items;
  }

  Future<void> _dismiss(List<AppNotification> items, List<String> ids) async {
    try {
      await widget.cloud.deleteNotifications(ids);
      if (!mounted) return;
      setState(() => _gone.addAll(ids));
      widget.onCount?.call(
        items.where((item) => !_gone.contains(item.id)).length,
      );
    } catch (error) {
      if (mounted) showToast(widget.errorText(error));
    }
  }

  Future<void> _act(
    List<AppNotification> items,
    AppNotification item,
    NotificationAction action,
  ) async {
    if (_busy.contains(item.id)) return;
    setState(() => _busy.add(item.id));
    try {
      await widget.cloud.runNotificationAction(action);
      await _dismiss(items, [item.id]);
    } catch (error) {
      if (mounted) showToast(widget.errorText(error));
    } finally {
      if (mounted) setState(() => _busy.remove(item.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    String t(String fr, String en) => tr(context, fr, en);
    return FutureBuilder(
      future: _items,
      builder: (context, snapshot) {
        final all = snapshot.data ?? const <AppNotification>[];
        final items = [
          for (final item in all)
            if (!_gone.contains(item.id)) item,
        ];
        return Scaffold(
          appBar: AppBar(
            title: Text(t('Notifications', 'Notifications')),
            actions: [
              if (items.isNotEmpty)
                TextButton(
                  onPressed: () =>
                      _dismiss(all, [for (final item in items) item.id]),
                  child: Text(t('Tout effacer', 'Clear all')),
                ),
            ],
          ),
          body: Builder(
            builder: (context) {
              if (snapshot.hasError) {
                return EmptyNotice(
                  widget.errorText(snapshot.error!),
                  action: TextButton(
                    onPressed: () => setState(() => _items = _load()),
                    child: Text(t('Réessayer', 'Retry')),
                  ),
                );
              }
              if (!snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              if (items.isEmpty) {
                return IllustratedEmpty(
                  illustration: Illustration.sharedWithMe,
                  title: t('Aucune notification.', 'No notifications.'),
                  message: t(
                    'Les nouveaux partages et les changements d’accès apparaîtront ici.',
                    'New shares and access changes will appear here.',
                  ),
                );
              }
              return RefreshIndicator(
                onRefresh: () async {
                  final next = _load();
                  setState(() {
                    _items = next;
                    _gone.clear();
                  });
                  await next.catchError((Object _) => <AppNotification>[]);
                },
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => Divider(height: 1, color: p.line),
                  itemBuilder: (context, index) {
                    final item = items[index];
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (item.subject.isNotEmpty)
                                  Text(
                                    item.subject,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                if (item.message.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(item.message),
                                  ),
                                if (item.time != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      relativeDateLabel(context, item.time!),
                                      style: TextStyle(
                                        color: p.muted,
                                        fontSize: 12.5,
                                      ),
                                    ),
                                  ),
                                if (item.actions.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 8),
                                    child: Wrap(
                                      spacing: 8,
                                      children: [
                                        for (final action in item.actions)
                                          action.primary
                                              ? FilledButton(
                                                  onPressed:
                                                      _busy.contains(item.id)
                                                      ? null
                                                      : () => _act(
                                                          all,
                                                          item,
                                                          action,
                                                        ),
                                                  child: Text(action.label),
                                                )
                                              : OutlinedButton(
                                                  onPressed:
                                                      _busy.contains(item.id)
                                                      ? null
                                                      : () => _act(
                                                          all,
                                                          item,
                                                          action,
                                                        ),
                                                  child: Text(action.label),
                                                ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: t('Marquer comme lu', 'Mark as read'),
                            icon: const Icon(LucideIcons.x, size: 20),
                            onPressed: () => _dismiss(all, [item.id]),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              );
            },
          ),
        );
      },
    );
  }
}
