package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ChannelAnnouncementTest {
    @Test fun eachChannelIsReadOnceUntilItRecovers() {
        val key = "channel-away"
        val other = "channel-important"
        try {
            assertTrue(ScreenReader.claimLiveRegion(key, readerOn = false))
            assertTrue(ScreenReader.claimLiveRegion(key, readerOn = true))
            assertFalse(ScreenReader.claimLiveRegion(key, readerOn = true))
            assertTrue(ScreenReader.claimLiveRegion(other, readerOn = true))
            ScreenReader.forgetSaid(key)
            assertTrue(ScreenReader.claimLiveRegion(key, readerOn = true))
            assertFalse(ScreenReader.claimLiveRegion(other, readerOn = true))
        } finally {
            ScreenReader.forgetSaid(key)
            ScreenReader.forgetSaid(other)
        }
    }
}
