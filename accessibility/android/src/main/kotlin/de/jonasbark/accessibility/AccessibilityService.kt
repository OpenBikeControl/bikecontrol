package de.jonasbark.accessibility

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.accessibilityservice.GestureDescription.StrokeDescription
import android.accessibilityservice.AccessibilityServiceInfo
import android.content.Context
import android.graphics.Path
import android.graphics.Rect
import android.media.AudioManager
import android.os.Build
import android.util.Log
import android.view.InputDevice
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.ViewConfiguration
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED
import GlobalAction


class AccessibilityService : AccessibilityService(), Listener {


    override fun onCreate() {
        super.onCreate()
        Observable.toService = this
    }

    override fun onDestroy() {
        super.onDestroy()
        Observable.toService = null
    }

    private val ignorePackages = listOf("com.android.systemui", "com.android.launcher", "com.android.settings")

    override fun onAccessibilityEvent(event: AccessibilityEvent) {
        if (event.packageName == null || rootInActiveWindow == null) {
            return
        }
        if (event.eventType != TYPE_WINDOW_STATE_CHANGED || event.packageName in ignorePackages) {
            // we're not interested
            return
        }
        val currentPackageName = event.packageName.toString()
        val windowSize = getWindowSize()
        Observable.fromServiceWindow.forEach { it.onChange(packageName = currentPackageName, window = windowSize) }
    }

    private fun getWindowSize(): Rect {
        val outBounds = Rect()
        rootInActiveWindow?.getBoundsInScreen(outBounds)
        return outBounds
    }


    override fun onInterrupt() {
        Log.d("AccessibilityService", "Service Interrupted")
    }

    override fun onServiceConnected() {
        super.onServiceConnected()
        // Request key event filtering so we receive onKeyEvent for hardware/HID media keys
        try {
            val info = serviceInfo ?: AccessibilityServiceInfo()
            info.flags = info.flags or AccessibilityServiceInfo.FLAG_REQUEST_FILTER_KEY_EVENTS
            // keep other capabilities as defined in XML
            setServiceInfo(info)
        } catch (e: Exception) {
            Log.w("AccessibilityService", "Failed to set service info for key events: ${e.message}")
        }
    }

    override fun onKeyEvent(event: KeyEvent): Boolean {
        val keyString = KeyEvent.keyCodeToString(event.keyCode)
        val device = InputDevice.getDevice(event.deviceId)
        val take = KeyRouting.shouldTake(
            key = keyString,
            deviceName = device?.name,
            external = isExternalDevice(event, device),
            listening = Observable.fromServiceKeys.any { it.isListeningForKeys },
            // In front, every key is taken, so keys can be assigned.
            bikeControlInFront = rootInActiveWindow?.packageName?.toString() == packageName,
            textInputFocused = Observable.textInputFocused,
            handledKeys = Observable.handledKeys,
            ignoredDevices = Observable.ignoredDeviceNames,
        )
        if (!take) return false
        Log.d(
            "AccessibilityService",
            "onKeyEvent: keyCode=${event.keyCode} action=${event.action} scanCode=${event.scanCode} flags=${event.flags}"
        )
        // Forward key events to the plugin (Flutter) and swallow them so they don't propagate.
        Observable.fromServiceKeys.forEach { it.onKeyEvent(event) }
        return true
    }

    /** The phone's own keys (volume rocker, nav keys, on-screen keyboard) are no remote. */
    private fun isExternalDevice(event: KeyEvent, device: InputDevice?): Boolean {
        if (device == null) return false
        val isExternal: Boolean? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            device.isExternal
        } else {
            // Hidden before Android 10, but present since 4.1 and greylisted.
            try {
                InputDevice::class.java.getMethod("isExternal").invoke(device) as? Boolean
            } catch (e: Exception) {
                Log.w("AccessibilityService", "InputDevice.isExternal unavailable: ${e.message}")
                null
            }
        }
        return KeyRouting.isExternalDevice(
            isVirtualKeyboard = event.deviceId == KeyCharacterMap.VIRTUAL_KEYBOARD,
            isVirtual = device.isVirtual,
            isExternal = isExternal,
            vendorId = device.vendorId,
        )
    }

    override fun performGlobalAction(action: GlobalAction) {
        val mappedAction = when (action) {
            GlobalAction.BACK -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK
            GlobalAction.DPAD_CENTER -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_DPAD_CENTER
            GlobalAction.DOWN -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_DPAD_DOWN
            GlobalAction.RIGHT -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_DPAD_RIGHT
            GlobalAction.UP -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_DPAD_UP
            GlobalAction.LEFT -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_DPAD_LEFT
            GlobalAction.HOME -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_HOME
            GlobalAction.RECENTS -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_RECENTS
        }
        performGlobalAction(mappedAction)
    }

    override fun performTouch(x: Double, y: Double, isKeyDown: Boolean, isKeyUp: Boolean) {
        val gestureBuilder = GestureDescription.Builder()
        val path = Path()
        path.moveTo(x.toFloat(), y.toFloat())
        path.lineTo(x.toFloat()+1, y.toFloat())

        val stroke = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            StrokeDescription(path, 0, ViewConfiguration.getTapTimeout().toLong(), isKeyDown && !isKeyUp)
        } else {
            // API 24–25: no “willContinue” support
            StrokeDescription(path, 0L, ViewConfiguration.getTapTimeout().toLong())
        }
        gestureBuilder.addStroke(stroke)

        dispatchGesture(gestureBuilder.build(), null, null)
    }
}
