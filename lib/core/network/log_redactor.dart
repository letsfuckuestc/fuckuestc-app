import 'package:dio/dio.dart';

/// Sensitive credential and cookie redaction utilities ported from `fu` CLI
/// and extended for Qingshuihepan (`v3hW_*`, `newbbs_*`) cookies.
abstract final class LogRedactor {
  static const Set<String> sensitiveHeaderNames = <String>{
    'authorization',
    'proxy-authorization',
    'cookie',
    'set-cookie',
    'x-csrf-token',
    'x-api-key',
  };

  static final RegExp _bearerBasicRe = RegExp(
    r'\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]+',
    caseSensitive: false,
  );

  static final RegExp _tokenPrefixRe = RegExp(
    r'\b(mcp_oauth_|mcp_refresh_|mcp_dev_|fuk_|bbs_)[A-Za-z0-9._~+/=-]{4,}',
  );

  /// Matches Qingshuihepan Discuz (`v3hW_*`) and NewBBS (`newbbs_*`) cookie
  /// assignments or bare token values.
  static final RegExp _hepanCookieAssignRe = RegExp(
    r'\b(v3hW_[A-Za-z0-9_]*|newbbs_[A-Za-z0-9_]*)=([^;\s&"\x27]+)',
    caseSensitive: false,
  );

  static final RegExp _hepanPrefixBareRe = RegExp(
    r'\b(v3hW_|newbbs_)[A-Za-z0-9._~+/=-]{3,}',
    caseSensitive: false,
  );

  static final RegExp _headerLineRe = RegExp(
    r'^(\s*(?:authorization|proxy-authorization|cookie|set-cookie|x-csrf-token|x-api-key)\s*:\s*)(.+)$',
    caseSensitive: false,
    multiLine: true,
  );

  static final RegExp _jsonSecretFieldRe = RegExp(
    r'("(?:access_token|refresh_token|device_code|client_secret|password|authorization|cookie|set_cookie|code_verifier|token|key)"\s*:\s*")([^"]+)(")',
    caseSensitive: false,
  );

  static final RegExp _formSecretFieldRe = RegExp(
    r'\b(access_token|refresh_token|device_code|client_secret|password|code_verifier|authorization|cookie)=([^&\s]+)',
    caseSensitive: false,
  );

  /// Redacts tokens, cookies, Authorization headers, and secret JSON/form fields.
  static String redactText(String text) {
    if (text.isEmpty) return text;
    var out = text;
    out = out.replaceAllMapped(_headerLineRe, (m) {
      final prefix = m.group(1) ?? '';
      final value = (m.group(2) ?? '').trim();
      if (prefix.toLowerCase().contains('authorization') &&
          value.contains(' ')) {
        final scheme = value.split(' ').first;
        if (scheme.toLowerCase() == 'bearer' ||
            scheme.toLowerCase() == 'basic') {
          return '$prefix$scheme [REDACTED]';
        }
      }
      return '$prefix[REDACTED]';
    });
    out = out.replaceAllMapped(_bearerBasicRe, (m) => '${m.group(1)} [REDACTED]');
    out = out.replaceAllMapped(_tokenPrefixRe, (m) => '${m.group(1)}[REDACTED]');
    out = out.replaceAllMapped(
      _hepanCookieAssignRe,
      (m) => '${m.group(1)}=[REDACTED]',
    );
    out = out.replaceAllMapped(
      _hepanPrefixBareRe,
      (m) => '${m.group(1)}[REDACTED]',
    );
    out = out.replaceAllMapped(
      _jsonSecretFieldRe,
      (m) => '${m.group(1)}[REDACTED]${m.group(3)}',
    );
    out = out.replaceAllMapped(
      _formSecretFieldRe,
      (m) => '${m.group(1)}=[REDACTED]',
    );
    return out;
  }

  /// Returns a redacted copy of HTTP headers safe for diagnostics/logging.
  static Map<String, String> redactHeaders(Map<String, dynamic> headers) {
    final safe = <String, String>{};
    for (final entry in headers.entries) {
      final key = entry.key;
      final value = entry.value?.toString() ?? '';
      final lower = key.toLowerCase();
      if (sensitiveHeaderNames.contains(lower)) {
        if (lower == 'authorization' && value.contains(' ')) {
          final scheme = value.split(' ').first;
          if (scheme.toLowerCase() == 'bearer' ||
              scheme.toLowerCase() == 'basic') {
            safe[key] = '$scheme [REDACTED]';
            continue;
          }
        }
        safe[key] = '[REDACTED]';
      } else {
        safe[key] = redactText(value);
      }
    }
    return safe;
  }

  /// Produces a short non-sensitive preview of a token for UI diagnostics.
  static String? maskTokenPreview(String? token) {
    final cleaned = (token ?? '').trim();
    if (cleaned.isEmpty) return null;
    for (final prefix in const <String>[
      'mcp_oauth_',
      'mcp_refresh_',
      'fuk_',
      'bbs_',
      'v3hW_',
      'newbbs_',
    ]) {
      if (cleaned.startsWith(prefix)) {
        final rest = cleaned.substring(prefix.length);
        final head = rest.length > 4 ? rest.substring(0, 4) : rest;
        return '$prefix$head...';
      }
    }
    if (cleaned.length <= 8) return '***';
    return '${cleaned.substring(0, 4)}...';
  }
}

/// Optional Dio interceptor emitting strictly redacted request/response lines.
class RedactingLogInterceptor extends Interceptor {
  RedactingLogInterceptor({required this.sink});

  final void Function(String line) sink;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final safeUri = LogRedactor.redactText(options.uri.toString());
    final safeHeaders = LogRedactor.redactHeaders(options.headers);
    sink('[HTTP ->] ${options.method} $safeUri headers=$safeHeaders');
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final safeUri =
        LogRedactor.redactText(response.requestOptions.uri.toString());
    sink('[HTTP <-] ${response.statusCode} $safeUri');
    handler.next(response);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    final safeUri = LogRedactor.redactText(err.requestOptions.uri.toString());
    final safeMsg = LogRedactor.redactText(err.message ?? err.type.name);
    sink('[HTTP !!] ${err.response?.statusCode ?? '-'} $safeUri $safeMsg');
    handler.next(err);
  }
}
