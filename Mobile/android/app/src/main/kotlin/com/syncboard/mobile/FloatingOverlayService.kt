package com.syncboard.mobile

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.text.Editable
import android.text.InputType
import android.text.TextUtils
import android.text.TextWatcher
import android.util.AttributeSet
import android.util.DisplayMetrics
import android.util.TypedValue
import android.view.Gravity
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.view.animation.DecelerateInterpolator
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.webkit.MimeTypeMap
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.core.content.FileProvider
import java.io.File
import java.util.Locale
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * Native Kotlin WindowManager overlay service providing:
 * - State 1: Edge-docked Floating Bubble (Vivo Smart Sidebar style) with drag & edge-snap.
 * - State 2: Mini Floating Window with draggable header (swipe left/right to collapse),
 *   "Chat" | "History" tabs, "Buka Layar Penuh", keyboard-focus management, and local history actions.
 */
class FloatingOverlayService : Service() {

    companion object {
        private const val ACTION_SHOW_BUBBLE = "com.syncboard.mobile.action.SHOW_BUBBLE"
        private const val ACTION_HIDE = "com.syncboard.mobile.action.HIDE"
        private const val BUBBLE_IDLE_DELAY_MS = 2000L
        private const val BUBBLE_IDLE_SCALE = 0.68f
        private const val BUBBLE_IDLE_ALPHA = 0.42f

        @Volatile
        private var isRunning = false

        fun showBubble(context: Context) {
            if (!FloatingOverlayBridge.hasOverlayPermission(context)) return
            val intent = Intent(context, FloatingOverlayService::class.java).apply {
                action = ACTION_SHOW_BUBBLE
            }
            context.startService(intent)
        }

        fun hide(context: Context) {
            if (!isRunning) return
            val intent = Intent(context, FloatingOverlayService::class.java).apply {
                action = ACTION_HIDE
            }
            context.startService(intent)
        }

        fun stop(context: Context) {
            if (!isRunning) return
            context.stopService(Intent(context, FloatingOverlayService::class.java))
        }
    }

    private lateinit var windowManager: WindowManager
    private lateinit var imm: InputMethodManager
    private val mainHandler = Handler(Looper.getMainLooper())

    private var state: OverlayState = OverlayState()
    private var palette: OverlayPalette = OverlayPalette.light

    private var activeTab: OverlayTab = OverlayTab.CHAT
    private var lastDockedSide: EdgeSide = EdgeSide.RIGHT
    private var lastBubbleY: Int = -1
    private var miniWindowX: Int = -1
    private var miniWindowY: Int = -1

    // State 1: Floating Bubble
    private var bubbleView: View? = null
    private var bubbleVisualGroup: FrameLayout? = null
    private var bubbleCircleFrame: FrameLayout? = null
    private var bubbleParams: WindowManager.LayoutParams? = null
    private var bubbleIconView: ImageView? = null
    private var bubbleDotView: View? = null
    private var bubbleBackground: GradientDrawable? = null
    private var bubbleAnimator: ValueAnimator? = null
    private val bubbleIdleRunnable = Runnable {
        enterBubbleIdleState()
    }

    // State 2: Mini Floating Window
    private var miniWindowView: LinearLayout? = null
    private var miniWindowParams: WindowManager.LayoutParams? = null
    private var isInputFocused: Boolean = false
    private var yBeforeKeyboard: Int? = null
    private var lastRenderedIsDark: Boolean? = null
    private var lastRenderedConnected: Boolean? = null

    // Mini window dynamic view references
    private var headerDeviceTitle: TextView? = null
    private var headerStatusDot: View? = null
    private var headerStatusText: TextView? = null
    private var tabChatBtn: TextView? = null
    private var tabHistoryBtn: TextView? = null
    private var tabSettingsBtn: TextView? = null
    private var chatTabRoot: FrameLayout? = null
    private var historyTabRoot: LinearLayout? = null
    private var settingsTabRoot: LinearLayout? = null
    private var settingsConfirmBadge: TextView? = null
    private var settingsThemeButtons: MutableMap<String, TextView> = mutableMapOf()
    private var chatScrollView: ScrollView? = null
    private var chatMessagesContainer: LinearLayout? = null
    private var historyScrollView: ScrollView? = null
    private var historyListContainer: LinearLayout? = null
    private var historyCountBadge: TextView? = null
    private var messageInput: OverlayEditText? = null
    private var sendBtnContainer: FrameLayout? = null
    private var sendBtnIcon: ImageView? = null
    private var copiedFeedbackId: String? = null
    private val copyResetRunnable = Runnable {
        copiedFeedbackId = null
        refreshHistoryList()
    }

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        imm = getSystemService(INPUT_METHOD_SERVICE) as InputMethodManager
        state = FloatingOverlayBridge.currentState
        palette = OverlayPalette.of(state.isDark)

        FloatingOverlayBridge.registerServiceListener { updated ->
            mainHandler.post { onStateUpdated(updated) }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        state = FloatingOverlayBridge.currentState
        palette = OverlayPalette.of(state.isDark)

        if (!state.enabled || !FloatingOverlayBridge.hasOverlayPermission(this)) {
            removeAllOverlays()
            stopSelf()
            return START_NOT_STICKY
        }

        when (intent?.action) {
            ACTION_HIDE -> hideAllOverlays()
            ACTION_SHOW_BUBBLE -> {
                if (!state.isAppForeground) {
                    showFloatingBubble(animateEdgeSnap = false)
                } else {
                    hideAllOverlays()
                }
            }
            else -> {
                if (!state.isAppForeground) {
                    showFloatingBubble(animateEdgeSnap = false)
                }
            }
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        removeAllOverlays()
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        isRunning = false
        FloatingOverlayBridge.registerServiceListener(null)
        mainHandler.removeCallbacks(copyResetRunnable)
        removeAllOverlays()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun onStateUpdated(updated: OverlayState) {
        val prevState = state
        state = updated
        palette = OverlayPalette.of(updated.isDark)

        if (!updated.enabled) {
            removeAllOverlays()
            stopSelf()
            return
        }

        if (updated.isAppForeground) {
            hideAllOverlays()
            return
        }

        if (bubbleView != null) {
            updateBubbleAppearance()
        }

        if (miniWindowView != null) {
            if (prevState.isDark != updated.isDark) {
                // Rebuild mini window smoothly when theme switches, preserving typed draft
                val draft = messageInput?.text?.toString() ?: ""
                showMiniFloatingWindow(preserveDraft = draft)
            } else {
                refreshMiniWindowContent()
            }
        }
    }

    // -------------------------------------------------------------------------
    // Screen & Dimension Helpers
    // -------------------------------------------------------------------------

    private data class ScreenBounds(
        val width: Int,
        val height: Int,
        val topInset: Int,
        val bottomInset: Int
    )

    @Suppress("DEPRECATION")
    private fun getScreenBounds(): ScreenBounds {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val metrics = windowManager.currentWindowMetrics
            val bounds = metrics.bounds
            val insets = metrics.windowInsets.getInsetsIgnoringVisibility(
                WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars()
            )
            return ScreenBounds(
                width = bounds.width(),
                height = bounds.height(),
                topInset = max(insets.top, dp(24)),
                bottomInset = max(insets.bottom, dp(16))
            )
        }
        val dm = DisplayMetrics()
        windowManager.defaultDisplay.getMetrics(dm)
        val statusResId = resources.getIdentifier("status_bar_height", "dimen", "android")
        val statusHeight = if (statusResId > 0) resources.getDimensionPixelSize(statusResId) else dp(24)
        return ScreenBounds(
            width = dm.widthPixels,
            height = dm.heightPixels,
            topInset = max(statusHeight, dp(24)),
            bottomInset = dp(24)
        )
    }

    private fun dp(value: Int): Int {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics
        ).toInt()
    }

