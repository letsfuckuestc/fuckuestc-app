import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuckuestc_app/core/core.dart';
import 'package:fuckuestc_app/features/auth/login_screen.dart';
import 'package:fuckuestc_app/features/hepan_connect/hepan_connect_screen.dart';
import 'package:fuckuestc_app/features/tools/hepan_tools_screen.dart';
import 'package:fuckuestc_app/shared/state/app_state.dart';
import 'package:fuckuestc_app/shared/state/notifications_keepalive_providers.dart';
import 'package:fuckuestc_app/shared/widgets/x_toast.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(
  Object data, {
  int statusCode = 200,
  Map<String, List<String>> extraHeaders = const <String, List<String>>{},
}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      ...extraHeaders,
    },
  );
}

ResponseBody _htmlBody(
  String html, {
  int statusCode = 200,
  Map<String, List<String>> extraHeaders = const <String, List<String>>{},
}) {
  return ResponseBody.fromBytes(
    Uint8List.fromList(utf8.encode(html)),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
      ...extraHeaders,
    },
  );
}

HepanDirectSession _session(
  int uid,
  String username, {
  String auth = 'tok_a',
  String cookie = 'v3hW_2132_auth=abc; v3hW_2132_sid=OLD1',
  DateTime? refreshedAt,
}) {
  return HepanDirectSession(
    bbsUid: uid,
    bbsUsername: username,
    authorization: auth,
    cookie: cookie,
    refreshedAt: refreshedAt ?? DateTime.utc(2027, 1, 2),
  );
}

