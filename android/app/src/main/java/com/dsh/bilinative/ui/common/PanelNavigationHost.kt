package com.dsh.bilinative.ui.common

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import androidx.core.view.OneShotPreDrawListener
import com.dsh.bilinative.theme.BvBackgroundManager
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import kotlin.math.abs

/**
 * Lifecycle & gesture coordination interface for views pushed into
 * [PanelNavigationHost] (right pane of VideoDetailPage / DynamicPage / UserSpacePage).
 */
interface PanelContentView {
    fun panelUniqueKey(): String? = null
    fun canPanelInteractivePopAt(x: Float, y: Float): Boolean = true
    fun onPanelDismissInputs() {}
    fun onPanelThemeChanged() {}
    fun onPanelTeardown() {}
}

/**
 * 1:1 port of iOS `BNPanelNavigationController`:
 * - Independent stack container for split-screen right panes & inline flows
 * - Preserves underlying scroll/reply/draft state while pushed pages are active
 * - Deduplicates consecutive identical `panelUniqueKey` pushes
 * - Full-width right-swipe interactive pop with `0.24` underlying parallax
 * - Supports temporary detach/reattach for inline <-> fullscreen expansion
 */
class PanelNavigationHost(context: Context) : FrameLayout(context) {

    private data class Entry(
        val key: String?,
        val view: View,
    )

    private val stack = ArrayList<Entry>()
    private val touchSlop = ViewConfiguration.get(context).scaledTouchSlop
    private var trackingSwipe = false
    private var lockedOutVertical = false
    private var lockedOutMultiTouch = false
    private var downX = 0f
    private var downY = 0f
    private var velocityTracker: VelocityTracker? = null
    private var animating = false
    private var poppingTopView: View? = null
    private var surfaceCardStyle = false
    private var transparentBackground = false
    private val splitDividerPaint = Paint().apply {
        color = BvTheme.color(ColorRole.PlayerMenuBorder)
        strokeWidth = BvTheme.dpF(1f)
    }

    private val springInterpolator = PathInterpolator(0.22f, 1f, 0.36f, 1f)

    var onStackChanged: ((depth: Int) -> Unit)? = null
    var onTransitionProgress: ((Float) -> Unit)? = null

    init {
        applySurfaceAppearance()
        clipChildren = true
    }

    fun setSurfaceCardStyle(enabled: Boolean) {
        if (surfaceCardStyle == enabled) {
            applySurfaceAppearance()
            return
        }
        surfaceCardStyle = enabled
        applySurfaceAppearance()
    }

    fun setTransparentBackground(transparent: Boolean) {
        if (transparentBackground == transparent) return
        transparentBackground = transparent
        applySurfaceAppearance()
    }

    private fun applySurfaceAppearance() {
        if (transparentBackground) {
            elevation = 0f
            setBackgroundColor(Color.TRANSPARENT)
        } else if (surfaceCardStyle) {
            BvComponents.styleSurfaceCard(this, BvTheme.Radius.PANEL)
        } else {
            elevation = 0f
            if (BvBackgroundManager.hasWallpaper()) {
                setBackgroundColor(Color.TRANSPARENT)
            } else {
                setBackgroundColor(BvTheme.color(ColorRole.Background))
            }
        }
    }

    val depth: Int get() = stack.size

    fun topView(): View? = stack.lastOrNull()?.view

