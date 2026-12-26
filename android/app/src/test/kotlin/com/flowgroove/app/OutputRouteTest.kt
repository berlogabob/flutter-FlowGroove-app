package com.flowgroove.app

import android.media.AudioDeviceInfo
import org.junit.Assert.assertEquals
import org.junit.Test

class OutputRouteTest {
    private val speaker = AudioDeviceInfo.TYPE_BUILTIN_SPEAKER to "Phone"

    @Test
    fun newerWirelessHeadphonesAreBluetooth() {
        for (type in listOf(
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
            AudioDeviceInfo.TYPE_BLE_HEADSET, AudioDeviceInfo.TYPE_BLE_SPEAKER,
            AudioDeviceInfo.TYPE_HEARING_AID
        )) {
            assertEquals("bluetooth" to "Buds", currentOutput(listOf(speaker, type to "Buds")))
        }
    }

    @Test
    fun aCableCountsWhenNothingIsWireless() {
        val cable = AudioDeviceInfo.TYPE_USB_HEADSET to "USB"
        assertEquals("wired" to "USB", currentOutput(listOf(speaker, cable)))
        assertEquals(
            "bluetooth" to "Buds",
            currentOutput(listOf(cable, AudioDeviceInfo.TYPE_BLE_HEADSET to "Buds"))
        )
    }

    @Test
    fun theSpeakerHasNoName() {
        assertEquals("speaker" to "", currentOutput(listOf(speaker)))
        assertEquals("speaker" to "", currentOutput(emptyList()))
    }
}
