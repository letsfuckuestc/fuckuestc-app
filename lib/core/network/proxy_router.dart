import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:meta/meta.dart';

import '../models/json_helpers.dart';

/// Routing mode for an individual HTTP client stack.
enum ProxyMode {
  direct('direct', '直连（忽略系统代理）'),
  system('system', '跟随系统代理'),
  custom('custom', '自定义 HTTP / SOCKS5 代理');

  const ProxyMode(this.storageKey, this.label);

  final String storageKey;
  final String label;

  static ProxyMode fromStorageKey(String? raw) {
    for (final mode in ProxyMode.values) {
      if (mode.storageKey == raw) return mode;
    }
    return ProxyMode.system;
  }
}

/// Parsed representation of a validated custom proxy URL.
@immutable
class ParsedProxyUrl {
  const ParsedProxyUrl({
    required this.scheme,
    required this.host,
    required this.port,
    this.username,
    this.password,
  });

  final String scheme;
  final String host;
  final int port;
  final String? username;
  final String? password;

  bool get isSocks5 =>
      scheme == 'socks5' || scheme == 'socks5h' || scheme == 'socks';

  bool get isHttp => scheme == 'http' || scheme == 'https';

  /// Formats an `HttpClient.findProxy` directive for HTTP/HTTPS proxies.
  String toHttpFindProxyDirective() => 'PROXY $host:$port';
}

/// Proxy configuration for a single client (`FuckUESTCApiClient` OR `DirectHepanClient`).
@immutable
class ProxyEndpointConfig {
  const ProxyEndpointConfig({
    this.mode = ProxyMode.system,
    this.customUrl = '',
  });

  static const ProxyEndpointConfig direct =
      ProxyEndpointConfig(mode: ProxyMode.direct);
  static const ProxyEndpointConfig system = ProxyEndpointConfig();

  final ProxyMode mode;
  final String customUrl;

