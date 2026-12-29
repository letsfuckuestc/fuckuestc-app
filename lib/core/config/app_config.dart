import 'package:meta/meta.dart';

/// Runtime-configurable endpoints and public OAuth client identifiers.
///
/// Never embed user secrets, private tokens, or credentials here.
/// Origins can be overridden at build/run time via `--dart-define`.
@immutable
class AppConfig {
  const AppConfig({
    this.bbsOrigin = defaultBbsOrigin,
    this.accountOrigin = defaultAccountOrigin,
    this.hepanOrigin = defaultHepanOrigin,
    this.oauthClientId = defaultOAuthClientId,
    this.oauthRedirectUri = defaultOAuthRedirectUri,
    this.oauthScopes = defaultOAuthScopes,
    this.appVersion = defaultAppVersion,
    this.userAgent = defaultUserAgent,
  });

  static const String defaultBbsOrigin = 'https://bbs.fuckuestc.com';
  static const String defaultAccountOrigin = 'https://account.fuckuestc.com';
  static const String defaultHepanOrigin = 'https://bbs.uestc.edu.cn';
  static const String defaultOAuthClientId = 'fuckuestc-app';
  static const String defaultOAuthRedirectUri =
      'com.fuckuestc.app://oauth/callback';
  static const String defaultOAuthScopes = 'read write';
  static const String defaultAppVersion = '0.1.0';
  static const String defaultUserAgent = 'FuckUESTC-App/$defaultAppVersion';

  /// Qingshuihepan "Secret Garden" forum ID where anonymous replies are allowed.
  static const int secretGardenForumId = 371;

  /// Android MethodChannel name used to extract `HttpOnly` cookies for
  /// `https://bbs.uestc.edu.cn` from Android WebView `CookieManager`.
  static const String hepanCookiesChannelName =
      'com.fuckuestc.app/hepan_cookies';

  /// Local TTL for direct Hepan `GET /_/post/list` live thread page refreshes.
  static const Duration liveThreadRefreshTtl = Duration(seconds: 60);

  /// Proactive OAuth token refresh window prior to expiry.
  static const Duration oauthRefreshLeeway = Duration(seconds: 60);

  final String bbsOrigin;
  final String accountOrigin;
  final String hepanOrigin;
  final String oauthClientId;
  final String oauthRedirectUri;
  final String oauthScopes;
  final String appVersion;
  final String userAgent;

  /// Builds an [AppConfig] using optional `--dart-define` runtime overrides.
  factory AppConfig.fromEnvironment() {
    String envOr(String value, String fallback) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? fallback : trimmed;
    }

    return AppConfig(
      bbsOrigin: _trimTrailingSlash(
        envOr(
          const String.fromEnvironment('BBS_ORIGIN'),
          defaultBbsOrigin,
        ),
      ),
      accountOrigin: _trimTrailingSlash(
        envOr(
          const String.fromEnvironment('ACCOUNT_ORIGIN'),
          defaultAccountOrigin,
        ),
      ),
      hepanOrigin: _trimTrailingSlash(
        envOr(
          const String.fromEnvironment('HEPAN_ORIGIN'),
          defaultHepanOrigin,
        ),
      ),
      oauthClientId: envOr(
        const String.fromEnvironment('OAUTH_CLIENT_ID'),
        defaultOAuthClientId,
      ),
      oauthRedirectUri: envOr(
        const String.fromEnvironment('OAUTH_REDIRECT_URI'),
        defaultOAuthRedirectUri,
      ),
      oauthScopes: envOr(
        const String.fromEnvironment('OAUTH_SCOPES'),
        defaultOAuthScopes,
      ),
      appVersion: envOr(
        const String.fromEnvironment('APP_VERSION'),
        defaultAppVersion,
      ),
      userAgent: envOr(
        const String.fromEnvironment('APP_USER_AGENT'),
        defaultUserAgent,
      ),
    );
  }

  String get normalizedBbsOrigin => _trimTrailingSlash(bbsOrigin);
  String get normalizedAccountOrigin => _trimTrailingSlash(accountOrigin);
  String get normalizedHepanOrigin => _trimTrailingSlash(hepanOrigin);

  Uri get hepanUri => Uri.parse(normalizedHepanOrigin);

  String get oauthAuthorizeEndpoint =>
      '$normalizedAccountOrigin/oauth/authorize';
  String get oauthTokenEndpoint => '$normalizedAccountOrigin/oauth/token';
  String get oauthDeviceAuthorizationEndpoint =>
      '$normalizedAccountOrigin/oauth/device_authorization';
  String get oauthUserInfoEndpoint => '$normalizedAccountOrigin/oauth/userinfo';

  String avatarUrl(int uid) =>
      uid > 0 ? '$normalizedBbsOrigin/avatar/$uid' : '$normalizedBbsOrigin/avatar/default';

  String attachmentPreviewUrl(int attachmentId, {bool verify = false}) =>
      '$normalizedBbsOrigin/attachment-preview/$attachmentId${verify ? '?verify=1' : ''}';

  String attachmentOriginalUrl(int attachmentId, {bool verify = false}) =>
      '$normalizedBbsOrigin/attachment/$attachmentId${verify ? '?verify=1' : ''}';

  String emojiUrl(String kind, String id) =>
      '$normalizedBbsOrigin/emoji/$kind-$id';

  String hepanThreadUrl(int threadId) => '$normalizedHepanOrigin/thread/$threadId';

  /// Resolves relative media URLs returned by `bbs.fuckuestc.com` into full URLs.
  String resolveBbsUrl(String? raw) {
    final trimmed = (raw ?? '').trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('/')) {
      return '$normalizedBbsOrigin$trimmed';
    }
    return '$normalizedBbsOrigin/$trimmed';
  }

  AppConfig copyWith({
    String? bbsOrigin,
    String? accountOrigin,
    String? hepanOrigin,
    String? oauthClientId,
    String? oauthRedirectUri,
    String? oauthScopes,
    String? appVersion,
    String? userAgent,
  }) {
    return AppConfig(
      bbsOrigin: bbsOrigin ?? this.bbsOrigin,
      accountOrigin: accountOrigin ?? this.accountOrigin,
      hepanOrigin: hepanOrigin ?? this.hepanOrigin,
      oauthClientId: oauthClientId ?? this.oauthClientId,
      oauthRedirectUri: oauthRedirectUri ?? this.oauthRedirectUri,
      oauthScopes: oauthScopes ?? this.oauthScopes,
      appVersion: appVersion ?? this.appVersion,
      userAgent: userAgent ?? this.userAgent,
    );
  }

  static String _trimTrailingSlash(String url) {
    var out = url.trim();
    while (out.endsWith('/')) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is AppConfig &&
            other.bbsOrigin == bbsOrigin &&
            other.accountOrigin == accountOrigin &&
            other.hepanOrigin == hepanOrigin &&
            other.oauthClientId == oauthClientId &&
            other.oauthRedirectUri == oauthRedirectUri &&
            other.oauthScopes == oauthScopes &&
            other.appVersion == appVersion &&
            other.userAgent == userAgent);
  }

  @override
  int get hashCode => Object.hash(
        bbsOrigin,
        accountOrigin,
        hepanOrigin,
        oauthClientId,
        oauthRedirectUri,
        oauthScopes,
        appVersion,
        userAgent,
      );
}
