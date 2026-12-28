package com.dsh.bilinative.ui.comment

import android.annotation.SuppressLint
import android.content.Context
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.widget.FrameLayout
import com.dsh.bilinative.theme.BvTheme
import com.dsh.bilinative.theme.BvTheme.ColorRole
import kotlin.math.abs

/**
 * Full-page dark translucent scrim host for an active [CommentComposerBar].
 *
 * Mounts at the top of the page root (`hostRoot`, e.g. `VideoDetailPage` or `DynamicDetailPanel`)
 * so the scrim uniformly dims the ENTIRE page (video player, tabs, headers, side-drawer header,
 * and comment list) with zero bright seams, while elevating only the active [CommentComposerBar]
 * above the scrim at its exact original horizontal bounds.
 */
class ComposerScrimHost(
    context: Context,
    private val hostRootProvider: () -> ViewGroup?,
    private val originalParent: ViewGroup,
    private val composerBar: CommentComposerBar,
    private val originalBottomMarginProvider: () -> Int,
    private val onDismissRequested: () -> Unit,
) {
    private val smoothEase = PathInterpolator(0.22f, 1f, 0.36f, 1f)
    private val overlayContainer = FrameLayout(context).apply {
        clipChildren = false
        clipToPadding = false
    }
    private val scrimView = View(context).apply {
        isClickable = true
        isFocusable = false
        var downY = 0f
        val slop = ViewConfiguration.get(context).scaledTouchSlop
        @SuppressLint("ClickableViewAccessibility")
        setOnTouchListener { v, ev ->
            when (ev.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downY = ev.y
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    if (abs(ev.y - downY) > slop) {
                        onDismissRequested()
                    }
                    true
                }
                MotionEvent.ACTION_UP -> {
                    v.performClick()
                    true
                }
                else -> true
            }
        }
        setOnClickListener { onDismissRequested() }
    }

    private var active = false
    private var darkOverride = false
    private val origLoc = IntArray(2)
    private val hostLoc = IntArray(2)

    init {
        overlayContainer.addView(
            scrimView,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )
        applyTheme(false)
    }

    fun applyTheme(darkGlassOverride: Boolean) {
        darkOverride = darkGlassOverride
        scrimView.setBackgroundColor(BvTheme.color(ColorRole.ComposerScrim, dark = BvTheme.isDark || darkGlassOverride))
    }

    fun setActive(show: Boolean) {
        if (active == show && (!show || overlayContainer.parent != null)) return
        active = show
        scrimView.animate().setListener(null).cancel()
        if (show) {
            val hostRoot = hostRootProvider() ?: originalParent
            if (overlayContainer.parent !== hostRoot) {
                (overlayContainer.parent as? ViewGroup)?.removeView(overlayContainer)
                hostRoot.addView(
                    overlayContainer,
                    FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
                )
            } else {
                overlayContainer.bringToFront()
            }
            overlayContainer.visibility = View.VISIBLE

            // Preserve exact horizontal & vertical position of composerBar relative to hostRoot
            originalParent.getLocationInWindow(origLoc)
            hostRoot.getLocationInWindow(hostLoc)
            val leftInHost = (origLoc[0] - hostLoc[0]).coerceAtLeast(0)
            val widthInHost = originalParent.width.takeIf { it > 0 } ?: ViewGroup.LayoutParams.MATCH_PARENT
            val bottomGapInHost = if (hostRoot.height > 0 && originalParent.height > 0) {
                ((hostLoc[1] + hostRoot.height) - (origLoc[1] + originalParent.height)).coerceAtLeast(0)
            } else {
                0
            }
            val elevatedLp = FrameLayout.LayoutParams(
                widthInHost,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM or Gravity.START,
            ).apply {
                leftMargin = leftInHost
                bottomMargin = bottomGapInHost + originalBottomMarginProvider()
            }
            composerBar.reparentPreservingFocus(overlayContainer, elevatedLp)

            if (!BvTheme.reduceMotion) {
                scrimView.alpha = 0f
                scrimView.animate()
                    .alpha(1f)
                    .setDuration(180L)
                    .setInterpolator(smoothEase)
                    .start()
            } else {
                scrimView.alpha = 1f
            }
        } else {
            if (overlayContainer.parent == null) {
                restoreComposerToOriginalParent()
                return
            }
            if (!BvTheme.reduceMotion) {
                scrimView.animate()
                    .alpha(0f)
                    .setDuration(160L)
                    .setInterpolator(smoothEase)
                    .withEndAction {
                        if (!active) {
                            detachOverlay()
                        }
                    }
                    .start()
            } else {
                detachOverlay()
            }
        }
    }

    fun detachImmediately() {
        active = false
        scrimView.animate().setListener(null).cancel()
        detachOverlay()
    }

    private fun detachOverlay() {
        restoreComposerToOriginalParent()
        (overlayContainer.parent as? ViewGroup)?.removeView(overlayContainer)
        scrimView.alpha = 1f
    }

    private fun restoreComposerToOriginalParent() {
        val restLp = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            Gravity.BOTTOM,
        ).apply {
            bottomMargin = originalBottomMarginProvider()
        }
        composerBar.reparentPreservingFocus(originalParent, restLp)
    }
}
