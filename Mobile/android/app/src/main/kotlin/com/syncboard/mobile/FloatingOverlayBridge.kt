package com.syncboard.mobile

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference
import java.util.Locale

/**
 * Bidirectional MethodChannel bridge between Flutter (MainActivity + Riverpod)
 * and the native Android FloatingOverlayService.
 */
object FloatingOverlayBridge : MethodChannel.MethodCallHandler {
    const val CHANNEL_NAME = "com.syncboard.mobile/floating_overlay"

    private var channel: MethodChannel? = null
    private var appContextRef: WeakReference<Context>? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    var currentState: OverlayState = OverlayState()
        private set

    private var stateListener: ((OverlayState) -> Unit)? = null
    private var pendingRoute: String? = null

    fun attach(context: Context, messenger: BinaryMessenger) {
        appContextRef = WeakReference(context.applicationContext)
        channel?.setMethodCallHandler(null)
        val newChannel = MethodChannel(messenger, CHANNEL_NAME)
        newChannel.setMethodCallHandler(this)
        channel = newChannel

        // Deliver any deferred route captured while Activity was restarting
        pendingRoute?.let { route ->
            pendingRoute = null
            mainHandler.post {
                channel?.invokeMethod("navigate", mapOf("route" to route))
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    fun registerServiceListener(listener: ((OverlayState) -> Unit)?) {
        stateListener = listener
    }

    fun hasOverlayPermission(context: Context): Boolean {
        return Settings.canDrawOverlays(context)
    }

    private fun isVivoDevice(): Boolean {
        val manufacturer = (Build.MANUFACTURER ?: "").lowercase(Locale.ROOT)
        val brand = (Build.BRAND ?: "").lowercase(Locale.ROOT)
        return manufacturer.contains("vivo") ||
            brand.contains("vivo") ||
            brand.contains("iqoo")
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val context = appContextRef?.get()
        if (context == null) {
            result.error("NO_CONTEXT", "Application context unavailable", null)
            return
        }

        when (call.method) {
            "hasOverlayPermission" -> {
                result.success(hasOverlayPermission(context))
            }

            "requestOverlayPermission" -> {
                try {
                    val intent = Intent(
                        Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:${context.packageName}")
                    ).apply {
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK
                    }
                    context.startActivity(intent)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("PERMISSION_INTENT_ERROR", e.message, null)
                }
            }

            "isVivoDevice" -> {
                result.success(isVivoDevice())
            }

            "syncState" -> {
                val updated = OverlayState.fromMap(call.arguments)
                currentState = updated
                if (!updated.enabled) {
                    FloatingOverlayService.stop(context)
                } else {
                    stateListener?.invoke(updated)
                }
                result.success(true)
            }

            "showBubble" -> {
                if (call.arguments != null) {
                    currentState = OverlayState.fromMap(call.arguments)
                }
                if (currentState.enabled && hasOverlayPermission(context)) {
                    FloatingOverlayService.showBubble(context)
                    result.success(true)
                } else {
                    FloatingOverlayService.stop(context)
                    result.success(false)
                }
            }

            "hideOverlay" -> {
                FloatingOverlayService.hide(context)
                result.success(true)
            }

            "stopOverlay" -> {
                FloatingOverlayService.stop(context)
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    fun sendTextFromOverlay(text: String, onDone: (Boolean, String?) -> Unit) {
        val activeChannel = channel
        if (activeChannel == null) {
            onDone(false, "Aplikasi SyncBoard sedang tidak aktif")
            return
        }
        mainHandler.post {
            activeChannel.invokeMethod(
                "sendText",
                mapOf("text" to text),
                object : MethodChannel.Result {
                    override fun success(res: Any?) {
                        onDone(res as? Boolean ?: true, null)
                    }

                    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                        onDone(false, errorMessage ?: "Gagal mengirim pesan")
                    }

                    override fun notImplemented() {
                        onDone(false, "Perintah tidak didukung")
                    }
                }
            )
        }
    }

    fun openFileViaFlutter(savedPath: String, onDone: (Boolean, String?) -> Unit) {
        val activeChannel = channel
        if (activeChannel == null) {
            onDone(false, "Aplikasi SyncBoard sedang tidak aktif")
            return
        }
        mainHandler.post {
            activeChannel.invokeMethod(
                "openFile",
                mapOf("savedPath" to savedPath),
                object : MethodChannel.Result {
                    override fun success(res: Any?) {
                        onDone(res as? Boolean ?: true, null)
                    }

                    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) {
                        onDone(false, errorMessage ?: "Gagal membuka berkas")
                    }

                    override fun notImplemented() {
                        onDone(false, "Perintah tidak didukung")
                    }
                }
            )
        }
    }

    fun openMainApp(context: Context, route: String = "/kirim") {
        FloatingOverlayService.hide(context)

        val activeChannel = channel
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
            if (activeChannel == null) {
                putExtra("syncboard_route", route)
            }
        }

        if (activeChannel != null) {
            mainHandler.post {
                activeChannel.invokeMethod("navigate", mapOf("route" to route))
            }
        } else {
            pendingRoute = route
        }

        context.startActivity(intent)
    }

    fun updateSettingFromOverlay(
        key: String,
        value: Any,
        onDone: (Boolean, String?) -> Unit
    ) {
        val activeChannel = channel
        if (activeChannel == null) {
            onDone(false, "Aplikasi SyncBoard sedang tidak aktif")
            return
        }
        mainHandler.post {
            activeChannel.invokeMethod(
                "updateSetting",
                mapOf("key" to key, "value" to value),
                object : MethodChannel.Result {
                    override fun success(res: Any?) {
                        onDone(res as? Boolean ?: true, null)
                    }

                    override fun error(
                        errorCode: String,
                        errorMessage: String?,
                        errorDetails: Any?
                    ) {
                        onDone(false, errorMessage ?: "Gagal memperbarui pengaturan")
                    }

                    override fun notImplemented() {
                        onDone(false, "Perintah pengaturan tidak didukung")
                    }
                }
            )
        }
    }

    fun handleRouteIntent(intent: Intent?) {
        val route = intent?.getStringExtra("syncboard_route") ?: return
        intent.removeExtra("syncboard_route")
        val activeChannel = channel
        if (activeChannel != null) {
            mainHandler.post {
                activeChannel.invokeMethod("navigate", mapOf("route" to route))
            }
        } else {
            pendingRoute = route
        }
    }
}
