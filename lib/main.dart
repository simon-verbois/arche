import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cloud/documents.dart';
import 'cloud/session.dart';
import 'cloud/recovery.dart';
import 'platform.dart';
import 'ui/home.dart';
import 'ui/updates.dart';
import 'ui/localizations.dart';
import 'ui/preferences.dart';
import 'ui/style.dart';
import 'ui/toast.dart';

@pragma('vm:entry-point')
Future<void> transferRecoveryMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadTranslations();
  await recoverTransfers();
}

@pragma('vm:entry-point')
Future<void> documentsMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  await loadTranslations();
  await serveDocuments();
}

Future<void> _awaitRecovery() async {
  if (!Platform.isAndroid) return;
  const startup = MethodChannel('eu.arche/startup');
  // The audio-service engine can enter Dart before the Activity registers its channel.
  for (var attempt = 0; attempt < 30; attempt++) {
    try {
      await startup.invokeMethod<void>('awaitTransferRecovery');
      return;
    } on MissingPluginException {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }
  throw StateError('Transfer recovery channel unavailable');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks([
      'Inter',
    ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  await _awaitRecovery();
  await loadLiquidGlass();
  // Independent startup reads: do them together rather than one after another.
  final sessions = Sessions();
  final loaded = await Future.wait<Object?>([
    loadTranslations(),
    SharedPreferences.getInstance(),
    sessions.load(),
  ]);
  runApp(Arche(Preferences(loaded[1]! as SharedPreferences), sessions));
}

class Arche extends StatefulWidget {
  const Arche(this.preferences, this.sessions, {super.key, this.updates});
  final Preferences preferences;
  final Sessions sessions;

  /// Update checker; the app builds its own unless a test provides one.
  final UpdateController? updates;
  @override
  State<Arche> createState() => _ArcheState();
}

class _ArcheState extends State<Arche> with WidgetsBindingObserver {
  DateTime? _left;
  bool _locked = false, _unlocking = false;
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _locked = widget.preferences.lock;
    widget.preferences.addListener(_privacy);
    _privacy();
  }

  @override
  void dispose() {
    widget.preferences.removeListener(_privacy);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _privacy() {
    if (Platform.isAndroid) {
      unawaited(
        Phone.channel
            .invokeMethod<void>('privacy', {'enabled': widget.preferences.lock})
            .catchError((Object _) {}),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_unlocking) return;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _left ??= DateTime.now();
    }
    if (state == AppLifecycleState.resumed && _left != null) {
      final seconds =
          int.tryParse(widget.preferences.value('lockDelay', '0')) ?? 0;
      if (widget.preferences.lock &&
          DateTime.now().difference(_left!).inSeconds >= seconds) {
        setState(() => _locked = true);
      }
      _left = null;
    }
  }

  Future<void> _unlock(BuildContext context) async {
    if (_unlocking) return;
    _unlocking = true;
    try {
      final result = await LocalAuthentication().authenticate(
        localizedReason: tr(context, 'Déverrouiller Arche', 'Unlock Arche'),
        persistAcrossBackgrounding: true,
      );
      if (result && mounted) setState(() => _locked = false);
    } on LocalAuthException {
      if (context.mounted) {
        showToast(
          tr(
            context,
            'Vérifiez le verrouillage de l’appareil.',
            'Check your device screen lock.',
          ),
        );
      }
    } finally {
      _unlocking = false;
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.preferences,
    builder: (context, _) {
      return MaterialApp(
        title: 'Arche',
        debugShowCheckedModeBanner: false,
        navigatorKey: _navigator,
        theme: const Palette(false).theme(),
        darkTheme: const Palette(true).theme(),
        themeMode: widget.preferences.theme,
        locale: widget.preferences.locale,
        supportedLocales: appLocales,
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: Home(
          widget.sessions,
          widget.preferences,
          updates: widget.updates,
        ),
        builder: (context, child) {
          final theme = Theme.of(context);
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value:
                (theme.brightness == Brightness.dark
                        ? SystemUiOverlayStyle.light
                        : SystemUiOverlayStyle.dark)
                    .copyWith(
                      statusBarColor: Colors.transparent,
                      systemNavigationBarColor: Colors.transparent,
                    ),
            child: ToastHost(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ExcludeSemantics(
                    excluding: _locked,
                    child: IgnorePointer(ignoring: _locked, child: child),
                  ),
                  if (_locked)
                    // Outside the pages: opaque, it hides them.
                    AmbientBackground(
                      child: Scaffold(
                        body: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Wordmark(size: 42),
                              const SizedBox(height: 24),
                              FilledButton(
                                onPressed: () => _unlock(context),
                                child: Text(
                                  tr(context, 'Déverrouiller', 'Unlock'),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
