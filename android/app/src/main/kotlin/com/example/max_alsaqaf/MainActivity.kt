package com.example.max_alsaqaf

import android.Manifest
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.drawable.Icon
import android.media.AudioManager
import android.media.ThumbnailUtils
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.MediaStore
import android.util.Rational
import android.util.Size
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    private val MEDIA_CHANNEL = "max_alsaqaf/media_scanner"
    private val INTENT_CHANNEL = "max_alsaqaf/intent"
    private val SYSTEM_CHANNEL = "max_alsaqaf/system_control"

    private val ACTION_MEDIA_CONTROL = "com.example.max_alsaqaf.MEDIA_CONTROL"
    private val EXTRA_CONTROL_TYPE = "control_type"

    private val PERMISSION_REQUEST_CODE = 1001
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingIntentVideoPath: String? = null

    private var wakeLock: PowerManager.WakeLock? = null
    private var isPlayingInPip = true
    private var pipWidth = 16
    private var pipHeight = 9

    // مجمع خيوط سريع لمعالجة الصور المصغرة بالتوازي دون إبطاء الواجهة
    private val thumbExecutor = Executors.newFixedThreadPool(4)

    private val pipReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == ACTION_MEDIA_CONTROL) {
                val controlType = intent.getStringExtra(EXTRA_CONTROL_TYPE) ?: return
                flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                    MethodChannel(messenger, SYSTEM_CHANNEL).invokeMethod("onPipAction", controlType)
                }
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingIntentVideoPath = getVideoPathFromIntent(intent)

        // تسجيل مستقبل أوامر نافذة PiP
        val filter = IntentFilter(ACTION_MEDIA_CONTROL)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(pipReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(pipReceiver, filter)
        }

        // إبقاء سطوع النظام حراً افتراضياً حتى لا يقفل لوحة الإعدادات السريعة
        resetWindowBrightness()
    }

    override fun onDestroy() {
        try {
            unregisterReceiver(pipReceiver)
        } catch (_: Exception) {}
        releaseWakeLock()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // قناة مسح الفيديوهات والصور المصغرة
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestPermissions" -> {
                        checkAndRequestMediaPermissions(result)
                    }
                    "scanVideos" -> {
                        Thread {
                            try {
                                val videos = scanAllVideos()
                                runOnUiThread { result.success(videos) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("SCAN_ERROR", e.message, null) }
                            }
                        }.start()
                    }
                    "getThumbnail" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("INVALID_PATH", "Path is null", null)
                            return@setMethodCallHandler
                        }
                        thumbExecutor.execute {
                            val bytes = getOrGenerateFastThumbnail(path)
                            runOnUiThread { result.success(bytes) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // قناة Intent لمعرفة الفيديو المطلوب فتحه
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, INTENT_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getIntentVideo" -> {
                        val path = pendingIntentVideoPath
                        pendingIntentVideoPath = null
                        result.success(path)
                    }
                    else -> result.notImplemented()
                }
            }

        // قناة التحكم بالنظام (السطوع، الصوت، وضع PiP، تشغيل الخلفية)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "enterPip" -> {
                        pipWidth = call.argument<Int>("width") ?: 16
                        pipHeight = call.argument<Int>("height") ?: 9
                        val playing = call.argument<Boolean>("isPlaying") ?: true
                        isPlayingInPip = playing
                        val success = updateOrEnterPipMode(pipWidth, pipHeight, isPlayingInPip)
                        result.success(success)
                    }
                    "updatePipActions" -> {
                        val playing = call.argument<Boolean>("isPlaying") ?: true
                        isPlayingInPip = playing
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isInPictureInPictureMode) {
                            updateOrEnterPipMode(pipWidth, pipHeight, isPlayingInPip)
                        }
                        result.success(true)
                    }
                    "isPipSupported" -> {
                        val supported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
                        result.success(supported)
                    }
                    "setBrightness" -> {
                        val brightness = call.argument<Double>("brightness")?.toFloat() ?: -1.0f
                        setWindowBrightness(brightness)
                        result.success(true)
                    }
                    "resetBrightness" -> {
                        resetWindowBrightness()
                        result.success(true)
                    }
                    "getBrightness" -> {
                        val lp = window.attributes
                        val b = if (lp.screenBrightness < 0) 0.5 else lp.screenBrightness.toDouble()
                        result.success(b)
                    }
                    "setVolume" -> {
                        val vol = call.argument<Double>("volume") ?: 0.5
                        setAudioVolume(vol)
                        result.success(true)
                    }
                    "getVolume" -> {
                        result.success(getAudioVolume())
                    }
                    "acquireWakeLock" -> {
                        acquireWakeLock()
                        result.success(true)
                    }
                    "releaseWakeLock" -> {
                        releaseWakeLock()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun acquireWakeLock() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "MaxAlsaqafPlayer:BackgroundPlayLock")
            }
            if (wakeLock?.isHeld == false) {
                wakeLock?.acquire(24 * 60 * 60 * 1000L) // 24 ساعة كحد أقصى
            }
        } catch (_: Exception) {}
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {}
    }

    private fun checkAndRequestMediaPermissions(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val permissions = arrayOf(
                Manifest.permission.READ_MEDIA_VIDEO,
                Manifest.permission.READ_MEDIA_AUDIO,
            )
            val needed = permissions.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
            if (needed.isEmpty()) {
                result.success(true)
            } else {
                pendingPermissionResult = result
                requestPermissions(needed.toTypedArray(), PERMISSION_REQUEST_CODE)
            }
        } else {
            val permissions = arrayOf(
                Manifest.permission.READ_EXTERNAL_STORAGE,
            )
            val needed = permissions.filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
            if (needed.isEmpty()) {
                result.success(true)
            } else {
                pendingPermissionResult = result
                requestPermissions(needed.toTypedArray(), PERMISSION_REQUEST_CODE)
            }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == PERMISSION_REQUEST_CODE) {
            pendingPermissionResult?.success(true)
            pendingPermissionResult = null
        }
    }

    private fun updateOrEnterPipMode(width: Int, height: Int, isPlaying: Boolean): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                val safeW = width.coerceIn(1, 10000)
                val safeH = height.coerceIn(1, 10000)
                val ratio = safeW.toFloat() / safeH.toFloat()
                val rational = if (ratio in 0.42f..2.38f) {
                    Rational(safeW, safeH)
                } else if (ratio > 2.38f) {
                    Rational(238, 100)
                } else {
                    Rational(100, 238)
                }

                val actions = ArrayList<RemoteAction>()

                // 1. زر الفيديو السابق
                val prevIntent = Intent(ACTION_MEDIA_CONTROL).putExtra(EXTRA_CONTROL_TYPE, "prev")
                val prevPendingIntent = PendingIntent.getBroadcast(
                    this, 101, prevIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                actions.add(
                    RemoteAction(
                        Icon.createWithResource(this, android.R.drawable.ic_media_previous),
                        "Previous", "Previous video", prevPendingIntent
                    )
                )

                // 2. زر التشغيل / الإيقاف
                val playPauseIcon = if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play
                val playPauseIntent = Intent(ACTION_MEDIA_CONTROL).putExtra(EXTRA_CONTROL_TYPE, "play_pause")
                val playPausePendingIntent = PendingIntent.getBroadcast(
                    this, 102, playPauseIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                actions.add(
                    RemoteAction(
                        Icon.createWithResource(this, playPauseIcon),
                        if (isPlaying) "Pause" else "Play", "Toggle playback", playPausePendingIntent
                    )
                )

                // 3. زر الفيديو التالي
                val nextIntent = Intent(ACTION_MEDIA_CONTROL).putExtra(EXTRA_CONTROL_TYPE, "next")
                val nextPendingIntent = PendingIntent.getBroadcast(
                    this, 103, nextIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                actions.add(
                    RemoteAction(
                        Icon.createWithResource(this, android.R.drawable.ic_media_next),
                        "Next", "Next video", nextPendingIntent
                    )
                )

                val builder = PictureInPictureParams.Builder()
                    .setAspectRatio(rational)
                    .setActions(actions)

                if (isInPictureInPictureMode) {
                    setPictureInPictureParams(builder.build())
                    return true
                } else {
                    return enterPictureInPictureMode(builder.build())
                }
            } catch (_: Exception) {
                return false
            }
        }
        return false
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
            MethodChannel(messenger, SYSTEM_CHANNEL).invokeMethod("onPipChanged", isInPictureInPictureMode)
        }
    }

    private fun setWindowBrightness(brightness: Float) {
        runOnUiThread {
            val lp = window.attributes
            if (brightness < 0) {
                lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
            } else {
                lp.screenBrightness = brightness.coerceIn(0.01f, 1.0f)
            }
            window.attributes = lp
        }
    }

    private fun resetWindowBrightness() {
        runOnUiThread {
            val lp = window.attributes
            lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
            window.attributes = lp
        }
    }

    private fun setAudioVolume(fraction: Double) {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return
        val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        val target = (fraction.coerceIn(0.0, 1.0) * maxVol).toInt()
        audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0)
    }

    private fun getAudioVolume(): Double {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return 0.5
        val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
        if (maxVol <= 0) return 0.0
        val curr = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
        return curr.toDouble() / maxVol.toDouble()
    }

    private fun getOrGenerateFastThumbnail(path: String): ByteArray? {
        try {
            val file = File(path)
            if (!file.exists()) return null

            val cacheDir = File(cacheDir, "video_thumbs")
            if (!cacheDir.exists()) cacheDir.mkdirs()
            val thumbFile = File(cacheDir, "${path.hashCode()}.jpg")
            if (thumbFile.exists() && thumbFile.length() > 0) {
                return thumbFile.readBytes()
            }

            val bitmap: Bitmap? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                try {
                    ThumbnailUtils.createVideoThumbnail(file, Size(260, 180), null)
                } catch (_: Exception) {
                    ThumbnailUtils.createVideoThumbnail(path, MediaStore.Images.Thumbnails.MINI_KIND)
                }
            } else {
                ThumbnailUtils.createVideoThumbnail(path, MediaStore.Images.Thumbnails.MINI_KIND)
            }

            if (bitmap != null) {
                val stream = ByteArrayOutputStream()
                bitmap.compress(Bitmap.CompressFormat.JPEG, 65, stream)
                val bytes = stream.toByteArray()
                bitmap.recycle()

                try {
                    FileOutputStream(thumbFile).use { it.write(bytes) }
                } catch (_: Exception) {}

                return bytes
            }
        } catch (_: Exception) {}
        return null
    }

    private fun getVideoPathFromIntent(intent: Intent?): String? {
        if (intent == null) return null
        if (intent.action == Intent.ACTION_VIEW) {
            val uri = intent.data ?: return null
            return getPathFromUri(uri)
        }
        return null
    }

    private fun getPathFromUri(uri: Uri): String? {
        if (uri.scheme == "file") {
            return uri.path
        }
        if (uri.scheme == "content") {
            try {
                val cursor = contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null)
                cursor?.use {
                    if (it.moveToFirst()) {
                        val idx = it.getColumnIndex(MediaStore.MediaColumns.DATA)
                        if (idx >= 0) {
                            val path = it.getString(idx)
                            if (path != null && File(path).exists()) {
                                return path
                            }
                        }
                    }
                }
            } catch (_: Exception) {}
        }
        return uri.path
    }

    private fun scanAllVideos(): List<Map<String, Any?>> {
        val videos = mutableListOf<Map<String, Any?>>()

        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL)
        } else {
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI
        }

        val projection = arrayOf(
            MediaStore.Video.Media._ID,
            MediaStore.Video.Media.DATA,
            MediaStore.Video.Media.DISPLAY_NAME,
            MediaStore.Video.Media.SIZE,
            MediaStore.Video.Media.DATE_MODIFIED,
            MediaStore.Video.Media.DURATION,
            MediaStore.Video.Media.WIDTH,
            MediaStore.Video.Media.HEIGHT,
            MediaStore.Video.Media.BUCKET_DISPLAY_NAME,
        )

        val sortOrder = "${MediaStore.Video.Media.DATE_MODIFIED} DESC"

        contentResolver.query(collection, projection, null, null, sortOrder)?.use { cursor ->
            val pathCol = cursor.getColumnIndex(MediaStore.Video.Media.DATA)
            val nameCol = cursor.getColumnIndex(MediaStore.Video.Media.DISPLAY_NAME)
            val sizeCol = cursor.getColumnIndex(MediaStore.Video.Media.SIZE)
            val dateCol = cursor.getColumnIndex(MediaStore.Video.Media.DATE_MODIFIED)
            val durationCol = cursor.getColumnIndex(MediaStore.Video.Media.DURATION)
            val widthCol = cursor.getColumnIndex(MediaStore.Video.Media.WIDTH)
            val heightCol = cursor.getColumnIndex(MediaStore.Video.Media.HEIGHT)
            val bucketCol = cursor.getColumnIndex(MediaStore.Video.Media.BUCKET_DISPLAY_NAME)

            while (cursor.moveToNext()) {
                val path = if (pathCol >= 0) cursor.getString(pathCol) else null
                if (path.isNullOrEmpty()) continue

                val name = if (nameCol >= 0) cursor.getString(nameCol) ?: "" else ""
                val size = if (sizeCol >= 0) cursor.getLong(sizeCol) else 0L
                val date = if (dateCol >= 0) cursor.getLong(dateCol) * 1000L else 0L
                val duration = if (durationCol >= 0) cursor.getLong(durationCol) else 0L
                val width = if (widthCol >= 0) cursor.getInt(widthCol) else 0
                val height = if (heightCol >= 0) cursor.getInt(heightCol) else 0
                val bucket = if (bucketCol >= 0) cursor.getString(bucketCol) else null
                val folder = bucket ?: File(path).parentFile?.name ?: ""

                videos.add(mapOf(
                    "path" to path,
                    "name" to name,
                    "folder" to folder,
                    "size" to size,
                    "date" to date,
                    "duration" to duration,
                    "width" to width,
                    "height" to height,
                ))
            }
        }

        return videos
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val path = getVideoPathFromIntent(intent)
        if (path != null) {
            flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                MethodChannel(messenger, INTENT_CHANNEL).invokeMethod("onNewVideo", path)
            }
        }
    }
}