void main() {
  group('SecureVault v2 multi-account & MainAccountCredentials', () {
    test('transparently migrates legacy v1 session into v2 multi-account vault',
        () async {
      final backing = MemoryKeyValueVault();
      final legacy = _session(1001, 'alpha', auth: 'old_tok');
      await backing.write(
        SecureVault.hepanDirectSessionKey,
        jsonEncode(legacy.toJson()),
      );

      final vault = SecureVault(backing: backing);
      final state = await vault.readHepanVaultState();

      expect(state.activeBbsUid, 1001);
      expect(state.accounts.length, 1);
      expect(state.activeSession?.bbsUsername, 'alpha');
      expect((await vault.readHepanSession())?.authorization, 'old_tok');
    });

    test('supports multiple Hepan accounts, switching, per-account password clear & removal',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());

      await vault.writeHepanSession(
        _session(1001, 'alpha', auth: 'tok_1'),
        savedLoginUsername: 'alpha_login',
        savedPassword: 'secret_alpha',
      );
      await vault.writeHepanSession(
        _session(2002, 'beta', auth: 'tok_2'),
        makeActive: false,
        savedLoginUsername: 'beta_login',
        savedPassword: 'secret_beta',
      );

      var state = await vault.readHepanVaultState();
      expect(state.activeBbsUid, 1001);
      expect(state.accounts.length, 2);
      expect(state.accounts[1001]?.hasSavedPassword, isTrue);
      expect(state.accounts[2002]?.hasSavedPassword, isTrue);

      await vault.switchActiveHepanSession(2002);
      state = await vault.readHepanVaultState();
      expect(state.activeBbsUid, 2002);
      expect(state.activeSession?.bbsUsername, 'beta');

      // Clearing saved password on 2002 keeps session AND preserves 1001's password
      await vault.clearHepanSavedPassword(2002);
      state = await vault.readHepanVaultState();
      expect(state.accounts[2002]?.hasSavedPassword, isFalse);
      expect(state.accounts[2002]?.session.authorization, 'tok_2');
      expect(state.accounts[1001]?.hasSavedPassword, isTrue);

      // Removing active 2002 promotes remaining 1001
      await vault.removeHepanSession(2002);
      state = await vault.readHepanVaultState();
      expect(state.accounts.keys, <int>[1001]);
      expect(state.activeBbsUid, 1001);
    });

    test('concurrent Hepan vault mutations never lose updates & preserve explicit inactive state',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(_session(1001, 'alpha', auth: 't1'));

      // Fire 3 concurrent mutations while cache is already warm
      await Future.wait<void>(<Future<void>>[
        vault.writeHepanSession(_session(2002, 'beta', auth: 't2'), makeActive: false),
        vault.writeHepanSession(_session(3003, 'gamma', auth: 't3'), makeActive: false),
        vault.writeHepanSession(
          _session(1001, 'alpha', auth: 't1', cookie: 'v3hW_2132_sid=UPDATED1'),
          makeActive: false,
        ),
      ]);

      final state = await vault.readHepanVaultState();
      expect(state.accounts.keys, containsAll(<int>[1001, 2002, 3003]));
      expect(state.accounts[1001]?.session.cookie, 'v3hW_2132_sid=UPDATED1');
      expect(state.activeBbsUid, 1001);

      // Unexpected expiration removes active 1001 without promoting fallback
      await vault.removeHepanSession(1001, promoteFallback: false);
      expect(await vault.readHepanSession(), isNull);

      // Background keepalive cookie refresh on 2002 MUST NOT silently activate 2002
      await vault.writeHepanSession(
        _session(2002, 'beta', auth: 't2', cookie: 'v3hW_2132_sid=KA_2002'),
        makeActive: false,
      );
      final afterBg = await vault.readHepanVaultState();
      expect(afterBg.activeBbsUid, isNull);
      expect(afterBg.activeSession, isNull);
      expect(afterBg.accounts[2002]?.session.cookie, 'v3hW_2132_sid=KA_2002');
    });

    test('LinuxFileKeyValueVault encrypts saved passwords at rest & fails closed on tamper',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('fu_linux_enc_');
      addTearDown(() async {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      });

      final credFile = File('${tmpDir.path}/com.fuckuestc.app/credentials.json');
      final vault = SecureVault(backing: LinuxFileKeyValueVault(file: credFile));
      await vault.writeMainAccountCreds(
        const MainAccountCredentials(
          username: 'alice',
          password: 'PlaintextPasswordMustNotAppearOnDisk!',
        ),
      );

      final rawDisk = await credFile.readAsString();
      expect(rawDisk, contains('enc:v1:'));
      expect(rawDisk, isNot(contains('PlaintextPasswordMustNotAppearOnDisk!')));

      // Cold re-open decrypts properly
      final coldVault =
          SecureVault(backing: LinuxFileKeyValueVault(file: credFile));
      final loaded = await coldVault.readMainAccountCreds();
      expect(loaded?.username, 'alice');
      expect(loaded?.password, 'PlaintextPasswordMustNotAppearOnDisk!');

      // Tampering ciphertext fails MAC verification cleanly -> null
      final decoded = jsonDecode(rawDisk) as Map<String, dynamic>;
      final encVal = decoded[SecureVault.mainAccountCredsKey] as String;
      decoded[SecureVault.mainAccountCredsKey] =
          '${encVal.substring(0, encVal.length - 4)}AAAA';
      await credFile.writeAsString(jsonEncode(decoded), flush: true);
      final tamperedVault =
          SecureVault(backing: LinuxFileKeyValueVault(file: credFile));
      expect(await tamperedVault.readMainAccountCreds(), isNull);
    });

    test('stores, reads, clears MainAccountCredentials and redacts toString',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      const creds = MainAccountCredentials(
        username: 'alice',
        password: 'super_secret_password',
      );
      expect(creds.toString(), isNot(contains('super_secret_password')));
      expect(creds.toString(), contains('[REDACTED]'));

      await vault.writeMainAccountCreds(creds);
      expect(await vault.readMainAccountCreds(), creds);

      await vault.clearMainAccountCreds();
      expect(await vault.readMainAccountCreds(), isNull);
    });
  });

  group('OAuthService password login & silent auto-relogin', () {
    test(
        'loginWithPassword saves encrypted credentials locally & auto-relogins when refresh token expires',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      var passwordGrantCount = 0;
      var refreshGrantCount = 0;

      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.fuckuestc.com',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          expect(options.uri.path, '/oauth/token');
          final body = options.data as Map<String, dynamic>;
          final grantType = body['grant_type'];
          if (grantType == 'password') {
            passwordGrantCount++;
            expect(body['username'], 'alice');
            expect(body['password'], 'pw123');
            return _jsonBody(<String, dynamic>{
              'access_token': 'acc_pw_$passwordGrantCount',
              'refresh_token': 'ref_pw_$passwordGrantCount',
              'token_type': 'Bearer',
              'expires_in': 3600,
            });
          }
          if (grantType == 'refresh_token') {
            refreshGrantCount++;
            return _jsonBody(
              <String, dynamic>{
                'error': 'invalid_grant',
                'error_description': 'Refresh token expired',
              },
              statusCode: 400,
            );
          }
          return _jsonBody(<String, dynamic>{'error': 'unsupported'},
              statusCode: 400);
        });

      final oauth = OAuthService(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      final initial = await oauth.loginWithPassword(
        username: 'alice',
        password: 'pw123',
        savePasswordLocally: true,
      );
      expect(initial.accessToken, 'acc_pw_1');
      expect((await vault.readMainAccountCreds())?.username, 'alice');

      // Force tokens to look expired -> refresh fails -> silent password relogin succeeds!
      await vault.writeOAuthTokens(
        initial.copyWith(
          expiresAt: DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
        ),
      );

      final renewed = await oauth.getValidAccessToken();
      expect(refreshGrantCount, 1);
      expect(passwordGrantCount, 2);
      expect(renewed, 'acc_pw_2');
    });

    test('clears saved MainAccountCredentials on INVALID_GRANT to avoid lockout',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeMainAccountCreds(
        const MainAccountCredentials(username: 'alice', password: 'wrong_pw'),
      );

      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.fuckuestc.com',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          return _jsonBody(
            <String, dynamic>{
              'error': 'invalid_grant',
              'error_description': 'Invalid username or password',
            },
            statusCode: 400,
          );
        });

      final oauth = OAuthService(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      final restored = await oauth.tryAutoLoginFromSavedCredentials();
      expect(restored, isNull);
      // Saved password MUST be wiped immediately after invalid_grant.
      expect(await vault.readMainAccountCreds(), isNull);
    });

    test('non-saving password login and PKCE login clear previous user saved credentials',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeMainAccountCreds(
        const MainAccountCredentials(username: 'user_a', password: 'pw_a'),
      );

      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.fuckuestc.com',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          return _jsonBody(<String, dynamic>{
            'access_token': 'acc_user_b',
            'refresh_token': 'ref_user_b',
            'token_type': 'Bearer',
            'expires_in': 3600,
          });
        });

      final oauth = OAuthService(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      await oauth.loginWithPassword(
        username: 'user_b',
        password: 'pw_b',
      );
      expect(await vault.readMainAccountCreds(), isNull);

      await vault.writeMainAccountCreds(
        const MainAccountCredentials(username: 'user_a', password: 'pw_a'),
      );
      await oauth.exchangeAuthorizationCode(
        code: 'auth_code_1',
        redirectUri: 'com.fuckuestc.app://oauth/callback',
        codeVerifier: 'verifier_1234567890',
      );
      expect(await vault.readMainAccountCreds(), isNull);
    });
  });

  group('HepanDirectClient auto-relogin, IPv4 keepalive & multi-account pool',
      () {
    test(
        'auto-relogins expired secondary UID without switching active UID and merges per-UID Set-Cookie',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(
        _session(1001, 'main_acct', auth: 'tok_1001', cookie: 'v3hW_2132_sid=S1'),
      );
      await vault.writeHepanSession(
        _session(2002, 'alt_acct', auth: 'tok_2002_stale', cookie: 'v3hW_2132_sid=S2_OLD'),
        makeActive: false,
        savedLoginUsername: 'alt_acct',
        savedPassword: 'alt_secret',
      );

      var forumPingAttempt = 0;
      var reloginHit = false;

      final hepanDio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.uestc.edu.cn',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          final uriPath = options.uri.path;
          if (uriPath == '/forum.php') {
            forumPingAttempt++;
            if (forumPingAttempt == 1) {
              // Simulate expired legacy Discuz session (contains login form).
              return _htmlBody(
                '<form action="member.php?mod=logging&action=login"></form>',
              );
            }
            return _htmlBody(
              "<html><body>var discuz_uid = '2002';</body></html>",
              extraHeaders: <String, List<String>>{
                'set-cookie': <String>['v3hW_2132_sid=S2_FRESH; path=/'],
              },
            );
          }
          if (uriPath == '/member.php' && options.method == 'GET') {
            return _htmlBody(
              '<form action="member.php?mod=logging&amp;action=login&amp;loginsubmit=yes&amp;loginhash=L1">'
              '<input name="formhash" value="FH123456">'
              '<input name="username" type="text">'
              '<input name="password" type="password">'
              '</form>',
            );
          }
          if (uriPath == '/member.php' && options.method == 'POST') {
            reloginHit = true;
            return _htmlBody(
              "succeedhandle_login('https://bbs.uestc.edu.cn/', '欢迎您回来')",
              extraHeaders: <String, List<String>>{
                'set-cookie': <String>[
                  'v3hW_2132_auth=NEW_AUTH_2002; path=/',
                  'v3hW_2132_sid=S2_LOGIN; path=/',
                ],
              },
            );
          }
          if (uriPath == '/_/auth/adoptLegacyAuth') {
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'authorization': 'tok_2002_fresh',
                'uid': 2002,
                'username': 'alt_acct',
              },
            });
          }
          if (uriPath == '/_/index') {
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'user': <String, dynamic>{
                  'uid': 2002,
                  'username': 'alt_acct',
                },
              },
            });
          }
          if (uriPath.contains('/profile')) {
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'uid': 2002,
                'username': 'alt_acct',
                'online_time': 42,
              },
            });
          }
          return _jsonBody(<String, dynamic>{'code': 0, 'data': <String, dynamic>{}});
        });

      final authService = HepanAuthService(
        config: const AppConfig(),
        vault: vault,
        dio: hepanDio,
      );
      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        authService: authService,
        dio: hepanDio,
      );

      await client.pingLegacyOnlineKeepalive(bbsUid: 2002);

      expect(reloginHit, isTrue);
      expect(forumPingAttempt, 2);

      final updatedVault = await vault.readHepanVaultState();
      // Active account MUST still be 1001!
      expect(updatedVault.activeBbsUid, 1001);
      expect(updatedVault.accounts[1001]?.session.cookie, 'v3hW_2132_sid=S1');
      // Secondary account 2002 MUST have refreshed token + merged Set-Cookie sid!
      expect(updatedVault.accounts[2002]?.session.authorization, 'tok_2002_fresh');
      expect(updatedVault.accounts[2002]?.session.cookie, contains('v3hW_2132_sid=S2_FRESH'));
      expect(updatedVault.accounts[2002]?.hasSavedPassword, isTrue);
    });

    test('background auto-relogin does not revive an account disconnected while relogin is in flight',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(
        _session(2002, 'alt_acct', auth: 'tok_stale'),
        savedLoginUsername: 'alt_acct',
        savedPassword: 'alt_secret',
      );

      final hepanDio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.uestc.edu.cn',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          final uriPath = options.uri.path;
          if (uriPath == '/forum.php') {
            return _htmlBody(
              '<form action="member.php?mod=logging&action=login"></form>',
            );
          }
          if (uriPath == '/member.php' && options.method == 'GET') {
            // Simulate user disconnecting account while relogin is in flight!
            await vault.removeHepanSession(2002);
            return _htmlBody(
              '<form action="member.php?mod=logging&amp;action=login&amp;loginsubmit=yes&amp;loginhash=L1">'
              '<input name="formhash" value="FH1">'
              '<input name="username"><input name="password"></form>',
            );
          }
          if (uriPath == '/member.php' && options.method == 'POST') {
            return _htmlBody(
              "succeedhandle_login('https://bbs.uestc.edu.cn/', 'ok')",
              extraHeaders: <String, List<String>>{
                'set-cookie': <String>['v3hW_2132_auth=REVIVED; path=/'],
              },
            );
          }
          if (uriPath == '/_/auth/adoptLegacyAuth') {
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{'authorization': 'tok_revived'},
            });
          }
          if (uriPath == '/_/index') {
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'user': <String, dynamic>{'uid': 2002, 'username': 'alt_acct'},
              },
            });
          }
          return _jsonBody(<String, dynamic>{'code': 0, 'data': <String, dynamic>{}});
        });

      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        authService: HepanAuthService(
          config: const AppConfig(),
          vault: vault,
          dio: hepanDio,
        ),
        dio: hepanDio,
      );

      await expectLater(
        () => client.pingLegacyOnlineKeepalive(bbsUid: 2002),
        throwsA(isA<HepanSessionExpiredException>()),
      );
      final afterVault = await vault.readHepanVaultState();
      expect(afterVault.accounts.containsKey(2002), isFalse);
    });

    test('createIPv4DirectHttpClient instantiates cleanly', () {
      final client = HepanDirectClient.createIPv4DirectHttpClient();
      expect(client, isNotNull);
      client.close(force: true);
    });

    test('LocalKeepalivePoolNotifier runs 2 UIDs independently & persists both',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      final store = MemoryLocalStore();
      await vault.writeHepanSession(
        _session(1001, 'alpha', auth: 'tok_1'),
      );
      await vault.writeHepanSession(
        _session(2002, 'beta', auth: 'tok_2'),
        makeActive: false,
      );

      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.uestc.edu.cn',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          if (options.path == '/forum.php') {
            return _htmlBody(
              '<html>discuz_uid = \'1001\';</html>',
              extraHeaders: <String, List<String>>{
                'set-cookie': <String>['v3hW_2132_sid=KEEP_OK; path=/'],
              },
            );
          }
          if (options.uri.path.contains('/profile')) {
            final authHdr = options.headers['Authorization']?.toString() ?? '';
            final uid = authHdr == 'tok_2' ? 2002 : 1001;
            return _jsonBody(<String, dynamic>{
              'code': 0,
              'data': <String, dynamic>{
                'uid': uid,
                'online_time': uid == 1001 ? 100 : 250,
              },
            });
          }
          return _jsonBody(<String, dynamic>{'code': 0, 'data': <String, dynamic>{}});
        });

      final container = ProviderContainer(
        overrides: <Override>[
          localStoreProvider.overrideWithValue(store),
          secureVaultProvider.overrideWithValue(vault),
          hepanDirectClientProvider.overrideWithValue(
            HepanDirectClient(
              config: const AppConfig(),
              vault: vault,
              dio: dio,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      // Hydrate auth + pool
      await container.read(authSessionProvider.notifier).hydrate();
      final pool = container.read(localKeepalivePoolProvider.notifier);

      await pool.setEnabledForUid(1001, true);
      await pool.setEnabledForUid(2002, true);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final st1 = container.read(localKeepaliveByUidProvider(1001));
      final st2 = container.read(localKeepaliveByUidProvider(2002));
      expect(st1.enabled, isTrue);
      expect(st2.enabled, isTrue);
      expect(st1.pingSuccessCount, greaterThanOrEqualTo(1));
      expect(st2.pingSuccessCount, greaterThanOrEqualTo(1));
      expect(st1.onlineHours, 100);
      expect(st2.onlineHours, 250);

      final persisted = await store.readLocalKeepaliveUids();
      expect(persisted, containsAll(<int>[1001, 2002]));

      // Turning off 1001 leaves 2002 untouched
      await pool.setEnabledForUid(1001, false);
      expect(container.read(localKeepaliveByUidProvider(1001)).enabled, isFalse);
      expect(container.read(localKeepaliveByUidProvider(2002)).enabled, isTrue);
      expect(await store.readLocalKeepaliveUids(), <int>{2002});
    });
  });

  group('Multi-account & local auto-login widget smoke tests', () {
    testWidgets('LoginScreen renders native password form & save-password toggle',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(
              SecureVault(backing: MemoryKeyValueVault()),
            ),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: const XToastOverlay(child: LoginScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('x_main_username_field')), findsOneWidget);
      expect(find.byKey(const Key('x_main_password_field')), findsOneWidget);
      expect(
        find.byKey(const Key('x_main_save_password_switch')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('x_main_password_login_btn')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'HepanConnectScreen displays multi-account bindings & local save-password switch',
        (tester) async {
      tester.view.physicalSize = const Size(420, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(
        _session(1001, 'alpha', auth: 't1'),
        savedLoginUsername: 'alpha',
        savedPassword: 'pw1',
      );
      await vault.writeHepanSession(
        _session(2002, 'beta', auth: 't2'),
        makeActive: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(vault),
            xNetworkImagesEnabledProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: XToastOverlay(
              child: Consumer(
                builder: (context, ref, _) {
                  final s = ref.watch(authSessionProvider);
                  if (!s.isDemoMode) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      ref.read(authSessionProvider.notifier)
                        ..enterDemoMode()
                        ..updateBootstrapBinding(
                          const BbsBindingInfo(
                            id: 11,
                            bbsUid: 1001,
                            bbsUsername: 'alpha',
                            savedPasswordEnabled: true,
                            credStatus: 'valid',
                          ),
                          bindings: const <BbsBindingInfo>[
                            BbsBindingInfo(
                              id: 11,
                              bbsUid: 1001,
                              bbsUsername: 'alpha',
                              savedPasswordEnabled: true,
                              credStatus: 'valid',
                            ),
                            BbsBindingInfo(
                              id: 12,
                              bbsUid: 2002,
                              bbsUsername: 'beta',
                              isPrimary: false,
                              credStatus: 'valid',
                            ),
                          ],
                        );
                    });
                  }
                  return const HepanConnectScreen();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('云端河畔绑定（已绑 2 个 · 可切换多账号）'), findsOneWidget);
      expect(find.text('+ 添加账号'), findsOneWidget);
      expect(find.text('切换为主账号'), findsOneWidget);
      expect(find.textContaining('本机直连会话（2 个'), findsOneWidget);

      // Switch to Tab 2 (本机直连（密码）) and verify local save-password switch
      await tester.tap(find.text('本机直连（密码）'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('x_hepan_local_save_password_switch')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'HepanToolsScreen renders multi-account selector bar & switches views cleanly',
        (tester) async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(_session(1001, 'alpha', auth: 't1'));
      await vault.writeHepanSession(
        _session(2002, 'beta', auth: 't2'),
        makeActive: false,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            localStoreProvider.overrideWithValue(MemoryLocalStore()),
            secureVaultProvider.overrideWithValue(vault),
            cloudKeepaliveProvider.overrideWith(
              (ref) async => const CloudKeepaliveStatus(
                whitelisted: true,
                bbsBound: true,
                bindingId: 11,
                bbsUid: 1001,
                bbsUsername: 'alpha',
                enabled: true,
                lastStatus: 'ok',
              ),
            ),
          ],
          child: MaterialApp(
            theme: XTheme.build(XThemeMode.light),
            home: XToastOverlay(
              child: Consumer(
                builder: (context, ref, _) {
                  final s = ref.watch(authSessionProvider);
                  if (!s.isDemoMode) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      ref.read(authSessionProvider.notifier)
                        ..enterDemoMode()
                        ..updateBootstrapBinding(
                          const BbsBindingInfo(
                            id: 11,
                            bbsUid: 1001,
                            bbsUsername: 'alpha',
                          ),
                          bindings: const <BbsBindingInfo>[
                            BbsBindingInfo(
                              id: 11,
                              bbsUid: 1001,
                              bbsUsername: 'alpha',
                            ),
                            BbsBindingInfo(
                              id: 12,
                              bbsUid: 2002,
                              bbsUsername: 'beta',
                              isPrimary: false,
                            ),
                          ],
                        );
                    });
                  }
                  return const HepanToolsScreen();
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('tools_account_selector_bar')), findsOneWidget);
      expect(find.text('@alpha'), findsOneWidget);
      expect(find.text('@beta'), findsOneWidget);

      await tester.tap(find.text('@beta'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    test(
        'pingLegacyOnlineKeepalive preserves ulastactivity on normal ping, flushes on demand, and falls back on HTTP 500',
        () async {
      final vault = SecureVault(backing: MemoryKeyValueVault());
      await vault.writeHepanSession(
        _session(
          309110,
          'CheemsaDoge',
          auth: 'tok_309110',
          cookie:
              'v3hW_2132_auth=ok; v3hW_2132_sid=OLD1; v3hW_2132_ulastactivity=orig_valid_tok_1234',
        ),
      );
      final seenCookies = <String>[];
      var callIdx = 0;
      final dio = Dio(
        BaseOptions(
          baseUrl: 'https://bbs.uestc.edu.cn',
          validateStatus: (s) => s != null && s < 600,
        ),
      )..httpClientAdapter = _MockAdapter((options) async {
          seenCookies.add('${options.headers['Cookie'] ?? ''}');
          callIdx++;
          if (callIdx == 1) {
            // Normal ping: server sends a 6h ulastactivity refresh + new sid
            return _htmlBody(
              "<script>var discuz_uid = '309110';</script>",
              extraHeaders: <String, List<String>>{
                'set-cookie': <String>[
                  'v3hW_2132_sid=SID_NORMAL; path=/',
                  'v3hW_2132_ulastactivity=six_hour_refresh_abcdef; path=/',
                ],
              },
            );
          }
          if (callIdx == 2) {
            // Explicit flush ping: succeeds and returns fresh encoded ulastactivity
            return _htmlBody(
              "<script>var discuz_uid = '309110';</script>",
              extraHeaders: <String, List<String>>{
                'set-cookie': <String>[
                  'v3hW_2132_sid=SID_FLUSH; path=/',
                  'v3hW_2132_ulastactivity=fresh_flushed_tok_987654; path=/',
                ],
              },
            );
          }
          if (callIdx == 3) {
            // Explicit flush ping returning HTTP 500 -> should fall back once with unmodified cookie
            return _htmlBody('php error', statusCode: 500);
          }
          return _htmlBody(
            "<script>var discuz_uid = '309110';</script>",
            extraHeaders: <String, List<String>>{
              'set-cookie': <String>[
                'v3hW_2132_sid=SID_FALLBACK; path=/',
              ],
            },
          );
        });
      final client = HepanDirectClient(
        config: const AppConfig(),
        vault: vault,
        dio: dio,
      );

      // 1) Normal ping preserves orig_valid_tok_1234
      await client.pingLegacyOnlineKeepalive(bbsUid: 309110);
      final afterNormal = await vault.readHepanSessionByUid(309110);
      expect(afterNormal!.cookie, contains('v3hW_2132_sid=SID_NORMAL'));
      expect(
        afterNormal.cookie,
        contains('v3hW_2132_ulastactivity=orig_valid_tok_1234'),
      );

      // 2) Flush ping sends ulastactivity=1 and persists fresh encoded token
      await client.pingLegacyOnlineKeepalive(
        bbsUid: 309110,
        syncOltimeFlush: true,
      );
      expect(seenCookies[1], contains('v3hW_2132_ulastactivity=1'));
      final afterFlush = await vault.readHepanSessionByUid(309110);
      expect(afterFlush!.cookie, contains('v3hW_2132_sid=SID_FLUSH'));
      expect(
        afterFlush.cookie,
        contains('v3hW_2132_ulastactivity=fresh_flushed_tok_987654'),
      );

      // 3) Flush ping hitting HTTP 500 automatically retries unmodified cookie and never stores "1"
      await client.pingLegacyOnlineKeepalive(
        bbsUid: 309110,
        syncOltimeFlush: true,
      );
      expect(seenCookies[2], contains('v3hW_2132_ulastactivity=1'));
      expect(
        seenCookies[3],
        contains('v3hW_2132_ulastactivity=fresh_flushed_tok_987654'),
      );
      final afterFallback = await vault.readHepanSessionByUid(309110);
      expect(afterFallback!.cookie, contains('v3hW_2132_sid=SID_FALLBACK'));
      expect(
        afterFallback.cookie,
        contains('v3hW_2132_ulastactivity=fresh_flushed_tok_987654'),
      );
    });

    test('unlimited bindings model parses null max_bindings cleanly', () {
      final boot = AppBootstrap.fromJson(<String, dynamic>{
        'user': <String, dynamic>{'id': 1, 'username': 'tester'},
        'max_bbs_bindings': null,
        'bbs_bindings': List<Map<String, dynamic>>.generate(
          7,
          (i) => <String, dynamic>{
            'id': i + 1,
            'bbs_uid': 300001 + i,
            'bbs_username': 'acct_$i',
            'is_primary': i == 0,
            'cred_status': 'valid',
          },
        ),
      });
      expect(boot.maxBbsBindings, isNull);
      expect(boot.hasMaxBbsBindings, isFalse);
      expect(boot.bbsBindings.length, 7);

      final resp = BbsBindingStatusResponse.fromJson(<String, dynamic>{
        'max_bindings': null,
        'bindings': boot.bbsBindings.map((b) => b.toJson()).toList(),
      });
      expect(resp.maxBindings, isNull);
      expect(resp.hasBindingLimit, isFalse);
      expect(resp.effectiveBindings.length, 7);
    });
  });
}
