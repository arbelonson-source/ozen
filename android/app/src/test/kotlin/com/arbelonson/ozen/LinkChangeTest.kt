package com.arbelonson.ozen

import com.arbelonson.ozen.core.CallLine
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.FakeCallLine
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest

@OptIn(ExperimentalCoroutinesApi::class)
class LinkChangeTest {
    private val fake = FakeCallLine()
    private val slow = object : CallLine by fake {
        override fun makeNewLink() = Unit
    }

    @Test
    fun `a late answer is first unconfirmed, never failed, and corrected when it comes`() = runTest(UnconfinedTestDispatcher()) {
        val change = LinkChange(slow, backgroundScope)
        change.make()
        assertEquals(CallText.makingNewLink, LinkChange.words(change.step.value))
        advanceTimeBy(LinkChange.ANSWER_MILLIS + 1)
        assertEquals(CallTexts.newLinkUnconfirmed, LinkChange.words(change.step.value))
        advanceTimeBy(10 * 60_000)
        fake.link.value = "https://example.test/new"
        testScheduler.runCurrent()
        assertEquals(CallText.newLinkReady, LinkChange.words(change.step.value))
    }

    @Test
    fun `a quick answer is ready at once`() = runTest(UnconfinedTestDispatcher()) {
        val change = LinkChange(fake, backgroundScope)
        change.make()
        testScheduler.runCurrent()
        assertEquals(LinkChange.Step.Ready, change.step.value)
        assertEquals(1, fake.linksMade)
    }
}
