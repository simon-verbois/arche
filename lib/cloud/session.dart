import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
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
  );

  final Uri server;
  final String user, name, clientId, issuer;
  final List<String> scopes;
  final bool basic;
  String access;
  String? refresh;
  DateTime? expiry;

  String get id =>
      sha256.convert(utf8.encode('${server.origin}\n$user')).toString();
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
  };
}

class Sessions {
  static const _key = 'folira.sessions';
  static const _storage = FlutterSecureStorage();
  static const _auth = FlutterAppAuth();
  static const _relationship = 'http://openid.net/specs/connect/1.0/issuer';

  final accounts = <Account>[];
  final _refreshing = <String, Future<void>>{};
  String? active;
  Future<void> _writing = Future.value();

  Account? get current =>
      accounts.where((account) => account.id == active).firstOrNull;
  static String get redirect =>
      Platform.isIOS ? 'oc://ios.opencloud.eu' : 'oc://android.opencloud.eu';

  Future<void> load() async {
    final stored = await _storage.read(key: _key);
    if (stored == null) return;
    final value = jsonDecode(stored) as Json;
    accounts.addAll(
      (value['accounts'] as List).map((item) => Account.fromJson(item as Json)),
    );
    active = value['active'] as String?;
  }

  Future<void> save() {
    final snapshot = jsonEncode({
      'active': active,
      'accounts': accounts.map((a) => a.toJson()).toList(),
    });
    final next = _writing.then(
      (_) => _storage.write(key: _key, value: snapshot),
    );
    _writing = next.catchError((Object _) {});
    return next;
  }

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
      );
      accounts.removeWhere((previous) => previous.id == account.id);
      accounts.add(account);
      active = account.id;
      await save();
      return account;
    } finally {
      client.close();
    }
  }

  Future<void> renew(Account account) =>
      _refreshing.putIfAbsent(account.id, () async {
        try {
          if (account.basic || account.refresh == null) {
            throw StateError('Session');
          }
          final response = await _auth.token(
            TokenRequest(
              account.clientId,
              redirect,
              issuer: account.issuer,
              refreshToken: account.refresh,
              scopes: account.scopes,
            ),
          );
          final access = response.accessToken;
          if (access == null || access.isEmpty) throw StateError('Session');
          account.access = access;
          account.refresh = response.refreshToken ?? account.refresh;
          account.expiry = response.accessTokenExpirationDateTime;
          if (accounts.contains(account)) await save();
        } finally {
          _refreshing.remove(account.id);
        }
      });
}
