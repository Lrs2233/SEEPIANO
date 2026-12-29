package com.seepiano.app

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

/**
 * SEEPIANO Android 宿主：
 *  - "midi_waterfall/android" MethodChannel：
 *      pickFile(extensions) -> SAF 选文件（复制到 app 私有目录，返回绝对路径）
 *      takePendingOpen()    -> 启动 intent 带来的待打开文件路径
 *      openedFile(path)     -> （原生 → Dart）运行中收到 VIEW / SEND intent 的新文件
 *  - VIEW / SEND（"用其他应用打开 / 分享"）→ 复制到 filesDir/picked/ → 交给 Dart
 */
class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 全面屏：允许内容铺进刘海/挖孔区域（Android 15 上非悬浮窗口只允许 ALWAYS）
        val lp = window.attributes
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            lp.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            lp.layoutInDisplayCutoutMode =
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        window.attributes = lp
        // 状态栏 / 导航栏透明：内容在系统栏与挖孔区域下面照常绘制
        @Suppress("DEPRECATION")
        window.statusBarColor = android.graphics.Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.navigationBarColor = android.graphics.Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
    }

    private var channel: MethodChannel? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingOpenPath: String? = null
    private var lastHandledUri: String? = null

    private val pickRequestCode = 4711
    private val permissionRequestCode = 4712
    private val notificationRequestCode = 4713
    private var pendingPermissionResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "midi_waterfall/android")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "pickFile" -> {
                    val exts = call.argument<List<String>>("extensions") ?: emptyList()
                    launchPicker(exts, result)
                }
                "takePendingOpen" -> {
                    val p = pendingOpenPath
                    pendingOpenPath = null
                    result.success(p)
                }
                "getFilesDir" -> result.success(filesDir.absolutePath)
                "hasFilePermission" -> result.success(hasAllFilesAccess())
                "requestFilePermission" -> requestFilePermission(result)
                "startPlaybackService" -> {
                    startPlaybackServiceCompat()
                    result.success(null)
                }
                "stopPlaybackService" -> {
                    stopService(Intent(this, PlaybackService::class.java))
                    result.success(null)
                }
                "openUrl" -> {
                    val url = call.arguments as? String
                    if (url.isNullOrEmpty()) {
                        result.success(false)
                    } else {
                        try {
                            val i = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                            startActivity(i)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        // 冷启动时由 intent 带来的文件：先存起来，等 Dart 调 takePendingOpen()。
        handleIncoming(intent, notifyDart = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncoming(intent, notifyDart = true)
    }

    private fun launchPicker(exts: List<String>, result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("busy", "picker already open", null)
            return
        }
        pendingPickResult = result
        // MIDI / SF2 的 MIME 类型在各方 provider 里不一致，这里不过滤，
        // Dart 侧会按扩展名校验并在不属于允许格式时提示。
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent, pickRequestCode)
        } catch (e: Exception) {
            pendingPickResult = null
            result.error("pick_failed", e.message ?: "无法打开系统文件选择器", null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == permissionRequestCode) {
            val r = pendingPermissionResult
            pendingPermissionResult = null
            r?.success(hasAllFilesAccess())
            return
        }
        if (requestCode != pickRequestCode) return
        val result = pendingPickResult
        pendingPickResult = null
        if (resultCode == Activity.RESULT_OK && data?.data != null) {
            val path = runCatching { copyUriToFiles(data.data!!) }.getOrNull()
            result?.success(path)
        } else {
            result?.success(null)
        }
    }

    private fun handleIncoming(intent: Intent?, notifyDart: Boolean) {
        if (intent == null) return
        val uri: Uri? = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> {
                if (Build.VERSION.SDK_INT >= 33) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    (intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri)
                }
            }
            else -> null
        }
        if (uri == null) return
        if (uri.toString() == lastHandledUri) return
        lastHandledUri = uri.toString()
        val path = runCatching { copyUriToFiles(uri) }.getOrNull() ?: return
        if (notifyDart) {
            val ch = channel
            if (ch != null) {
                ch.invokeMethod("openedFile", path)
            } else {
                pendingOpenPath = path
            }
        } else {
            pendingOpenPath = path
        }
    }

    /** 把 content:// URI 复制到 app 私有目录 filesDir/picked/<原名>，返回绝对路径。 */
    private fun copyUriToFiles(uri: Uri): String? {
        var name = "picked_file"
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (i >= 0) {
                    val n = c.getString(i)
                    if (!n.isNullOrEmpty()) name = n
                }
            }
        }
        val safeName = name.replace(Regex("[/\\\\]"), "_")
        val dir = File(filesDir, "picked")
        dir.mkdirs()
        val out = File(dir, safeName)
        contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(out).use { output -> input.copyTo(output) }
        } ?: return null
        return out.absolutePath
    }

    // ---------------- 文件访问权限 ----------------

    /** Android 11+：所有文件访问权限（MANAGE_EXTERNAL_STORAGE）；更低版本：READ_EXTERNAL_STORAGE。 */
    private fun hasAllFilesAccess(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        }
    }

    private fun requestFilePermission(result: MethodChannel.Result) {
        if (hasAllFilesAccess()) {
            result.success(true)
            return
        }
        if (pendingPermissionResult != null) {
            result.error("busy", "permission request already running", null)
            return
        }
        pendingPermissionResult = result
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val i = Intent(
                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                    Uri.parse("package:$packageName"))
                @Suppress("DEPRECATION")
                startActivityForResult(i, permissionRequestCode)
            } catch (e: Exception) {
                pendingPermissionResult = null
                result.success(false)
            }
        } else {
            requestPermissions(
                arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE),
                permissionRequestCode)
        }
        // Android 13+ 通知权限（后台播放通知用），顺手请求。
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                PackageManager.PERMISSION_GRANTED) {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                notificationRequestCode)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == permissionRequestCode) {
            val r = pendingPermissionResult
            pendingPermissionResult = null
            r?.success(hasAllFilesAccess())
        }
    }

    private fun startPlaybackServiceCompat() {
        val i = Intent(this, PlaybackService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(i)
        } else {
            startService(i)
        }
    }
}
