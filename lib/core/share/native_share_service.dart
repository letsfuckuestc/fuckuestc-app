import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// MethodChannel name shared by Android (`MainActivity.kt`) and Linux
/// (`my_application.cc`) native share / clipboard / picker bridges.
const String kNativeShareChannelName = 'com.fuckuestc.app/native_share';

/// Result returned after saving an exported PNG image to gallery / pictures.
@immutable
class ShareSaveResult {
  const ShareSaveResult({
    required this.savedPath,
    this.savedToGallery = false,
  });

  final String savedPath;
  final bool savedToGallery;
}

/// Image bytes + original filename selected via OS-native file/photo picker.
@immutable
class PickedImageFile {
  const PickedImageFile({
    required this.bytes,
    required this.filename,
  });

  final Uint8List bytes;
  final String filename;
}

/// Zero-third-party-plugin cross-platform native share, gallery export,
/// image clipboard, and image picker bridge.
///
/// Override `nativeShareServiceProvider` with a fake implementation in tests.
abstract interface class NativeShareService {
  bool get supportsSystemShareSheet;
  bool get supportsImageClipboard;
  bool get supportsImagePicker;

  Future<ShareSaveResult> saveImageToGallery({
    required Uint8List pngBytes,
    required String fileName,
  });

  Future<bool> shareImage({
    required Uint8List pngBytes,
    required String fileName,
    String? text,
    String? subject,
  });

  Future<bool> copyImageToClipboard({
    required Uint8List pngBytes,
    required String fileName,
  });

  Future<void> revealSavedFile(String filePath);

  Future<PickedImageFile?> pickImageFile();
}

/// Production implementation targeting Android, Linux, and Windows with zero
/// third-party native plugins.
class PlatformNativeShareService implements NativeShareService {
  PlatformNativeShareService({
    MethodChannel? channel,
  }) : _channel = channel ?? const MethodChannel(kNativeShareChannelName);

  final MethodChannel _channel;

  static const int _maxPickedImageBytes = 20 * 1024 * 1024; // 20 MB guard

  @override
  bool get supportsSystemShareSheet =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  @override
  bool get supportsImageClipboard =>
      !kIsWeb && (Platform.isAndroid || Platform.isLinux || Platform.isWindows);

  @override
  bool get supportsImagePicker =>
      !kIsWeb && (Platform.isAndroid || Platform.isLinux || Platform.isWindows);

