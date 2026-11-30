package de.jonasbark.accessibility

/**
 * Which key events the accessibility service takes from the system (and hands
 * to BikeControl) and which it leaves alone. Pure, so it can be unit tested.
 */
object KeyRouting {

    /**
     * @param external the key comes from an external (USB/Bluetooth) device,
     *   not the phone's own volume rocker, nav keys or the on-screen keyboard.
     * @param listening BikeControl listens for keys right now (a Flutter engine
     *   is attached and subscribed); nobody else would get a taken key.
     * @param bikeControlInFront BikeControl is the app in front: every key is
     *   taken, so new keys can be assigned.
     * @param textInputFocused a BikeControl text field has focus, so keys must
     *   reach it (typing with a Bluetooth keyboard).
     */
    fun shouldTake(
        key: String,
        deviceName: String?,
        external: Boolean,
        listening: Boolean,
        bikeControlInFront: Boolean,
        textInputFocused: Boolean,
        handledKeys: Set<String>,
        ignoredDevices: Set<String>,
    ): Boolean {
        if (!listening || !external) return false
        if (deviceName != null && deviceName in ignoredDevices) return false
        if (bikeControlInFront) return !textInputFocused
        return key in handledKeys
    }

    /**
     * Whether an input device is external. [isExternal] is the platform's
     * answer where known (public from Android 10, read by reflection before),
     * null if it could not be read. Without it, built-in keys (gpio-keys,
     * power/volume buttons) are told apart by their missing USB/Bluetooth
     * vendor id.
     */
    fun isExternalDevice(
        isVirtualKeyboard: Boolean,
        isVirtual: Boolean,
        isExternal: Boolean?,
        vendorId: Int,
    ): Boolean {
        if (isVirtualKeyboard || isVirtual) return false
        return isExternal ?: (vendorId != 0)
    }
}
