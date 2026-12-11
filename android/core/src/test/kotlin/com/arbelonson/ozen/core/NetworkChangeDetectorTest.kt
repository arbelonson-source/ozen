package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class NetworkChangeDetectorTest {
    @Test
    fun theFirstReportIsAChange() {
        val detector = NetworkChangeDetector()
        assertTrue(detector.capabilitiesChanged(1, NetworkConditions.wifi))
    }

    @Test
    fun theSameNetworkReportingTheSameConditionsAgainIsNotAChange() {
        val detector = NetworkChangeDetector()
        detector.capabilitiesChanged(1, NetworkConditions.wifi)
        assertFalse(detector.capabilitiesChanged(1, NetworkConditions.wifi))
    }

    @Test
    fun aDifferentWifiNetworkWithTheSameConditionsIsAChange() {
        val detector = NetworkChangeDetector()
        detector.capabilitiesChanged(1, NetworkConditions.wifi)
        assertTrue(detector.capabilitiesChanged(2, NetworkConditions.wifi))
        assertFalse(detector.capabilitiesChanged(2, NetworkConditions.wifi))
    }

    @Test
    fun theSameNetworkWithNewConditionsIsAChange() {
        val detector = NetworkChangeDetector()
        detector.capabilitiesChanged(1, NetworkConditions.wifi)
        assertTrue(detector.capabilitiesChanged(1, NetworkConditions(isConnected = true, isConstrained = true)))
    }

    @Test
    fun newAddressesOnTheSameNetworkAreAChangeButTheFirstOnesAreNot() {
        val detector = NetworkChangeDetector()
        detector.capabilitiesChanged(1, NetworkConditions.wifi)
        assertFalse(detector.addressesChanged(1, setOf("192.168.1.5")))
        assertFalse(detector.addressesChanged(1, setOf("192.168.1.5")))
        assertTrue(detector.addressesChanged(1, setOf("192.168.1.9")))
    }

    @Test
    fun addressesOfANetworkThatIsNotTheCurrentOneAreIgnored() {
        val detector = NetworkChangeDetector()
        detector.capabilitiesChanged(2, NetworkConditions.wifi)
        assertFalse(detector.addressesChanged(1, setOf("10.0.0.2")))
        assertFalse(detector.addressesChanged(2, setOf("10.0.0.3")))
    }

    @Test
    fun losingTheCurrentNetworkIsOfflineAndLosingAnOldOneIsNothing() {
        val detector = NetworkChangeDetector()
        detector.capabilitiesChanged(1, NetworkConditions.wifi)
        detector.capabilitiesChanged(2, NetworkConditions.wifi)
        assertFalse(detector.lost(1))
        assertTrue(detector.lost(2))
        assertEquals(NetworkConditions.offline, detector.conditions)
        assertFalse(detector.lost(2))
    }

    @Test
    fun comingBackOnTheSameNetworkAfterLosingItIsAChange() {
        val detector = NetworkChangeDetector()
        detector.capabilitiesChanged(1, NetworkConditions.wifi)
        detector.lost(1)
        assertTrue(detector.capabilitiesChanged(1, NetworkConditions.wifi))
    }
}
