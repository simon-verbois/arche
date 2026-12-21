import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:share_plus/share_plus.dart';

import '../cloud/collab.dart';
import '../cloud/opencloud.dart';
import '../cloud/session.dart';
import 'illustrations.dart';
import 'style.dart';
import 'toast.dart';

List<Json> jsonList(Object? value) =>
    (value as List? ?? []).whereType<Json>().toList();
Json asJson(Object? value) => value is Json ? value : const {};
String? shareUrl(Json permission) =>
    asJson(permission['link'])['webUrl'] as String?;
String permissionName(BuildContext context, Json permission) {
  final link = asJson(permission['link']);
  if (link.isNotEmpty) {
    return link['@libre.graph.displayName'] as String? ??
        tr(context, 'Lien de partage', 'Sharing link');
  }
  final target = asJson(permission['grantedToV2']);
  for (final type in ['user', 'group']) {
    final identity = asJson(target[type]);
    if (identity.isNotEmpty) {
      return (identity['displayName'] ?? identity['id'] ?? '').toString();
    }
  }
  return (permission['id'] ?? '').toString();
}

class SharesPanel extends StatefulWidget {
  const SharesPanel({
    super.key,
    required this.cloud,
    required this.open,
    required this.errorText,
    required this.filter,
    required this.showHidden,
    this.guests = false,
    this.refresh,
  });
  final OpenCloud cloud;
  final Future<void> Function(CloudFile) open;
  final String Function(Object) errorText;
  final int filter;
  final bool showHidden, guests;

  /// Notifies when the server says a share changed, so the list reloads.
  final Listenable? refresh;

  @override
  State<SharesPanel> createState() => _SharesPanelState();
}

class _SharesPanelState extends State<SharesPanel> {
  late Future<List<(Json, CloudFile, bool)>> shares = _load();
  // Shares marked as a favorite on this phone, until the next reload.
  final _followed = <String, bool>{};

  @override
  void initState() {
    super.initState();
    widget.refresh?.addListener(_reload);
  }

  @override
  void didUpdateWidget(SharesPanel old) {
    super.didUpdateWidget(old);
    if (old.refresh != widget.refresh) {
      old.refresh?.removeListener(_reload);
      widget.refresh?.addListener(_reload);
    }
  }

  @override
  void dispose() {
    widget.refresh?.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    final next = _load();
    setState(() {
      shares = next;
    });
  }

  bool _isHidden(Json item) =>
      item['@UI.Hidden'] == true || item['@UI.hidden'] == true;

  bool _isFollowed(Json item) =>
      _followed[item['id']] ?? item['@libre.graph.me.following'] == true;

  String _drive(Json item) =>
      asJson(item['parentReference'])['driveId']?.toString() ?? '';

  /// The id to use for the share's own entry: the mount point for a received
  /// share, the item itself otherwise.
  String _entryId(Json item) => (item['id'] ?? '').toString();

  Future<List<(Json, CloudFile, bool)>> _load() async {
    Future<List<(Json, CloudFile, bool)>> request(
      String route,
      bool received,
    ) async {
      final result = await widget.cloud.graph(
        'GET',
        '/me/drive/$route',
        beta: true,
      );
      return [
        for (final item in jsonList(result['value']))
          if (_file(item, received) case final file?) (item, file, received),
      ];
    }

    return (await Future.wait([
      request('sharedWithMe', true),
      request('sharedByMe', false),
    ])).expand((items) => items).toList();
  }

  List<Json> _permissions(Json item) => jsonList(item['permissions']);
  CloudFile? _file(Json item, bool received) {
    final remote = asJson(item['remoteItem']);
    final graph = remote.isNotEmpty ? remote : item;
    final id = graph['id'] as String?;
    final webDav = (item['webDavUrl'] ?? graph['webDavUrl']) as String?;
    final mount = item['id'] as String?;
    final reference = received && mount != null && mount.contains('!')
        ? mount
        : id;
    if (reference == null || reference.isEmpty) return null;
    final uri = webDav == null
        ? widget.cloud.url('/dav/spaces/${Uri.encodeComponent(reference)}')
        : Uri.tryParse(webDav);
    if (uri == null || !widget.cloud.trusted(uri)) return null;
    return CloudFile(
      uri: uri,
      id: id ?? reference,
      name: (item['name'] ?? graph['name'] ?? '').toString(),
      folder: graph['folder'] != null,
      size: (graph['size'] as num?)?.toInt(),
      modified: DateTime.tryParse(
        graph['lastModifiedDateTime'] as String? ?? '',
      ),
      mime: asJson(graph['file'])['mimeType'] as String?,
      shared: true,
    );
  }

