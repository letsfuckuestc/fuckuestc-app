import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../theme/x_colors.dart';

/// Platform bridge that synchronizes the user's chosen [XSiteIcon] with the
/// OS-level application icon:
/// - **Android**: toggles `<activity-alias>` launcher icons via
///   `PackageManager.setComponentEnabledSetting` on `com.fuckuestc.app/app_icon`.
/// - **Linux**: updates the live GTK window / Dock icon via
///   `gtk_window_set_icon` and writes XDG user icon overrides under
///   `$XDG_DATA_HOME/icons/hicolor/*/apps/fuckuestc-app.png`.
abstract interface class SystemAppIconService {
  Future<bool> applyIcon(
    XSiteIcon icon, {
    bool updateDesktopFiles = true,
  });
}

/// No-op implementation for headless tests and unsupported platforms.
class NoopSystemAppIconService implements SystemAppIconService {
  const NoopSystemAppIconService();

  @override
  Future<bool> applyIcon(
    XSiteIcon icon, {
    bool updateDesktopFiles = true,
  }) async =>
      false;
}

/// Native MethodChannel implementation (`com.fuckuestc.app/app_icon`).
class NativeSystemAppIconService implements SystemAppIconService {
  const NativeSystemAppIconService();

  static const MethodChannel _channel = MethodChannel(
    'com.fuckuestc.app/app_icon',
  );

  @override
  Future<bool> applyIcon(
    XSiteIcon icon, {
    bool updateDesktopFiles = true,
  }) async {
    if (kIsWeb) return false;
    try {
      if (Platform.isAndroid) {
        final ok = await _channel.invokeMethod<bool>(
          'setLauncherIcon',
          <String, dynamic>{'slug': icon.slug},
        );
        return ok ?? false;
      }
      if (Platform.isLinux) {
        final byteData = await rootBundle.load(icon.assetPath);
        final bytes = byteData.buffer.asUint8List(
          byteData.offsetInBytes,
          byteData.lengthInBytes,
        );
        final ok = await _channel.invokeMethod<bool>(
          'setWindowIcon',
          <String, dynamic>{
            'slug': icon.slug,
            'bytes': bytes,
            'updateDesktopFiles': updateDesktopFiles,
          },
        );
        return ok ?? false;
      }
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
    return false;
  }
}
