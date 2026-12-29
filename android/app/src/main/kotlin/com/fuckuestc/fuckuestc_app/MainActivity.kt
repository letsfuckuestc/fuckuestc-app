package com.fuckuestc.fuckuestc_app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val HEPAN_COOKIES_CHANNEL = "com.fuckuestc.app/hepan_cookies"
        private const val OAUTH_LINKS_CHANNEL = "com.fuckuestc.app/oauth_links"
        private const val APP_UPDATER_CHANNEL = "com.fuckuestc.app/app_updater"
        private const val ALLOWED_HEPAN_HOST = "bbs.uestc.edu.cn"
        private const val ALLOWED_HEPAN_URL = "https://bbs.uestc.edu.cn"
    }

    private var oauthLinksChannel: MethodChannel? = null
    private var pendingInitialOAuthUri: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        captureOAuthIntent(intent)

        // Strictly domain-scoped HttpOnly cookie bridge for Qingshuihepan WebView login.
        // Never reads cookies from idas.uestc.edu.cn or any third-party host.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, HEPAN_COOKIES_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getCookies" -> {
                        val rawUrl = call.argument<String>("url") ?: ALLOWED_HEPAN_URL
                        val parsed = runCatching { Uri.parse(rawUrl) }.getOrNull()
                        val scheme = parsed?.scheme?.lowercase()
                        val host = parsed?.host?.lowercase()
                        if (scheme != "https" || host != ALLOWED_HEPAN_HOST) {
                            result.error(
                                "INVALID_ORIGIN",
                                "Cookie extraction is strictly restricted to https://bbs.uestc.edu.cn",
                                null
                            )
                            return@setMethodCallHandler
                        }
                        val manager = CookieManager.getInstance()
                        manager.flush()
                        val cookies = manager.getCookie(ALLOWED_HEPAN_URL)
                        result.success(cookies)
                    }

                    "clearCookies" -> {
                        val manager = CookieManager.getInstance()
                        manager.removeAllCookies {
                            manager.flush()
                            WebStorage.getInstance().deleteAllData()
                            result.success(null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        oauthLinksChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            OAUTH_LINKS_CHANNEL
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialUri" -> {
                        val uri = pendingInitialOAuthUri
                        pendingInitialOAuthUri = null
                        result.success(uri)
                    }

                    else -> result.notImplemented()
                }
            }
        }

        // Scoped native APK installer channel (only serves verified .apk files
        // inside app's own cacheDir/updates or filesDir/updates via FileProvider).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_UPDATER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getSupportedAbis" -> {
                        result.success(Build.SUPPORTED_ABIS.toList())
                    }

                    "openUnknownSourcesSettings" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            val settingsIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(settingsIntent)
                        }
                        result.success(null)
                    }

                    "installApk" -> {
                        val rawPath = call.argument<String>("path")?.trim().orEmpty()
                        if (rawPath.isEmpty()) {
                            result.error("INVALID_PATH", "APK path is empty", null)
                            return@setMethodCallHandler
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            result.success("NEEDS_PERMISSION")
                            return@setMethodCallHandler
                        }
                        try {
                            val apkFile = File(rawPath).canonicalFile
                            val allowedCachePrefix =
                                File(cacheDir, "updates").canonicalPath + File.separator
                            val allowedFilesPrefix =
                                File(filesDir, "updates").canonicalPath + File.separator
                            val inUpdatesDir = apkFile.path.startsWith(allowedCachePrefix) ||
                                apkFile.path.startsWith(allowedFilesPrefix)
                            if (!inUpdatesDir || !apkFile.name.lowercase().endsWith(".apk") || !apkFile.isFile) {
                                result.error(
                                    "FORBIDDEN_PATH",
                                    "APK must reside inside the app updates directory",
                                    null
                                )
                                return@setMethodCallHandler
                            }
                            val contentUri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                apkFile
                            )
                            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(
                                    contentUri,
                                    "application/vnd.android.package-archive"
                                )
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(installIntent)
                            result.success("LAUNCHED")
                        } catch (err: Exception) {
                            result.error(
                                "INSTALL_FAILED",
                                err.message ?: "Failed to launch APK installer",
                                null
                            )
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val captured = extractOAuthCallbackUri(intent)
        if (captured != null) {
            oauthLinksChannel?.invokeMethod("onCallbackUri", captured)
                ?: run { pendingInitialOAuthUri = captured }
        }
    }

    private fun captureOAuthIntent(intent: Intent?) {
        val captured = extractOAuthCallbackUri(intent)
        if (captured != null) {
            pendingInitialOAuthUri = captured
        }
    }

    private fun extractOAuthCallbackUri(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val data = intent.data ?: return null
        if (data.scheme?.equals("com.fuckuestc.app", ignoreCase = true) == true &&
            data.host?.equals("oauth", ignoreCase = true) == true
        ) {
            return data.toString()
        }
        return null
    }
}