  Future<void> _openShare(
    BuildContext anchor,
    Json item,
    CloudFile file,
    bool received,
  ) async {
    final action = await anchoredActions(anchor, [
      SheetAction(
        'open',
        LucideIcons.externalLink,
        tr(context, 'Ouvrir', 'Open'),
      ),
      if (!received)
        SheetAction(
          'access',
          LucideIcons.users,
          tr(context, 'Gérer les accès', 'Manage access'),
        ),
      if (received && item['@client.synchronize'] == false)
        SheetAction(
          'accept',
          LucideIcons.check,
          tr(context, 'Accepter le partage', 'Accept share'),
        ),
      if (received && item['@client.synchronize'] != false)
        SheetAction(
          'decline',
          LucideIcons.x,
          tr(context, 'Refuser le partage', 'Decline share'),
        ),
      if (received)
        SheetAction(
          'hide',
          _isHidden(item) ? LucideIcons.eye : LucideIcons.eyeOff,
          _isHidden(item)
              ? tr(context, 'Afficher le partage', 'Show share')
              : tr(context, 'Masquer le partage', 'Hide share'),
        ),
      SheetAction(
        'favorite',
        _isFollowed(item) ? LucideIcons.starOff : LucideIcons.star,
        _isFollowed(item)
            ? tr(context, 'Retirer des favoris', 'Remove from favorites')
            : tr(context, 'Ajouter aux favoris', 'Add to favorites'),
      ),
      for (final permission in _permissions(
        item,
      ).where((p) => shareUrl(p) != null))
        SheetAction(
          shareUrl(permission)!,
          LucideIcons.link,
          permissionName(context, permission),
        ),
    ], besideRow: true);
    if (!mounted || action == null) return;
    try {
      if (action == 'access') {
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => PermissionsPage(
              cloud: widget.cloud,
              path: widget.cloud.itemPath(file),
              title: file.name,
              folder: file.folder,
              canShare: true,
              guests: widget.guests,
              errorText: widget.errorText,
            ),
          ),
        );
        _reload();
      } else if (action == 'hide') {
        await widget.cloud.hideShare(
          _drive(item),
          _entryId(item),
          !_isHidden(item),
        );
        _reload();
      } else if (action == 'decline') {
        await widget.cloud.unmountShare(_drive(item), _entryId(item));
        _reload();
      } else if (action == 'accept') {
        final remote = asJson(item['remoteItem'])['id'] ?? item['id'];
        await widget.cloud.mountShare(
          _drive(item),
          file.name,
          remote.toString(),
        );
        _reload();
      } else if (action == 'favorite') {
        final value = !_isFollowed(item);
        await widget.cloud.follow(file.id, value);
        if (mounted) setState(() => _followed[_entryId(item)] = value);
      } else if (action == 'open') {
        final stat = await widget.cloud.propfind(file.uri, depth: '0');
        await widget.open(stat.firstOrNull ?? file);
      } else {
        await linkActions(context, action);
      }
    } catch (error) {
      if (mounted) _error(context, widget.errorText(error));
    }
  }

  String _detail(Json item, bool received) {
    final permissions = _permissions(item);
    if (permissions.isEmpty) {
      return received
          ? tr(context, 'Reçu', 'Received')
          : tr(context, 'Envoyé', 'Sent');
    }
    return permissions
        .map((permission) {
          final roles = (permission['roles'] as List? ?? [])
              .whereType<String>()
              .join(' · ');
          return [
            permissionName(context, permission),
            if (roles.isNotEmpty) roles,
          ].join(' · ');
        })
        .join(' · ');
  }

  Widget _shareRow(Json item, CloudFile file, bool received) {
    final p = Palette.of(context);
    return Builder(
      builder: (anchor) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
        leading: TypeIcon(file),
        title: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          _detail(item, received),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: p.muted, fontSize: 12),
        ),
        trailing: IconButton(
          tooltip: tr(context, 'Actions du partage', 'Share actions'),
          icon: const Icon(LucideIcons.ellipsisVertical),
          onPressed: () => _openShare(anchor, item, file, received),
        ),
        onTap: () async {
          try {
            final stat = await widget.cloud.propfind(file.uri, depth: '0');
            if (mounted) await widget.open(stat.firstOrNull ?? file);
          } catch (error) {
            if (mounted) _error(context, widget.errorText(error));
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    String t(String fr, String en) => tr(context, fr, en);
    return FutureBuilder(
      future: shares,
      builder: (context, snapshot) {
        if (snapshot.hasError &&
            snapshot.connectionState == ConnectionState.done) {
          return SliverToBoxAdapter(
            child: EmptyNotice(
              widget.errorText(snapshot.error!),
              action: TextButton(
                onPressed: _reload,
                child: Text(t('Réessayer', 'Retry')),
              ),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const SliverToBoxAdapter(
            child: LinearProgressIndicator(minHeight: 2),
          );
        }
        final items = snapshot.data!.where((share) {
          final (item, file, received) = share;
          if (!widget.showHidden && (file.hidden || _isHidden(item))) {
            return false;
          }
          if (widget.filter == 1 && !received ||
              widget.filter == 2 && received ||
              widget.filter == 3 &&
                  (received ||
                      !_permissions(item).any((p) => shareUrl(p) != null))) {
            return false;
          }
          return true;
        }).toList();
        if (items.isEmpty) {
          return SliverFillRemaining(
            hasScrollBody: false,
            child: IllustratedEmpty(
              illustration: widget.filter == 2
                  ? Illustration.sharedByMe
                  : Illustration.sharedWithMe,
              title: t(
                'Rien n’a été partagé pour le moment.',
                'Nothing has been shared yet.',
              ),
              message: widget.filter == 2
                  ? t(
                      'Partagez vos fichiers et dossiers en toute sécurité.',
                      'Share your files and folders securely.',
                    )
                  : t(
                      'Les dossiers et fichiers partagés avec vous s’afficheront ici.',
                      'Folders and files shared with you will appear here.',
                    ),
            ),
          );
        }
        return SliverList.builder(
          itemCount: items.length,
          itemBuilder: (context, index) {
            final (item, file, received) = items[index];
            return _shareRow(item, file, received);
          },
        );
      },
    );
  }
}

void _error(BuildContext context, String message) => showToast(message);

Future<void> linkActions(BuildContext context, String url) async {
  final choice = await actionSheet(
    context,
    tr(context, 'Lien de partage', 'Sharing link'),
    [
      SheetAction(
        'copy',
        LucideIcons.copy,
        tr(context, 'Copier le lien', 'Copy link'),
        detail: url,
      ),
      SheetAction(
        'share',
        LucideIcons.share2,
        tr(context, 'Partager le lien', 'Share link'),
      ),
    ],
  );
  if (choice == 'copy') await Clipboard.setData(ClipboardData(text: url));
  if (choice == 'share') await SharePlus.instance.share(ShareParams(text: url));
}

class PermissionsPage extends StatefulWidget {
  const PermissionsPage({
    super.key,
    required this.cloud,
    required this.path,
    required this.title,
    required this.folder,
    required this.canShare,
    required this.errorText,
    this.isSpace = false,
    this.guests = false,
  });
  final OpenCloud cloud;
  final String path, title;
  // Whether people without an account can be invited by e-mail.
  final bool folder, canShare, isSpace, guests;
  final String Function(Object) errorText;
  @override
  State<PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<PermissionsPage> {
  Json? _data;
  Object? _failure;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  /// Loads the permissions. The list already on screen stays until the new one
  /// arrives, so an action never flashes a full-screen spinner.
  Future<void> _refresh() async {
    try {
      final data = await widget.cloud.graph(
        'GET',
        '${widget.path}/permissions',
        beta: true,
      );
      if (mounted) {
        setState(() {
          _data = data;
          _failure = null;
        });
      }
    } catch (error) {
      if (!mounted) return;
      if (_data == null) {
        setState(() => _failure = error);
      } else {
        _error(context, widget.errorText(error));
      }
    }
  }

  Future<void> _run(Future<void> Function() work) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await work();
    } catch (error) {
      if (mounted) _error(context, widget.errorText(error));
    }
    await _refresh();
    if (mounted) setState(() => busy = false);
  }

  Future<Json?> _chooseRole(Json response, {String? current}) async {
    var roles = jsonList(
      response['@libre.graph.permissions.roles.allowedValues'],
    );
    if (roles.isEmpty) return null;
    return actionSheet(context, tr(context, 'Permissions', 'Permissions'), [
      for (final role in roles)
        SheetAction(
          role,
          current == role['id'] ? LucideIcons.check : LucideIcons.shield,
          role['displayName'] as String? ?? role['id'].toString(),
          detail: role['description'] as String?,
        ),
    ]);
  }

  Future<void> _invite(Json response) async {
    final identity = await Navigator.push<(Json, String)>(
      context,
      MaterialPageRoute(
        builder: (context) => _RecipientPage(
          cloud: widget.cloud,
          errorText: widget.errorText,
          guests: widget.guests && !widget.isSpace,
        ),
      ),
    );
    if (!mounted || identity == null) return;
    final role = await _chooseRole(response);
    if (role == null) return;
    await _run(() async {
      await widget.cloud.graph(
        'POST',
        '${widget.path}/invite',
        beta: true,
        data: {
          'recipients': [
            if (identity.$2 == 'guest')
              {'email': identity.$1['mail']}
            else
              {
                'objectId': identity.$1['id'],
                '@libre.graph.recipient.type': identity.$2,
              },
          ],
          'roles': [role['id']],
        },
      );
    });
  }

  /// Opens the link form (it reports its own errors), then reloads.
  Future<void> _linkForm({Json? permission}) async {
    await editLink(
      context,
      widget.cloud,
      widget.path,
      folder: widget.folder,
      permission: permission,
      errorText: widget.errorText,
    );
    if (mounted) await _refresh();
  }

  Future<void> _edit(
    BuildContext anchor,
    Json permission,
    Json response,
  ) async {
    final endpoint =
        '${widget.path}/permissions/${Uri.encodeComponent(permission['id'].toString())}';
    final url = shareUrl(permission);
    final action = await anchoredActions(anchor, [
      if (url != null)
        SheetAction(
          'link',
          LucideIcons.link,
          tr(context, 'Copier ou partager', 'Copy or share'),
        ),
      if (widget.canShare) ...[
        SheetAction(
          'edit',
          LucideIcons.pencil,
          tr(context, 'Modifier', 'Edit'),
        ),
        SheetAction(
          'delete',
          LucideIcons.trash2,
          tr(context, 'Révoquer l’accès', 'Revoke access'),
          danger: true,
        ),
      ],
    ], besideRow: true);
    if (!mounted || action == null) return;
    if (action == 'link') {
      await linkActions(context, url!);
    } else if (action == 'delete') {
      final revoke = await confirm(
        context,
        tr(context, 'Révoquer l’accès', 'Revoke access'),
        permissionName(context, permission),
      );
      if (!revoke || !mounted) return;
      await _run(() async {
        await widget.cloud.graph('DELETE', endpoint, beta: true);
      });
    } else if (url != null) {
      await _linkForm(permission: permission);
    } else {
      final current = (permission['roles'] as List?)
          ?.whereType<String>()
          .firstOrNull;
      final role = await _chooseRole(response, current: current);
      if (role == null) return;
      await _run(() async {
        await widget.cloud.graph(
          'PATCH',
          endpoint,
          beta: true,
          data: {
            'roles': [role['id']],
          },
        );
      });
    }
  }

  Widget _header(BuildContext context) {
    final p = Palette.of(context);
    final kind = widget.isSpace
        ? tr(context, 'Espace', 'Space')
        : widget.folder
        ? tr(context, 'Dossier', 'Folder')
        : tr(context, 'Fichier', 'File');
    return Panel(
      radius: 14,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            _RoundIcon(
              widget.isSpace
                  ? LucideIcons.layoutGrid
                  : widget.folder
                  ? LucideIcons.folder
                  : LucideIcons.file,
              rounded: false,
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(kind, style: TextStyle(color: p.muted, fontSize: 12)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actions(BuildContext context, Json response, bool canInvite) {
    String t(String fr, String en) => tr(context, fr, en);
    final invite = canInvite
        ? FilledButton.icon(
            style: sheetPrimaryStyle(context).copyWith(
              minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
            ),
            onPressed: busy ? null : () => _invite(response),
            icon: const Icon(LucideIcons.userPlus, size: 19),
            label: Text(t('Inviter', 'Invite')),
          )
        : null;
    final link = widget.isSpace
        ? null
        : OutlinedButton.icon(
            style: sheetSecondaryStyle(context).copyWith(
              minimumSize: const WidgetStatePropertyAll(Size.fromHeight(48)),
            ),
            onPressed: busy ? null : _linkForm,
            icon: const Icon(LucideIcons.link, size: 19),
            label: Text(t('Créer un lien', 'Create link')),
          );
    return Row(
      children: [
        if (invite != null) Expanded(child: invite),
        if (invite != null && link != null) const SizedBox(width: 10),
        if (link != null) Expanded(child: link),
      ],
    );
  }

  Widget _section(
    BuildContext context,
    String title,
    List<Json> permissions,
    List<Json> roles,
    Json response,
  ) {
    final p = Palette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8, left: 3),
            child: Row(
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 8),
                Text(
                  '${permissions.length}',
                  style: TextStyle(color: p.muted, fontSize: 13),
                ),
              ],
            ),
          ),
          Panel(
            radius: 14,
            child: Column(
              children: [
                for (var i = 0; i < permissions.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: p.line),
                  Builder(
                    builder: (anchor) =>
                        _permissionRow(anchor, permissions[i], roles, response),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _permissionRow(
    BuildContext context,
    Json permission,
    List<Json> roles,
    Json response,
  ) {
    final p = Palette.of(context);
    final isLink = shareUrl(permission) != null;
    final isGroup = asJson(asJson(permission['grantedToV2'])['group'])
        .isNotEmpty;
    final detail = _permissionDetail(context, permission, roles);
    return InkWell(
      onTap: busy ? null : () => _edit(context, permission, response),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            _RoundIcon(
              isLink
                  ? LucideIcons.link
                  : isGroup
                  ? LucideIcons.users
                  : LucideIcons.user,
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    permissionName(context, permission),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (detail != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(LucideIcons.ellipsis, size: 20, color: p.muted),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    String t(String fr, String en) => tr(context, fr, en);
    final data = _data;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Text(
          widget.isSpace
              ? t('Membres et permissions', 'Members and permissions')
              : t('Gérer les accès', 'Manage access'),
        ),
      ),
      body: data == null
          ? _failure == null
                ? const Center(child: CircularProgressIndicator())
                : EmptyNotice(
                    widget.errorText(_failure!),
                    action: TextButton(
                      onPressed: () {
                        setState(() => _failure = null);
                        unawaited(_refresh());
                      },
                      child: Text(t('Réessayer', 'Retry')),
                    ),
                  )
          : _content(context, data),
    );
  }

  Widget _content(BuildContext context, Json response) {
    String t(String fr, String en) => tr(context, fr, en);
    final roles = jsonList(
      response['@libre.graph.permissions.roles.allowedValues'],
    );
    final permissions = jsonList(response['value']);
    final links = [
      for (final permission in permissions)
        if (shareUrl(permission) != null) permission,
    ];
    final people = [
      for (final permission in permissions)
        if (shareUrl(permission) == null) permission,
    ];
    final canInvite = widget.canShare && roles.isNotEmpty;
    final canLink = widget.canShare && !widget.isSpace;
    return Column(
      children: [
        SizedBox(
          height: 3,
          child: busy ? const LinearProgressIndicator() : null,
        ),
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(19, 12, 19, 32),
                children: [
                  _header(context),
                  if (canInvite || canLink) ...[
                    const SizedBox(height: 14),
                    _actions(context, response, canInvite),
                  ],
                  if (people.isNotEmpty)
                    _section(
                      context,
                      widget.isSpace
                          ? t('Membres', 'Members')
                          : t('Personnes et groupes', 'People and groups'),
                      people,
                      roles,
                      response,
                    ),
                  if (links.isNotEmpty)
                    _section(
                      context,
                      t('Liens', 'Links'),
                      links,
                      roles,
                      response,
                    ),
                  if (permissions.isEmpty)
                    EmptyNotice(
                      icon: LucideIcons.users,
                      widget.isSpace
                          ? t('Aucun membre', 'No members')
                          : widget.canShare
                          ? t(
                              'Pas encore partagé. Invitez des personnes ou créez un lien.',
                              'Not shared yet. Invite people or create a link.',
                            )
                          : t(
                              'Aucun accès supplémentaire',
                              'No additional access',
                            ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A soft tile with an icon, for a person, a group, a link or the item itself.
class _RoundIcon extends StatelessWidget {
  const _RoundIcon(this.icon, {this.rounded = true});
  final IconData icon;
  final bool rounded;
  @override
  Widget build(BuildContext context) {
    final p = Palette.of(context);
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: p.soft,
        shape: rounded ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: rounded ? null : BorderRadius.circular(10),
      ),
      child: Icon(icon, size: 20, color: p.accent),
    );
  }
}

String linkTypeLabel(BuildContext context, String type) => switch (type) {
  'view' => tr(context, 'Lecture seule', 'View only'),
  'edit' => tr(context, 'Modification', 'Can edit'),
  'internal' => tr(context, 'Interne', 'Internal'),
  'blocksDownload' => tr(
    context,
    'Lecture sans téléchargement',
    'View without download',
  ),
  'upload' => tr(context, 'Lecture et ajout de fichiers', 'View and upload'),
  'createOnly' => tr(context, 'Dépôt uniquement', 'Upload only'),
  _ => type,
};

/// Who created the share and when, when the server says so.
String? _creator(BuildContext context, Json permission) {
  final user = asJson(
    asJson(asJson(permission['invitation'])['invitedBy'])['user'],
  );
  final name = (user['displayName'] ?? '').toString();
  final created = DateTime.tryParse(
    permission['createdDateTime'] as String? ?? '',
  );
  if (name.isEmpty && created == null) return null;
  final day = created == null ? null : dateLabel(context, created.toLocal());
  final text = switch ((name.isEmpty, day == null)) {
    (false, false) => tr(
      context,
      'Créé par {name} le {date}',
      'Created by {name} on {date}',
    ),
    (false, true) => tr(context, 'Créé par {name}', 'Created by {name}'),
    _ => tr(context, 'Créé le {date}', 'Created on {date}'),
  };
  return text.replaceFirst('{name}', name).replaceFirst('{date}', day ?? '');
}

String? _permissionDetail(
  BuildContext context,
  Json permission,
  List<Json> roles,
) {
  final ids = (permission['roles'] as List? ?? []).whereType<String>();
  final linkType = asJson(permission['link'])['type'] as String?;
  final label = [
    for (final id in ids)
      roles
              .where((role) => role['id'] == id)
              .firstOrNull?['displayName']
              ?.toString() ??
          id,
    if (linkType != null) linkTypeLabel(context, linkType),
    if (permission['hasPassword'] == true)
      tr(context, 'Protégé par mot de passe', 'Password protected'),
    if (DateTime.tryParse(permission['expirationDateTime'] as String? ?? '')
        case final DateTime expiration)
      tr(
        context,
        'Expire le {date}',
        'Expires {date}',
      ).replaceAll('{date}', dateLabel(context, expiration)),
    ?_creator(context, permission),
  ].join(' · ');
  return label.isEmpty ? null : label;
}

class _RecipientPage extends StatefulWidget {
  const _RecipientPage({
    required this.cloud,
    required this.errorText,
    this.guests = false,
  });
  final OpenCloud cloud;
  final String Function(Object) errorText;
  final bool guests;
  @override
  State<_RecipientPage> createState() => _RecipientPageState();
}

class _RecipientPageState extends State<_RecipientPage> {
  Timer? timer;
  Future<List<Json>>? results;
  String term = '', type = 'user';

  static final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  /// The typed text is an address that can receive a guest invitation.
  bool get _guest => widget.guests && type == 'user' && _email.hasMatch(term);

  void search(String value) {
    term = value.trim();
    timer?.cancel();
    if (term.length < 2) {
      setState(() => results = null);
      return;
    }
    // Rebuild so the guest row follows what is typed.
    setState(() {});
    timer = Timer(const Duration(milliseconds: 260), () {
      final request = widget.cloud
          .graph(
            'GET',
            type == 'user' ? '/users' : '/groups',
            query: {'\$search': term},
          )
          .then((data) => jsonList(data['value']));
      setState(() {
        results = request;
      });
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String t(String fr, String en) => tr(context, fr, en);
    final p = Palette.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(t('Inviter', 'Invite'))),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 19),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 4),
                ChipStrip(
                  [t('Utilisateurs', 'Users'), t('Groupes', 'Groups')],
                  type == 'user' ? 0 : 1,
                  (index) {
                    setState(() {
                      type = index == 0 ? 'user' : 'group';
                      results = null;
                    });
                    search(term);
                  },
                ),
                TextField(
                  autofocus: true,
                  onChanged: search,
                  decoration: InputDecoration(
                    hintText: type == 'user'
                        ? t('Rechercher une personne', 'Search for a person')
                        : t('Rechercher un groupe', 'Search for a group'),
                    prefixIcon: const Icon(LucideIcons.search),
                  ),
                ),
                if (_guest) ...[
                  const SizedBox(height: 10),
                  Panel(radius: 14, child: _guestRow(term)),
                ],
                Expanded(
                  child: FutureBuilder(
                    future: results,
                    builder: (context, snapshot) {
                      if (results == null) return const SizedBox.shrink();
                      if (snapshot.connectionState != ConnectionState.done) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      if (snapshot.hasError) {
                        return EmptyNotice(widget.errorText(snapshot.error!));
                      }
                      final people = (snapshot.data ?? [])
                          .where((item) => item['id'] != null)
                          .toList();
                      if (people.isEmpty) {
                        return EmptyNotice(
                          icon: LucideIcons.searchX,
                          t('Aucun résultat', 'No results'),
                        );
                      }
                      return ListView(
                        padding: const EdgeInsets.only(top: 14, bottom: 32),
                        children: [
                          Panel(
                            radius: 14,
                            child: Column(
                              children: [
                                for (var i = 0; i < people.length; i++) ...[
                                  if (i > 0) Divider(height: 1, color: p.line),
                                  _recipientRow(people[i]),
                                ],
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _guestRow(String address) {
    String t(String fr, String en) => tr(context, fr, en);
    final p = Palette.of(context);
    return InkWell(
      onTap: () =>
          Navigator.pop(context, (<String, dynamic>{'mail': address}, 'guest')),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            const _RoundIcon(LucideIcons.mail),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t('Inviter par e-mail', 'Invite by e-mail'),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$address · ${t('invité sans compte', 'guest without an account')}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _recipientRow(Json person) {
    final p = Palette.of(context);
    final mail = person['mail'] as String?;
    final name = (person['displayName'] ?? mail ?? person['id']).toString();
    return InkWell(
      onTap: () => Navigator.pop(context, (person, type)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            _RoundIcon(type == 'user' ? LucideIcons.user : LucideIcons.users),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  if (mail != null && mail != name) ...[
                    const SizedBox(height: 2),
                    Text(
                      mail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.muted, fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> editLink(
  BuildContext context,
  OpenCloud cloud,
  String path, {
  required bool folder,
  required String Function(Object) errorText,
  Json? permission,
}) async {
  final result = await Navigator.push<Json>(
    context,
    MaterialPageRoute(
      builder: (context) => _LinkForm(
        cloud: cloud,
        path: path,
        folder: folder,
        permission: permission,
        errorText: errorText,
      ),
    ),
  );
  if (result != null && context.mounted && shareUrl(result) != null) {
    await linkActions(context, shareUrl(result)!);
  }
}

class _LinkForm extends StatefulWidget {
  const _LinkForm({
    required this.cloud,
    required this.path,
    required this.folder,
    required this.errorText,
    this.permission,
  });
  final OpenCloud cloud;
  final String path;
  final bool folder;
  final Json? permission;
  final String Function(Object) errorText;
  @override
  State<_LinkForm> createState() => _LinkFormState();
}

class _LinkFormState extends State<_LinkForm> {
  late final _name = TextEditingController(
    text:
        asJson(widget.permission?['link'])['@libre.graph.displayName']
            as String?,
  );
  final _password = TextEditingController();
  late String _type =
      asJson(widget.permission?['link'])['type'] as String? ?? 'view';
  late DateTime? _expiration = DateTime.tryParse(
    widget.permission?['expirationDateTime'] as String? ?? '',
  );
  Json? _savedPermission;
  bool get _mandatoryExpiration {
    final expiration = asJson(_publicLinks['expire_date']);
    final policy = asJson(expiration['enforced_for']);
    return _type != 'internal' &&
        (expiration['enforced'] == true || policy[_policyKey] == true);
  }

  String get _policyKey => switch (_type) {
    'view' || 'blocksDownload' => 'read_only',
    'edit' => 'read_write',
    'upload' => 'read_write_delete',
    'createOnly' => 'upload_only',
    _ => '',
  };
  Json _publicLinks = {};
  Json get _enforced =>
      asJson(asJson(_publicLinks['password'])['enforced_for']);

  bool get _requiresPassword {
    final key = _policyKey;
    return key.isNotEmpty &&
        (_enforced[key] == true ||
            asJson(_publicLinks['password'])['enforced'] == true);
  }

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.cloud.capabilities().then((capabilities) {
        if (mounted) {
          setState(
            () => _publicLinks = asJson(
              asJson(capabilities['files_sharing'])['public'],
            ),
          );
        }
      }),
    );
  }

  bool _busy = false, _removePassword = false;
  String? _errorText;

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final previous = _savedPermission ?? widget.permission;
    if (_mandatoryExpiration && _expiration == null) {
      setState(
        () => _errorText = tr(
          context,
          'Une date d’expiration est requise.',
          'An expiry date is required.',
        ),
      );
      return;
    }
    if (_requiresPassword &&
        _password.text.isEmpty &&
        previous?['hasPassword'] != true) {
      setState(
        () => _errorText = tr(
          context,
          'Un mot de passe est requis.',
          'A password is required.',
        ),
      );
      return;
    }
    setState(() {
      _busy = true;
      _errorText = null;
    });
    try {
      final newName = _name.text.trim();
      final expires = _expiration?.toUtc().toIso8601String();
      final password = _password.text;
      final permission = previous;
      Json result;
      if (permission == null) {
        result = await widget.cloud.graph(
          'POST',
          '${widget.path}/createLink',
          beta: true,
          data: {
            'type': _type,
            if (newName.isNotEmpty) 'displayName': newName,
            'expirationDateTime': ?expires,
            if (password.isNotEmpty) 'password': password,
          },
        );
      } else {
        final route =
            '${widget.path}/permissions/${Uri.encodeComponent(permission['id'].toString())}';
        final oldLink = asJson(permission['link']);
        final oldExpiration = DateTime.tryParse(
          permission['expirationDateTime'] as String? ?? '',
        );
        final expirationChanged =
            _expiration?.toUtc() != oldExpiration?.toUtc();
        final linkChanges = <String, dynamic>{
          if (_type != oldLink['type']) 'type': _type,
          if (newName != (oldLink['@libre.graph.displayName'] ?? ''))
            '@libre.graph.displayName': newName,
        };
        final patch = <String, dynamic>{
          if (linkChanges.isNotEmpty) 'link': linkChanges,
          if (expirationChanged) 'expirationDateTime': expires,
        };
        result = permission;
        Future<void> updatePassword(String value) async {
          result = await widget.cloud.graph(
            'POST',
            '$route/setPassword',
            beta: true,
            data: {'password': value},
          );
          _savedPermission = result;
        }

        // A failed request must never leave broader permissions without the
        // intended password. Adding a password is fail-safe before the patch;
        // removing one is safe only after the patch has succeeded.
        if (_type != 'internal' && password.isNotEmpty) {
          await updatePassword(password);
        }
        if (patch.isNotEmpty) {
          result = await widget.cloud.graph(
            'PATCH',
            route,
            beta: true,
            data: patch,
          );
          _savedPermission = result;
          if (expirationChanged &&
              expires == null &&
              result['expirationDateTime'] != null) {
            if (mounted) {
              setState(() {
                _busy = false;
                _errorText = tr(
                  context,
                  'Le serveur a conservé la date d’expiration.',
                  'The server kept the expiry date.',
                );
              });
            }
            return;
          }
        }
        if (_type != 'internal' && _removePassword) {
          await updatePassword('');
        }
      }
      if (mounted) Navigator.pop(context, result);
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _errorText = widget.errorText(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    String t(String fr, String en) => tr(context, fr, en);
    final types = {
      for (final type in [
        'view',
        'edit',
        'internal',
        'blocksDownload',
        if (widget.folder && _publicLinks['upload'] != false) 'upload',
        if (widget.folder && _publicLinks['supports_upload_only'] != false)
          'createOnly',
      ])
        type: linkTypeLabel(context, type),
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.permission == null
              ? t('Créer un lien', 'Create link')
              : t('Modifier le lien', 'Edit link'),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(19, 12, 19, 32),
            children: [
              TextField(
                controller: _name,
                decoration: InputDecoration(
                  labelText: t('Nom du lien', 'Link name'),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: types.containsKey(_type)
                    ? _type
                    : types.keys.first,
                decoration: InputDecoration(
                  labelText: t('Permissions', 'Permissions'),
                ),
                items: [
                  for (final type in types.entries)
                    DropdownMenuItem(value: type.key, child: Text(type.value)),
                ],
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        _type = value!;
                        _removePassword = false;
                        _errorText = null;
                      }),
              ),
              const SizedBox(height: 12),
              if (_type != 'internal')
                TextField(
                  controller: _password,
                  obscureText: true,
                  enabled: !_removePassword,
                  decoration: InputDecoration(
                    labelText: _requiresPassword
                        ? t('Mot de passe requis', 'Password required')
                        : t('Mot de passe', 'Password'),
                  ),
                ),
              if (widget.permission?['hasPassword'] == true &&
                  _type != 'internal' &&
                  !_requiresPassword)
                CheckboxListTile(
                  value: _removePassword,
                  title: Text(t('Retirer le mot de passe', 'Remove password')),
                  onChanged: _busy
                      ? null
                      : (value) =>
                            setState(() => _removePassword = value ?? false),
                ),
              const SizedBox(height: 12),
              Panel(
                radius: 14,
                child: ListTile(
                  leading: const Icon(LucideIcons.calendar),
                  title: Text(t('Expiration', 'Expiration')),
                  subtitle: Text(
                    _expiration == null
                        ? t('Aucune', 'None')
                        : dateLabel(context, _expiration!),
                  ),
                  onTap: _busy
                      ? null
                      : () async {
                          final now = DateTime.now();
                          final day = await showDatePicker(
                            context: context,
                            firstDate: DateUtils.dateOnly(now),
                            initialDate: _expiration?.isAfter(now) == true
                                ? _expiration!.toLocal()
                                : now,
                            lastDate: DateTime(now.year + 10),
                          );
                          if (mounted && day != null) {
                            setState(
                              () => _expiration = DateTime(
                                day.year,
                                day.month,
                                day.day,
                                23,
                                59,
                                59,
                              ),
                            );
                          }
                        },
                  trailing: _expiration != null && !_mandatoryExpiration
                      ? IconButton(
                          tooltip: t(
                            'Retirer la date d’expiration',
                            'Remove expiry date',
                          ),
                          onPressed: _busy
                              ? null
                              : () => setState(() => _expiration = null),
                          icon: const Icon(LucideIcons.x),
                        )
                      : null,
                ),
              ),
              if (_errorText != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _errorText!,
                    style: TextStyle(color: Palette.of(context).danger),
                  ),
                ),
              const SizedBox(height: 16),
              FilledButton(
                style: sheetPrimaryStyle(context),
                onPressed: _busy ? null : _submit,
                child: Text(t('Enregistrer', 'Save')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
