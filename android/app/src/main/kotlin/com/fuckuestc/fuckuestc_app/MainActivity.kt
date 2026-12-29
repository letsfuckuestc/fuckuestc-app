package com.fuckuestc.fuckuestc_app

import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val HEPAN_COOKIES_CHANNEL = "com.fuckuestc.app/hepan_cookies"
        private const val OAUTH_LINKS_CHANNEL = "com.fuckuestc.app/oauth_links"
        private const val APP_UPDATER_CHANNEL = "com.fuckuestc.app/app_updater"
        private const val NATIVE_SHARE_CHANNEL = "com.fuckuestc.app/native_share"
        private const val APP_ICON_CHANNEL = "com.fuckuestc.app/app_icon"
        private const val ALLOWED_HEPAN_HOST = "bbs.uestc.edu.cn"
        private const val ALLOWED_HEPAN_URL = "https://bbs.uestc.edu.cn"
        private const val REQUEST_CODE_PICK_IMAGE = 9402
        private const val MAX_PICKED_IMAGE_BYTES = 20 * 1024 * 1024

        private val LAUNCHER_ALIASES = linkedMapOf(
            "google" to "com.fuckuestc.fuckuestc_app.LauncherGoogle",
            "boat-google" to "com.fuckuestc.fuckuestc_app.LauncherBoatGoogle",
            "boat-blue" to "com.fuckuestc.fuckuestc_app.LauncherBoatBlue",
            "boat-ink" to "com.fuckuestc.fuckuestc_app.LauncherBoatInk",
            "boat-obsidian" to "com.fuckuestc.fuckuestc_app.LauncherBoatObsidian",
            "ink" to "com.fuckuestc.fuckuestc_app.LauncherInk",
            "obsidian" to "com.fuckuestc.fuckuestc_app.LauncherObsidian",
            "portrait" to "com.fuckuestc.fuckuestc_app.LauncherPortrait",
            "wave-blue" to "com.fuckuestc.fuckuestc_app.LauncherWaveBlue"
        )
    }

    private var oauthLinksChannel: MethodChannel? = null
    private var pendingInitialOAuthUri: String? = null
    private var pendingImagePickResult: MethodChannel.Result? = null

    override fun getInitialRoute(): String {
        // Never pass custom-scheme OAuth callback URIs (`com.fuckuestc.app://oauth/callback?...`)
        // to Flutter's GoRouter — they are handled out-of-band by oauthLinksChannel.
        if (extractOAuthCallbackUri(intent) != null) {
            captureOAuthIntent(intent)
            return "/"
        }
        return super.getInitialRoute() ?: "/"
    }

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

        // Scoped native share, MediaStore gallery export, image clipboard &
        // SAF document image picker bridge (zero third-party native plugins).
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NATIVE_SHARE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveImageToGallery" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val rawName = call.argument<String>("fileName") ?: "qingshuihepan.png"
                        val mimeType = call.argument<String>("mimeType") ?: "image/png"
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("INVALID_BYTES", "Image bytes are empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val saved = savePngToAndroidGallery(bytes, rawName, mimeType)
                            result.success(saved)
                        } catch (err: Exception) {
                            result.error(
                                "GALLERY_SAVE_FAILED",
                                err.message ?: "Failed to save image to gallery",
                                null
                            )
                        }
                    }

                    "shareImage" -> {
                        val rawPath = call.argument<String>("path")?.trim().orEmpty()
                        val mimeType = call.argument<String>("mimeType") ?: "image/png"
                        val text = call.argument<String>("text")
                        val subject = call.argument<String>("subject")
                        try {
                            val shareFile = validateShareCacheFile(rawPath)
                            if (shareFile == null) {
                                result.error(
                                    "FORBIDDEN_PATH",
                                    "Share image must reside inside cacheDir/share/",
                                    null
                                )
                                return@setMethodCallHandler
                            }
                            val contentUri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                shareFile
                            )
                            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                                type = mimeType
                                putExtra(Intent.EXTRA_STREAM, contentUri)
                                if (!text.isNullOrBlank()) {
                                    putExtra(Intent.EXTRA_TEXT, text)
                                }
                                if (!subject.isNullOrBlank()) {
                                    putExtra(Intent.EXTRA_SUBJECT, subject)
                                }
                                clipData = ClipData.newUri(
                                    contentResolver,
                                    shareFile.name,
                                    contentUri
                                )
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            val chooser = Intent.createChooser(
                                sendIntent,
                                subject?.takeIf { it.isNotBlank() } ?: "分享图片"
                            ).apply {
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(chooser)
                            result.success(true)
                        } catch (err: Exception) {
                            result.error(
                                "SHARE_FAILED",
                                err.message ?: "Failed to open Android share sheet",
                                null
                            )
                        }
                    }

                    "copyImageToClipboard" -> {
                        val rawPath = call.argument<String>("path")?.trim().orEmpty()
                        val label = call.argument<String>("label") ?: "Qingshuihepan Share"
                        try {
                            val shareFile = validateShareCacheFile(rawPath)
                            if (shareFile == null) {
                                result.error(
                                    "FORBIDDEN_PATH",
                                    "Clipboard image must reside inside cacheDir/share/",
                                    null
                                )
                                return@setMethodCallHandler
                            }
                            val contentUri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                shareFile
                            )
                            val clipboard =
                                getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                            val clip = ClipData.newUri(contentResolver, label, contentUri)
                            clipboard.setPrimaryClip(clip)
                            result.success(true)
                        } catch (err: Exception) {
                            result.error(
                                "CLIPBOARD_FAILED",
                                err.message ?: "Failed to copy image to clipboard",
                                null
                            )
                        }
                    }

                    "pickImageFile" -> {
                        pendingImagePickResult?.success(null)
                        pendingImagePickResult = result
                        try {
                            val pickIntent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                                addCategory(Intent.CATEGORY_OPENABLE)
                                type = "image/*"
                            }
                            @Suppress("DEPRECATION")
                            startActivityForResult(pickIntent, REQUEST_CODE_PICK_IMAGE)
                        } catch (err: Exception) {
                            pendingImagePickResult = null
                            result.error(
                                "PICK_IMAGE_FAILED",
                                err.message ?: "Failed to open Android document picker",
                                null
                            )
                        }
                    }

                    "revealSavedFile" -> {
                        try {
                            val galleryIntent = Intent(Intent.ACTION_VIEW).apply {
                                type = "image/*"
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(galleryIntent)
                        } catch (_: Exception) {
                            // Best-effort gallery open.
                        }
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }

        // Dynamic Android home-screen launcher icon switcher using <activity-alias>.
        // Enables the target alias BEFORE disabling others so the app always has
        // at least one active LAUNCHER entry and never breaks OAuth MainActivity.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_ICON_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setLauncherIcon" -> {
                        val rawSlug = call.argument<String>("slug")?.trim()?.lowercase().orEmpty()
                        val targetAlias = LAUNCHER_ALIASES[rawSlug]
                        if (targetAlias == null) {
                            result.error("UNKNOWN_ICON", "Unsupported icon slug: $rawSlug", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val pm = packageManager
                            val targetComponent = ComponentName(packageName, targetAlias)
                            val targetEnabled = pm.getComponentEnabledSetting(targetComponent) ==
                                PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                                (rawSlug == "google" &&
                                    pm.getComponentEnabledSetting(targetComponent) ==
                                    PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
                            val othersAllDisabled = LAUNCHER_ALIASES.entries.all { (slug, cls) ->
                                if (slug == rawSlug) return@all true
                                val state = pm.getComponentEnabledSetting(ComponentName(packageName, cls))
                                state == PackageManager.COMPONENT_ENABLED_STATE_DISABLED ||
                                    (slug != "google" && state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
                            }
                            if (targetEnabled && othersAllDisabled) {
                                result.success(true)
                                return@setMethodCallHandler
                            }

                            // 1) Enable target alias FIRST
                            pm.setComponentEnabledSetting(
                                targetComponent,
                                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                                PackageManager.DONT_KILL_APP
                            )
                            // 2) Disable all other aliases AFTER
                            for ((slug, cls) in LAUNCHER_ALIASES) {
                                if (slug == rawSlug) continue
                                pm.setComponentEnabledSetting(
                                    ComponentName(packageName, cls),
                                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                                    PackageManager.DONT_KILL_APP
                                )
                            }
                            result.success(true)
                        } catch (err: Exception) {
                            result.error(
                                "ICON_SWITCH_FAILED",
                                err.message ?: "Failed to update Android launcher icon",
                                null
                            )
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_CODE_PICK_IMAGE) {
            val callback = pendingImagePickResult
            pendingImagePickResult = null
            if (callback == null) return
            if (resultCode != Activity.RESULT_OK) {
                callback.success(null)
                return
            }
            val uri = data?.data
            if (uri == null) {
                callback.success(null)
                return
            }
            try {
                val filename = resolveDisplayName(uri) ?: "image.jpg"
                val bytes = readBoundedBytes(uri, MAX_PICKED_IMAGE_BYTES)
                if (bytes == null || bytes.isEmpty()) {
                    callback.success(null)
                    return
                }
                callback.success(
                    mapOf(
                        "bytes" to bytes,
                        "filename" to filename
                    )
                )
            } catch (err: Exception) {
                callback.error(
                    "PICK_READ_FAILED",
                    err.message ?: "Failed to read selected image",
                    null
                )
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun validateShareCacheFile(rawPath: String): File? {
        if (rawPath.isEmpty()) return null
        val shareFile = File(rawPath).canonicalFile
        val allowedSharePrefix =
            File(cacheDir, "share").canonicalPath + File.separator
        if (!shareFile.path.startsWith(allowedSharePrefix) || !shareFile.isFile) {
            return null
        }
        return shareFile
    }

    private fun sanitizeFileName(rawName: String): String {
        val base = File(rawName).name.replace(Regex("[^A-Za-z0-9._-]"), "_")
        val stripped = base.trimStart('.')
        return if (stripped.isEmpty()) {
            "qingshuihepan_${System.currentTimeMillis()}.png"
        } else {
            stripped
        }
    }

    private fun savePngToAndroidGallery(
        bytes: ByteArray,
        rawName: String,
        mimeType: String
    ): Map<String, Any> {
        val safeName = sanitizeFileName(rawName)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val relativePath = Environment.DIRECTORY_PICTURES + "/Qingshuihepan"
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val resolver = contentResolver
            val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                ?: throw IllegalStateException("MediaStore insert returned null")
            try {
                resolver.openOutputStream(uri)?.use { stream ->
                    stream.write(bytes)
                    stream.flush()
                } ?: throw IllegalStateException("Failed to open MediaStore output stream")
                val finalizeValues = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                resolver.update(uri, finalizeValues, null, null)
                return mapOf(
                    "savedPath" to "$relativePath/$safeName",
                    "savedToGallery" to true
                )
            } catch (err: Exception) {
                runCatching { resolver.delete(uri, null, null) }
                throw err
            }
        }

        @Suppress("DEPRECATION")
        val picturesRoot = Environment.getExternalStoragePublicDirectory(
            Environment.DIRECTORY_PICTURES
        )
        val publicDir = File(picturesRoot, "Qingshuihepan")
        var savedToGallery = false
        val targetDir = if ((publicDir.exists() || publicDir.mkdirs()) && publicDir.canWrite()) {
            savedToGallery = true
            publicDir
        } else {
            val fallback = File(
                getExternalFilesDir(Environment.DIRECTORY_PICTURES) ?: filesDir,
                "Qingshuihepan"
            )
            fallback.mkdirs()
            fallback
        }
        val outFile = File(targetDir, safeName)
        outFile.writeBytes(bytes)
        if (savedToGallery) {
            MediaScannerConnection.scanFile(
                this,
                arrayOf(outFile.absolutePath),
                arrayOf(mimeType),
                null
            )
        }
        return mapOf(
            "savedPath" to outFile.absolutePath,
            "savedToGallery" to savedToGallery
        )
    }

    private fun resolveDisplayName(uri: Uri): String? {
        contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) {
                    val name = cursor.getString(idx)?.trim()
                    if (!name.isNullOrEmpty()) return name
                }
            }
        }
        return null
    }

    private fun readBoundedBytes(uri: Uri, maxBytes: Int): ByteArray? {
        contentResolver.openInputStream(uri)?.use { input ->
            val out = ByteArrayOutputStream()
            val buf = ByteArray(16 * 1024)
            var total = 0
            while (true) {
                val read = input.read(buf)
                if (read <= 0) break
                total += read
                if (total > maxBytes) {
                    throw IllegalArgumentException("Selected image exceeds 20 MB limit")
                }
                out.write(buf, 0, read)
            }
            return out.toByteArray()
        }
        return null
    }

    override fun onNewIntent(intent: Intent) {
        val captured = extractOAuthCallbackUri(intent)
        if (captured != null) {
            // Strip custom-scheme OAuth URI before forwarding to FlutterActivity so
            // GoRouter never sees `com.fuckuestc.app://oauth/callback?...` and crashes
            // with `Page Not Found`.
            val sanitized = Intent(this, MainActivity::class.java).apply {
                action = Intent.ACTION_MAIN
                addCategory(Intent.CATEGORY_LAUNCHER)
            }
            super.onNewIntent(sanitized)
            setIntent(sanitized)
            oauthLinksChannel?.invokeMethod("onCallbackUri", captured)
                ?: run { pendingInitialOAuthUri = captured }
            return
        }
        super.onNewIntent(intent)
        setIntent(intent)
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
