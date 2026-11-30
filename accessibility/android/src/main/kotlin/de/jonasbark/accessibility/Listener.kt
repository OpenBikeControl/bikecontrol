package de.jonasbark.accessibility

import android.graphics.Rect
import android.view.KeyEvent
import GlobalAction
import java.util.concurrent.CopyOnWriteArraySet

object Observable {
    var toService: Listener? = null
    // One per Flutter engine: the overlay engine registers this plugin too,
    // and must not take the events away from the app's engine.
    val fromServiceWindow: MutableSet<Receiver> = CopyOnWriteArraySet()
    val fromServiceKeys: MutableSet<Receiver> = CopyOnWriteArraySet()
    // Devices the rider ignored in BikeControl, by Android device name.
    @Volatile var ignoredDeviceNames: Set<String> = emptySet()
    // A BikeControl text field has focus: typed keys must reach it.
    @Volatile var textInputFocused: Boolean = false
    // Replaced as a whole, never mutated: safe to read from the service.
    @Volatile var handledKeys: Set<String> = emptySet()
}

interface Listener {
    fun performTouch(x: Double, y: Double, isKeyDown: Boolean, isKeyUp: Boolean)
    fun performGlobalAction(action: GlobalAction)
}

interface Receiver {
    /** Someone in Flutter listens for keys: only then may the service take them. */
    val isListeningForKeys: Boolean
    fun onChange(packageName: String, window: Rect)
    fun onKeyEvent(event: KeyEvent)
}
