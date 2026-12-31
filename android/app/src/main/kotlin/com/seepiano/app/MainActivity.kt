package com.seepiano.app

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.media.midi.MidiDevice
import android.media.midi.MidiDeviceInfo
import android.media.midi.MidiManager
import android.media.midi.MidiOutputPort
import android.media.midi.MidiReceiver
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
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

    // ---- 电钢琴 MIDI 输入（android.media.midi）----
    private var midiDevice: MidiDevice? = null
    private var midiOutputPort: MidiOutputPort? = null
    private var midiReceiver: MidiReceiver? = null
    private val midiEvents = ArrayList<Map<String, Any>>()
    private val midiLock = Any()
    private var midiStatus = 0
    private var midiData1 = 0
    private var midiData2 = 0
    private var midiDataCount = 0
    private var midiExpected = 2
    private var usbPermissionReceiver: BroadcastReceiver? = null
    private var pendingMidiOpenId = -1
    private var pendingMidiOpenResult: MethodChannel.Result? = null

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
                    try {
                        startPlaybackServiceCompat()
                    } catch (e: Exception) {
                        // 前台服务启动失败（后台限制等）不应该让应用崩溃
                    }
                    result.success(null)
                }
                "stopPlaybackService" -> {
                    try {
                        stopService(Intent(this, PlaybackService::class.java))
                    } catch (e: Exception) {
                    }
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
                "getRecordingsDir" -> result.success(recordingsDir())
                "shareFile" -> {
                    val p = call.arguments as? String
                    result.success(p != null && shareFile(p))
                }
                "midiInList" -> result.success(midiDeviceList())
                "midiInOpen" -> openMidiDevice((call.arguments as? Number)?.toInt() ?: -1, result)
                "midiInClose" -> {
                    closeMidiDevice()
                    result.success(null)
                }
                "midiInPoll" -> result.success(midiDrainEvents())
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

    // ---------------- 电钢琴 MIDI 输入（android.media.midi） ----------------

    private fun midiDeviceList(): List<Map<String, Any>> {
        val out = ArrayList<Map<String, Any>>()
        try {
            val mm = getSystemService(MidiManager::class.java) ?: return out
            for (info in mm.devices) {
                val name = info.properties?.getString(MidiDeviceInfo.PROPERTY_NAME)
                    ?: "MIDI 设备"
                out.add(mapOf("id" to info.id, "name" to name))
            }
        } catch (_: Exception) {
        }
        return out
    }

    private fun closeMidiDevice() {
        try {
            val r = midiReceiver
            val p = midiOutputPort
            if (r != null && p != null) p.disconnect(r)
        } catch (_: Exception) {
        }
        try { midiOutputPort?.close() } catch (_: Exception) {}
        try { midiDevice?.close() } catch (_: Exception) {}
        midiOutputPort = null
        midiDevice = null
        midiReceiver = null
        synchronized(midiLock) { midiEvents.clear() }
        midiStatus = 0
        midiDataCount = 0
    }

    private fun openMidiDevice(id: Int, result: MethodChannel.Result) {
        try {
            val mm = getSystemService(MidiManager::class.java)
            if (mm == null) {
                result.success(false)
                return
            }
            val info = mm.devices.firstOrNull { it.id == id }
            if (info == null) {
                result.success(false)
                return
            }
            closeMidiDevice()
            // USB MIDI 设备在 openDevice 前通常需要 USB 访问权限（UsbManager.requestPermission）
            if (info.type == MidiDeviceInfo.TYPE_USB) {
                val um = getSystemService(UsbManager::class.java)
                if (um != null) {
                    val all = um.deviceList.values.toList()
                    val midiLike = all.filter { isUsbMidiCandidate(it) }
                    val targets = (if (midiLike.isNotEmpty()) midiLike else all)
                        .filter { !um.hasPermission(it) }
                    if (targets.isNotEmpty()) {
                        pendingMidiOpenId = id
                        pendingMidiOpenResult = result
                        requestUsbPermissions(um, targets)
                        return
                    }
                }
            }
            openMidiDeviceNow(info, result)
        } catch (e: Exception) {
            result.success(false)
        }
    }

    private fun isUsbMidiCandidate(d: UsbDevice): Boolean {
        try {
            for (i in 0 until d.interfaceCount) {
                val itf = d.getInterface(i)
                if (itf.interfaceClass == 1 && itf.interfaceSubclass == 3) return true
            }
        } catch (_: Exception) {
        }
        return false
    }

    private fun requestUsbPermissions(um: UsbManager, targets: List<UsbDevice>) {
        val action = packageName + ".USB_PERMISSION"
        if (usbPermissionReceiver == null) {
            val recv = object : BroadcastReceiver() {
                override fun onReceive(context: Context?, intent: Intent?) {
                    if (intent?.action != action) return
                    val id = pendingMidiOpenId
                    val r = pendingMidiOpenResult
                    pendingMidiOpenId = -1
                    pendingMidiOpenResult = null
                    try {
                        unregisterReceiver(this)
                    } catch (_: Exception) {
                    }
                    usbPermissionReceiver = null
                    if (r == null) return
                    val mm = getSystemService(MidiManager::class.java)
                    val info = mm?.devices?.firstOrNull { it.id == id }
                    if (info == null) {
                        r.success(false)
                        return
                    }
                    openMidiDeviceNow(info, r)
                }
            }
            usbPermissionReceiver = recv
            val filter = IntentFilter(action)
            try {
                if (Build.VERSION.SDK_INT >= 33) {
                    registerReceiver(recv, filter, Context.RECEIVER_NOT_EXPORTED)
                } else {
                    registerReceiver(recv, filter)
                }
            } catch (_: Exception) {
            }
        }
        val pi = PendingIntent.getBroadcast(
            this, 4321, Intent(action).setPackage(packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)
        for (d in targets) {
            try {
                um.requestPermission(d, pi)
            } catch (_: Exception) {
            }
        }
    }

    private fun openMidiDeviceNow(info: MidiDeviceInfo, result: MethodChannel.Result) {
        try {
            val mm = getSystemService(MidiManager::class.java)
            if (mm == null) {
                result.success(false)
                return
            }
            closeMidiDevice()
            mm.openDevice(info, object : MidiManager.OnDeviceOpenedListener {
                override fun onDeviceOpened(device: MidiDevice?) {
                    if (device == null) {
                        result.success(false)
                        return
                    }
                    try {
                        // 要收键盘的数据：开设备的 OUTPUT 端口（方向是相对设备而言）
                        var opened: MidiOutputPort? = null
                        for (p in device.info.ports) {
                            if (p.type == MidiDeviceInfo.PortInfo.TYPE_OUTPUT) {
                                opened = device.openOutputPort(p.portNumber)
                                if (opened != null) break
                            }
                        }
                        if (opened == null) {
                            device.close()
                            result.success(false)
                            return
                        }
                        val recv = object : MidiReceiver() {
                            override fun onSend(data: ByteArray, offset: Int, count: Int, timestamp: Long) {
                                midiFeed(data, offset, count)
                            }
                        }
                        opened.connect(recv)
                        midiDevice = device
                        midiOutputPort = opened
                        midiReceiver = recv
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
            }, Handler(Looper.getMainLooper()))
        } catch (e: Exception) {
            result.success(false)
        }
    }

    /** 解析 MIDI 字节流（含 running status），只保留 note on/off 与 CC64。 */
    private fun midiFeed(data: ByteArray, offset: Int, count: Int) {
        synchronized(midiLock) {
            var i = offset
            val end = offset + count
            while (i < end) {
                val b = data[i].toInt() and 0xFF
                i++
                if (b >= 0xF8) continue
                if (b >= 0x80) {
                    if (b == 0xF0 || b == 0xF7) {
                        midiStatus = 0
                        continue
                    }
                    if (b >= 0xF0) continue
                    midiStatus = b
                    midiDataCount = 0
                    val hi = b and 0xF0
                    midiExpected = if (hi == 0xC0 || hi == 0xD0) 1 else 2
                    continue
                }
                if (midiStatus == 0) continue
                if (midiDataCount == 0) midiData1 = b else midiData2 = b
                midiDataCount++
                if (midiDataCount >= midiExpected) {
                    val d2 = if (midiExpected >= 2) midiData2 else 0
                    val kind = midiStatus and 0xF0
                    val ch = midiStatus and 0x0F
                    var type = -1
                    var evKey = midiData1
                    var evVel = d2
                    if (kind == 0x90 && d2 > 0) type = 1
                    else if (kind == 0x80 || kind == 0x90) type = 0
                    else if (kind == 0xB0) type = 2 // 所有 CC（含 CC64 延音踏板）
                    else if (kind == 0xE0) {
                        type = 3 // pitch bend 0..16383
                        evKey = (midiData2 shl 7) or midiData1
                        evVel = 0
                    } else if (kind == 0xC0) {
                        type = 4 // program change
                        evKey = midiData1
                        evVel = 0
                    }
                    if (type >= 0 && midiEvents.size < 8192) {
                        midiEvents.add(
                            mapOf(
                                "type" to type,
                                "key" to evKey,
                                "velocity" to evVel,
                                "channel" to ch
                            )
                        )
                    }
                    midiDataCount = 0
                }
            }
        }
    }

    private fun midiDrainEvents(): List<Map<String, Any>> {
        synchronized(midiLock) {
            val copy = ArrayList(midiEvents)
            midiEvents.clear()
            return copy
        }
    }

    // ---------------- 我的录制（Android/data/<pkg>/files/recordings） ----------------

    private fun recordingsDir(): String {
        val d = getExternalFilesDir("recordings") ?: File(filesDir, "recordings")
        if (!d.exists()) d.mkdirs()
        return d.absolutePath
    }

    private fun shareFile(path: String): Boolean {
        val f = File(path)
        if (!f.exists()) return false
        return try {
            val uri = androidx.core.content.FileProvider.getUriForFile(
                this, "$packageName.fileprovider", f)
            val i = Intent(Intent.ACTION_SEND).apply {
                type = "audio/midi"
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(i, "分享录制 MIDI"))
            true
        } catch (e: Exception) {
            false
        }
    }
}
