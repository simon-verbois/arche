import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:share_plus/share_plus.dart';

import '../cloud/opencloud.dart';
import '../cloud/session.dart';
import 'style.dart';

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
    this.onItems,
  });
  final OpenCloud cloud;
  final Future<void> Function(CloudFile) open;
  final String Function(Object) errorText;
  final int filter;
  final bool showHidden;

  /// Told whether the list currently shows at least one share.
  final ValueChanged<bool>? onItems;
  @override
  State<SharesPanel> createState() => _SharesPanelState();
}

class _SharesPanelState extends State<SharesPanel> {
  late Future<List<(Json, bool)>> shares = _load();

  Future<List<(Json, bool)>> _load() async {
    Future<List<(Json, bool)>> request(String route, bool received) async {
      final result = await widget.cloud.graph(
        'GET',
        '/me/drive/$route',
        beta: true,
      );
      return jsonList(result['value']).map((item) => (item, received)).toList();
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

  Future<void> _openShare(Json item, CloudFile file, bool received) async {
    final action = await actionSheet(context, file.name, [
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
      for (final permission in _permissions(
        item,
      ).where((p) => shareUrl(p) != null))
        SheetAction(
          shareUrl(permission)!,
          LucideIcons.link,
          permissionName(context, permission),
        ),
    ]);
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
              errorText: widget.errorText,
            ),
          ),
        );
        if (mounted) setState(() => shares = _load());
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

  Widget _shareRow(Json item, CloudFile file, bool received, bool divider) {
    final p = Palette.of(context);
    return Container(
      decoration: BoxDecoration(
        border: divider ? Border(bottom: BorderSide(color: p.line)) : null,
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        leading: TypeIcon(file),
        title: Text(
          file.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          _detail(item, received),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: p.muted, fontSize: 11.5),
        ),
        trailing: Icon(LucideIcons.ellipsisVertical, size: 21, color: p.muted),
        onTap: () => _openShare(item, file, received),
      ),
    );
  }

  void _report(bool hasItems) {
    final callback = widget.onItems;
    if (callback == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) callback(hasItems);
    });
  }

  @override
  Widget build(BuildContext context) {
    String t(String fr, String en) => tr(context, fr, en);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FutureBuilder(
          future: shares,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              _report(false);
              return const SizedBox.shrink();
            }
            if (snapshot.hasError) {
              _report(false);
              return EmptyNotice(
                widget.errorText(snapshot.error!),
                action: TextButton(
                  onPressed: () => setState(() => shares = _load()),
                  child: Text(t('Réessayer', 'Retry')),
                ),
              );
            }
            final items = <(Json, CloudFile, bool)>[];
            for (final (item, received)
                in snapshot.data ?? const <(Json, bool)>[]) {
              if (widget.filter == 1 && !received ||
                  widget.filter == 2 && received ||
                  widget.filter == 3 &&
                      (received ||
                          !_permissions(item)
                              .any((p) => shareUrl(p) != null))) {
                continue;
              }
              final file = _file(item, received);
              if (file != null && (widget.showHidden || !file.hidden)) {
                items.add((item, file, received));
              }
            }
            _report(items.isNotEmpty);
            if (items.isEmpty) {
              return EmptyNotice(t('Aucun partage.', 'No shares.'));
            }
            return ListSurface(
              child: Column(
                children: [
                  for (var index = 0; index < items.length; index++)
                    _shareRow(
                      items[index].$1,
                      items[index].$2,
                      items[index].$3,
                      index < items.length - 1,
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}

void _error(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));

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
  });
  final OpenCloud cloud;
  final String path, title;
  final bool folder, canShare, isSpace;
  final String Function(Object) errorText;
  @override
  State<PermissionsPage> createState() => _PermissionsPageState();
}

class _PermissionsPageState extends State<PermissionsPage> {
  late Future<Json> _permissions = _load();
  bool busy = false;

