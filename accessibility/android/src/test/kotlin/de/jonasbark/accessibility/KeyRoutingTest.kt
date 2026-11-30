package de.jonasbark.accessibility

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

internal class KeyRoutingTest {
  private fun take(
    key: String = "KEYCODE_MEDIA_NEXT",
    deviceName: String? = "Remote",
    external: Boolean = true,
    listening: Boolean = true,
    inFront: Boolean = false,
    textFocused: Boolean = false,
    handled: Set<String> = setOf("KEYCODE_MEDIA_NEXT"),
    ignored: Set<String> = emptySet(),
  ) = KeyRouting.shouldTake(key, deviceName, external, listening, inFront, textFocused, handled, ignored)

  @Test
  fun takesAssignedKeysInTheBackground() {
    assertTrue(take())
    assertFalse(take(key = "KEYCODE_A"))
  }

  @Test
  fun takesEveryExternalKeyWhileInFront() {
    assertTrue(take(key = "KEYCODE_A", inFront = true))
  }

  @Test
  fun leavesKeysToAFocusedTextField() {
    assertFalse(take(key = "KEYCODE_A", inFront = true, textFocused = true))
  }

  @Test
  fun leavesBuiltInKeysAlone() {
    assertFalse(take(key = "KEYCODE_VOLUME_UP", external = false, inFront = true))
  }

  @Test
  fun takesNothingWhileNobodyListens() {
    assertFalse(take(listening = false))
    assertFalse(take(listening = false, inFront = true))
  }

  @Test
  fun leavesIgnoredDevicesAlone() {
    assertFalse(take(ignored = setOf("Remote")))
    assertTrue(take(deviceName = "Other", ignored = setOf("Remote")))
  }

  @Test
  fun builtInKeysBeforeAndroid10() {
    // Phone's own volume rocker: no vendor id, hidden isExternal unreadable.
    assertFalse(KeyRouting.isExternalDevice(isVirtualKeyboard = false, isVirtual = false, isExternal = null, vendorId = 0))
    // Bluetooth remote.
    assertTrue(KeyRouting.isExternalDevice(isVirtualKeyboard = false, isVirtual = false, isExternal = null, vendorId = 0x05ac))
    // The platform's own answer wins.
    assertFalse(KeyRouting.isExternalDevice(isVirtualKeyboard = false, isVirtual = false, isExternal = false, vendorId = 0x05ac))
    assertFalse(KeyRouting.isExternalDevice(isVirtualKeyboard = true, isVirtual = false, isExternal = true, vendorId = 1))
    assertFalse(KeyRouting.isExternalDevice(isVirtualKeyboard = false, isVirtual = true, isExternal = true, vendorId = 1))
  }
}
