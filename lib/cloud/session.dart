import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

typedef Json = Map<String, dynamic>;

class Account {
  Account(
    this.server,
    this.user,
    this.name,
    this.clientId,
    this.issuer,
    this.scopes,
    this.access,
    this.refresh,
    this.expiry, {
    this.basic = false,
    this.sessionId,
  });

  factory Account.fromJson(Json json) => Account(
    Uri.parse(json['server'] as String),
    json['user'] as String,
    json['name'] as String,
    json['clientId'] as String,
    json['issuer'] as String,
    (json['scopes'] as List).cast<String>(),
    json['access'] as String,
    json['refresh'] as String?,
    DateTime.tryParse(json['expiry'] as String? ?? ''),
    basic: json['basic'] == true,
    sessionId: json['sessionId'] as String?,
  );

  final Uri server;
  final String user, name, clientId, issuer;
  final List<String> scopes;
  final bool basic;
  final String? sessionId;
  String access;
  String? refresh;
  DateTime? expiry;

  late final String id = sha256
      .convert(utf8.encode('${server.origin}\n$user'))
      .toString();
  String get header => '${basic ? 'Basic' : 'Bearer'} $access';

  Json toJson() => {
    'server': server.toString(),
    'user': user,
    'name': name,
    'clientId': clientId,
    'issuer': issuer,
    'scopes': scopes,
    'access': access,
    'refresh': refresh,
    'expiry': expiry?.toIso8601String(),
    'basic': basic,
    if (sessionId != null) 'sessionId': sessionId,
  };
}

class Sessions {
  static const _key = 'arche.sessions';
  static const _storage = FlutterSecureStorage();
  static const _auth = FlutterAppAuth();
  static const _relationship = 'http://openid.net/specs/connect/1.0/issuer';

  final accounts = <Account>[];
  final _refreshing = <String, Future<void>>{};
  String? active;
  static Future<void> _writing = Future.value();
  static const _lock = MethodChannel('eu.arche/session-lock');

