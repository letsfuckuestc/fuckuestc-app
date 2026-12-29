package com.fuckuestc.fuckuestc_app

import android.content.Intent
import android.net.Uri
import android.webkit.CookieManager
import android.webkit.WebStorage
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val HEPAN_COOKIES_CHANNEL = "com.fuckuestc.app/hepan_cookies"
        private const val OAUTH_LINKS_CHANNEL = "com.fuckuestc.app/oauth_links"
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
