package de.jonasbark.accessibility

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Region
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Display
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityWindowInfo
import androidx.annotation.RequiresApi
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/** Looks at another app's window, taps it and draws a frame on top of it. */
class ScreenReader : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private var lastShot = 0L
    private var frameView: View? = null
    private var frameOwner: AccessibilityService? = null

    private val service: AccessibilityService? get() = Observable.toService as? AccessibilityService

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isSupported" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R)
            "hasPermission" -> result.success(Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && service != null)
            "requestPermission" -> result.success(null)
            "capture" -> capture(call.argument<String>("app") ?: "", call.argument<Int>("width") ?: 960, result)
            "tap" -> tap(call.argument<String>("app") ?: "", call.argument<Double>("x")!!.toFloat(), call.argument<Double>("y")!!.toFloat(), result)
            "highlight" -> {
                val x = call.argument<Double>("x")
                if (x == null) hideFrame() else showFrame(
                    Rect(
                        x.roundToInt(),
                        call.argument<Double>("y")!!.roundToInt(),
                        (x + call.argument<Double>("width")!!).roundToInt(),
                        (call.argument<Double>("y")!! + call.argument<Double>("height")!!).roundToInt(),
                    ),
                )
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun capture(app: String, width: Int, result: MethodChannel.Result) {
        val service = service
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || service == null) {
            result.error("noPermission", null, null)
            return
        }
        val window = service.windows.firstOrNull { it.belongsTo(app) }
        if (window == null) {
            result.error("appNotVisible", null, null)
            return
        }
        // Android refuses pictures in quick succession.
        val gap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) 350L else 1050L
        main.postDelayed({ shoot(service, window, width, result, 2) }, (lastShot + gap - SystemClock.uptimeMillis()).coerceAtLeast(0))
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun shoot(service: AccessibilityService, window: AccessibilityWindowInfo, width: Int, result: MethodChannel.Result, retries: Int) {
        val wholeScreen = Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE
        if (wholeScreen && frameView != null) {
            // The frame would be in the picture: wait until it is off the screen.
            hideFrame()
            main.postDelayed({ shoot(service, window, width, result, retries) }, 80)
            return
        }
        lastShot = SystemClock.uptimeMillis()
        val bounds = Rect().also { window.getBoundsInScreen(it) }
        val callback = object : AccessibilityService.TakeScreenshotCallback {
            override fun onSuccess(shot: AccessibilityService.ScreenshotResult) {
                try {
                    val hardware = Bitmap.wrapHardwareBuffer(shot.hardwareBuffer, shot.colorSpace)
                    val picture = hardware?.copy(Bitmap.Config.ARGB_8888, false)
                    hardware?.recycle()
                    shot.hardwareBuffer.close()
                    if (picture == null) {
                        main.post { result.error("captureFailed", "no bitmap", null) }
                        return
                    }
                    val source = if (wholeScreen) Rect(bounds) else Rect(0, 0, picture.width, picture.height)
                    if (!source.intersect(0, 0, picture.width, picture.height)) {
                        main.post { result.error("appNotVisible", null, null) }
                        return
                    }
                    val height = (width.toFloat() * source.height() / source.width()).roundToInt()
                    val small = scale(picture, source, width, height)
                    picture.recycle()
                    val pixels = ByteBuffer.allocate(width * height * 4)
                    small.copyPixelsToBuffer(pixels)
                    small.recycle()
                    main.post {
                        result.success(
                            mapOf(
                                "width" to width, "height" to height, "rgba" to pixels.array(),
                                "x" to bounds.left, "y" to bounds.top,
                                "windowWidth" to bounds.width(), "windowHeight" to bounds.height(),
                            ),
                        )
                    }
                } catch (e: Exception) {
                    Log.w("ScreenReader", "Reading the picture failed", e)
                    main.post { result.error("captureFailed", e.toString(), null) }
                }
            }

            override fun onFailure(errorCode: Int) {
                if (errorCode == AccessibilityService.ERROR_TAKE_SCREENSHOT_INTERVAL_TIME_SHORT && retries > 0) {
                    main.postDelayed({ shoot(service, window, width, result, retries - 1) }, 350)
                } else {
                    main.post { result.error("captureFailed", "error $errorCode", null) }
                }
            }
        }
        try {
            if (wholeScreen) {
                service.takeScreenshot(Display.DEFAULT_DISPLAY, worker, callback)
            } else {
                service.takeScreenshotOfWindow(window.id, worker, callback)
            }
        } catch (e: Exception) {
            result.error("captureFailed", e.toString(), null)
        }
    }

    /** Halves first while it can: a single big step down would skip pixels. */
    private fun scale(picture: Bitmap, source: Rect, width: Int, height: Int): Bitmap {
        var current = picture
        var area = source
        val paint = Paint(Paint.FILTER_BITMAP_FLAG)
        while (area.width() >= width * 2) {
            val next = Bitmap.createBitmap(area.width() / 2, area.height() / 2, Bitmap.Config.ARGB_8888)
            Canvas(next).drawBitmap(current, area, Rect(0, 0, next.width, next.height), paint)
            if (current !== picture) current.recycle()
            current = next
            area = Rect(0, 0, next.width, next.height)
        }
        val out = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        Canvas(out).drawBitmap(current, area, Rect(0, 0, width, height), paint)
        if (current !== picture) current.recycle()
        return out
    }

    private fun tap(app: String, x: Float, y: Float, result: MethodChannel.Result) {
        val service = service
        if (service == null) {
            result.error("noPermission", null, null)
            return
        }
        if (!covers(service, app, x.roundToInt(), y.roundToInt())) {
            result.error("appNotVisible", null, null)
            return
        }
        val path = android.graphics.Path().apply {
            moveTo(x, y)
            lineTo(x + 1, y)
        }
        val gesture = GestureDescription.Builder().addStroke(GestureDescription.StrokeDescription(path, 0, 60)).build()
        val sent = service.dispatchGesture(
            gesture,
            object : AccessibilityService.GestureResultCallback() {
                override fun onCompleted(description: GestureDescription?) = result.success(null)

                // The rider touched the screen at the same moment.
                override fun onCancelled(description: GestureDescription?) = result.success(null)
            },
            main,
        )
        if (!sent) result.error("captureFailed", "gesture not sent", null)
    }

    private fun AccessibilityWindowInfo.belongsTo(app: String): Boolean =
        app.isNotEmpty() && type == AccessibilityWindowInfo.TYPE_APPLICATION &&
            root?.packageName?.toString()?.contains(app, ignoreCase = true) == true

    /** Whether a tap at this point reaches [app], not something that came on top of it since the picture. */
    private fun covers(service: AccessibilityService, app: String, x: Int, y: Int): Boolean {
        val top = service.windows
            // Our own frame lets touches through.
            .filter { it.type != AccessibilityWindowInfo.TYPE_ACCESSIBILITY_OVERLAY }
            .sortedByDescending { it.layer }
            .firstOrNull { window ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    Region().also { window.getRegionInScreen(it) }.contains(x, y)
                } else {
                    Rect().also { window.getBoundsInScreen(it) }.contains(x, y)
                }
            }
        return top?.belongsTo(app) == true
    }

    private fun showFrame(rect: Rect) {
        val service = service ?: return
        val windows = service.getSystemService(WindowManager::class.java)
        val margin = (8 * service.resources.displayMetrics.density).roundToInt()
        val params = WindowManager.LayoutParams(
            rect.width() + 2 * margin,
            rect.height() + 2 * margin,
            rect.left - margin,
            rect.top - margin,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT,
        )
        params.gravity = Gravity.TOP or Gravity.START
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // Placed on the whole screen, notch included, as the picture was.
            params.fitInsetsTypes = 0
            params.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            // Jump to the next button: while it slides, the frame is between two.
            params.setCanPlayMoveAnimation(false)
        }
        val view = frameView
        if (view != null && frameOwner === service) {
            windows.updateViewLayout(view, params)
            return
        }
        hideFrame()
        val fresh = FrameView(service)
        windows.addView(fresh, params)
        frameView = fresh
        frameOwner = service
    }

    fun hideFrame() {
        val view = frameView ?: return
        try {
            frameOwner?.getSystemService(WindowManager::class.java)?.removeView(view)
        } catch (e: IllegalArgumentException) {
            // Already gone with the service that showed it.
            Log.d("ScreenReader", "Frame was gone: ${e.message}")
        }
        frameView = null
        frameOwner = null
    }

    private class FrameView(service: AccessibilityService) : View(service) {
        private val density = resources.displayMetrics.density
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }

        override fun onDraw(canvas: Canvas) {
            val inset = 5 * density
            val box = RectF(inset, inset, width - inset, height - inset)
            paint.color = Color.WHITE
            paint.strokeWidth = 7 * density
            canvas.drawRoundRect(box, 12 * density, 12 * density, paint)
            paint.color = Color.rgb(255, 107, 0)
            paint.strokeWidth = 4 * density
            canvas.drawRoundRect(box, 12 * density, 12 * density, paint)
        }
    }
}
