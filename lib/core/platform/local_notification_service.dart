import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Platform bridge delivering native OS heads-up notifications & Android
/// launcher icon notification badges ("桌面消息小点 + 系统通知弹窗"):
/// - **Android**: native `NotificationManager` + `NotificationChannel`
///   (`IMPORTANCE_HIGH`, `setShowBadge(true)`) + `POST_NOTIFICATIONS` permission
///   on Android 13+, plus deep-link route delivery on tap.
/// - **Linux**: non-blocking freedesktop notification via `notify-send` on
///   `com.fuckuestc.app/local_notifications`.
/// - **Windows**: native Windows 10/11 Toast via WinRT PowerShell runner using
///   environment variables (zero command/string injection).
abstract interface class LocalNotificationService {
  Future<bool> ensurePermission({bool requestIfNeeded = false});

  Future<bool> showMessageNotification({
    required int id,
    required String title,
    required String body,
    required String route,
    required int unreadCount,
    bool silent = false,
  });

  Future<void> clearAll();

  Future<String?> takeInitialRoute();

  void setOnNotificationTap(void Function(String route)? handler);
}

/// Safe no-op implementation used inside headless `flutter test` & web.
class NoopLocalNotificationService implements LocalNotificationService {
  const NoopLocalNotificationService();

  @override
  Future<bool> ensurePermission({bool requestIfNeeded = false}) async => true;

  @override
  Future<bool> showMessageNotification({
    required int id,
    required String title,
    required String body,
    required String route,
    required int unreadCount,
    bool silent = false,
  }) async =>
      false;

  @override
  Future<void> clearAll() async {}

  @override
  Future<String?> takeInitialRoute() async => null;

  @override
  void setOnNotificationTap(void Function(String route)? handler) {}
}

/// Native platform channel implementation (`com.fuckuestc.app/local_notifications`).
class NativeLocalNotificationService implements LocalNotificationService {
  NativeLocalNotificationService() {
    if (!kIsWeb && Platform.isAndroid) {
      _channel.setMethodCallHandler(_handleChannelCall);
    }
  }

  static const MethodChannel _channel = MethodChannel(
    'com.fuckuestc.app/local_notifications',
  );

  void Function(String route)? _onTap;

  Future<dynamic> _handleChannelCall(MethodCall call) async {
    if (call.method == 'onNotificationTap' && call.arguments is String) {
      final route = (call.arguments as String).trim();
      if (route.startsWith('/')) {
        _onTap?.call(route);
      }
    }
  }

  @override
  void setOnNotificationTap(void Function(String route)? handler) {
    _onTap = handler;
  }

  @override
  Future<String?> takeInitialRoute() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final route = await _channel.invokeMethod<String>('getInitialRoute');
      final clean = route?.trim();
      if (clean != null && clean.startsWith('/')) return clean;
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
    return null;
  }

  @override
  Future<bool> ensurePermission({bool requestIfNeeded = false}) async {
    if (kIsWeb) return false;
    if (!Platform.isAndroid) return true;
    try {
      final granted = await _channel.invokeMethod<bool>(
        'ensurePermission',
        <String, dynamic>{'request': requestIfNeeded},
      );
      return granted ?? false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> showMessageNotification({
    required int id,
    required String title,
    required String body,
    required String route,
    required int unreadCount,
    bool silent = false,
  }) async {
    if (kIsWeb) return false;
    final cleanTitle = title.trim().isEmpty ? '清水河畔新消息' : title.trim();
    final cleanBody = body.trim();
    final safeRoute = route.trim().startsWith('/') ? route.trim() : '/notifications';
    try {
      if (Platform.isAndroid || Platform.isLinux) {
        final ok = await _channel.invokeMethod<bool>(
          'showNotification',
          <String, dynamic>{
            'id': id,
            'title': cleanTitle,
            'body': cleanBody,
            'route': safeRoute,
            'unreadCount': unreadCount.clamp(0, 9999),
            'silent': silent,
          },
        );
        return ok ?? false;
      }
      if (Platform.isWindows && !silent) {
        return await _showWindowsToast(cleanTitle, cleanBody);
      }
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
    return false;
  }

  @override
  Future<void> clearAll() async {
    if (kIsWeb) return;
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('clearNotifications');
    } catch (_) {
      // Best-effort clear.
    }
  }

  Future<bool> _showWindowsToast(String title, String body) async {
    try {
      const script = r'''
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] > $null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] > $null
$xml = New-Object Windows.Data.Xml.Dom.XmlDocument
$xml.LoadXml('<toast><visual><binding template="ToastText02"><text id="1"></text><text id="2"></text></binding></visual></toast>')
$nodes = $xml.GetElementsByTagName('text')
$nodes.Item(0).AppendChild($xml.CreateTextNode($env:FU_NOTIF_TITLE)) > $null
$nodes.Item(1).AppendChild($xml.CreateTextNode($env:FU_NOTIF_BODY)) > $null
$toast = [Windows.UI.Notifications.ToastNotification]::new($xml)
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('清水河畔').Show($toast)
''';
      final res = await Process.run(
        'powershell',
        <String>[
          '-NoProfile',
          '-NonInteractive',
          '-WindowStyle',
          'Hidden',
          '-Command',
          script,
        ],
        environment: <String, String>{
          'FU_NOTIF_TITLE': title,
          'FU_NOTIF_BODY': body,
        },
      ).timeout(const Duration(seconds: 4));
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }
}
