import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../cloud/opencloud.dart';
import '../cloud/storage.dart';
import '../platform.dart';
import 'changelog.dart';
import 'updates.dart';
import 'localizations.dart';
import 'style.dart';
import 'toast.dart';

class Preferences extends ChangeNotifier {
  Preferences(this.store);
  final SharedPreferences store;

  String value(String key, String fallback) => store.getString(key) ?? fallback;
  bool enabled(String key, {bool fallback = false}) =>
      store.getBool(key) ?? fallback;
  ThemeMode get theme => ThemeMode.values.byName(value('theme', 'system'));
  Locale? get locale => switch (value('language', 'system')) {
    'fr' => const Locale('fr'),
    'en' => const Locale('en'),
    'de' => const Locale('de'),
    'es' => const Locale('es'),
    'it' => const Locale('it'),
    'nl' => const Locale('nl'),
    'pt' => const Locale('pt'),
    _ => null,
  };
  bool get lock => enabled('lock');

  Future<void> put(String key, Object? value) async {
    switch (value) {
      case bool flag:
        await store.setBool(key, flag);
      case String text:
        await store.setString(key, text);
      case null:
        await store.remove(key);
    }
    // The system file picker follows these two settings.
    if (key == 'documents' || key == 'lock') {
      unawaited(Phone.documentsChanged());
    }
    notifyListeners();
  }

  String appFor(CloudFile file) =>
      store.getString('app.ext.${file.extension}') ??
      store.getString('app.category.${categoryFor(file.extension)}') ??
      'internal';
}

const categories = <String, (String, String, String, String)>{
  'documents': (
    'Documents',
    'Documents',
    'doc,docx,odt,rtf',
    'application/msword',
  ),
  'sheets': (
    'Tableurs',
    'Spreadsheets',
    'xls,xlsx,ods,csv',
    'application/vnd.ms-excel',
  ),
  'slides': (
    'Présentations',
    'Presentations',
    'ppt,pptx,odp',
    'application/vnd.ms-powerpoint',
  ),
  'pdf': ('PDF', 'PDF', 'pdf', 'application/pdf'),
  'text': (
    'Texte et code',
    'Text and code',
    'txt,log,json,yaml,yml,xml,html,css,js,ts,sh,py,dart,go,java,kt,ini,toml',
    'text/plain',
  ),
  'markdown': ('Markdown', 'Markdown', 'md,markdown', 'text/markdown'),
  'images': ('Images', 'Images', 'jpg,jpeg,png,webp,heic,gif,bmp', 'image/*'),
  'video': ('Vidéos', 'Videos', 'mp4,mkv,webm,mov', 'video/*'),
  'audio': ('Audio', 'Audio', 'mp3,flac,wav,m4a,ogg', 'audio/*'),
  'archives': ('Archives', 'Archives', 'zip,7z,tar,gz', 'application/zip'),
};

String categoryFor(String extension) =>
    categories.entries
        .where((entry) => entry.value.$3.split(',').contains(extension))
        .firstOrNull
        ?.key ??
    '';

class SettingsPage extends StatelessWidget {
  static final _version = rootBundle
      .loadString('VERSION')
      .then((version) => version.trim());

  const SettingsPage(
    this.preferences, {
    super.key,
    this.updates,
    this.storage,
    this.accountItems = const [],
    this.createSpace,
    this.showStorage,
    this.addAccount,
    this.reconnectAccount,
    this.removeAccount,
  });
  final Preferences preferences;
  final UpdateController? updates;
  final AccountStorage? storage;
  final List<Widget> accountItems;
  final Future<void> Function()? createSpace;
  final Future<void> Function()? showStorage;
  final Future<void> Function()? addAccount;
  final Future<void> Function()? reconnectAccount;
  final Future<void> Function()? removeAccount;