  @override
  Future<ShareSaveResult> saveImageToGallery({
    required Uint8List pngBytes,
    required String fileName,
  }) async {
    final safeName = sanitizeShareFileName(fileName);
    if (!kIsWeb && Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'saveImageToGallery',
          <String, dynamic>{
            'bytes': pngBytes,
            'fileName': safeName,
            'mimeType': 'image/png',
          },
        );
        final savedPath = (raw?['savedPath'] as String? ?? '').trim();
        final savedToGallery = raw?['savedToGallery'] == true;
        if (savedPath.isNotEmpty) {
          return ShareSaveResult(
            savedPath: savedPath,
            savedToGallery: savedToGallery,
          );
        }
      } catch (_) {
        // Fall through to app-scoped directory fallback below.
      }
      final fallbackDir = await _resolveFallbackSaveDir();
      final out = File(p.join(fallbackDir.path, safeName));
      await out.writeAsBytes(pngBytes, flush: true);
      return ShareSaveResult(savedPath: out.path);
    }

    final targetDir = await _resolveDesktopPicturesDir();
    final outFile = File(p.join(targetDir.path, safeName));
    await outFile.writeAsBytes(pngBytes, flush: true);
    return ShareSaveResult(
      savedPath: outFile.path,
      savedToGallery: true,
    );
  }

  @override
  Future<bool> shareImage({
    required Uint8List pngBytes,
    required String fileName,
    String? text,
    String? subject,
  }) async {
    if (!supportsSystemShareSheet) return false;
    final safeName = sanitizeShareFileName(fileName);
    final shareFile = await _writeShareCacheFile(pngBytes, safeName);
    try {
      final ok = await _channel.invokeMethod<bool>(
        'shareImage',
        <String, dynamic>{
          'path': shareFile.path,
          'mimeType': 'image/png',
          if (text != null && text.trim().isNotEmpty) 'text': text.trim(),
          if (subject != null && subject.trim().isNotEmpty)
            'subject': subject.trim(),
        },
      );
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> copyImageToClipboard({
    required Uint8List pngBytes,
    required String fileName,
  }) async {
    if (!supportsImageClipboard) return false;
    final safeName = sanitizeShareFileName(fileName);
    final shareFile = await _writeShareCacheFile(pngBytes, safeName);

    if (!kIsWeb && Platform.isAndroid) {
      try {
        final ok = await _channel.invokeMethod<bool>(
          'copyImageToClipboard',
          <String, dynamic>{
            'path': shareFile.path,
            'label': safeName,
          },
        );
        return ok == true;
      } catch (_) {
        return false;
      }
    }

    if (!kIsWeb && Platform.isLinux) {
      // Primary: GTK MethodChannel (works natively on both X11 and Wayland).
      try {
        final ok = await _channel.invokeMethod<bool>(
          'copyImageToClipboard',
          <String, dynamic>{'path': shareFile.path},
        );
        if (ok == true) return true;
      } catch (_) {
        // Fallback to CLI tools below for headless/alternate shells.
      }
      return _copyImageLinuxCliFallback(pngBytes, shareFile);
    }

    if (!kIsWeb && Platform.isWindows) {
      return _copyImageWindowsPowerShell(shareFile);
    }

    return false;
  }

  @override
  Future<void> revealSavedFile(String filePath) async {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty || kIsWeb) return;

    if (Platform.isWindows) {
      try {
        await Process.start(
          'explorer.exe',
          <String>['/select,$trimmed'],
          mode: ProcessStartMode.detached,
        );
      } catch (_) {
        // Best-effort shell handoff.
      }
      return;
    }

    if (Platform.isLinux) {
      final target = FileSystemEntity.isDirectorySync(trimmed)
          ? trimmed
          : File(trimmed).parent.path;
      try {
        await Process.start(
          'xdg-open',
          <String>[target],
          mode: ProcessStartMode.detached,
        );
      } catch (_) {
        // Ignore headless environments without xdg-open.
      }
      return;
    }

    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<void>(
          'revealSavedFile',
          <String, dynamic>{'path': trimmed},
        );
      } catch (_) {
        // Best-effort gallery open.
      }
    }
  }

  @override
  Future<PickedImageFile?> pickImageFile() async {
    if (!supportsImagePicker) return null;

    if (!kIsWeb && Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'pickImageFile',
        );
        if (raw == null) return null;
        final rawBytes = raw['bytes'];
        final name = (raw['filename'] as String? ?? 'image.jpg').trim();
        if (rawBytes is Uint8List && rawBytes.isNotEmpty) {
          return PickedImageFile(
            bytes: rawBytes,
            filename: name.isNotEmpty ? name : 'image.jpg',
          );
        }
        return null;
      } catch (_) {
        return null;
      }
    }

    if (!kIsWeb && Platform.isLinux) {
      String? selectedPath;
      try {
        selectedPath = await _channel.invokeMethod<String>('pickImageFile');
      } catch (_) {
        selectedPath = await _pickImageLinuxCliFallback();
      }
      if (selectedPath == null || selectedPath.trim().isEmpty) return null;
      return _readPickedFile(selectedPath.trim());
    }

    if (!kIsWeb && Platform.isWindows) {
      final selectedPath = await _pickImageWindowsPowerShell();
      if (selectedPath == null || selectedPath.trim().isEmpty) return null;
      return _readPickedFile(selectedPath.trim());
    }

    return null;
  }

  Future<PickedImageFile?> _readPickedFile(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    final length = await file.length();
    if (length <= 0 || length > _maxPickedImageBytes) return null;
    final bytes = await file.readAsBytes();
    final filename = p.basename(file.path);
    return PickedImageFile(
      bytes: bytes,
      filename: filename.isNotEmpty ? filename : 'image.png',
    );
  }

  Future<File> _writeShareCacheFile(Uint8List pngBytes, String safeName) async {
    Directory cacheBase;
    try {
      cacheBase = await getApplicationCacheDirectory();
    } catch (_) {
      cacheBase = await getTemporaryDirectory();
    }
    final shareDir = Directory(p.join(cacheBase.path, 'share'));
    await shareDir.create(recursive: true);
    final file = File(p.join(shareDir.path, safeName));
    await file.writeAsBytes(pngBytes, flush: true);
    return file;
  }

  Future<Directory> _resolveDesktopPicturesDir() async {
    if (Platform.isWindows) {
      final userProfile = (Platform.environment['USERPROFILE'] ?? '').trim();
      if (userProfile.isNotEmpty) {
        final dir = Directory(p.join(userProfile, 'Pictures', 'Qingshuihepan'));
        try {
          await dir.create(recursive: true);
          return dir;
        } catch (_) {
          // Fall through.
        }
      }
    } else if (Platform.isLinux) {
      final home = (Platform.environment['HOME'] ?? '').trim();
      if (home.isNotEmpty) {
        final dir = Directory(p.join(home, 'Pictures', 'Qingshuihepan'));
        try {
          await dir.create(recursive: true);
          return dir;
        } catch (_) {
          // Fall through.
        }
      }
    }
    return _resolveFallbackSaveDir();
  }

  Future<Directory> _resolveFallbackSaveDir() async {
    try {
      final downloads = await getDownloadsDirectory();
      if (downloads != null) {
        await downloads.create(recursive: true);
        return downloads;
      }
    } catch (_) {
      // Fallback below.
    }
    try {
      final docs = await getApplicationDocumentsDirectory();
      await docs.create(recursive: true);
      return docs;
    } catch (_) {
      final tmp = Directory(
        p.join(Directory.systemTemp.path, 'Qingshuihepan'),
      );
      await tmp.create(recursive: true);
      return tmp;
    }
  }

  Future<bool> _copyImageLinuxCliFallback(
    Uint8List pngBytes,
    File shareFile,
  ) async {
    final hasWayland =
        (Platform.environment['WAYLAND_DISPLAY'] ?? '').trim().isNotEmpty;
    if (hasWayland) {
      try {
        final proc = await Process.start(
          'wl-copy',
          const <String>['--type', 'image/png'],
        );
        proc.stdin.add(pngBytes);
        await proc.stdin.close();
        final code = await proc.exitCode.timeout(const Duration(seconds: 3));
        if (code == 0) return true;
      } catch (_) {
        // Try xclip below.
      }
    }
    try {
      final result = await Process.run(
        'xclip',
        <String>[
          '-selection',
          'clipboard',
          '-t',
          'image/png',
          '-i',
          shareFile.path,
        ],
      ).timeout(const Duration(seconds: 3));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _pickImageLinuxCliFallback() async {
    try {
      final result = await Process.run(
        'zenity',
        const <String>[
          '--file-selection',
          '--title=选择图片',
          '--file-filter=图片文件 | *.png *.jpg *.jpeg *.webp *.gif *.bmp',
        ],
      );
      if (result.exitCode == 0) {
        final out = (result.stdout as String).trim();
        if (out.isNotEmpty) return out;
      }
    } catch (_) {
      // Zenity not installed.
    }
    return null;
  }

  Future<bool> _copyImageWindowsPowerShell(File shareFile) async {
    try {
      final result = await Process.run(
        'powershell.exe',
        const <String>[
          '-NoProfile',
          '-NonInteractive',
          '-STA',
          '-ExecutionPolicy',
          'Bypass',
          '-WindowStyle',
          'Hidden',
          '-Command',
          r'Add-Type -AssemblyName System.Windows.Forms; '
              r'Add-Type -AssemblyName System.Drawing; '
              r'$img = [System.Drawing.Image]::FromFile($env:FUCKUESTC_CLIP_IMG); '
              r'try { [System.Windows.Forms.Clipboard]::SetImage($img) } '
              r'finally { $img.Dispose() }',
        ],
        environment: <String, String>{
          'FUCKUESTC_CLIP_IMG': shareFile.path,
        },
      ).timeout(const Duration(seconds: 8));
      return result.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  Future<String?> _pickImageWindowsPowerShell() async {
    try {
      final result = await Process.run(
        'powershell.exe',
        const <String>[
          '-NoProfile',
          '-NonInteractive',
          '-STA',
          '-ExecutionPolicy',
          'Bypass',
          '-WindowStyle',
          'Hidden',
          '-Command',
          r'[Console]::OutputEncoding = [System.Text.Encoding]::UTF8; '
              r'Add-Type -AssemblyName System.Windows.Forms; '
              r'$dlg = New-Object System.Windows.Forms.OpenFileDialog; '
              r"$dlg.Title = '选择图片'; "
              r"$dlg.Filter = 'Image Files|*.png;*.jpg;*.jpeg;*.webp;*.gif;*.bmp|All Files|*.*'; "
              r'if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { '
              r'[Console]::Out.Write($dlg.FileName) }',
        ],
        stdoutEncoding: utf8,
      );
      if (result.exitCode != 0) return null;
      final selected = (result.stdout as String).trim();
      return selected.isNotEmpty ? selected : null;
    } catch (_) {
      return null;
    }
  }

  /// Sanitizes user/generated filenames to a safe single-segment basename.
  static String sanitizeShareFileName(
    String raw, {
    String defaultExt = '.png',
  }) {
    final base = p.basename(raw.trim()).replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final stripped = base.replaceAll(RegExp(r'^\.+'), '');
    if (stripped.isEmpty) {
      return 'qingshuihepan_${DateTime.now().millisecondsSinceEpoch}$defaultExt';
    }
    if (!stripped.contains('.')) {
      return '$stripped$defaultExt';
    }
    return stripped;
  }
}
