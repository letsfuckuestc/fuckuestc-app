import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../config/app_config.dart';
import 'update_models.dart';

/// Platform runtime environment details used to pick the best release artifact.
@immutable
class UpdatePlatformInfo {
  const UpdatePlatformInfo({
    required this.isAndroid,
    required this.isWindows,
    required this.isLinux,
    this.androidAbis = const <String>[],
    this.linuxAppImagePath,
    this.isInstallDirWritable = false,
    this.isLinuxDebInstall = false,
  });

  final bool isAndroid;
  final bool isWindows;
  final bool isLinux;
  final List<String> androidAbis;
  final String? linuxAppImagePath;
  final bool isInstallDirWritable;
  final bool isLinuxDebInstall;

  bool get prefersAndroidArm64 =>
      androidAbis.isEmpty ||
      androidAbis.any((a) => a.toLowerCase() == 'arm64-v8a');
}

/// Outcome returned after attempting to install a SHA-256 verified update file.
enum InstallOutcomeKind {
  /// Native installer UI was launched (Android PackageInstaller) or detached
  /// self-updater was spawned and app is exiting to relaunch (Windows/Linux).
  launched,

  /// Android requires the user to enable "Install unknown apps" permission first.
  needsAndroidInstallPermission,

  /// Platform or permissions require a guided manual step (e.g., system `.deb`
  /// under `/opt` or read-only `Program Files`).
  manualActionRequired,
}

@immutable
class InstallOutcome {
  const InstallOutcome({
    required this.kind,
    this.message,
    this.command,
  });

  final InstallOutcomeKind kind;
  final String? message;
  final String? command;
}

/// Abstract platform installer bridge so update installation can be verified
/// cleanly in headless unit tests.
abstract interface class UpdateInstaller {
  Future<UpdatePlatformInfo> detectPlatform();

  Future<InstallOutcome> installVerifiedPackage({
    required ReleaseAsset asset,
    required File verifiedFile,
  });

  Future<void> openAndroidInstallPermissionSettings();
}

/// Production cross-platform installer for Android, Windows, and Linux.
class PlatformUpdateInstaller implements UpdateInstaller {
  PlatformUpdateInstaller({
    MethodChannel? androidChannel,
    void Function(int code)? exitProcess,
  })  : _androidChannel = androidChannel ??
            const MethodChannel(AppConfig.appUpdaterChannelName),
        _exitProcess = exitProcess ?? exit;

  final MethodChannel _androidChannel;
  final void Function(int code) _exitProcess;

  @override
  Future<UpdatePlatformInfo> detectPlatform() async {
    if (Platform.isAndroid) {
      var abis = const <String>[];
      try {
        final raw =
            await _androidChannel.invokeMethod<List<dynamic>>('getSupportedAbis');
        if (raw != null) {
          abis = raw.whereType<String>().toList(growable: false);
        }
      } catch (_) {
        abis = const <String>[];
      }
      return UpdatePlatformInfo(
        isAndroid: true,
        isWindows: false,
        isLinux: false,
        androidAbis: abis,
      );
    }

    if (Platform.isWindows) {
      final appDir = Directory(p.dirname(Platform.resolvedExecutable));
      final writable = await _isDirectoryWritable(appDir);
      return UpdatePlatformInfo(
        isAndroid: false,
        isWindows: true,
        isLinux: false,
        isInstallDirWritable: writable,
      );
    }

    if (Platform.isLinux) {
      final appImageEnv = (Platform.environment['APPIMAGE'] ?? '').trim();
      final exePath = Platform.resolvedExecutable;
      final appDir = Directory(p.dirname(exePath));
      if (appImageEnv.isNotEmpty) {
        final appImageFile = File(appImageEnv);
        final writable = await _isDirectoryWritable(appImageFile.parent);
        return UpdatePlatformInfo(
          isAndroid: false,
          isWindows: false,
          isLinux: true,
          linuxAppImagePath: appImageEnv,
          isInstallDirWritable: writable,
        );
      }
      final isDeb = exePath.startsWith('/opt/fuckuestc-app') ||
          exePath.startsWith('/usr/');
      final writable = !isDeb && await _isDirectoryWritable(appDir);
      return UpdatePlatformInfo(
        isAndroid: false,
        isWindows: false,
        isLinux: true,
        isInstallDirWritable: writable,
        isLinuxDebInstall: isDeb,
      );
    }

    return const UpdatePlatformInfo(
      isAndroid: false,
      isWindows: false,
      isLinux: false,
    );
  }