    fun setRoot(view: View, uniqueKey: String? = (view as? PanelContentView)?.panelUniqueKey()) {
        clearAll()
        stack.add(Entry(uniqueKey, view))
        addView(view, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        view.visibility = VISIBLE
        view.translationX = 0f
        onStackChanged?.invoke(stack.size)
        onTransitionProgress?.invoke(0f)
    }

    fun push(view: View, uniqueKey: String? = (view as? PanelContentView)?.panelUniqueKey(), animated: Boolean = true) {
        if (animating) {
            finalizeActiveAnimations()
        }
        val currentTop = stack.lastOrNull()
        if (uniqueKey != null && currentTop?.key == uniqueKey) {
            return
        }
        (currentTop?.view as? PanelContentView)?.onPanelDismissInputs()

        stack.add(Entry(uniqueKey, view))
        addView(view, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        onStackChanged?.invoke(stack.size)

        if (!animated || BvTheme.reduceMotion || width <= 0 || currentTop == null) {
            currentTop?.view?.visibility = GONE
            view.alpha = 1f
            view.translationX = 0f
            if (stack.size == 2) onTransitionProgress?.invoke(1f)
            (view as? PopInterceptable)?.onHostEnterTransitionFinished()
            return
        }

        val prev = currentTop.view
        val emitDetailProgress = stack.size == 2
        animating = true
        val w = width.toFloat()
        view.alpha = 1f
        view.translationX = w
        prev.animate().cancel()
        view.animate().cancel()

        val startSlide = {
            if (view.isAttachedToWindow) {
                view.animate()
                    .translationX(0f)
                    .setDuration(BvTheme.Motion.PANEL_MS)
                    .setInterpolator(springInterpolator)
                    .setUpdateListener {
                        invalidate()
                        if (emitDetailProgress && w > 0f) {
                            onTransitionProgress?.invoke((1f - view.translationX / w).coerceIn(0f, 1f))
                        }
                    }
                    .setListener(object : AnimatorListenerAdapter() {
                        override fun onAnimationEnd(animation: Animator) {
                            view.animate().setListener(null).setUpdateListener(null)
                            if (stack.size >= 2 && stack.lastOrNull()?.view === view) {
                                prev.visibility = GONE
                            }
                            prev.translationX = 0f
                            animating = false
                            if (emitDetailProgress) onTransitionProgress?.invoke(1f)
                            (view as? PopInterceptable)?.onHostEnterTransitionFinished()
                            invalidate()
                        }

                        override fun onAnimationCancel(animation: Animator) {
                            view.animate().setListener(null).setUpdateListener(null)
                            prev.translationX = 0f
                            animating = false
                            onTransitionProgress?.invoke(if (stack.size > 1) 1f else 0f)
                            (view as? PopInterceptable)?.onHostEnterTransitionFinished()
                            invalidate()
                        }
                    })
                    .start()
                prev.animate()
                    .translationX(-w * BvTheme.Motion.PARALLAX_RATIO)
                    .setDuration(BvTheme.Motion.PANEL_MS)
                    .setInterpolator(springInterpolator)
                    .start()
            } else {
                animating = false
                if (emitDetailProgress) onTransitionProgress?.invoke(1f)
                (view as? PopInterceptable)?.onHostEnterTransitionFinished()
            }
        }
        OneShotPreDrawListener.add(view) { startSlide() }
    }

    private fun finalizeActiveAnimations() {
        animating = false
        poppingTopView?.let { top ->
            top.animate().setListener(null).setUpdateListener(null).cancel()
            removeView(top)
            (top as? PanelContentView)?.onPanelTeardown()
        }
        poppingTopView = null
        for (i in stack.indices) {
            val v = stack[i].view
            v.animate().setListener(null).setUpdateListener(null).cancel()
            v.translationX = 0f
            v.visibility = if (i == stack.lastIndex) VISIBLE else GONE
            if (i == stack.lastIndex) {
                (v as? PopInterceptable)?.onHostEnterTransitionFinished()
            }
        }
        onTransitionProgress?.invoke(if (stack.size > 1) 1f else 0f)
        invalidate()
    }

    fun pop(animated: Boolean = true): Boolean {
        if (stack.size <= 1 || animating) return false
        val removed = stack.removeAt(stack.lastIndex)
        val top = removed.view
        val emitDetailProgress = stack.size == 1
        (top as? PanelContentView)?.onPanelDismissInputs()
        val under = stack.lastOrNull()?.view
        under?.visibility = VISIBLE

        if (!animated || BvTheme.reduceMotion || width <= 0) {
            removeView(top)
            (top as? PanelContentView)?.onPanelTeardown()
            under?.translationX = 0f
            onStackChanged?.invoke(stack.size)
            if (emitDetailProgress) onTransitionProgress?.invoke(0f)
            invalidate()
            return true
        }

        animating = true
        poppingTopView = top
        val w = width.toFloat()
        if (under != null && under.translationX == 0f) {
            under.translationX = -w * BvTheme.Motion.PARALLAX_RATIO
        }
        under?.animate()
            ?.translationX(0f)
            ?.setDuration(BvTheme.Motion.PANEL_MS)
            ?.setInterpolator(springInterpolator)
            ?.start()
        var popFinished = false
        fun finishPop() {
            if (popFinished) return
            popFinished = true
            top.animate().setListener(null).setUpdateListener(null)
            under?.animate()?.setListener(null)?.cancel()
            if (poppingTopView === top) poppingTopView = null
            removeView(top)
            (top as? PanelContentView)?.onPanelTeardown()
            under?.translationX = 0f
            animating = false
            onStackChanged?.invoke(stack.size)
            if (emitDetailProgress) onTransitionProgress?.invoke(0f)
            invalidate()
        }

        top.animate()
            .translationX(w)
            .setDuration(BvTheme.Motion.PANEL_MS)
            .setInterpolator(springInterpolator)
            .setUpdateListener {
                invalidate()
                if (emitDetailProgress && w > 0f) {
                    onTransitionProgress?.invoke((1f - top.translationX / w).coerceIn(0f, 1f))
                }
            }
            .setListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    finishPop()
                }

                override fun onAnimationCancel(animation: Animator) {
                    finishPop()
                }
            })
            .start()
        return true
    }

    fun popToRoot(animated: Boolean = false) {
        if (stack.size <= 1) return
        while (stack.size > 2) {
            val mid = stack.removeAt(1)
            removeView(mid.view)
            (mid.view as? PanelContentView)?.onPanelTeardown()
        }
        pop(animated = animated)
    }

    fun clearAll() {
        animating = false
        poppingTopView?.let { top ->
            top.animate().setListener(null).setUpdateListener(null).cancel()
            removeView(top)
            (top as? PanelContentView)?.onPanelTeardown()
        }
        poppingTopView = null
        while (stack.isNotEmpty()) {
            val e = stack.removeAt(stack.lastIndex)
            e.view.animate().setListener(null).setUpdateListener(null).cancel()
            removeView(e.view)
            (e.view as? PanelContentView)?.onPanelTeardown()
        }
        onStackChanged?.invoke(0)
        onTransitionProgress?.invoke(0f)
    }

    override fun onDetachedFromWindow() {
        animating = false
        super.onDetachedFromWindow()
    }

    fun detachForExternalFullscreen(view: View) {
        if (view.parent === this) {
            removeView(view)
        }
    }

    fun reattachFromExternalFullscreen(view: View) {
        val idx = stack.indexOfFirst { it.view === view }
        if (idx < 0) return
        (view.parent as? ViewGroup)?.removeView(view)
        addView(view, idx.coerceAtMost(childCount), LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        view.visibility = if (idx == stack.lastIndex) VISIBLE else GONE
        view.translationX = 0f
    }

    override fun drawChild(canvas: Canvas, child: View, drawingTime: Long): Boolean {
        val activeTop = poppingTopView ?: stack.lastOrNull()?.view
        val activeUnder = if (poppingTopView != null) {
            stack.lastOrNull()?.view
        } else {
            stack.getOrNull(stack.lastIndex - 1)?.view
        }
        if (activeTop != null && activeUnder != null && child === activeUnder && activeTop.visibility == VISIBLE) {
            val splitX = activeTop.translationX.coerceIn(0f, width.toFloat())
            if (splitX <= 0.5f) {
                return false
            }
            val save = canvas.save()
            canvas.clipRect(0f, 0f, splitX, height.toFloat())
            val drew = super.drawChild(canvas, child, drawingTime)
            canvas.restoreToCount(save)
            return drew
        }
        return super.drawChild(canvas, child, drawingTime)
    }

    override fun dispatchDraw(canvas: Canvas) {
        super.dispatchDraw(canvas)
        val activeTop = poppingTopView ?: stack.lastOrNull()?.view
        val activeUnder = if (poppingTopView != null) {
            stack.lastOrNull()?.view
        } else {
            stack.getOrNull(stack.lastIndex - 1)?.view
        }
        if (activeTop != null && activeUnder != null && activeTop.visibility == VISIBLE && activeUnder.visibility == VISIBLE) {
            val splitX = activeTop.translationX
            if (splitX > 1f && splitX < width - 1f) {
                canvas.drawLine(splitX, 0f, splitX, height.toFloat(), splitDividerPaint)
            }
        }
    }

    fun applyTheme() {
        splitDividerPaint.color = BvTheme.color(ColorRole.PlayerMenuBorder)
        applySurfaceAppearance()
        for (entry in stack) {
            (entry.view as? PanelContentView)?.onPanelThemeChanged()
        }
    }

    override fun onInterceptTouchEvent(ev: MotionEvent): Boolean {
        if (stack.size <= 1 || animating || BvOverlayBackBridge.dismissHandler != null) return false
        val top = stack.last().view
        when (ev.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = ev.x
                downY = ev.y
                trackingSwipe = false
                lockedOutVertical = false
                lockedOutMultiTouch = false
                velocityTracker?.recycle()
                velocityTracker = VelocityTracker.obtain().also { it.addMovement(ev) }
            }
            MotionEvent.ACTION_POINTER_DOWN -> {
                lockedOutMultiTouch = true
                trackingSwipe = false
                velocityTracker?.recycle()
                velocityTracker = null
                return false
            }
            MotionEvent.ACTION_MOVE -> {
                if (ev.pointerCount > 1) {
                    lockedOutMultiTouch = true
                    return false
                }
                if (lockedOutVertical || lockedOutMultiTouch) return false
                velocityTracker?.addMovement(ev)
                val dx = ev.x - downX
                val dy = ev.y - downY
                if (abs(dy) > touchSlop && abs(dy) >= abs(dx)) {
                    lockedOutVertical = true
                    return false
                }
                val allowed = (top as? PanelContentView)?.canPanelInteractivePopAt(downX, downY) ?: true
                if (allowed && dx > touchSlop && dx > abs(dy) * 1.15f) {
                    trackingSwipe = true
                    if (stack.size >= 2) {
                        stack[stack.size - 2].view.visibility = VISIBLE
                    }
                    parent?.requestDisallowInterceptTouchEvent(true)
                    return true
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                velocityTracker?.recycle()
                velocityTracker = null
                trackingSwipe = false
                lockedOutVertical = false
                lockedOutMultiTouch = false
            }
        }
        return false
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (!trackingSwipe || stack.size <= 1) return super.onTouchEvent(event)
        val top = stack.last().view
        val under = stack[stack.size - 2].view
        velocityTracker?.addMovement(event)

        when (event.actionMasked) {
            MotionEvent.ACTION_MOVE -> {
                val dx = (event.x - downX).coerceAtLeast(0f)
                top.translationX = dx
                if (width > 0) {
                    val progress = (dx / width.toFloat()).coerceIn(0f, 1f)
                    under.translationX = -width * BvTheme.Motion.PARALLAX_RATIO * (1f - progress)
                    if (stack.size == 2) {
                        onTransitionProgress?.invoke((1f - progress).coerceIn(0f, 1f))
                    }
                }
                invalidate()
                return true
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                val tracker = velocityTracker
                tracker?.computeCurrentVelocity(1000)
                val vx = tracker?.xVelocity ?: 0f
                tracker?.recycle()
                velocityTracker = null
                trackingSwipe = false

                val dx = top.translationX
                val shouldPop = event.actionMasked == MotionEvent.ACTION_UP &&
                    (dx > width * 0.28f || vx > 600f)
                if (shouldPop) {
                    pop(animated = true)
                } else {
                    val wPx = width.coerceAtLeast(1).toFloat()
                    val emitSnap = stack.size == 2
                    top.animate()
                        .translationX(0f)
                        .setDuration(BvTheme.Motion.PANEL_MS)
                        .setInterpolator(springInterpolator)
                        .setUpdateListener {
                            invalidate()
                            if (emitSnap) {
                                onTransitionProgress?.invoke((1f - top.translationX / wPx).coerceIn(0f, 1f))
                            }
                        }
                        .withEndAction {
                            top.animate().setUpdateListener(null)
                            if (emitSnap) onTransitionProgress?.invoke(1f)
                            invalidate()
                        }
                        .start()
                    under.animate().translationX(-width * BvTheme.Motion.PARALLAX_RATIO)
                        .setDuration(BvTheme.Motion.PANEL_MS)
                        .setInterpolator(springInterpolator)
                        .withEndAction {
                            if (stack.lastOrNull()?.view === top) {
                                under.visibility = GONE
                                under.translationX = 0f
                                invalidate()
                            }
                        }.start()
                }
                return true
            }
        }
        return true
    }
}