    private fun dpF(value: Float): Float {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value,
            resources.displayMetrics
        )
    }

    // -------------------------------------------------------------------------
    // State 1 — Floating Bubble (Vivo Smart Sidebar Style)
    // -------------------------------------------------------------------------

    @SuppressLint("ClickableViewAccessibility")
    private fun showFloatingBubble(animateEdgeSnap: Boolean) {
        if (!FloatingOverlayBridge.hasOverlayPermission(this)) return

        removeMiniWindow()
        bubbleAnimator?.cancel()
        cancelBubbleIdleTimer()

        val bounds = getScreenBounds()
        val bubbleOuterSize = dp(60)
        val bubbleVisualSize = dp(54)
        val bubbleCircleSize = dp(50)
        val edgeInset = dp(2)

        if (lastBubbleY < 0) {
            lastBubbleY = (bounds.height * 0.34f).toInt()
        }
        val minY = bounds.topInset + dp(8)
        val maxY = max(minY, bounds.height - bounds.bottomInset - bubbleOuterSize - dp(8))
        val safeY = lastBubbleY.coerceIn(minY, maxY)
        lastBubbleY = safeY

        val targetX = if (lastDockedSide == EdgeSide.LEFT) {
            edgeInset
        } else {
            bounds.width - bubbleOuterSize - edgeInset
        }

        if (bubbleView != null && bubbleParams != null) {
            bubbleParams!!.x = targetX
            bubbleParams!!.y = safeY
            updateBubbleAppearance()
            safeUpdateLayout(bubbleView, bubbleParams)
            restoreBubbleActiveState(animate = false)
            scheduleBubbleIdleTimer()
            return
        }

        val rootContainer = FrameLayout(this).apply {
            clipChildren = false
            clipToPadding = false
        }

        val visualGroup = FrameLayout(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                bubbleVisualSize,
                bubbleVisualSize,
                Gravity.CENTER
            )
            clipChildren = false
            clipToPadding = false
        }

        val circleFrame = FrameLayout(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                bubbleCircleSize,
                bubbleCircleSize,
                Gravity.CENTER
            )
            elevation = dpF(6f)
            clipToOutline = true
        }

        val icon = ImageView(this).apply {
            setImageResource(R.drawable.ic_syncboard_bubble_logo)
            scaleType = ImageView.ScaleType.FIT_CENTER
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }
        circleFrame.addView(icon)

        val dot = View(this).apply {
            layoutParams = FrameLayout.LayoutParams(dp(12), dp(12), Gravity.BOTTOM or Gravity.END).apply {
                marginEnd = dp(1)
                bottomMargin = dp(1)
            }
            elevation = dpF(7f)
        }

        visualGroup.addView(circleFrame)
        visualGroup.addView(dot)
        rootContainer.addView(visualGroup)

        bubbleVisualGroup = visualGroup
        bubbleCircleFrame = circleFrame
        bubbleIconView = icon
        bubbleDotView = dot
        bubbleBackground = GradientDrawable()
        circleFrame.background = bubbleBackground

        val params = WindowManager.LayoutParams(
            bubbleOuterSize,
            bubbleOuterSize,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = targetX
            y = safeY
        }

        val touchSlop = ViewConfiguration.get(this).scaledTouchSlop
        var downRawX = 0f
        var downRawY = 0f
        var startX = 0
        var startY = 0
        var isDragging = false

        rootContainer.setOnTouchListener { _, event ->
            val currentBounds = getScreenBounds()
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    bubbleAnimator?.cancel()
                    cancelBubbleIdleTimer()
                    restoreBubbleActiveState(animate = true)
                    downRawX = event.rawX
                    downRawY = event.rawY
                    startX = params.x
                    startY = params.y
                    isDragging = false
                    true
                }

                MotionEvent.ACTION_MOVE -> {
                    val dx = event.rawX - downRawX
                    val dy = event.rawY - downRawY
                    if (!isDragging && hypot(dx.toDouble(), dy.toDouble()) > touchSlop) {
                        isDragging = true
                        applyBubbleShape(isDragging = true, side = lastDockedSide)
                    }
                    if (isDragging) {
                        val maxX = max(0, currentBounds.width - bubbleOuterSize)
                        val dragMinY = currentBounds.topInset + dp(4)
                        val dragMaxY = max(dragMinY, currentBounds.height - currentBounds.bottomInset - bubbleOuterSize - dp(4))
                        params.x = (startX + dx.toInt()).coerceIn(0, maxX)
                        params.y = (startY + dy.toInt()).coerceIn(dragMinY, dragMaxY)
                        lastBubbleY = params.y
                        safeUpdateLayout(rootContainer, params)
                    }
                    true
                }

                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (!isDragging && event.actionMasked == MotionEvent.ACTION_UP) {
                        cancelBubbleIdleTimer()
                        showMiniFloatingWindow()
                    } else {
                        val centerX = params.x + bubbleOuterSize / 2
                        val nearestSide = if (centerX < currentBounds.width / 2) {
                            EdgeSide.LEFT
                        } else {
                            EdgeSide.RIGHT
                        }
                        lastDockedSide = nearestSide
                        val endX = if (nearestSide == EdgeSide.LEFT) {
                            edgeInset
                        } else {
                            currentBounds.width - bubbleOuterSize - edgeInset
                        }
                        animateBubbleToEdge(rootContainer, params, endX, nearestSide)
                    }
                    true
                }

                else -> false
            }
        }

        bubbleView = rootContainer
        bubbleParams = params
        updateBubbleAppearance()
        restoreBubbleActiveState(animate = false)

        try {
            windowManager.addView(rootContainer, params)
            if (animateEdgeSnap) {
                val startSnapX = if (lastDockedSide == EdgeSide.LEFT) {
                    -bubbleOuterSize / 2
                } else {
                    bounds.width - bubbleOuterSize / 2
                }
                params.x = startSnapX
                safeUpdateLayout(rootContainer, params)
                animateBubbleToEdge(rootContainer, params, targetX, lastDockedSide)
            } else {
                scheduleBubbleIdleTimer()
            }
        } catch (_: Exception) {
            bubbleView = null
            bubbleVisualGroup = null
            bubbleCircleFrame = null
            bubbleParams = null
        }
    }

    private fun animateBubbleToEdge(
        view: View,
        params: WindowManager.LayoutParams,
        targetX: Int,
        side: EdgeSide
    ) {
        bubbleAnimator?.cancel()
        val initialX = params.x
        bubbleAnimator = ValueAnimator.ofInt(initialX, targetX).apply {
            duration = 200L
            interpolator = DecelerateInterpolator()
            addUpdateListener { anim ->
                params.x = anim.animatedValue as Int
                safeUpdateLayout(view, params)
            }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: android.animation.Animator) {
                    applyBubbleShape(isDragging = false, side = side)
                    scheduleBubbleIdleTimer()
                }
            })
            start()
        }
    }

    private fun applyBubbleShape(isDragging: Boolean, side: EdgeSide) {
        val bg = bubbleBackground ?: return
        bg.shape = GradientDrawable.OVAL
        bg.setColor(palette.surface)
        bg.setStroke(dp(1), palette.border)
        bubbleVisualGroup?.let { visual ->
            val w = if (visual.width > 0) visual.width.toFloat() else dpF(54f)
            val h = if (visual.height > 0) visual.height.toFloat() else dpF(54f)
            visual.pivotY = h / 2f
            visual.pivotX = when {
                isDragging -> w / 2f
                side == EdgeSide.LEFT -> dpF(4f)
                else -> w - dpF(4f)
            }
        }
    }

    private fun updateBubbleAppearance() {
        applyBubbleShape(isDragging = false, side = lastDockedSide)
        bubbleIconView?.clearColorFilter()
        val dotColor = when (state.connectionStatus) {
            "connected" -> 0xFF22C55E.toInt()
            "connecting" -> palette.textMuted
            else -> 0xFF8A8A8A.toInt()
        }
        bubbleDotView?.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(dotColor)
            setStroke(dp(2), palette.surface)
        }
    }

    private fun scheduleBubbleIdleTimer() {
        mainHandler.removeCallbacks(bubbleIdleRunnable)
        if (bubbleView != null) {
            mainHandler.postDelayed(bubbleIdleRunnable, BUBBLE_IDLE_DELAY_MS)
        }
    }

    private fun cancelBubbleIdleTimer() {
        mainHandler.removeCallbacks(bubbleIdleRunnable)
    }

    private fun restoreBubbleActiveState(animate: Boolean) {
        val visual = bubbleVisualGroup ?: return
        visual.animate().cancel()
        if (animate) {
            visual.animate()
                .scaleX(1f)
                .scaleY(1f)
                .alpha(1f)
                .setDuration(140L)
                .setInterpolator(DecelerateInterpolator())
                .start()
        } else {
            visual.scaleX = 1f
            visual.scaleY = 1f
            visual.alpha = 1f
        }
    }

    private fun enterBubbleIdleState() {
        val visual = bubbleVisualGroup ?: return
        if (bubbleView == null) return
        val w = if (visual.width > 0) visual.width.toFloat() else dpF(54f)
        val h = if (visual.height > 0) visual.height.toFloat() else dpF(54f)
        visual.pivotY = h / 2f
        visual.pivotX = if (lastDockedSide == EdgeSide.LEFT) dpF(4f) else w - dpF(4f)
        visual.animate().cancel()
        visual.animate()
            .scaleX(BUBBLE_IDLE_SCALE)
            .scaleY(BUBBLE_IDLE_SCALE)
            .alpha(BUBBLE_IDLE_ALPHA)
            .setDuration(300L)
            .setInterpolator(DecelerateInterpolator())
            .start()
    }

    // -------------------------------------------------------------------------
    // State 2 — Mini Floating Window
    // -------------------------------------------------------------------------

    @SuppressLint("ClickableViewAccessibility")
    private fun showMiniFloatingWindow(preserveDraft: String = "") {
        if (!FloatingOverlayBridge.hasOverlayPermission(this)) return

        removeBubble()
        removeMiniWindow()

        val bounds = getScreenBounds()
        val windowW = min(dp(336), (bounds.width * 0.90f).toInt())
        val windowH = min(dp(438), (bounds.height * 0.62f).toInt())

        if (miniWindowX < 0 || miniWindowY < 0) {
            miniWindowX = (bounds.width - windowW) / 2
            miniWindowY = max(bounds.topInset + dp(10), (bounds.height * 0.14f).toInt())
        }
        miniWindowX = miniWindowX.coerceIn(dp(8), max(dp(8), bounds.width - windowW - dp(8)))
        val maxY = max(bounds.topInset + dp(8), bounds.height - bounds.bottomInset - windowH - dp(8))
        miniWindowY = miniWindowY.coerceIn(bounds.topInset + dp(8), maxY)

        val root = object : LinearLayout(this) {
            override fun dispatchKeyEvent(event: KeyEvent): Boolean {
                if (event.keyCode == KeyEvent.KEYCODE_BACK &&
                    event.action == KeyEvent.ACTION_UP &&
                    isInputFocused
                ) {
                    deactivateTextInputFocus()
                    return true
                }
                return super.dispatchKeyEvent(event)
            }
        }.apply {
            orientation = LinearLayout.VERTICAL
            elevation = dpF(14f)
            clipToOutline = true
            background = GradientDrawable().apply {
                setColor(palette.chatBg)
                setStroke(dp(1), palette.border)
                cornerRadius = dpF(20f)
            }
        }

        val params = WindowManager.LayoutParams(
            windowW,
            windowH,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or
                WindowManager.LayoutParams.FLAG_WATCH_OUTSIDE_TOUCH or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = miniWindowX
            y = miniWindowY
            softInputMode = WindowManager.LayoutParams.SOFT_INPUT_ADJUST_PAN
        }

        root.setOnTouchListener { _, event ->
            if (event.action == MotionEvent.ACTION_OUTSIDE && isInputFocused) {
                deactivateTextInputFocus()
                return@setOnTouchListener true
            }
            false
        }

        // 1. Header Area (Draggable + Swipe Left/Right to Collapse into Bubble)
        val header = buildMiniWindowHeader(root, params, windowW, windowH)
        root.addView(header)

        // 2. Body Area (Chat Tab + History Tab)
        val bodyFrame = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f
            )
            setBackgroundColor(palette.chatBg)
        }

        val chatRoot = FrameLayout(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }
        val historyRoot = buildHistoryTabRoot()
        val settingsRoot = buildSettingsTabRoot()

        chatTabRoot = chatRoot
        historyTabRoot = historyRoot
        settingsTabRoot = settingsRoot

        bodyFrame.addView(chatRoot)
        bodyFrame.addView(historyRoot)
        bodyFrame.addView(settingsRoot)
        root.addView(bodyFrame)

        miniWindowView = root
        miniWindowParams = params
        lastRenderedIsDark = state.isDark
        lastRenderedConnected = null

        refreshMiniWindowContent(initialDraft = preserveDraft)
        applyTabSelection(activeTab)

        try {
            windowManager.addView(root, params)
        } catch (_: Exception) {
            miniWindowView = null
            miniWindowParams = null
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun buildMiniWindowHeader(
        root: LinearLayout,
        params: WindowManager.LayoutParams,
        windowW: Int,
        windowH: Int
    ): View {
        val touchSlop = ViewConfiguration.get(this).scaledTouchSlop

        val header = object : LinearLayout(this) {
            private var downRawX = 0f
            private var downRawY = 0f
            private var startX = 0
            private var startY = 0
            private var isDragging = false
            private var velocityTracker: VelocityTracker? = null

            override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
                when (ev.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        downRawX = ev.rawX
                        downRawY = ev.rawY
                        startX = params.x
                        startY = params.y
                        isDragging = false
                        velocityTracker?.recycle()
                        velocityTracker = VelocityTracker.obtain().apply { addMovement(ev) }
                    }

                    MotionEvent.ACTION_MOVE -> {
                        velocityTracker?.addMovement(ev)
                        val dx = ev.rawX - downRawX
                        val dy = ev.rawY - downRawY
                        if (hypot(dx.toDouble(), dy.toDouble()) > touchSlop) {
                            isDragging = true
                            deactivateTextInputFocus()
                            return true
                        }
                    }

                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        velocityTracker?.recycle()
                        velocityTracker = null
                    }
                }
                return false
            }

            override fun onTouchEvent(event: MotionEvent): Boolean {
                val bounds = getScreenBounds()
                when (event.actionMasked) {
                    MotionEvent.ACTION_DOWN -> {
                        downRawX = event.rawX
                        downRawY = event.rawY
                        startX = params.x
                        startY = params.y
                        isDragging = false
                        velocityTracker?.recycle()
                        velocityTracker = VelocityTracker.obtain().apply { addMovement(event) }
                        return true
                    }

                    MotionEvent.ACTION_MOVE -> {
                        velocityTracker?.addMovement(event)
                        val dx = event.rawX - downRawX
                        val dy = event.rawY - downRawY
                        if (!isDragging && hypot(dx.toDouble(), dy.toDouble()) > touchSlop) {
                            isDragging = true
                            deactivateTextInputFocus()
                        }
                        if (isDragging) {
                            val minDragX = -(windowW * 0.45f).toInt()
                            val maxDragX = bounds.width - (windowW * 0.55f).toInt()
                            val minDragY = bounds.topInset + dp(4)
                            val maxDragY = max(minDragY, bounds.height - bounds.bottomInset - windowH - dp(4))

                            params.x = (startX + dx.toInt()).coerceIn(minDragX, maxDragX)
                            params.y = (startY + dy.toInt()).coerceIn(minDragY, maxDragY)
                            miniWindowX = params.x
                            miniWindowY = params.y
                            safeUpdateLayout(root, params)

                            val nearLeftEdge = params.x < -(windowW * 0.16f).toInt()
                            val nearRightEdge = params.x + windowW > bounds.width + (windowW * 0.16f).toInt()
                            root.alpha = if (nearLeftEdge || nearRightEdge) 0.82f else 1.0f
                        }
                        return true
                    }

                    MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                        root.alpha = 1.0f
                        val tracker = velocityTracker
                        tracker?.addMovement(event)
                        tracker?.computeCurrentVelocity(1000)
                        val vx = tracker?.xVelocity ?: 0f
                        val vy = tracker?.yVelocity ?: 0f
                        tracker?.recycle()
                        velocityTracker = null

                        val dx = event.rawX - downRawX
                        val collapseLeft = params.x < -(windowW * 0.16f).toInt() ||
                            (dx < -dp(64) && abs(vx) > abs(vy) * 1.15f && vx < -550f)
                        val collapseRight = params.x + windowW > bounds.width + (windowW * 0.16f).toInt() ||
                            (dx > dp(64) && abs(vx) > abs(vy) * 1.15f && vx > 550f)

                        if (collapseLeft || collapseRight) {
                            lastDockedSide = if (collapseLeft) EdgeSide.LEFT else EdgeSide.RIGHT
                            lastBubbleY = params.y + dp(6)
                            showFloatingBubble(animateEdgeSnap = true)
                        } else {
                            val maxX = max(dp(8), bounds.width - windowW - dp(8))
                            val maxY = max(bounds.topInset + dp(8), bounds.height - bounds.bottomInset - windowH - dp(8))
                            params.x = params.x.coerceIn(dp(8), maxX)
                            params.y = params.y.coerceIn(bounds.topInset + dp(8), maxY)
                            miniWindowX = params.x
                            miniWindowY = params.y
                            safeUpdateLayout(root, params)
                        }
                        return true
                    }
                }
                return super.onTouchEvent(event)
            }
        }.apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(palette.bgApp)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        }

        // Top drag handle bar
        val handleContainer = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
            setPadding(0, dp(7), 0, dp(3))
        }
        val handlePill = View(this).apply {
            layoutParams = FrameLayout.LayoutParams(dp(36), dp(4), Gravity.CENTER)
            background = GradientDrawable().apply {
                setColor(palette.controlBorder)
                cornerRadius = dpF(2f)
            }
        }
        handleContainer.addView(handlePill)
        header.addView(handleContainer)

        // Top Header Info + "Buka Layar Penuh"
        val topRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(2), dp(12), dp(8))
        }

        val dot = View(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(8), dp(8)).apply {
                marginEnd = dp(7)
            }
        }
        headerStatusDot = dot

        val titleCol = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = dp(8)
            }
        }

        val deviceTitle = TextView(this).apply {
            textSize = 13f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.text)
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                marginEnd = dp(5)
            }
        }
        headerDeviceTitle = deviceTitle

        val statusText = TextView(this).apply {
            textSize = 11f
            setTextColor(palette.textMuted)
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.END
        }
        headerStatusText = statusText

        titleCol.addView(deviceTitle)
        titleCol.addView(statusText)

        // Button: "Buka Layar Penuh"
        val openFullBtn = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(9), dp(5), dp(9), dp(5))
            background = GradientDrawable().apply {
                setColor(palette.control)
                setStroke(dp(1), palette.controlBorder)
                cornerRadius = dpF(9f)
            }
            isClickable = true
            isFocusable = false
            contentDescription = "Buka Layar Penuh"
            setOnClickListener {
                deactivateTextInputFocus()
                val targetRoute = when (activeTab) {
                    OverlayTab.HISTORY -> "/riwayat"
                    OverlayTab.SETTINGS -> "/pengaturan"
                    OverlayTab.CHAT -> "/kirim"
                }
                FloatingOverlayBridge.openMainApp(
                    this@FloatingOverlayService,
                    targetRoute
                )
            }
        }
        val expandIcon = ImageView(this).apply {
            setImageResource(R.drawable.ic_overlay_expand)
            setColorFilter(palette.accent)
            layoutParams = LinearLayout.LayoutParams(dp(13), dp(13)).apply {
                marginEnd = dp(5)
            }
        }
        val expandLabel = TextView(this).apply {
            text = "Buka Layar Penuh"
            textSize = 11f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.textSecondary)
            isSingleLine = true
        }
        openFullBtn.addView(expandIcon)
        openFullBtn.addView(expandLabel)

        topRow.addView(dot)
        topRow.addView(titleCol)
        topRow.addView(openFullBtn)
        header.addView(topRow)

        // Compact 3-Tab Segmented Control ("Chat" | "History" | "Pengaturan")
        val tabStripWrapper = FrameLayout(this).apply {
            setPadding(dp(12), 0, dp(12), dp(9))
        }
        val tabTrack = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(3), dp(3), dp(3), dp(3))
            background = GradientDrawable().apply {
                setColor(palette.controlTrack)
                setStroke(dp(1), palette.border)
                cornerRadius = dpF(11f)
            }
        }

        val chatTab = TextView(this).apply {
            text = "Chat"
            textSize = 11.5f
            isSingleLine = true
            gravity = Gravity.CENTER
            setPadding(0, dp(6), 0, dp(6))
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 0.9f).apply {
                marginEnd = dp(2)
            }
            setOnClickListener {
                applyTabSelection(OverlayTab.CHAT)
            }
        }

        val historyTab = TextView(this).apply {
            text = "History"
            textSize = 11.5f
            isSingleLine = true
            gravity = Gravity.CENTER
            setPadding(0, dp(6), 0, dp(6))
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 0.95f).apply {
                marginStart = dp(1)
                marginEnd = dp(1)
            }
            setOnClickListener {
                applyTabSelection(OverlayTab.HISTORY)
            }
        }

        val settingsTab = TextView(this).apply {
            text = "Pengaturan"
            textSize = 11.5f
            isSingleLine = true
            gravity = Gravity.CENTER
            setPadding(0, dp(6), 0, dp(6))
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1.25f).apply {
                marginStart = dp(2)
            }
            setOnClickListener {
                applyTabSelection(OverlayTab.SETTINGS)
            }
        }

        tabChatBtn = chatTab
        tabHistoryBtn = historyTab
        tabSettingsBtn = settingsTab

        tabTrack.addView(chatTab)
        tabTrack.addView(historyTab)
        tabTrack.addView(settingsTab)
        tabStripWrapper.addView(tabTrack)
        header.addView(tabStripWrapper)

        // Bottom Header Divider
        val divider = View(this).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(1))
            setBackgroundColor(palette.divider)
        }
        header.addView(divider)

        return header
    }

    private fun styleTabButton(button: TextView?, selected: Boolean) {
        button?.apply {
            background = if (selected) {
                GradientDrawable().apply {
                    setColor(palette.controlSelected)
                    cornerRadius = dpF(8f)
                }
            } else {
                null
            }
            setTextColor(if (selected) palette.controlSelectedText else palette.textMuted)
            setTypeface(null, if (selected) Typeface.BOLD else Typeface.NORMAL)
        }
    }

    private fun applyTabSelection(tab: OverlayTab) {
        activeTab = tab
        if (tab != OverlayTab.CHAT) {
            deactivateTextInputFocus()
        }

        styleTabButton(tabChatBtn, tab == OverlayTab.CHAT)
        styleTabButton(tabHistoryBtn, tab == OverlayTab.HISTORY)
        styleTabButton(tabSettingsBtn, tab == OverlayTab.SETTINGS)

        chatTabRoot?.visibility = if (tab == OverlayTab.CHAT) View.VISIBLE else View.GONE
        historyTabRoot?.visibility = if (tab == OverlayTab.HISTORY) View.VISIBLE else View.GONE
        settingsTabRoot?.visibility = if (tab == OverlayTab.SETTINGS) View.VISIBLE else View.GONE

        if (tab == OverlayTab.CHAT) {
            scrollChatToBottom()
        } else if (tab == OverlayTab.SETTINGS) {
            refreshSettingsTab()
        }
    }

    private fun refreshMiniWindowContent(initialDraft: String = "") {
        val connected = state.isConnected

        val statusDotColor = when (state.connectionStatus) {
            "connected" -> palette.accent
            "connecting" -> palette.textMuted
            else -> palette.iconMuted
        }
        headerStatusDot?.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setColor(statusDotColor)
        }
        headerDeviceTitle?.text = if (connected) {
            state.activeDeviceName ?: "Desktop"
        } else {
            "SyncBoard"
        }
        headerStatusText?.text = "(${state.connectionLabel})"

        if (lastRenderedConnected != connected || lastRenderedIsDark != state.isDark) {
            lastRenderedConnected = connected
            lastRenderedIsDark = state.isDark
            rebuildChatTabContent(connected = connected, initialDraft = initialDraft)
        } else if (connected) {
            refreshChatMessages()
        }

        refreshHistoryList()
        refreshSettingsTab()
    }

    // -------------------------------------------------------------------------
    // Tab 1: Chat
    // -------------------------------------------------------------------------

    private fun rebuildChatTabContent(connected: Boolean, initialDraft: String = "") {
        val root = chatTabRoot ?: return
        root.removeAllViews()
        messageInput = null
        sendBtnContainer = null
        sendBtnIcon = null
        chatScrollView = null
        chatMessagesContainer = null

        if (!connected) {
            deactivateTextInputFocus()
            root.addView(buildDisconnectedChatView())
            return
        }

        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }

        val scroll = ScrollView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f
            )
            isVerticalScrollBarEnabled = true
        }
        val messagesCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(10))
        }
        scroll.addView(messagesCol)

        chatScrollView = scroll
        chatMessagesContainer = messagesCol

        layout.addView(scroll)
        layout.addView(buildChatComposerBar(initialDraft))
        root.addView(layout)

        refreshChatMessages()
    }

    private fun buildDisconnectedChatView(): View {
        val scroll = ScrollView(this).apply {
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
            isFillViewport = true
        }

        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(22), dp(20), dp(22), dp(20))
        }

        val iconBox = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(50), dp(50)).apply {
                bottomMargin = dp(12)
            }
            background = GradientDrawable().apply {
                setColor(palette.surface)
                setStroke(dp(1), palette.border)
                cornerRadius = dpF(14f)
            }
        }
        val wifiIcon = ImageView(this).apply {
            setImageResource(R.drawable.ic_overlay_wifi_off)
            setColorFilter(palette.iconMuted)
            layoutParams = FrameLayout.LayoutParams(dp(22), dp(22), Gravity.CENTER)
        }
        iconBox.addView(wifiIcon)

        val title = TextView(this).apply {
            text = "Belum terhubung ke perangkat mana pun"
            textSize = 14f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.text)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = dp(6)
            }
        }

        val subtitle = TextView(this).apply {
            text = "Hubungkan atau pasangkan ke desktop SyncBoard di Wi-Fi yang sama untuk mulai berkirim pesan."
            textSize = 12f
            setTextColor(palette.textMuted)
            gravity = Gravity.CENTER
            setLineSpacing(dpF(2f), 1f)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = dp(16)
            }
        }

        val openAppBtn = TextView(this).apply {
            text = "Buka SyncBoard"
            textSize = 12.5f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.onAccent)
            gravity = Gravity.CENTER
            setPadding(dp(18), dp(10), dp(18), dp(10))
            background = GradientDrawable().apply {
                setColor(palette.accent)
                cornerRadius = dpF(11f)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = dp(8)
            }
            setOnClickListener {
                FloatingOverlayBridge.openMainApp(this@FloatingOverlayService, "/kirim")
            }
        }

        val qrBtn = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dp(16), dp(9), dp(16), dp(9))
            background = GradientDrawable().apply {
                setColor(palette.control)
                setStroke(dp(1), palette.controlBorder)
                cornerRadius = dpF(10f)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
            setOnClickListener {
                FloatingOverlayBridge.openMainApp(this@FloatingOverlayService, "/pasangkan")
            }
        }
        val qrIcon = ImageView(this).apply {
            setImageResource(R.drawable.ic_overlay_qr)
            setColorFilter(palette.accent)
            layoutParams = LinearLayout.LayoutParams(dp(14), dp(14)).apply {
                marginEnd = dp(6)
            }
        }
        val qrLabel = TextView(this).apply {
            text = "Pasangkan QR"
            textSize = 12f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.accent)
        }
        qrBtn.addView(qrIcon)
        qrBtn.addView(qrLabel)

        container.addView(iconBox)
        container.addView(title)
        container.addView(subtitle)
        container.addView(openAppBtn)
        container.addView(qrBtn)
        scroll.addView(container)
        return scroll
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun buildChatComposerBar(initialDraft: String): View {
        val barWrapper = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(palette.surface)
        }

        val divider = View(this).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(1))
            setBackgroundColor(palette.divider)
        }
        barWrapper.addView(divider)

        val composerPad = FrameLayout(this).apply {
            setPadding(dp(10), dp(8), dp(10), dp(8))
        }

        val inputBox = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.BOTTOM
            setPadding(dp(4), dp(4), dp(4), dp(4))
            background = GradientDrawable().apply {
                setColor(palette.surfaceInset)
                setStroke(dp(1), palette.border)
                cornerRadius = dpF(14f)
            }
        }

        // Attach file/photo button -> opens MainActivity /kirim
        val attachBtn = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(32), dp(34))
            contentDescription = "Kirim Berkas atau Foto"
            setOnClickListener {
                deactivateTextInputFocus()
                FloatingOverlayBridge.openMainApp(this@FloatingOverlayService, "/kirim")
            }
        }
        val attachIcon = ImageView(this).apply {
            setImageResource(R.drawable.ic_overlay_attach)
            setColorFilter(palette.textMuted)
            layoutParams = FrameLayout.LayoutParams(dp(17), dp(17), Gravity.CENTER)
        }
        attachBtn.addView(attachIcon)

        // Scan QR button -> opens MainActivity /pasangkan
        val qrBtn = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(30), dp(34))
            contentDescription = "Pindai QR Pasangan"
            setOnClickListener {
                deactivateTextInputFocus()
                FloatingOverlayBridge.openMainApp(this@FloatingOverlayService, "/pasangkan")
            }
        }
        val qrIcon = ImageView(this).apply {
            setImageResource(R.drawable.ic_overlay_qr)
            setColorFilter(palette.textMuted)
            layoutParams = FrameLayout.LayoutParams(dp(16), dp(16), Gravity.CENTER)
        }
        qrBtn.addView(qrIcon)

        // Text input with dynamic FLAG_NOT_FOCUSABLE keyboard management
        val editText = OverlayEditText(this).apply {
            hint = "Ketik pesan atau tautan..."
            setText(initialDraft)
            setTextColor(palette.text)
            setHintTextColor(palette.textMuted)
            textSize = 13f
            background = null
            setPadding(dp(6), dp(7), dp(6), dp(7))
            minLines = 1
            maxLines = 3
            inputType = InputType.TYPE_CLASS_TEXT
            setHorizontallyScrolling(false)
            imeOptions = EditorInfo.IME_ACTION_SEND
            isFocusable = true
            isFocusableInTouchMode = true
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)

            onBackPreIme = {
                deactivateTextInputFocus()
            }

            setOnTouchListener { _, ev ->
                if (ev.action == MotionEvent.ACTION_UP) {
                    activateTextInputFocus()
                }
                false
            }

            setOnEditorActionListener { _, actionId, _ ->
                if (actionId == EditorInfo.IME_ACTION_SEND) {
                    submitOverlayText()
                    true
                } else {
                    false
                }
            }

            addTextChangedListener(object : TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
                override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
                override fun afterTextChanged(s: Editable?) {
                    updateSendButtonAppearance(!s.isNullOrEmpty())
                }
            })
        }
        messageInput = editText

        // Send button
        val sendContainer = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(34), dp(34)).apply {
                marginStart = dp(4)
            }
            contentDescription = "Kirim Pesan"
            setOnClickListener {
                submitOverlayText()
            }
        }
        val sendIcon = ImageView(this).apply {
            setImageResource(R.drawable.ic_overlay_send)
            layoutParams = FrameLayout.LayoutParams(dp(16), dp(16), Gravity.CENTER)
        }
        sendContainer.addView(sendIcon)

        sendBtnContainer = sendContainer
        sendBtnIcon = sendIcon
        updateSendButtonAppearance(initialDraft.isNotEmpty())

        inputBox.addView(attachBtn)
        inputBox.addView(qrBtn)
        inputBox.addView(editText)
        inputBox.addView(sendContainer)
        composerPad.addView(inputBox)
        barWrapper.addView(composerPad)

        return barWrapper
    }

    private fun updateSendButtonAppearance(hasText: Boolean) {
        val bgColor = if (hasText) {
            palette.accent
        } else {
            (palette.accent and 0x00FFFFFF) or 0x59000000
        }
        val iconColor = if (hasText) {
            palette.onAccent
        } else {
            (palette.onAccent and 0x00FFFFFF) or 0x99000000.toInt()
        }

        sendBtnContainer?.apply {
            isEnabled = hasText
            background = GradientDrawable().apply {
                setColor(bgColor)
                cornerRadius = dpF(10f)
            }
        }
        sendBtnIcon?.setColorFilter(iconColor)
    }

    private fun activateTextInputFocus() {
        val params = miniWindowParams ?: return
        val root = miniWindowView ?: return
        val edit = messageInput ?: return

        val bounds = getScreenBounds()
        val windowBottom = params.y + root.height
        val safeImeTop = (bounds.height * 0.50f).toInt()
        var layoutDirty = false

        if (windowBottom > safeImeTop) {
            if (yBeforeKeyboard == null) {
                yBeforeKeyboard = params.y
            }
            val raisedY = max(bounds.topInset + dp(8), safeImeTop - root.height)
            if (raisedY < params.y) {
                params.y = raisedY
                miniWindowY = raisedY
                layoutDirty = true
            }
        }

        if ((params.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE) != 0) {
            params.flags = params.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE.inv()
            layoutDirty = true
        }
        if (layoutDirty) {
            safeUpdateLayout(root, params)
        }
        isInputFocused = true
        edit.post {
            edit.requestFocus()
            imm.showSoftInput(edit, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    private fun deactivateTextInputFocus() {
        val params = miniWindowParams
        val root = miniWindowView
        val edit = messageInput

        if (edit != null) {
            imm.hideSoftInputFromWindow(edit.windowToken, 0)
            edit.clearFocus()
        }
        if (params != null && root != null) {
            var layoutDirty = false
            if ((params.flags and WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE) == 0) {
                params.flags = params.flags or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                layoutDirty = true
            }
            yBeforeKeyboard?.let { savedY ->
                params.y = savedY
                miniWindowY = savedY
                yBeforeKeyboard = null
                layoutDirty = true
            }
            if (layoutDirty) {
                safeUpdateLayout(root, params)
            }
        } else {
            yBeforeKeyboard = null
        }
        isInputFocused = false
    }

    private fun submitOverlayText() {
        val edit = messageInput ?: return
        val text = edit.text?.toString() ?: ""
        if (text.isEmpty()) return

        if (!state.isConnected) {
            Toast.makeText(this, "Belum terhubung ke perangkat mana pun", Toast.LENGTH_SHORT).show()
            return
        }

        edit.setText("")
        updateSendButtonAppearance(false)
        deactivateTextInputFocus()

        FloatingOverlayBridge.sendTextFromOverlay(text) { ok, err ->
            if (!ok && !err.isNullOrBlank()) {
                Toast.makeText(this@FloatingOverlayService, err, Toast.LENGTH_SHORT).show()
            }
        }
    }

    private fun refreshChatMessages() {
        val container = chatMessagesContainer ?: return
        container.removeAllViews()

        val recentChat = state.transfers
            .sortedBy { it.createdAtMs }
            .takeLast(20)

        if (recentChat.isEmpty()) {
            val emptyHint = TextView(this).apply {
                text = "Terhubung ke ${state.activeDeviceName ?: "Desktop"}.\nKetik teks atau tempel tautan di bawah untuk mengirim."
                textSize = 12f
                setTextColor(palette.textMuted)
                gravity = Gravity.CENTER
                setPadding(dp(12), dp(36), dp(12), dp(24))
            }
            container.addView(emptyHint)
            return
        }

        for (item in recentChat) {
            container.addView(buildCompactChatRow(item))
        }
        scrollChatToBottom()
    }

    private fun scrollChatToBottom() {
        chatScrollView?.post {
            chatScrollView?.fullScroll(View.FOCUS_DOWN)
        }
    }

    private fun buildCompactChatRow(item: OverlayTransferItem): View {
        val isOutgoing = item.direction == "out"

        val row = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = if (isOutgoing) Gravity.END else Gravity.START
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = dp(8)
            }
        }

        val meta = TextView(this).apply {
            val who = if (isOutgoing) "Ponsel Ini" else "Desktop"
            val statusPart = if (item.status != "Selesai") " • ${item.status}" else ""
            text = "$who • ${item.timeLabel}$statusPart"
            textSize = 10f
            setTextColor(palette.textMuted)
            setPadding(dp(4), 0, dp(4), dp(3))
        }
        row.addView(meta)

        val bubble = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(11), dp(8), dp(11), dp(8))
            background = GradientDrawable().apply {
                if (isOutgoing) {
                    setColor(palette.neutralFillBg)
                } else {
                    setColor(palette.surface)
                    setStroke(dp(1), palette.border)
                }
                cornerRadius = dpF(13f)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        }

        val textColor = if (isOutgoing) palette.neutralFillText else palette.text
        val mutedBubbleColor = if (isOutgoing) {
            (palette.neutralFillText and 0x00FFFFFF) or 0xBF000000.toInt()
        } else {
            palette.textMuted
        }

        if (item.kind == "text" || item.kind == "link") {
            val msgTv = TextView(this).apply {
                text = item.textBody ?: ""
                textSize = 12.5f
                setTextColor(textColor)
                maxWidth = dp(245)
                setLineSpacing(dpF(2f), 1f)
            }
            bubble.addView(msgTv)

            val actionsRow = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.END
                setPadding(0, dp(5), 0, 0)
            }

            if (item.textBody != null) {
                actionsRow.addView(
                    buildMiniChip(
                        label = if (copiedFeedbackId == item.id) "Disalin" else "Salin",
                        textColor = textColor,
                        bgColor = if (isOutgoing) 0x1A000000 else palette.control,
                        borderColor = if (isOutgoing) null else palette.controlBorder
                    ) {
                        copyTextToClipboard(item.id, item.textBody)
                    }
                )
            }

            if (item.kind == "link" && item.textBody != null) {
                actionsRow.addView(
                    buildMiniChip(
                        label = "Buka",
                        textColor = if (isOutgoing) palette.neutralFillText else palette.accentTintText,
                        bgColor = if (isOutgoing) 0x1A000000 else palette.accentTintBg,
                        borderColor = null,
                        startMarginDp = 6
                    ) {
                        openTransferItem(item)
                    }
                )
            }
            bubble.addView(actionsRow)
        } else {
            val fileRow = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
            }
            val icon = ImageView(this).apply {
                setImageResource(
                    if (item.kind == "photo") R.drawable.ic_overlay_photo else R.drawable.ic_overlay_file
                )
                setColorFilter(if (isOutgoing) palette.neutralFillText else palette.accent)
                layoutParams = LinearLayout.LayoutParams(dp(18), dp(18)).apply {
                    marginEnd = dp(8)
                }
            }
            val fileMetaCol = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
            }
            val nameTv = TextView(this).apply {
                text = item.fileName ?: "Berkas"
                textSize = 12f
                typeface = Typeface.MONOSPACE
                setTextColor(textColor)
                maxWidth = dp(200)
                maxLines = 2
                ellipsize = TextUtils.TruncateAt.END
            }
            val sizeLabel = item.fileSize?.let { formatBytes(it) } ?: item.status
            val subTv = TextView(this).apply {
                text = if (item.status == "Mengirim") {
                    "$sizeLabel • ${(item.progress * 100).toInt()}%"
                } else {
                    "$sizeLabel • ${item.status}"
                }
                textSize = 10.5f
                setTextColor(mutedBubbleColor)
            }
            fileMetaCol.addView(nameTv)
            fileMetaCol.addView(subTv)
            fileRow.addView(icon)
            fileRow.addView(fileMetaCol)
            bubble.addView(fileRow)
        }

        row.addView(bubble)
        return row
    }

    // -------------------------------------------------------------------------
    // Tab 2: History (Always shows local SQLite transfers)
    // -------------------------------------------------------------------------

    private fun buildHistoryTabRoot(): LinearLayout {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
            visibility = View.GONE
        }

        val infoStrip = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(palette.surfaceInset)
            setPadding(dp(12), dp(7), dp(12), dp(7))
        }
        val infoLabel = TextView(this).apply {
            text = "Riwayat Transfer Lokal"
            textSize = 11.5f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.textSecondary)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        val countBadge = TextView(this).apply {
            textSize = 10.5f
            setTextColor(palette.textMuted)
        }
        historyCountBadge = countBadge
        infoStrip.addView(infoLabel)
        infoStrip.addView(countBadge)

        val stripDivider = View(this).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(1))
            setBackgroundColor(palette.divider)
        }

        val scroll = ScrollView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f
            )
        }
        val listCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(12))
        }
        scroll.addView(listCol)

        historyScrollView = scroll
        historyListContainer = listCol

        root.addView(infoStrip)
        root.addView(stripDivider)
        root.addView(scroll)
        return root
    }

    // -------------------------------------------------------------------------
    // Tab 3: Pengaturan
    // -------------------------------------------------------------------------

    private fun buildSettingsTabRoot(): LinearLayout {
        settingsThemeButtons.clear()

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
            visibility = View.GONE
        }

        val infoStrip = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(palette.surfaceInset)
            setPadding(dp(12), dp(7), dp(12), dp(7))
        }
        val infoLabel = TextView(this).apply {
            text = "Pengaturan Floating App"
            textSize = 11.5f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.textSecondary)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        infoStrip.addView(infoLabel)

        val stripDivider = View(this).apply {
            layoutParams = LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(1))
            setBackgroundColor(palette.divider)
        }

        val scroll = ScrollView(this).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f
            )
        }
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(12), dp(10), dp(12), dp(12))
        }

        // 1. Theme Quick Switcher Card
        val themeCard = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(11), dp(10), dp(11), dp(10))
            background = GradientDrawable().apply {
                setColor(palette.surface)
                setStroke(dp(1), palette.border)
                cornerRadius = dpF(13f)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = dp(8)
            }
        }
        val themeTitle = TextView(this).apply {
            text = "Tema Tampilan"
            textSize = 12.5f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.text)
            setPadding(0, 0, 0, dp(7))
        }
        val themeTrack = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(dp(3), dp(3), dp(3), dp(3))
            background = GradientDrawable().apply {
                setColor(palette.controlTrack)
                setStroke(dp(1), palette.border)
                cornerRadius = dpF(10f)
            }
        }
        for ((key, label) in listOf("dark" to "Gelap", "light" to "Terang", "system" to "Sistem")) {
            val btn = TextView(this).apply {
                text = label
                textSize = 11f
                isSingleLine = true
                gravity = Gravity.CENTER
                setPadding(0, dp(5), 0, dp(5))
                layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
                setOnClickListener {
                    FloatingOverlayBridge.updateSettingFromOverlay("themeMode", key) { ok, err ->
                        if (!ok && !err.isNullOrBlank()) {
                            Toast.makeText(this@FloatingOverlayService, err, Toast.LENGTH_SHORT).show()
                        }
                    }
                }
            }
            settingsThemeButtons[key] = btn
            themeTrack.addView(btn)
        }
        themeCard.addView(themeTitle)
        themeCard.addView(themeTrack)
        content.addView(themeCard)

        // 2. Incoming File Confirmation Quick Toggle Card
        val confirmCard = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(11), dp(10), dp(11), dp(10))
            background = GradientDrawable().apply {
                setColor(palette.surface)
                setStroke(dp(1), palette.border)
                cornerRadius = dpF(13f)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = dp(8)
            }
            setOnClickListener {
                val nextVal = !state.requireFileConfirmation
                FloatingOverlayBridge.updateSettingFromOverlay("requireFileConfirmation", nextVal) { ok, err ->
                    if (!ok && !err.isNullOrBlank()) {
                        Toast.makeText(this@FloatingOverlayService, err, Toast.LENGTH_SHORT).show()
                    }
                }
            }
        }
        val confirmTextCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                marginEnd = dp(8)
            }
        }
        confirmTextCol.addView(TextView(this).apply {
            text = "Konfirmasi Penerimaan File"
            textSize = 12.5f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.text)
        })
        confirmTextCol.addView(TextView(this).apply {
            text = "Tanya Terima / Tolak sebelum menyimpan"
            textSize = 10.5f
            setTextColor(palette.textMuted)
            setPadding(0, dp(2), 0, 0)
        })
        val confirmBadge = TextView(this).apply {
            textSize = 11f
            setTypeface(typeface, Typeface.BOLD)
            setPadding(dp(10), dp(4), dp(10), dp(4))
        }
        settingsConfirmBadge = confirmBadge
        confirmCard.addView(confirmTextCol)
        confirmCard.addView(confirmBadge)
        content.addView(confirmCard)

        // 3. Open Full Settings Card
        val openFullSettingsCard = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(11), dp(10), dp(11), dp(10))
            background = GradientDrawable().apply {
                setColor(palette.surface)
                setStroke(dp(1), palette.border)
                cornerRadius = dpF(13f)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = dp(10)
            }
            setOnClickListener {
                FloatingOverlayBridge.openMainApp(this@FloatingOverlayService, "/pengaturan")
            }
        }
        openFullSettingsCard.addView(ImageView(this).apply {
            setImageResource(R.drawable.ic_overlay_settings)
            setColorFilter(palette.accent)
            layoutParams = LinearLayout.LayoutParams(dp(17), dp(17)).apply {
                marginEnd = dp(9)
            }
        })
        openFullSettingsCard.addView(TextView(this).apply {
            text = "Buka Pengaturan Lengkap"
            textSize = 12.5f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.text)
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        })
        openFullSettingsCard.addView(ImageView(this).apply {
            setImageResource(R.drawable.ic_overlay_expand)
            setColorFilter(palette.textMuted)
            layoutParams = LinearLayout.LayoutParams(dp(14), dp(14))
        })
        content.addView(openFullSettingsCard)

        // 4. Close Floating App Button (prominent danger action inside Pengaturan)
        val closeBtn = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(11), dp(12), dp(11))
            background = GradientDrawable().apply {
                setColor(palette.dangerBg)
                setStroke(dp(1), palette.dangerBorder)
                cornerRadius = dpF(13f)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
            contentDescription = "Tutup Floating App"
            setOnClickListener {
                closeFloatingOverlay()
            }
        }
        val closeIconBox = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(30), dp(30)).apply {
                marginEnd = dp(10)
            }
            background = GradientDrawable().apply {
                setColor((palette.dangerText and 0x00FFFFFF) or 0x1F000000)
                cornerRadius = dpF(8f)
            }
        }
        closeIconBox.addView(ImageView(this).apply {
            setImageResource(R.drawable.ic_overlay_close)
            setColorFilter(palette.dangerText)
            layoutParams = FrameLayout.LayoutParams(dp(16), dp(16), Gravity.CENTER)
        })
        val closeTextCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        closeTextCol.addView(TextView(this).apply {
            text = "Tutup Floating App"
            textSize = 13f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(palette.dangerText)
        })
        closeTextCol.addView(TextView(this).apply {
            text = "Menutup jendela dan gelembung SyncBoard dari layar"
            textSize = 10.5f
            setTextColor((palette.dangerText and 0x00FFFFFF) or 0xCC000000.toInt())
            setPadding(0, dp(2), 0, 0)
        })
        closeBtn.addView(closeIconBox)
        closeBtn.addView(closeTextCol)
        content.addView(closeBtn)

        scroll.addView(content)
        root.addView(infoStrip)
        root.addView(stripDivider)
        root.addView(scroll)

        refreshSettingsTab()
        return root
    }

    private fun refreshSettingsTab() {
        for ((key, btn) in settingsThemeButtons) {
            val selected = state.themeMode == key
            btn.background = if (selected) {
                GradientDrawable().apply {
                    setColor(palette.controlSelected)
                    cornerRadius = dpF(7f)
                }
            } else {
                null
            }
            btn.setTextColor(if (selected) palette.controlSelectedText else palette.textMuted)
            btn.setTypeface(null, if (selected) Typeface.BOLD else Typeface.NORMAL)
        }

        settingsConfirmBadge?.apply {
            val active = state.requireFileConfirmation
            text = if (active) "Aktif" else "Nonaktif"
            setTextColor(if (active) palette.accentTintText else palette.textMuted)
            background = GradientDrawable().apply {
                setColor(if (active) palette.accentTintBg else palette.control)
                if (!active) setStroke(dp(1), palette.controlBorder)
                cornerRadius = dpF(8f)
            }
        }
    }

    private fun closeFloatingOverlay() {
        removeAllOverlays()
        Toast.makeText(this, "Floating app ditutup", Toast.LENGTH_SHORT).show()
        stopSelf()
    }

    private fun refreshHistoryList() {
        val container = historyListContainer ?: return
        container.removeAllViews()

        val sorted = state.transfers
            .sortedWith(
                compareByDescending<OverlayTransferItem> { it.pinned }
                    .thenByDescending { it.pinnedAtMs }
                    .thenByDescending { it.createdAtMs }
            )
            .take(30)

        historyCountBadge?.text = "${state.transfers.size} item"

        if (sorted.isEmpty()) {
            val emptyBox = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
                gravity = Gravity.CENTER
                setPadding(dp(16), dp(42), dp(16), dp(24))
            }
            val title = TextView(this).apply {
                text = "Belum ada riwayat transfer"
                textSize = 13.5f
                setTypeface(typeface, Typeface.BOLD)
                setTextColor(palette.text)
                gravity = Gravity.CENTER
            }
            val sub = TextView(this).apply {
                text = "Teks, tautan, foto, dan berkas lokal akan selalu tampil di sini meski sedang offline."
                textSize = 11.5f
                setTextColor(palette.textMuted)
                gravity = Gravity.CENTER
                setPadding(0, dp(5), 0, 0)
            }
            emptyBox.addView(title)
            emptyBox.addView(sub)
            container.addView(emptyBox)
            return
        }

        for (item in sorted) {
            container.addView(buildHistoryCard(item))
        }
    }

    private fun buildHistoryCard(item: OverlayTransferItem): View {
        val isIncoming = item.direction == "in"
        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(10), dp(9), dp(10), dp(9))
            background = GradientDrawable().apply {
                setColor(palette.surface)
                setStroke(dp(1), palette.border)
                cornerRadius = dpF(13f)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                bottomMargin = dp(8)
            }
        }

        val topRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.TOP
        }

        val iconTile = FrameLayout(this).apply {
            layoutParams = LinearLayout.LayoutParams(dp(34), dp(34)).apply {
                marginEnd = dp(10)
            }
            background = GradientDrawable().apply {
                setColor(palette.tile)
                setStroke(dp(1), palette.border)
                cornerRadius = dpF(10f)
            }
        }
        val kindIconRes = when (item.kind) {
            "photo" -> R.drawable.ic_overlay_photo
            "file" -> R.drawable.ic_overlay_file
            "link" -> R.drawable.ic_overlay_link
            else -> R.drawable.ic_overlay_text
        }
        val kindIcon = ImageView(this).apply {
            setImageResource(kindIconRes)
            setColorFilter(if (item.kind == "link" || isIncoming) palette.accent else palette.textSecondary)
            layoutParams = FrameLayout.LayoutParams(dp(17), dp(17), Gravity.CENTER)
        }
        iconTile.addView(kindIcon)

        val infoCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }

        val previewTv = TextView(this).apply {
            text = item.textBody ?: item.fileName ?: "Transfer"
            textSize = 12.5f
            setTextColor(palette.text)
            if (item.fileName != null && item.textBody == null) {
                typeface = Typeface.MONOSPACE
            }
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
        }

        val dirLabel = if (isIncoming) "Masuk" else "Keluar"
        val sizePart = item.fileSize?.let { " • ${formatBytes(it)}" } ?: ""
        val pinPart = if (item.pinned) " • Disematkan" else ""
        val metaTv = TextView(this).apply {
            text = "$dirLabel • ${item.timeLabel} • ${item.status}$sizePart$pinPart"
            textSize = 10.5f
            setTextColor(palette.textMuted)
            setPadding(0, dp(3), 0, 0)
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.END
        }

        infoCol.addView(previewTv)
        infoCol.addView(metaTv)
        topRow.addView(iconTile)
        topRow.addView(infoCol)
        card.addView(topRow)

        val canCopy = !item.textBody.isNullOrEmpty()
        val canOpenLink = item.kind == "link" && isWebUrl(item.textBody)
        val canOpenFile = (item.kind == "file" || item.kind == "photo") &&
            !item.savedPath.isNullOrBlank() &&
            item.status == "Selesai"

        if (canCopy || canOpenLink || canOpenFile) {
            val actionBar = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.END
                setPadding(0, dp(8), 0, 0)
            }

            if (canCopy) {
                val isCopied = copiedFeedbackId == item.id
                actionBar.addView(
                    buildActionPill(
                        iconRes = R.drawable.ic_overlay_copy,
                        label = if (isCopied) "Disalin" else "Salin",
                        textColor = if (isCopied) palette.accent else palette.textSecondary,
                        iconColor = if (isCopied) palette.accent else palette.textSecondary,
                        bgColor = palette.control,
                        borderColor = palette.controlBorder
                    ) {
                        copyTextToClipboard(item.id, item.textBody!!)
                    }
                )
            }

            if (canOpenLink || canOpenFile) {
                actionBar.addView(
                    buildActionPill(
                        iconRes = R.drawable.ic_overlay_open,
                        label = "Buka",
                        textColor = palette.accentTintText,
                        iconColor = palette.accentTintText,
                        bgColor = palette.accentTintBg,
                        borderColor = null,
                        startMarginDp = if (canCopy) 6 else 0
                    ) {
                        openTransferItem(item)
                    }
                )
            }

            card.addView(actionBar)
        }

        return card
    }

    private fun buildMiniChip(
        label: String,
        textColor: Int,
        bgColor: Int,
        borderColor: Int?,
        startMarginDp: Int = 0,
        onClick: () -> Unit
    ): TextView {
        return TextView(this).apply {
            text = label
            textSize = 10.5f
            setTypeface(typeface, Typeface.BOLD)
            setTextColor(textColor)
            setPadding(dp(8), dp(3), dp(8), dp(3))
            background = GradientDrawable().apply {
                setColor(bgColor)
                if (borderColor != null) setStroke(dp(1), borderColor)
                cornerRadius = dpF(7f)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                marginStart = dp(startMarginDp)
            }
            setOnClickListener { onClick() }
        }
    }

    private fun buildActionPill(
        iconRes: Int,
        label: String,
        textColor: Int,
        iconColor: Int,
        bgColor: Int,
        borderColor: Int?,
        startMarginDp: Int = 0,
        onClick: () -> Unit
    ): View {
        return LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(9), dp(5), dp(10), dp(5))
            background = GradientDrawable().apply {
                setColor(bgColor)
                if (borderColor != null) setStroke(dp(1), borderColor)
                cornerRadius = dpF(8f)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                marginStart = dp(startMarginDp)
            }
            addView(ImageView(this@FloatingOverlayService).apply {
                setImageResource(iconRes)
                setColorFilter(iconColor)
                layoutParams = LinearLayout.LayoutParams(dp(12), dp(12)).apply {
                    marginEnd = dp(4)
                }
            })
            addView(TextView(this@FloatingOverlayService).apply {
                text = label
                textSize = 11f
                setTypeface(typeface, Typeface.BOLD)
                setTextColor(textColor)
            })
            setOnClickListener { onClick() }
        }
    }

    // -------------------------------------------------------------------------
    // Quick Actions (Copy / Open Link / Open File)
    // -------------------------------------------------------------------------

    private fun copyTextToClipboard(itemId: String, text: String) {
        try {
            val clipboard = getSystemService(CLIPBOARD_SERVICE) as ClipboardManager
            clipboard.setPrimaryClip(ClipData.newPlainText("SyncBoard", text))
            copiedFeedbackId = itemId
            mainHandler.removeCallbacks(copyResetRunnable)
            mainHandler.postDelayed(copyResetRunnable, 1500L)
            refreshChatMessages()
            refreshHistoryList()
            Toast.makeText(this, "Teks disalin ke papan klip", Toast.LENGTH_SHORT).show()
        } catch (_: Exception) {
            Toast.makeText(this, "Gagal menyalin teks", Toast.LENGTH_SHORT).show()
        }
    }

    private fun openTransferItem(item: OverlayTransferItem) {
        deactivateTextInputFocus()

        if (item.kind == "link" && isWebUrl(item.textBody)) {
            val url = item.textBody!!.trim()
            try {
                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url)).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                }
                showFloatingBubble(animateEdgeSnap = false)
                startActivity(intent)
            } catch (_: Exception) {
                Toast.makeText(this, "Tidak ada peramban untuk membuka tautan", Toast.LENGTH_SHORT).show()
            }
            return
        }

        val path = item.savedPath
        if (path.isNullOrBlank()) {
            Toast.makeText(this, "Lokasi berkas tidak tersedia", Toast.LENGTH_SHORT).show()
            return
        }

        val file = File(path)
        if (!file.exists()) {
            Toast.makeText(this, "Berkas tidak ditemukan di penyimpanan", Toast.LENGTH_SHORT).show()
            return
        }

        try {
            val authority = "$packageName.fileProvider.com.crazecoder.openfile"
            val contentUri = FileProvider.getUriForFile(this, authority, file)
            val ext = file.extension.lowercase(Locale.ROOT)
            val mimeType = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
                ?: if (item.kind == "photo") "image/*" else "*/*"

            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, mimeType)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            showFloatingBubble(animateEdgeSnap = false)
            startActivity(intent)
        } catch (_: Exception) {
            FloatingOverlayBridge.openFileViaFlutter(path) { ok, err ->
                if (!ok) {
                    Toast.makeText(
                        this@FloatingOverlayService,
                        err ?: "Tidak ada aplikasi untuk membuka berkas ini",
                        Toast.LENGTH_SHORT
                    ).show()
                }
            }
        }
    }

    private fun isWebUrl(raw: String?): Boolean {
        val trimmed = raw?.trim() ?: return false
        return (trimmed.startsWith("http://", ignoreCase = true) ||
            trimmed.startsWith("https://", ignoreCase = true)) &&
            !trimmed.contains(Regex("\\s"))
    }

    private fun formatBytes(bytes: Long): String {
        if (bytes < 1024) return "$bytes B"
        if (bytes < 1024 * 1024) return String.format(Locale.US, "%.1f KB", bytes / 1024.0)
        if (bytes < 1024 * 1024 * 1024) return String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0))
        return String.format(Locale.US, "%.2f GB", bytes / (1024.0 * 1024.0 * 1024.0))
    }

    // -------------------------------------------------------------------------
    // Window Cleanup
    // -------------------------------------------------------------------------

    private fun hideAllOverlays() {
        removeBubble()
        removeMiniWindow()
    }

    private fun removeAllOverlays() {
        hideAllOverlays()
    }

    private fun removeBubble() {
        cancelBubbleIdleTimer()
        bubbleAnimator?.cancel()
        bubbleAnimator = null
        bubbleVisualGroup?.animate()?.cancel()
        val view = bubbleView
        bubbleView = null
        bubbleVisualGroup = null
        bubbleCircleFrame = null
        bubbleParams = null
        bubbleIconView = null
        bubbleDotView = null
        bubbleBackground = null
        safeRemoveView(view)
    }

    private fun removeMiniWindow() {
        deactivateTextInputFocus()
        val view = miniWindowView
        miniWindowView = null
        miniWindowParams = null
        headerDeviceTitle = null
        headerStatusDot = null
        headerStatusText = null
        tabChatBtn = null
        tabHistoryBtn = null
        tabSettingsBtn = null
        chatTabRoot = null
        historyTabRoot = null
        settingsTabRoot = null
        settingsConfirmBadge = null
        settingsThemeButtons.clear()
        chatScrollView = null
        chatMessagesContainer = null
        historyScrollView = null
        historyListContainer = null
        historyCountBadge = null
        messageInput = null
        sendBtnContainer = null
        sendBtnIcon = null
        yBeforeKeyboard = null
        lastRenderedConnected = null
        lastRenderedIsDark = null
        safeRemoveView(view)
    }

    private fun safeUpdateLayout(view: View?, params: WindowManager.LayoutParams?) {
        if (view != null && params != null && view.isAttachedToWindow) {
            try {
                windowManager.updateViewLayout(view, params)
            } catch (_: Exception) {
            }
        }
    }

    private fun safeRemoveView(view: View?) {
        if (view != null) {
            try {
                if (view.isAttachedToWindow) {
                    windowManager.removeViewImmediate(view)
                }
            } catch (_: Exception) {
            }
        }
    }

    private class OverlayEditText @JvmOverloads constructor(
        context: Context,
        attrs: AttributeSet? = null
    ) : EditText(context, attrs) {
        var onBackPreIme: (() -> Unit)? = null

        override fun onKeyPreIme(keyCode: Int, event: KeyEvent?): Boolean {
            if (keyCode == KeyEvent.KEYCODE_BACK && event?.action == KeyEvent.ACTION_UP) {
                onBackPreIme?.invoke()
            }
            return super.onKeyPreIme(keyCode, event)
        }
    }
}