  @override
  Future<void> openAndroidInstallPermissionSettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _androidChannel.invokeMethod<void>('openUnknownSourcesSettings');
    } catch (_) {
      // Best-effort settings handoff.
    }
  }

  @override
  Future<InstallOutcome> installVerifiedPackage({
    required ReleaseAsset asset,
    required File verifiedFile,
  }) async {
    if (!await verifiedFile.exists()) {
      throw const FileSystemException('安装包文件不存在，请重新下载。');
    }

    if (Platform.isAndroid) {
      return _installAndroidApk(verifiedFile);
    }
    if (Platform.isWindows) {
      return _installWindowsUpdate(asset, verifiedFile);
    }
    if (Platform.isLinux) {
      return _installLinuxUpdate(asset, verifiedFile);
    }

    return InstallOutcome(
      kind: InstallOutcomeKind.manualActionRequired,
      message: '已校验完成并保存到：${verifiedFile.path}，请手动打开安装。',
    );
  }

  Future<InstallOutcome> _installAndroidApk(File apkFile) async {
    try {
      final status = await _androidChannel.invokeMethod<String>(
        'installApk',
        <String, dynamic>{'path': apkFile.path},
      );
      if (status == 'NEEDS_PERMISSION') {
        return const InstallOutcome(
          kind: InstallOutcomeKind.needsAndroidInstallPermission,
          message: '请先在系统设置中允许 FuckUESTC 安装未知来源应用，授权后再次点击「立即安装」。',
        );
      }
      return const InstallOutcome(
        kind: InstallOutcomeKind.launched,
        message: '已调起系统安装程序，请按系统提示完成覆盖更新。',
      );
    } on PlatformException catch (err) {
      throw Exception(err.message ?? '调起 Android 安装器失败。');
    }
  }

  Future<InstallOutcome> _installWindowsUpdate(
    ReleaseAsset asset,
    File verifiedFile,
  ) async {
    final exePath = Platform.resolvedExecutable;
    final appDir = Directory(p.dirname(exePath));
    final writable = await _isDirectoryWritable(appDir);

    if (asset.kind == UpdateAssetKind.windowsZip && writable) {
      final workDir = verifiedFile.parent;
      final stageDir = Directory(
        p.join(workDir.path, 'stage_${DateTime.now().millisecondsSinceEpoch}'),
      );
      final scriptFile = File(p.join(workDir.path, 'apply_update.ps1'));
      await scriptFile.writeAsString(_buildWindowsUpdaterScript(), flush: true);

      await Process.start(
        'powershell.exe',
        <String>[
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-WindowStyle',
          'Hidden',
          '-File',
          scriptFile.path,
          '-ParentPid',
          '$pid',
          '-ZipPath',
          verifiedFile.path,
          '-StageDir',
          stageDir.path,
          '-AppDir',
          appDir.path,
          '-ExePath',
          exePath,
        ],
        mode: ProcessStartMode.detached,
      );

      // Exit current process so the detached updater can replace locked DLL/EXE
      // files cleanly and relaunch the upgraded binary.
      Timer(const Duration(milliseconds: 250), () => _exitProcess(0));
      return const InstallOutcome(
        kind: InstallOutcomeKind.launched,
        message: '更新包已校验，正在退出并自动替换为新版本后重启…',
      );
    }

    // Read-only install dir (e.g. Program Files) or MSIX package: reveal file
    // in Explorer so the user can upgrade with UAC / App Installer.
    try {
      await Process.start(
        'explorer.exe',
        <String>['/select,${verifiedFile.path}'],
        mode: ProcessStartMode.detached,
      );
    } catch (_) {
      // Fallback to showing exact path in dialog.
    }
    return InstallOutcome(
      kind: InstallOutcomeKind.manualActionRequired,
      message: '新版本已通过 SHA-256 校验并下载到：\n${verifiedFile.path}\n'
          '当前安装目录需要管理员权限，请解压覆盖或双击打开安装。',
    );
  }

  Future<InstallOutcome> _installLinuxUpdate(
    ReleaseAsset asset,
    File verifiedFile,
  ) async {
    final appImageEnv = (Platform.environment['APPIMAGE'] ?? '').trim();
    final exePath = Platform.resolvedExecutable;
    final appDir = Directory(p.dirname(exePath));

    if (asset.kind == UpdateAssetKind.linuxAppImage && appImageEnv.isNotEmpty) {
      final targetAppImage = File(appImageEnv);
      if (await _isDirectoryWritable(targetAppImage.parent)) {
        await Process.run('chmod', <String>['755', verifiedFile.path]);
        final scriptFile =
            File(p.join(verifiedFile.parent.path, 'apply_appimage.sh'));
        await scriptFile.writeAsString(
          _buildLinuxAppImageUpdaterScript(),
          flush: true,
        );
        await Process.run('chmod', <String>['700', scriptFile.path]);
        await Process.start(
          '/bin/sh',
          <String>[
            scriptFile.path,
            '$pid',
            verifiedFile.path,
            targetAppImage.path,
          ],
          mode: ProcessStartMode.detached,
        );
        Timer(const Duration(milliseconds: 250), () => _exitProcess(0));
        return const InstallOutcome(
          kind: InstallOutcomeKind.launched,
          message: 'AppImage 校验通过，正在原子替换并重启新版本…',
        );
      }
    }

    if (asset.kind == UpdateAssetKind.linuxTarGz &&
        !exePath.startsWith('/opt/fuckuestc-app') &&
        !exePath.startsWith('/usr/') &&
        await _isDirectoryWritable(appDir)) {
      final stageDir = Directory(
        p.join(
          verifiedFile.parent.path,
          'stage_${DateTime.now().millisecondsSinceEpoch}',
        ),
      );
      final scriptFile =
          File(p.join(verifiedFile.parent.path, 'apply_targz.sh'));
      await scriptFile.writeAsString(
        _buildLinuxTarGzUpdaterScript(),
        flush: true,
      );
      await Process.run('chmod', <String>['700', scriptFile.path]);
      await Process.start(
        '/bin/sh',
        <String>[
          scriptFile.path,
          '$pid',
          verifiedFile.path,
          stageDir.path,
          appDir.path,
          exePath,
        ],
        mode: ProcessStartMode.detached,
      );
      Timer(const Duration(milliseconds: 250), () => _exitProcess(0));
      return const InstallOutcome(
        kind: InstallOutcomeKind.launched,
        message: '更新包校验通过，正在替换文件并重启新版本…',
      );
    }

    // System `.deb` install or non-writable path: provide verified path +
    // safe copyable command & try opening parent folder via xdg-open.
    if (asset.kind == UpdateAssetKind.linuxDeb) {
      final quotedPath = _shellSingleQuote(verifiedFile.path);
      final cmd = 'sudo apt install -y $quotedPath';
      return InstallOutcome(
        kind: InstallOutcomeKind.manualActionRequired,
        message: 'Debian 安装包已通过 SHA-256 校验，请在终端执行下方命令完成升级：',
        command: cmd,
      );
    }

    try {
      await Process.start(
        'xdg-open',
        <String>[verifiedFile.parent.path],
        mode: ProcessStartMode.detached,
      );
    } catch (_) {
      // Ignore headless environments without xdg-open.
    }
    return InstallOutcome(
      kind: InstallOutcomeKind.manualActionRequired,
      message: '新版本已通过 SHA-256 校验并保存到：\n${verifiedFile.path}',
    );
  }

  static Future<bool> _isDirectoryWritable(Directory dir) async {
    try {
      if (!await dir.exists()) return false;
      final probe = File(
        p.join(
          dir.path,
          '.fuckuestc_write_probe_${DateTime.now().microsecondsSinceEpoch}',
        ),
      );
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  static String _shellSingleQuote(String raw) {
    return "'${raw.replaceAll("'", "'\\''")}'";
  }

  static String _buildWindowsUpdaterScript() {
    return r'''
param(
  [Parameter(Mandatory=$true)][int]$ParentPid,
  [Parameter(Mandatory=$true)][string]$ZipPath,
  [Parameter(Mandatory=$true)][string]$StageDir,
  [Parameter(Mandatory=$true)][string]$AppDir,
  [Parameter(Mandatory=$true)][string]$ExePath
)
$ErrorActionPreference = 'Stop'
for ($i = 0; $i -lt 40; $i++) {
  if (-not (Get-Process -Id $ParentPid -ErrorAction SilentlyContinue)) { break }
  Start-Sleep -Milliseconds 500
}
if (Test-Path -LiteralPath $StageDir) {
  Remove-Item -LiteralPath $StageDir -Recurse -Force
}
Expand-Archive -LiteralPath $ZipPath -DestinationPath $StageDir -Force
Copy-Item -Path (Join-Path $StageDir '*') -Destination $AppDir -Recurse -Force
Start-Process -FilePath $ExePath -WorkingDirectory $AppDir
Remove-Item -LiteralPath $StageDir -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $ZipPath -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath $MyInvocation.MyCommand.Path -Force -ErrorAction SilentlyContinue
''';
  }

  static String _buildLinuxAppImageUpdaterScript() {
    return r'''#!/bin/sh
set -eu
PARENT_PID="$1"
NEW_FILE="$2"
TARGET_PATH="$3"
i=0
while [ "$i" -lt 40 ]; do
  if ! kill -0 "$PARENT_PID" 2>/dev/null; then
    break
  fi
  sleep 0.5
  i=$((i + 1))
done
chmod 755 "$NEW_FILE"
mv -f "$NEW_FILE" "$TARGET_PATH"
nohup "$TARGET_PATH" >/dev/null 2>&1 &
rm -f "$0"
''';
  }

  static String _buildLinuxTarGzUpdaterScript() {
    return r'''#!/bin/sh
set -eu
PARENT_PID="$1"
ARCHIVE_PATH="$2"
STAGE_DIR="$3"
APP_DIR="$4"
EXE_PATH="$5"
i=0
while [ "$i" -lt 40 ]; do
  if ! kill -0 "$PARENT_PID" 2>/dev/null; then
    break
  fi
  sleep 0.5
  i=$((i + 1))
done
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR"
tar -xzf "$ARCHIVE_PATH" -C "$STAGE_DIR"
cp -a "$STAGE_DIR/." "$APP_DIR/"
nohup "$EXE_PATH" >/dev/null 2>&1 &
rm -rf "$STAGE_DIR" "$ARCHIVE_PATH" "$0"
''';
  }
}