  static Future<T> _transaction<T>(Future<T> Function() action) {
    final next = _writing.then((_) async {
      if (Platform.isAndroid) await _lock.invokeMethod<void>('acquire');
      try {
        return await action();
      } finally {
        if (Platform.isAndroid) await _lock.invokeMethod<void>('release');
      }
    });
    _writing = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Account? get current =>
      accounts.where((account) => account.id == active).firstOrNull;
  static String get redirect =>
      Platform.isIOS ? 'oc://ios.opencloud.eu' : 'oc://android.opencloud.eu';

  static Future<Json> _read() async {
    final stored = await _storage.read(key: _key);
    return stored == null
        ? {'active': null, 'accounts': <dynamic>[]}
        : jsonDecode(stored) as Json;
  }

  static Future<void> _write(Json state) =>
      _storage.write(key: _key, value: jsonEncode(state));

  Future<void> load() async {
    final value = await _read();
    accounts
      ..clear()
      ..addAll(
        (value['accounts'] as List).map(
          (item) => Account.fromJson(item as Json),
        ),
      );
    active = value['active'] as String?;
  }

  Future<void> select(String id) => _transaction(() async {
    final state = await _read();
    if (!(state['accounts'] as List).cast<Json>().any(
      (item) => Account.fromJson(item).id == id,
    )) {
      throw StateError('Account removed');
    }
    state['active'] = id;
    await _write(state);
    active = id;
  });

  Future<void> remove(String id) => _transaction(() async {
    final state = await _read();
    final list = state['accounts'] as List;
    list.removeWhere((item) => Account.fromJson(item as Json).id == id);
    if (state['active'] == id) {
      state['active'] = list.isEmpty
          ? null
          : Account.fromJson(list.first as Json).id;
    }
    await _write(state);
    accounts.removeWhere((item) => item.id == id);
    active = state['active'] as String?;
  });

  Future<Account> signIn(
    String address, {
    String? username,
    String? appToken,
  }) async {
    final url = Uri.tryParse(address.trim());
    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment ||
        (url.path.isNotEmpty && url.path != '/')) {
      throw const FormatException('HTTPS');
    }
    final server = Uri.parse(url.origin);
    final client = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
        followRedirects: false,
      ),
    );
    try {
      final basic = appToken != null;
      var clientId = Platform.isIOS ? 'OpenCloudIOS' : 'OpenCloudAndroid';
      var issuer = server.origin;
      var scopes = ['openid', 'profile', 'email', 'offline_access'];
      String? access, refresh;
      DateTime? expiry;
      if (basic) {
        access = base64Encode(utf8.encode('$username:$appToken'));
      } else {
        try {
          final response = await client.getUri<Json>(
            server
                .resolve('/.well-known/webfinger')
                .replace(
                  queryParameters: {
                    'rel': _relationship,
                    'resource': server.origin,
                    'platform': Platform.isIOS ? 'ios' : 'android',
                  },
                ),
          );
          final finger = response.data ?? {};
          for (final link
              in (finger['links'] as List? ?? []).whereType<Json>()) {
            if (link['rel'] == _relationship && link['href'] is String) {
              issuer = link['href'] as String;
              break;
            }
          }
          final props = finger['properties'] as Json? ?? {};
          clientId =
              props['http://opencloud.eu/ns/oidc/client_id'] as String? ??
              clientId;
          final configured = props['http://opencloud.eu/ns/oidc/scopes'];
          if (configured is List && configured.whereType<String>().isNotEmpty) {
            scopes = configured.whereType<String>().toList();
          }
          if (configured is String && configured.trim().isNotEmpty) {
            scopes = configured.trim().split(RegExp(r'\s+'));
          }
        } on DioException catch (error) {
          if (![404, 405, 501].contains(error.response?.statusCode)) rethrow;
        }
        final issuerUrl = Uri.parse(issuer);
        if (issuerUrl.scheme != 'https' ||
            issuerUrl.host.isEmpty ||
            issuerUrl.userInfo.isNotEmpty) {
          throw const FormatException('HTTPS');
        }
        final result = await _auth.authorizeAndExchangeCode(
          AuthorizationTokenRequest(
            clientId,
            redirect,
            issuer: issuer,
            scopes: scopes,
            promptValues: ['select_account'],
          ),
        );
        access = result.accessToken;
        refresh = result.refreshToken;
        expiry = result.accessTokenExpirationDateTime;
      }
      if (access == null || access.isEmpty) throw StateError('OIDC');
      final profile =
          (await client.getUri<Json>(
            server.resolve('/graph/v1.0/me'),
            options: Options(
              headers: {
                'Authorization': '${basic ? 'Basic' : 'Bearer'} $access',
              },
            ),
          )).data ??
          {};
      final user = profile['id'] as String?;
      if (user == null || user.isEmpty) throw StateError('OpenCloud');
      final random = Random.secure();
      final account = Account(
        server,
        user,
        profile['displayName'] as String? ?? username ?? server.host,
        clientId,
        issuer,
        scopes,
        access,
        refresh,
        expiry,
        basic: basic,
        sessionId: base64UrlEncode(
          List.generate(16, (_) => random.nextInt(256)),
        ),
      );
      await _transaction(() async {
        final state = await _read();
        final list = state['accounts'] as List;
        list.removeWhere(
          (item) => Account.fromJson(item as Json).id == account.id,
        );
        list.add(account.toJson());
        state['active'] = account.id;
        await _write(state);
        accounts.removeWhere((previous) => previous.id == account.id);
        accounts.add(account);
        active = account.id;
      });
      return account;
    } finally {
      client.close();
    }
  }

  Future<void> renew(Account account) {
    if (account.basic || account.refresh == null) {
      return Future.error(StateError('Session'));
    }
    return _refreshing.putIfAbsent(account.id, () async {
      try {
        await _transaction(() async {
          final state = await _read();
          final list = state['accounts'] as List;
          final index = list.indexWhere(
            (item) => Account.fromJson(item as Json).id == account.id,
          );
          if (index < 0) throw StateError('Account removed');
          final current = Account.fromJson(list[index] as Json);
          if (current.sessionId != account.sessionId ||
              current.basic != account.basic ||
              current.clientId != account.clientId ||
              current.issuer != account.issuer) {
            throw StateError('Session changed');
          }
          if (current.access == account.access &&
              current.refresh == account.refresh) {
            final response = await _auth.token(
              TokenRequest(
                current.clientId,
                redirect,
                issuer: current.issuer,
                refreshToken: current.refresh,
                scopes: current.scopes,
              ),
            );
            final access = response.accessToken;
            if (access == null || access.isEmpty) throw StateError('Session');
            current.access = access;
            current.refresh = response.refreshToken ?? current.refresh;
            current.expiry = response.accessTokenExpirationDateTime;
            list[index] = current.toJson();
            await _write(state);
          }
          account.access = current.access;
          account.refresh = current.refresh;
          account.expiry = current.expiry;
        });
      } finally {
        _refreshing.remove(account.id);
      }
    });
  }
}