  Future<Json> _load() =>
      widget.cloud.graph('GET', '${widget.path}/permissions', beta: true);
  void _reload() => setState(() => _permissions = _load());

  Future<void> _run(Future<void> Function() work) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await work();
    } catch (error) {
      if (mounted) _error(context, widget.errorText(error));
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          _permissions = _load();
        });
      }
    }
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
        builder: (context) =>
            _RecipientPage(cloud: widget.cloud, errorText: widget.errorText),
      ),
    );
    if (!mounted || identity == null) return;
    await _run(() async {
      final role = await _chooseRole(response);
      if (role == null) return;
      await widget.cloud.graph(
        'POST',
        '${widget.path}/invite',
        beta: true,
        data: {
          'recipients': [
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

  Future<void> _edit(Json permission, Json response) async {
    final endpoint =
        '${widget.path}/permissions/${Uri.encodeComponent(permission['id'].toString())}';
    final url = shareUrl(permission);
    final action = await actionSheet(
      context,
      permissionName(context, permission),
      [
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
      ],
    );
    if (!mounted || action == null) return;
    if (action == 'link') {
      await linkActions(context, url!);
      return;
    }
    await _run(() async {
      if (action == 'delete') {
        if (await confirm(
          context,
          tr(context, 'Révoquer l’accès', 'Revoke access'),
          permissionName(context, permission),
        )) {
          await widget.cloud.graph('DELETE', endpoint, beta: true);
        }
      } else if (url != null) {
        await editLink(
          context,
          widget.cloud,
          widget.path,
          folder: widget.folder,
          permission: permission,
          errorText: widget.errorText,
        );
      } else {
        final current = (permission['roles'] as List?)
            ?.whereType<String>()
            .firstOrNull;
        final role = await _chooseRole(response, current: current);
        if (role == null) return;
        await widget.cloud.graph(
          'PATCH',
          endpoint,
          beta: true,
          data: {
            'roles': [role['id']],
          },
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    String t(String fr, String en) => tr(context, fr, en);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.isSpace
              ? t('Membres et permissions', 'Members and permissions')
              : t('Gérer les accès', 'Manage access'),
        ),
      ),
      body: FutureBuilder(
        future: _permissions,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return EmptyNotice(
              widget.errorText(snapshot.error!),
              action: TextButton(
                onPressed: _reload,
                child: Text(t('Réessayer', 'Retry')),
              ),
            );
          }
          final response = snapshot.data ?? {};
          final roles = jsonList(
            response['@libre.graph.permissions.roles.allowedValues'],
          );
          final permissions = jsonList(response['value']);
          return ListView(
            padding: const EdgeInsets.all(19),
            children: [
              Text(
                widget.title,
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 22,
                ),
              ),
              const SizedBox(height: 12),
              if (widget.canShare)
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    if (roles.isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: busy ? null : () => _invite(response),
                        icon: const Icon(LucideIcons.userPlus),
                        label: Text(t('Inviter', 'Invite')),
                      ),
                    if (!widget.isSpace)
                      OutlinedButton.icon(
                        onPressed: busy
                            ? null
                            : () => _run(() async {
                                await editLink(
                                  context,
                                  widget.cloud,
                                  widget.path,
                                  folder: widget.folder,
                                  errorText: widget.errorText,
                                );
                              }),
                        icon: const Icon(LucideIcons.link),
                        label: Text(t('Créer un lien', 'Create link')),
                      ),
                  ],
                ),
              if (permissions.isEmpty)
                EmptyNotice(
                  t('Aucun accès supplémentaire', 'No additional access'),
                ),
              if (permissions.isNotEmpty)
                Panel(
                  child: Column(
                    children: [
                      for (final permission in permissions)
                        ListTile(
                          leading: Icon(
                            shareUrl(permission) != null
                                ? LucideIcons.link
                                : LucideIcons.user,
                          ),
                          title: Text(permissionName(context, permission)),
                          subtitle: _permissionDetail(
                            context,
                            permission,
                            roles,
                          ),
                          onTap: busy
                              ? null
                              : () => _edit(permission, response),
                          trailing: const Icon(LucideIcons.ellipsis, size: 20),
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

Widget? _permissionDetail(
  BuildContext context,
  Json permission,
  List<Json> roles,
) {
  final ids = (permission['roles'] as List? ?? []).whereType<String>();
  final label = [
    for (final id in ids)
      roles
              .where((role) => role['id'] == id)
              .firstOrNull?['displayName']
              ?.toString() ??
          id,
    if (permission['hasPassword'] == true)
      tr(context, 'Protégé par mot de passe', 'Password protected'),
    if (DateTime.tryParse(permission['expirationDateTime'] as String? ?? '')
        case final DateTime expiration)
      dateLabel(context, expiration),
  ].join(' · ');
  return label.isEmpty ? null : Text(label);
}

class _RecipientPage extends StatefulWidget {
  const _RecipientPage({required this.cloud, required this.errorText});
  final OpenCloud cloud;
  final String Function(Object) errorText;
  @override
  State<_RecipientPage> createState() => _RecipientPageState();
}

class _RecipientPageState extends State<_RecipientPage> {
  Timer? timer;
  Future<List<Json>>? results;
  String term = '', type = 'user';

  void search(String value) {
    term = value.trim();
    timer?.cancel();
    if (term.length < 2) {
      setState(() => results = null);
      return;
    }
    timer = Timer(const Duration(milliseconds: 260), () {
      setState(
        () => results = widget.cloud
            .graph(
              'GET',
              type == 'user' ? '/users' : '/groups',
              query: {'\$search': term},
            )
            .then((data) => jsonList(data['value'])),
      );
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
    return Scaffold(
      appBar: AppBar(title: Text(t('Inviter', 'Invite'))),
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 19),
        child: Column(
          children: [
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
                labelText: t('Rechercher', 'Search'),
                prefixIcon: const Icon(LucideIcons.search),
              ),
            ),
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
                  return people.isEmpty
                      ? EmptyNotice(t('Aucun résultat', 'No results'))
                      : ListView(
                          children: [
                            for (final person in people)
                              ListTile(
                                leading: Icon(
                                  type == 'user'
                                      ? LucideIcons.user
                                      : LucideIcons.users,
                                ),
                                title: Text(
                                  (person['displayName'] ??
                                          person['mail'] ??
                                          person['id'])
                                      .toString(),
                                ),
                                onTap: () =>
                                    Navigator.pop(context, (person, type)),
                              ),
                          ],
                        );
                },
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
      'view': t('Lecture seule', 'View only'),
      'edit': t('Modification', 'Can edit'),
      'internal': t('Interne', 'Internal'),
      'blocksDownload': t(
        'Lecture sans téléchargement',
        'View without download',
      ),
      if (widget.folder && _publicLinks['upload'] != false)
        'upload': t('Lecture et ajout de fichiers', 'View and upload'),
      if (widget.folder && _publicLinks['supports_upload_only'] != false)
        'createOnly': t('Dépôt uniquement', 'Upload only'),
    };
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.permission == null
              ? t('Créer un lien', 'Create link')
              : t('Modifier le lien', 'Edit link'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(19),
        children: [
          TextField(
            controller: _name,
            decoration: InputDecoration(
              labelText: t('Nom du lien', 'Link name'),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: types.containsKey(_type) ? _type : types.keys.first,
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
                  : (value) => setState(() => _removePassword = value ?? false),
            ),
          ListTile(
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
          if (_errorText != null)
            Text(
              _errorText!,
              style: TextStyle(color: Palette.of(context).danger),
            ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _submit,
            child: Text(t('Enregistrer', 'Save')),
          ),
        ],
      ),
    );
  }
}