  @override
  Widget build(BuildContext context) {
    String t(String fr, String en) => tr(context, fr, en);
    return ListenableBuilder(
      listenable: preferences,
      builder: (context, _) {
        Widget group(String title, List<Widget> children) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                child: Text(
                  title,
                  style: TextStyle(
                    color: Palette.of(context).accent,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Column(children: children),
            ],
          ),
        );
        TextStyle hint() => TextStyle(
          color: Palette.of(context).dark
              ? const Color(0xff8d8b99)
              : Palette.of(context).muted,
          fontSize: 14,
        );
        Widget choose(
          String key,
          String name,
          Map<String, String> options, {
          String? fallback,
          Map<String, IconData>? icons,
        }) {
          final selected = preferences.value(
            key,
            fallback ?? options.keys.first,
          );
          return ListTile(
            title: Text(name),
            subtitle: Text(options[selected] ?? selected, style: hint()),
            onTap: () async {
              // Options with an icon open a page of their own; the others a
              // short dialog.
              final value = icons == null
                  ? await choiceDialog(context, name, options, selected)
                  : await Navigator.push<String>(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ChoicePage(
                          title: name,
                          options: options,
                          icons: icons,
                          selected: selected,
                        ),
                      ),
                    );
              if (value != null) await preferences.put(key, value);
            },
          );
        }

        Widget toggle(
          String key,
          String name, {
          String? description,
          bool fallback = false,
          Future<bool> Function(bool)? check,
        }) {
          Future<void> update(bool value) async {
            if (check == null || await check(value)) {
              await preferences.put(key, value);
            }
          }

          final value = preferences.enabled(key, fallback: fallback);
          return ListTile(
            title: Text(name),
            subtitle: description == null
                ? null
                : Text(description, style: hint()),
            trailing: ArcheSwitch(value: value, onChanged: update),
            onTap: () => update(!value),
          );
        }

        final files = storage;
        return Scaffold(
          resizeToAvoidBottomInset: false,
          appBar: AppBar(title: Text(t('Paramètres', 'Settings'))),
          body: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              child: ListView(
                padding: const EdgeInsets.symmetric(vertical: 12),
                children: [
                  group(t('Comptes', 'Accounts'), [
                    ...accountItems,
                    if (addAccount != null)
                      ListTile(
                        title: Text(
                          t('Ajouter une instance', 'Add an instance'),
                        ),
                        trailing: const Icon(LucideIcons.plus, size: 18),
                        onTap: addAccount,
                      ),
                    if (reconnectAccount != null)
                      ListTile(
                        title: Text(
                          t('Reconnecter ce compte', 'Reconnect this account'),
                        ),
                        trailing: const Icon(LucideIcons.logIn, size: 18),
                        onTap: reconnectAccount,
                      ),
                    if (removeAccount != null)
                      ListTile(
                        title: Text(
                          t(
                            'Déconnecter et supprimer le compte',
                            'Sign out and remove account',
                          ),
                          style: TextStyle(color: Palette.of(context).danger),
                        ),
                        trailing: Icon(
                          LucideIcons.logOut,
                          size: 18,
                          color: Palette.of(context).danger,
                        ),
                        onTap: removeAccount,
                      ),
                  ]),
                  group(t('Sécurité', 'Security'), [
                    toggle(
                      'lock',
                      t('Verrouillage de l’application', 'App lock'),
                      description: t(
                        'Activer le verrouillage biométrique ou celui de l’appareil',
                        'Use biometric or device screen lock',
                      ),
                      check: (value) async {
                        try {
                          return await LocalAuthentication().authenticate(
                            localizedReason: t(
                              'Confirmer le réglage de sécurité',
                              'Confirm security setting',
                            ),
                          );
                        } on LocalAuthException {
                          if (context.mounted) {
                            showToast(
                              t(
                                'Configurez le verrouillage de l’appareil.',
                                'Set up your device screen lock.',
                              ),
                            );
                          }
                          return false;
                        }
                      },
                    ),
                    if (preferences.lock)
                      choose(
                        'lockDelay',
                        t('Verrouillage automatique', 'Auto-lock'),
                        {
                          '0': t('Immédiatement', 'Immediately'),
                          '60': t('Après 1 minute', 'After 1 minute'),
                          '300': t('Après 5 minutes', 'After 5 minutes'),
                        },
                      ),
                    if (Platform.isAndroid)
                      toggle(
                        'documents',
                        t(
                          'Afficher dans l’app Fichiers',
                          'Show in the Files app',
                        ),
                        description: t(
                          'Les fichiers d’Arche apparaissent dans le sélecteur de fichiers d’Android',
                          'Arche files appear in the Android file picker',
                        ),
                        fallback: true,
                      ),
                  ]),
                  group(t('Apparence', 'Appearance'), [
                    choose('theme', t('Thème', 'Theme'), {
                      'system': t('Système', 'System'),
                      'light': t('Clair', 'Light'),
                      'dark': t('Sombre', 'Dark'),
                    }),
                    choose('language', t('Langue', 'Language'), {
                      'system': t('Système', 'System'),
                      for (final code in appLocales.map(
                        (locale) => locale.languageCode,
                      ))
                        code: languageNames[code]!,
                    }),
                    choose(
                      'homeTab',
                      t('Onglet d’accueil par défaut', 'Default home tab'),
                      {
                        'files': t('Fichiers', 'Files'),
                        if (preferences.enabled('spaces', fallback: true))
                          'spaces': t('Espaces', 'Spaces'),
                        'shares': t('Partagé', 'Shares'),
                        'favorites': t('Favoris', 'Favorites'),
                      },
                      icons: const {
                        'files': LucideIcons.folder,
                        'spaces': LucideIcons.layers,
                        'shares': LucideIcons.users,
                        'favorites': LucideIcons.star,
                      },
                    ),
                  ]),
                  group(t('Navigation et fichiers', 'Navigation and files'), [
                    toggle(
                      'spaces',
                      t('Afficher l’onglet Espaces', 'Show Spaces tab'),
                      description: t(
                        'Les espaces de projet partagés apparaissent dans la barre du bas',
                        'Shared project spaces appear in the bottom bar',
                      ),
                      fallback: true,
                    ),
                    choose(
                      'layout',
                      t('Affichage par défaut', 'Default view'),
                      {'list': t('Liste', 'List'), 'grid': t('Grille', 'Grid')},
                    ),
                    choose('sort', t('Tri', 'Sort'), {
                      'name': t('Nom', 'Name'),
                      'date': t('Date', 'Date'),
                      'size': t('Taille', 'Size'),
                      'type': t('Type', 'Type'),
                    }, fallback: 'date'),
                    toggle(
                      'descending',
                      t('Ordre décroissant', 'Descending order'),
                      fallback: true,
                    ),
                    toggle(
                      'thumbnails',
                      t('Miniatures', 'Thumbnails'),
                      description: t(
                        'Aperçu des images et documents dans les listes',
                        'Preview images and documents in lists',
                      ),
                      fallback: true,
                    ),
                    toggle(
                      'hidden',
                      t('Afficher les fichiers cachés', 'Show hidden files'),
                      description: t(
                        'Les fichiers dont le nom commence par un point',
                        'Files whose name starts with a dot',
                      ),
                    ),
                    toggle(
                      'readme',
                      t('Afficher le README', 'Display README'),
                      description: t(
                        'Affiche le README sous la liste d’un dossier',
                        'Show the README below a folder’s list',
                      ),
                      fallback: true,
                    ),
                    if (createSpace != null)
                      ListTile(
                        title: Text(t('Créer un espace', 'Create space')),
                        trailing: const Icon(LucideIcons.plus, size: 18),
                        onTap: createSpace,
                      ),
                  ]),
                  group(t('Applications et lecteurs', 'Apps and readers'), [
                    ListTile(
                      title: Text(t('Applications par défaut', 'Default apps')),
                      trailing: const Icon(LucideIcons.chevronRight, size: 18),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => AssociationPage(preferences),
                        ),
                      ),
                    ),
                    toggle(
                      'wrap',
                      t('Retour à la ligne', 'Wrap text'),
                      fallback: true,
                    ),
                    toggle(
                      'lines',
                      t('Numéros de ligne', 'Line numbers'),
                      fallback: true,
                    ),
                    toggle(
                      'rememberReading',
                      t('Mémoriser la lecture', 'Remember reading position'),
                      description: t(
                        'Reprendre un document à la dernière page lue',
                        'Resume a document at the last page read',
                      ),
                      fallback: true,
                    ),
                    toggle(
                      'externalImages',
                      t('Images Markdown externes', 'External Markdown images'),
                      description: t(
                        'Les images distantes sont chargées depuis leur serveur, qui peut voir votre adresse IP',
                        'Remote images load from their server, which can see your IP address',
                      ),
                    ),
                  ]),
                  group(t('Tâches', 'Tasks'), [
                    toggle(
                      'wifiOnly',
                      t('Wi-Fi uniquement', 'Wi-Fi only'),
                      description: t(
                        'Ne transférer des fichiers que sur un réseau Wi-Fi',
                        'Only transfer files on a Wi-Fi network',
                      ),
                    ),
                    toggle(
                      'notifications',
                      'Notifications',
                      check: (value) async {
                        if (value) await Phone.requestNotifications();
                        return true;
                      },
                    ),
                    if (Platform.isAndroid)
                      ListTile(
                        title: Text(
                          t('Catégories Android', 'Android categories'),
                        ),
                        subtitle: Text(
                          t(
                            'Téléchargements, transferts et synchronisation',
                            'Downloads, transfers and synchronization',
                          ),
                        ),
                        trailing: const Icon(
                          LucideIcons.chevronRight,
                          size: 18,
                        ),
                        onTap: Phone.openNotificationSettings,
                      ),
                  ]),
                  if (files != null || showStorage != null)
                    group(t('Stockage', 'Storage'), [
                      if (showStorage != null)
                        ListTile(
                          title: Text(t('Stockage utilisé', 'Used storage')),
                          subtitle: Text(
                            t(
                              'Utilisation et quota éventuel du compte',
                              'Account usage and optional quota',
                            ),
                          ),
                          trailing: const Icon(
                            LucideIcons.chevronRight,
                            size: 18,
                          ),
                          onTap: showStorage,
                        ),
                      if (files != null)
                        _StorageUsage(key: ObjectKey(files), storage: files),
                    ]),
                  if (updates != null && updates!.supported)
                    group(t('Mises à jour', 'Updates'), [
                      ListenableBuilder(
                        listenable: updates!,
                        builder: (context, _) => Column(
                          children: updateSettings(
                            context,
                            updates!,
                            preferences,
                          ),
                        ),
                      ),
                    ]),
                  group(t('À propos', 'About'), [
                    FutureBuilder(
                      future: _version,
                      builder: (context, snapshot) => ListTile(
                        title: const Wordmark(size: 20),
                        subtitle: snapshot.data == null
                            ? null
                            : Text(snapshot.data!),
                        onTap: () => showLicensePage(
                          context: context,
                          applicationName: 'Arche',
                          applicationVersion: snapshot.data,
                        ),
                        trailing: Text(t('Licences', 'Licenses')),
                      ),
                    ),
                    ListTile(
                      title: const Text('Changelog'),
                      subtitle: Text(
                        t(
                          'Nouveautés et historique des versions',
                          'What’s new and release history',
                        ),
                      ),
                      trailing: const Icon(LucideIcons.chevronRight, size: 18),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => const ChangelogPage(),
                        ),
                      ),
                    ),
                    ListTile(
                      title: const Text('OpenCloud'),
                      trailing: const Icon(LucideIcons.externalLink, size: 18),
                      onTap: () => launchUrl(
                        Uri.https('opencloud.eu'),
                        mode: LaunchMode.externalApplication,
                      ),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _StorageUsage extends StatefulWidget {
  const _StorageUsage({required super.key, required this.storage});
  final AccountStorage storage;

  @override
  State<_StorageUsage> createState() => _StorageUsageState();
}

class _StorageUsageState extends State<_StorageUsage> {
  late Future<List<int>> _sizes = _measure();

  Future<List<int>> _measure() =>
      Future.wait([widget.storage.size(), widget.storage.size(pinned: true)]);

  Future<void> _clear() async {
    if (!await confirm(
          context,
          tr(context, 'Vider le cache', 'Clear cache'),
          tr(
            context,
            'Supprimer les fichiers temporaires ?',
            'Remove temporary files?',
          ),
        ) ||
        !mounted) {
      return;
    }
    await widget.storage.clearCache();
    if (mounted) setState(() => _sizes = _measure());
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _sizes,
    builder: (context, snapshot) {
      final values = snapshot.data;
      return Column(
        children: [
          ListTile(
            title: Text(tr(context, 'Cache', 'Cache')),
            trailing: values == null ? null : Text(units(context, values[0])),
            onTap: _clear,
          ),
          ListTile(
            title: Text(tr(context, 'Fichiers hors ligne', 'Offline files')),
            trailing: values == null ? null : Text(units(context, values[1])),
          ),
        ],
      );
    },
  );
}

class AssociationPage extends StatelessWidget {
  const AssociationPage(this.preferences, {super.key});
  final Preferences preferences;

  Future<void> choose(
    BuildContext context,
    String key,
    String label,
    String mime,
  ) async {
    final apps = await Phone.apps(mime);
    if (!context.mounted) return;
    final value = await actionSheet(context, label, [
      SheetAction(
        'internal',
        LucideIcons.bookOpen,
        tr(context, 'Lecteur Arche', 'Arche reader'),
        detail: tr(
          context,
          'Ouvrir directement dans Arche.',
          'Open directly in Arche.',
        ),
      ),
      SheetAction(
        'system',
        LucideIcons.smartphone,
        tr(context, 'Application par défaut', 'Default app'),
        detail: tr(
          context,
          'Utiliser l’application par défaut d’Android.',
          'Use the Android default app.',
        ),
      ),
      SheetAction(
        'choose',
        LucideIcons.list,
        tr(context, 'Demander à chaque fois', 'Ask every time'),
        detail: tr(
          context,
          'Afficher le sélecteur Android à chaque ouverture.',
          'Show the Android app chooser every time.',
        ),
      ),
      for (final app in apps)
        SheetAction('app:${app['id']}', LucideIcons.externalLink, app['name']!),
      SheetAction(
        'reset',
        LucideIcons.rotateCcw,
        tr(context, 'Réinitialiser', 'Reset'),
      ),
    ]);
    if (value != null) {
      await preferences.put(key, value == 'reset' ? null : value);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preferences,
    builder: (context, _) {
      String t(String fr, String en) => tr(context, fr, en);
      return Scaffold(
        resizeToAvoidBottomInset: false,
        appBar: AppBar(
          title: Text(t('Applications par défaut', 'Default apps')),
        ),
        body: ListView(
          padding: const EdgeInsets.all(19),
          children: [
            Panel(
              radius: 14,
              child: Column(
                children: [
                  for (final entry in categories.entries)
                    ListTile(
                      title: Text(t(entry.value.$1, entry.value.$2)),
                      subtitle: Text(
                        entry.value.$3.toUpperCase().replaceAll(',', ', '),
                        maxLines: 2,
                      ),
                      trailing: const Icon(LucideIcons.chevronRight, size: 18),
                      onTap: () => choose(
                        context,
                        'app.category.${entry.key}',
                        t(entry.value.$1, entry.value.$2),
                        entry.value.$4,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            ListTile(
              leading: const Icon(LucideIcons.plus),
              title: Text(
                t('Associer une extension', 'Associate an extension'),
              ),
              onTap: () async {
                final raw = await askText(context, t('Extension', 'Extension'));
                if (raw == null || !context.mounted) return;
                final ext = raw.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
                if (!RegExp(r'^[a-z0-9]+$').hasMatch(ext)) return;
                await choose(
                  context,
                  'app.ext.$ext',
                  '.$ext',
                  categories[categoryFor(ext)]?.$4 ?? '*/*',
                );
              },
            ),
            for (final key
                in preferences.store
                    .getKeys()
                    .where((name) => name.startsWith('app.ext.'))
                    .toList()
                  ..sort())
              ListTile(
                title: Text('.${key.split('.').last}'),
                onTap: () => choose(
                  context,
                  key,
                  '.${key.split('.').last}',
                  categories[categoryFor(key.split('.').last)]?.$4 ?? '*/*',
                ),
              ),
            ListTile(
              leading: const Icon(LucideIcons.rotateCcw),
              title: Text(t('Tout réinitialiser', 'Reset all')),
              onTap: () async {
                if (await confirm(
                  context,
                  t('Réinitialiser', 'Reset'),
                  t('Effacer les associations ?', 'Clear all associations?'),
                )) {
                  for (final key
                      in preferences.store
                          .getKeys()
                          .where((name) => name.startsWith('app.'))
                          .toList()) {
                    await preferences.put(key, null);
                  }
                }
              },
            ),
          ],
        ),
      );
    },
  );
}