  /// Parses and validates [customUrl]. Returns `null` if invalid or empty.
  ParsedProxyUrl? parseCustomUrl() {
    final raw = customUrl.trim();
    if (raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.trim().isEmpty) return null;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' &&
        scheme != 'https' &&
        scheme != 'socks5' &&
        scheme != 'socks5h' &&
        scheme != 'socks') {
      return null;
    }
    final port = uri.hasPort
        ? uri.port
        : (scheme == 'http'
            ? 8080
            : (scheme == 'https' ? 443 : 1080));
    if (port <= 0 || port > 65535) return null;
    String? username;
    String? password;
    if (uri.userInfo.isNotEmpty) {
      final sep = uri.userInfo.indexOf(':');
      if (sep >= 0) {
        username = Uri.decodeComponent(uri.userInfo.substring(0, sep));
        password = Uri.decodeComponent(uri.userInfo.substring(sep + 1));
      } else {
        username = Uri.decodeComponent(uri.userInfo);
      }
    }
    return ParsedProxyUrl(
      scheme: scheme,
      host: uri.host.trim(),
      port: port,
      username: username,
      password: password,
    );
  }

  /// Validates the configuration and returns a user-friendly Chinese error
  /// message if invalid, or `null` if valid.
  String? validate() {
    if (mode != ProxyMode.custom) return null;
    if (customUrl.trim().isEmpty) {
      return '请输入代理地址（例如 http://127.0.0.1:7890 或 socks5://127.0.0.1:1080）。';
    }
    if (parseCustomUrl() == null) {
      return '代理地址格式无效，支持 http://、https://、socks5://、socks5h://。';
    }
    return null;
  }

  factory ProxyEndpointConfig.fromJson(Map<String, dynamic> json) {
    return ProxyEndpointConfig(
      mode: ProxyMode.fromStorageKey(jsonString(json['mode'])),
      customUrl: jsonStringOr(json['custom_url']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'mode': mode.storageKey,
        'custom_url': customUrl,
      };

  ProxyEndpointConfig copyWith({
    ProxyMode? mode,
    String? customUrl,
  }) {
    return ProxyEndpointConfig(
      mode: mode ?? this.mode,
      customUrl: customUrl ?? this.customUrl,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is ProxyEndpointConfig &&
            other.mode == mode &&
            other.customUrl == customUrl);
  }

  @override
  int get hashCode => Object.hash(mode, customUrl);
}

/// Independent dual-channel proxy routing settings:
/// - [fuckuestc] controls Client 1 (`bbs.fuckuestc.com`, `account.fuckuestc.com`)
/// - [hepanDirect] controls Client 2 (`bbs.uestc.edu.cn`, defaults to [ProxyMode.direct]
///   so campus / residential traffic is never accidentally sent over a commercial proxy!)
@immutable
class DualProxyConfig {
  const DualProxyConfig({
    this.fuckuestc = ProxyEndpointConfig.system,
    this.hepanDirect = ProxyEndpointConfig.direct,
  });

  final ProxyEndpointConfig fuckuestc;
  final ProxyEndpointConfig hepanDirect;

  factory DualProxyConfig.fromJson(Map<String, dynamic> json) {
    final c1 = jsonMap(json['fuckuestc']);
    final c2 = jsonMap(json['hepan_direct']);
    return DualProxyConfig(
      fuckuestc:
          c1 != null ? ProxyEndpointConfig.fromJson(c1) : ProxyEndpointConfig.system,
      hepanDirect:
          c2 != null ? ProxyEndpointConfig.fromJson(c2) : ProxyEndpointConfig.direct,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fuckuestc': fuckuestc.toJson(),
        'hepan_direct': hepanDirect.toJson(),
      };

  DualProxyConfig copyWith({
    ProxyEndpointConfig? fuckuestc,
    ProxyEndpointConfig? hepanDirect,
  }) {
    return DualProxyConfig(
      fuckuestc: fuckuestc ?? this.fuckuestc,
      hepanDirect: hepanDirect ?? this.hepanDirect,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other is DualProxyConfig &&
            other.fuckuestc == fuckuestc &&
            other.hepanDirect == hepanDirect);
  }

  @override
  int get hashCode => Object.hash(fuckuestc, hepanDirect);
}

/// Helper applying [ProxyEndpointConfig] to `dart:io` [HttpClient] and [Dio].
abstract final class ProxyRouter {
  /// Returns true for local loopback addresses that must always bypass proxies.
  static bool isLoopbackUri(Uri uri) {
    final host = uri.host.toLowerCase();
    return host == '127.0.0.1' ||
        host == 'localhost' ||
        host == '::1' ||
        host == '[::1]' ||
        host.endsWith('.localhost');
  }

  /// Resolves the `HttpClient.findProxy` directive string for [uri].
  static String resolveFindProxy(
    Uri uri,
    ProxyEndpointConfig config, {
    Map<String, String>? environment,
    @visibleForTesting bool allowLoopbackProxy = false,
  }) {
    if (!allowLoopbackProxy && isLoopbackUri(uri)) return 'DIRECT';
    switch (config.mode) {
      case ProxyMode.direct:
        return 'DIRECT';
      case ProxyMode.system:
        return HttpClient.findProxyFromEnvironment(
          uri,
          environment: environment ?? Platform.environment,
        );
      case ProxyMode.custom:
        final parsed = config.parseCustomUrl();
        if (parsed == null) return 'DIRECT';
        if (parsed.isSocks5) {
          // SOCKS5 is handled via HttpClient.connectionFactory below.
          return 'DIRECT';
        }
        return parsed.toHttpFindProxyDirective();
    }
  }

  /// Builds a fresh `dart:io` [HttpClient] configured strictly according to [config].
  static HttpClient createHttpClient(
    ProxyEndpointConfig config, {
    Map<String, String>? environment,
    @visibleForTesting bool allowLoopbackProxy = false,
    @visibleForTesting
    bool Function(X509Certificate cert, String host, int port)?
        badCertificateCallback,
  }) {
    final client = HttpClient();
    if (badCertificateCallback != null) {
      client.badCertificateCallback = badCertificateCallback;
    }
    client.findProxy = (Uri uri) => resolveFindProxy(
          uri,
          config,
          environment: environment,
          allowLoopbackProxy: allowLoopbackProxy,
        );

    if (config.mode == ProxyMode.custom) {
      final parsed = config.parseCustomUrl();
      if (parsed != null) {
        if (parsed.isHttp &&
            parsed.username != null &&
            parsed.username!.isNotEmpty) {
          client.addProxyCredentials(
            parsed.host,
            parsed.port,
            '',
            HttpClientBasicCredentials(
              parsed.username!,
              parsed.password ?? '',
            ),
          );
        } else if (parsed.isSocks5) {
          client.connectionFactory = (
            Uri uri,
            String? proxyHost,
            int? proxyPort,
          ) {
            if (!allowLoopbackProxy && isLoopbackUri(uri)) {
              return Socket.startConnect(uri.host, uri.port);
            }
            return _connectViaSocks5(
              uri,
              parsed,
              badCertificateCallback: badCertificateCallback,
            );
          };
        }
      }
    }
    return client;
  }

  /// Installs an [IOHttpClientAdapter] on [dio] backed by [config].
  static void applyToDio(
    Dio dio,
    ProxyEndpointConfig config, {
    Map<String, String>? environment,
    @visibleForTesting bool allowLoopbackProxy = false,
    @visibleForTesting
    bool Function(X509Certificate cert, String host, int port)?
        badCertificateCallback,
  }) {
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => createHttpClient(
        config,
        environment: environment,
        allowLoopbackProxy: allowLoopbackProxy,
        badCertificateCallback: badCertificateCallback,
      ),
    );
  }

  /// Minimal RFC 1928 SOCKS5 TCP tunnel supporting no-auth and username/password
  /// (RFC 1929) + TLS upgrade for HTTPS targets.
  ///
  /// Uses a single non-cancelled [StreamSubscription] during the handshake so
  /// the underlying TCP socket is never shut down or double-listened:
  /// - For HTTPS, calls [SecureSocket.secure] which detaches the live raw socket
  ///   into a fresh [SecureSocket].
  /// - For HTTP, returns [_Socks5RelaySocket] backed by the same live subscription.
  static Future<ConnectionTask<Socket>> _connectViaSocks5(
    Uri targetUri,
    ParsedProxyUrl proxy, {
    bool Function(X509Certificate cert, String host, int port)?
        badCertificateCallback,
  }) async {
    final targetPort = targetUri.hasPort
        ? targetUri.port
        : (targetUri.scheme.toLowerCase() == 'https' ? 443 : 80);
    final rawSocket = await Socket.connect(
      proxy.host,
      proxy.port,
      timeout: const Duration(seconds: 15),
    );

    final buffer = <int>[];
    Completer<void>? dataSignal;
    Object? streamError;
    StackTrace? streamStack;
    var streamDone = false;

    void notifyWaiter() {
      final signal = dataSignal;
      if (signal != null && !signal.isCompleted) {
        dataSignal = null;
        signal.complete();
      }
    }

    late final StreamSubscription<Uint8List> sub;
    sub = rawSocket.listen(
      (Uint8List chunk) {
        buffer.addAll(chunk);
        notifyWaiter();
      },
      onError: (Object err, StackTrace st) {
        streamError = err;
        streamStack = st;
        notifyWaiter();
      },
      onDone: () {
        streamDone = true;
        notifyWaiter();
      },
      cancelOnError: false,
    );

    Future<List<int>> readExact(int count) async {
      while (buffer.length < count) {
        if (streamError != null) {
          Error.throwWithStackTrace(streamError!, streamStack ?? StackTrace.current);
        }
        if (streamDone) {
          throw const SocketException('SOCKS5 proxy closed connection early');
        }
        final waiter = Completer<void>();
        dataSignal = waiter;
        await waiter.future;
      }
      final out = buffer.sublist(0, count);
      buffer.removeRange(0, count);
      return out;
    }

    try {
      final hasCreds = (proxy.username ?? '').isNotEmpty;
      // 1) Greeting: VER=5, NMETHODS, METHODS (0x00=no-auth, 0x02=user/pass)
      rawSocket.add(
        hasCreds ? <int>[0x05, 0x02, 0x00, 0x02] : <int>[0x05, 0x01, 0x00],
      );
      await rawSocket.flush();

      final greetingReply = await readExact(2);
      if (greetingReply[0] != 0x05) {
        throw const SocketException('Invalid SOCKS5 greeting version');
      }
      final method = greetingReply[1];
      if (method == 0x02 && hasCreds) {
        final userBytes = utf8.encode(proxy.username!);
        final passBytes = utf8.encode(proxy.password ?? '');
        rawSocket.add(<int>[
          0x01,
          userBytes.length,
          ...userBytes,
          passBytes.length,
          ...passBytes,
        ]);
        await rawSocket.flush();
        final authReply = await readExact(2);
        if (authReply[1] != 0x00) {
          throw const SocketException('SOCKS5 proxy authentication failed');
        }
      } else if (method != 0x00) {
        throw SocketException('Unsupported SOCKS5 auth method: $method');
      }

      // 2) CONNECT request using DOMAINNAME (0x03) so DNS resolves at proxy (socks5h).
      final hostBytes = utf8.encode(targetUri.host);
      if (hostBytes.length > 255) {
        throw const SocketException('Target hostname too long for SOCKS5');
      }
      rawSocket.add(<int>[
        0x05, // VER
        0x01, // CMD = CONNECT
        0x00, // RSV
        0x03, // ATYP = DOMAINNAME
        hostBytes.length,
        ...hostBytes,
        (targetPort >> 8) & 0xFF,
        targetPort & 0xFF,
      ]);
      await rawSocket.flush();

      final head = await readExact(4);
      if (head[0] != 0x05 || head[1] != 0x00) {
        throw SocketException('SOCKS5 CONNECT failed with code ${head[1]}');
      }
      final atyp = head[3];
      if (atyp == 0x01) {
        await readExact(4 + 2);
      } else if (atyp == 0x03) {
        final lenByte = await readExact(1);
        await readExact(lenByte[0] + 2);
      } else if (atyp == 0x04) {
        await readExact(16 + 2);
      } else {
        throw SocketException('Invalid SOCKS5 address type $atyp');
      }

      if (targetUri.scheme.toLowerCase() == 'https') {
        // Keep `sub` alive (never cancel!) so `SecureSocket.secure` cleanly
        // detaches the underlying RawSocket into a brand-new SecureSocket.
        final secure = await SecureSocket.secure(
          rawSocket,
          host: targetUri.host,
          onBadCertificate: badCertificateCallback != null
              ? (X509Certificate cert) =>
                  badCertificateCallback(cert, targetUri.host, targetPort)
              : null,
        );
        return ConnectionTask.fromSocket<Socket>(
          Future<Socket>.value(secure),
          secure.destroy,
        );
      }

      // Plain HTTP: hand the live subscription + any unread bytes to a relay Socket.
      sub.pause();
      final relay = _Socks5RelaySocket(
        rawSocket,
        sub,
        initialBuffer: buffer.isEmpty ? null : Uint8List.fromList(buffer),
        initialDone: streamDone,
        initialError: streamError,
        initialStack: streamStack,
      );
      return ConnectionTask.fromSocket<Socket>(
        Future<Socket>.value(relay),
        relay.destroy,
      );
    } catch (_) {
      unawaited(sub.cancel());
      rawSocket.destroy();
      rethrow;
    }
  }
}

/// Single-subscription [Socket] adapter relaying traffic from an already-listened
/// TCP socket after the SOCKS5 handshake completes (used for plain HTTP targets).
class _Socks5RelaySocket extends Stream<Uint8List> implements Socket {
  _Socks5RelaySocket(
    this._inner,
    this._upstreamSub, {
    Uint8List? initialBuffer,
    bool initialDone = false,
    Object? initialError,
    StackTrace? initialStack,
  }) {
    _controller = StreamController<Uint8List>(
      onListen: () {
        if (initialBuffer != null && initialBuffer.isNotEmpty) {
          _controller.add(initialBuffer);
        }
        if (initialError != null) {
          _controller.addError(initialError, initialStack);
        }
        if (initialDone) {
          unawaited(_controller.close());
          return;
        }
        _upstreamSub.onData(_controller.add);
        _upstreamSub.onError(_controller.addError);
        _upstreamSub.onDone(_controller.close);
        _upstreamSub.resume();
      },
      onPause: _upstreamSub.pause,
      onResume: _upstreamSub.resume,
      onCancel: _upstreamSub.cancel,
    );
  }

  final Socket _inner;
  final StreamSubscription<Uint8List> _upstreamSub;
  late final StreamController<Uint8List> _controller;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return _controller.stream.listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  Encoding get encoding => _inner.encoding;

  @override
  set encoding(Encoding value) => _inner.encoding = value;

  @override
  InternetAddress get address => _inner.address;

  @override
  int get port => _inner.port;

  @override
  InternetAddress get remoteAddress => _inner.remoteAddress;

  @override
  int get remotePort => _inner.remotePort;

  @override
  void add(List<int> data) => _inner.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _inner.addError(error, stackTrace);

  @override
  Future<dynamic> addStream(Stream<List<int>> stream) =>
      _inner.addStream(stream);

  @override
  Future<dynamic> close() => _inner.close();

  @override
  void destroy() {
    unawaited(_upstreamSub.cancel());
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
    _inner.destroy();
  }

  @override
  Future<dynamic> get done => _inner.done;

  @override
  Future<dynamic> flush() => _inner.flush();

  @override
  Uint8List getRawOption(RawSocketOption option) => _inner.getRawOption(option);

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _inner.setOption(option, enabled);

  @override
  void setRawOption(RawSocketOption option) => _inner.setRawOption(option);

  @override
  void write(Object? object) => _inner.write(object);

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) =>
      _inner.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => _inner.writeln(object);
}
