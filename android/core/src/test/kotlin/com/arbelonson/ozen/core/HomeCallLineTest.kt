package com.arbelonson.ozen.core

import java.io.IOException
import java.net.URI
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** Heard by the microphone at this moment. */
internal fun CallSound.sendRoom(samples: FloatArray) = sendRoom(samples, System.nanoTime())

/** The home computer's end of a call line, played by a test. */
internal class CallSocket(private val helloReply: String? = READY) : HomeServerSocket {
    private val frames = Channel<SocketFrame>(Channel.UNLIMITED)
    val sentTexts = mutableListOf<String>()
    val sentSound = mutableListOf<ByteArray>()
    var isClosed = false
        private set
    var pings = 0
        private set
    var answersPings = true

    /** False for a connection that is stuck: nothing more fits into it. */
    var takesSound = true

    /** Everything after the hello, as "type id". */
    val said: List<String> get() = sentTexts.drop(1).map { text ->
        val fields = Json.parseToJsonElement(text).jsonObject
        listOfNotNull(fields["type"], fields["id"]).joinToString(" ") { it.jsonPrimitive.content }
    }

    fun call(id: String, state: String, more: String = "") = deliver(SocketFrame.Text("""{"type":"call","id":"$id","state":"$state"$more}"""))

    fun deliver(frame: SocketFrame) {
        frames.trySend(frame)
    }

    fun drop() {
        isClosed = true
        frames.close(IOException("closed"))
    }

    override suspend fun send(text: String) {
        if (isClosed) throw IOException("closed")
        sentTexts.add(text)
        if (""""type":"hello"""" in text && helloReply != null) deliver(SocketFrame.Text(helloReply))
    }

    override suspend fun send(data: ByteArray) {
        if (isClosed) throw IOException("closed")
        while (!takesSound) delay(1)
        sentSound.add(data)
    }

    override suspend fun receive(): String {
        while (true) (receiveFrame() as? SocketFrame.Text)?.let { return it.text }
    }

    override suspend fun receiveFrame(): SocketFrame = frames.receive()

    override suspend fun ping() {
        if (isClosed) throw IOException("closed")
        pings += 1
        if (!answersPings) awaitCancellation()
    }

    override suspend fun close() = drop()

    companion object {
        const val PATH = "/call/AbCdEfGhIjKlMnOpQrStUv"
        const val READY = """{"type":"ready","version":1,"server":"1.0","model":"","calls":{"protocol":1,"path":"$PATH"}}"""
    }
}

internal class CallConnector(vararg next: Any) : HomeServerConnecting {
    private val next = ArrayDeque(next.toList())
    val urls = mutableListOf<String>()
    val pins = mutableListOf<String?>()

    override suspend fun open(url: URI): HomeServerSocket = open(url, null)

    override suspend fun openPinned(url: URI, certificatePin: String): HomeServerSocket = open(url, certificatePin)

    private fun open(url: URI, pin: String?): HomeServerSocket {
        urls.add(url.toString())
        pins.add(pin)
        return when (val result = next.removeFirstOrNull()) {
            is CallSocket -> result
            is Exception -> throw result
            else -> throw IOException("nobody there")
        }
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class HomeCallLineTest {
    private val away = CallComputer("wss://home.tail0example.ts.net", pairingCode = "secret", shownName = "Savta")
    private val link = "https://home.tail0example.ts.net" + CallSocket.PATH
    private val dana = IncomingCall("a", "Dana")

    private inner class Setup(private val test: TestScope, vararg answers: Any) {
        val connector = CallConnector(*answers)
        var computer: CallComputer? = away
        val phases = mutableListOf<CallPhase>()
        val line = HomeCallLine(test.backgroundScope, connector, "Ozen test", { 1_000.0 }) { computer }
        val state get() = line.state.value
        val phase get() = line.phase.value

        init {
            line.onPhaseChange = phases::add
        }

        fun pass(seconds: Int) {
            test.advanceTimeBy(seconds * 1_000L)
            test.runCurrent()
        }

        fun open() {
            line.open()
            test.runCurrent()
        }

        fun connect(socket: CallSocket, id: String = "a") {
            open()
            socket.call(id, "ringing", ""","name":"Dana","source":"link"""")
            test.runCurrent()
            line.answer()
            socket.call(id, "connected")
            test.runCurrent()
            assertTrue(phase.isConnected)
        }
    }

    private fun pcm(value: Float, samples: Int): ByteArray = HomeServer.pcm16(FloatArray(samples) { value })

    // region The line

    @Test
    fun `off asks nobody, and open says hello and gives the link`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        assertEquals(CallLineState.Off, setup.state)
        assertTrue(setup.connector.urls.isEmpty())
        setup.line.open()
        assertEquals(CallLineState.Connecting, setup.state)
        runCurrent()
        assertEquals(CallLineState.Ready, setup.state)
        assertEquals(link, setup.line.link.value)
        assertFalse(setup.line.needsAwayAddress.value)
        assertEquals(listOf("wss://home.tail0example.ts.net"), setup.connector.urls)
        val hello = Json.parseToJsonElement(socket.sentTexts[0]).jsonObject
        assertEquals(listOf("calls", "secret", "Savta", "Ozen test"), listOf("purpose", "token", "name", "client").map { hello[it]?.jsonPrimitive?.contentOrNull })
    }

    @Test
    fun `an address that only works at home rings but gives no link`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.computer = CallComputer("wss://192.168.1.20:8765", "pin", "secret")
        setup.open()
        assertEquals(CallLineState.Ready, setup.state)
        assertNull(setup.line.link.value)
        assertTrue(setup.line.needsAwayAddress.value)
        assertEquals(listOf<String?>("pin"), setup.connector.pins)
        socket.call("a", "ringing", ""","source":"line","from":"0501234567"""")
        runCurrent()
        assertEquals(CallPhase.Ringing(IncomingCall("a", source = CallSource.Line, from = "0501234567")), setup.phase)
    }

    @Test
    fun `what only a person can fix is not tried again and again`() = runTest {
        val cases = listOf(
            Triple(null, emptyList<Any>(), CallLineProblem.NotSetUp),
            Triple(away.copy(pairingCode = ""), emptyList(), CallLineProblem.NotSetUp),
            Triple(away.copy(address = "not an address"), emptyList(), CallLineProblem.NotSetUp),
            Triple(away, listOf(CallSocket("""{"type":"error","code":"unauthorized","detail":""}""")), CallLineProblem.Refused),
            Triple(away, listOf(IOException(PinnedTrustManager.MISMATCH)), CallLineProblem.Refused),
            Triple(away, listOf(CallSocket("""{"type":"ready","version":1,"model":"large"}""")), CallLineProblem.NeedsUpdate),
        )
        for ((computer, answers, problem) in cases) {
            val setup = Setup(this, *answers.toTypedArray(), CallSocket())
            setup.computer = computer
            setup.open()
            assertEquals(CallLineState.NeedsAttention(problem), setup.state)
            setup.pass(3_600)
            assertEquals(answers.size, setup.connector.urls.size)
            setup.computer = away
            setup.line.open()
            assertEquals(CallLineState.NeedsAttention(problem), setup.state)
            runCurrent()
            assertEquals(CallLineState.Ready, setup.state)
        }
    }

    @Test
    fun `a computer that is off is asked less and less often, and at once when the app comes back`() = runTest {
        val setup = Setup(this)
        setup.open()
        listOf(1, 2, 5, 10, 20, 40, 60, 60).forEachIndexed { tries, wait ->
            assertEquals(CallLineState.Unreachable, setup.state)
            assertEquals(tries + 1, setup.connector.urls.size)
            setup.pass(wait - 1)
            assertEquals(tries + 1, setup.connector.urls.size)
            setup.pass(1)
        }
        assertEquals(9, setup.connector.urls.size)
        setup.open()
        assertEquals(10, setup.connector.urls.size)
        setup.pass(1)
        assertEquals(11, setup.connector.urls.size)
    }

    @Test
    fun `a computer that never answers the hello is given up on`() = runTest {
        val silent = CallSocket(helloReply = null)
        val setup = Setup(this, silent, CallSocket())
        setup.open()
        setup.pass(9)
        assertFalse(silent.isClosed)
        setup.pass(1)
        assertTrue(silent.isClosed)
        assertEquals(CallLineState.Unreachable, setup.state)
        setup.pass(1)
        assertEquals(CallLineState.Ready, setup.state)
    }

    @Test
    fun `a connection that died without a word is noticed and made again`() = runTest {
        val dead = CallSocket()
        val setup = Setup(this, dead, CallSocket())
        setup.open()
        setup.pass(28)
        assertEquals(1, dead.pings)
        assertEquals(CallLineState.Ready, setup.state)
        dead.answersPings = false
        setup.pass(20)
        assertEquals(2, dead.pings)
        setup.pass(7)
        assertFalse(dead.isClosed)
        setup.pass(1)
        assertTrue(dead.isClosed)
        assertEquals(CallLineState.Unreachable, setup.state)
        assertNull(setup.line.link.value)
        setup.pass(1)
        assertEquals(CallLineState.Ready, setup.state)
        assertEquals(link, setup.line.link.value)
    }

    @Test
    fun `a line that died while the app slept is noticed as soon as the app is back`() = runTest {
        val dead = CallSocket()
        val setup = Setup(this, dead, CallSocket())
        setup.open()
        setup.open()
        setup.pass(2)
        assertEquals(1, dead.pings)
        assertFalse(dead.isClosed)
        dead.answersPings = false
        setup.open()
        setup.pass(1)
        assertFalse(dead.isClosed)
        setup.pass(1)
        assertTrue(dead.isClosed)
        setup.pass(1)
        assertEquals(CallLineState.Ready, setup.state)
        assertEquals(2, setup.connector.urls.size)
    }

    @Test
    fun `a new link replaces the old`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.open()
        setup.line.makeNewLink()
        runCurrent()
        assertEquals(listOf("new_link"), socket.said)
        socket.deliver(SocketFrame.Text("""{"type":"link","path":"/call/ZZZZZZZZZZZZZZZZZZZZZZ"}"""))
        runCurrent()
        assertEquals("https://home.tail0example.ts.net/call/ZZZZZZZZZZZZZZZZZZZZZZ", setup.line.link.value)
    }

    @Test
    fun `changed settings connect again, but not in the middle of a call`() = runTest {
        val first = CallSocket()
        val second = CallSocket()
        val third = CallSocket()
        val setup = Setup(this, first, second, third)
        setup.open()
        setup.open()
        assertEquals(1, setup.connector.urls.size)
        setup.computer = away.copy(shownName = "Saba")
        setup.open()
        assertTrue("Saba" in second.sentTexts.first())
        setup.connect(second)
        setup.computer = away.copy(pairingCode = "other")
        setup.open()
        setup.pass(2)
        assertTrue(setup.phase.isConnected)
        assertEquals(2, setup.connector.urls.size)
        setup.line.hangUp()
        runCurrent()
        assertEquals("hang_up a", second.said.last())
        assertTrue("other" in third.sentTexts.first())
    }

    @Test
    fun `closing ends the call, tells the computer and stays off`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.connect(socket)
        setup.line.close()
        assertEquals(CallLineState.Off, setup.state)
        assertNull(setup.line.link.value)
        assertNull(setup.line.sound)
        assertEquals(CallPhase.Ended(dana, CallEndReason.HungUp), setup.phase)
        setup.pass(120)
        assertEquals("hang_up a", socket.said.last())
        assertTrue(socket.isClosed)
        assertEquals(1, setup.connector.urls.size)
        assertEquals(CallLineState.Off, setup.state)
    }

    @Test
    fun `the device is told at every connection`() = runTest {
        val first = CallSocket()
        val second = CallSocket()
        val setup = Setup(this, first, second)
        setup.line.registerDevice("abc", sandbox = true)
        setup.open()
        val told = Json.parseToJsonElement(first.sentTexts.last()).jsonObject
        assertEquals(listOf("device", "abc", "true"), listOf("type", "push", "sandbox").map { told[it]?.jsonPrimitive?.content })
        first.drop()
        setup.pass(1)
        assertEquals(first.sentTexts.last(), second.sentTexts.last())
        setup.line.registerDevice(null, sandbox = true)
        runCurrent()
        assertEquals("""{"type":"device","push":null}""", second.sentTexts.last())
    }

    // endregion

    // region A call

    @Test
    fun `the microphone opens only once connected and closes with mute and the end`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.open()
        socket.call("a", "ringing", ""","name":"Dana"""")
        runCurrent()
        assertNull(setup.line.sound)
        setup.line.answer()
        runCurrent()
        assertEquals(listOf("answer a"), socket.said)
        assertNull(setup.line.sound)
        assertFalse(setup.line.sendsMicrophone)
        socket.call("a", "connected")
        runCurrent()
        assertEquals(CallPhase.Connected(dana, 1_000.0), setup.phase)
        val sound = assertNotNull(setup.line.sound)
        sound.sendRoom(FloatArray(1_600) { 0.5f })
        runCurrent()
        assertContentEquals(pcm(0.5f, 1_600), socket.sentSound.single())
        sound.sendRoom(FloatArray(1_600) { 0.625f })
        setup.line.setMuted(true)
        sound.sendRoom(FloatArray(1_600) { 0.25f })
        setup.line.setMuted(false)
        sound.sendRoom(FloatArray(1_600) { 0.125f })
        runCurrent()
        assertEquals(2, socket.sentSound.size)
        assertContentEquals(pcm(0.125f, 1_600), socket.sentSound[1])
        sound.sendRoom(FloatArray(1_600) { 0.625f })
        setup.line.hangUp()
        sound.sendRoom(FloatArray(1_600) { 0.75f })
        runCurrent()
        assertEquals(listOf("answer a", "hang_up a"), socket.said)
        assertEquals(2, socket.sentSound.size)
        assertNull(setup.line.sound)
        assertFalse(sound.sendsRoom)
    }

    @Test
    fun `sound counts as going out only once the connection took a whole frame`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.connect(socket)
        val sound = setup.line.sound!!
        fun hears(value: Float, count: Int) = sound.sendRoom(FloatArray(count) { value }, System.nanoTime())
        assertFalse(hears(0.5f, 160), "half a frame reaches nobody")
        assertFalse(hears(0.5f, 160), "a whole one that only waits in line doesn't either")
        runCurrent()
        assertContentEquals(pcm(0.5f, 320), socket.sentSound.single())
        assertTrue(hears(0.25f, 320))
        runCurrent()
        setup.line.setMuted(true)
        assertFalse(hears(0.125f, 320))
        setup.line.setMuted(false)
        assertFalse(hears(0.75f, 320), "each opening of the microphone starts from nothing")
        runCurrent()
        assertTrue(hears(0.75f, 320))
        runCurrent()
        socket.takesSound = false
        var last = true
        repeat(20) {
            last = hears(0.75f, 1_600)
            runCurrent()
        }
        assertFalse(last, "a connection that takes nothing any more")
        socket.takesSound = true
    }

    @Test
    fun `what belongs to another call never goes out`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.connect(socket, "dana")
        setup.line.heard("hello", "dana")
        setup.line.say("wait", "dana")
        runCurrent()
        assertEquals(listOf("heard dana", "say dana"), socket.said.takeLast(2))
        socket.call("dana", "ended", ""","reason":"caller_left"""")
        runCurrent()
        setup.line.heard("late", "dana")
        setup.connect(socket, "noa")
        val before = socket.said.size
        setup.line.heard("see you tomorrow", "dana")
        setup.line.say("yes, at eight", "dana")
        setup.line.heard("good evening", "noa")
        runCurrent()
        assertEquals(listOf("heard noa"), socket.said.drop(before))
        assertTrue(socket.sentTexts.none { "late" in it || "tomorrow" in it || "eight" in it })
    }

    @Test
    fun `what one computer said is forgotten with its address or its code`() = runTest {
        for (inACall in listOf(false, true)) {
            for (change in listOf(away.copy(address = "wss://other.tail0example.ts.net"), away.copy(pairingCode = "other"))) {
                val first = CallSocket()
                val setup = Setup(this, first, CallSocket(helloReply = null))
                if (inACall) setup.connect(first) else setup.open()
                first.deliver(SocketFrame.Text("""{"type":"call_status","line":true,"push":true}"""))
                runCurrent()
                setup.open()
                assertEquals(CallReach(line = true, push = true), setup.line.reach.value)
                assertEquals(link, setup.line.link.value)
                setup.computer = change
                setup.open()
                assertNull(setup.line.reach.value, "though the other has said nothing yet")
                assertNull(setup.line.link.value)
                assertEquals(inACall, setup.phase.isConnected)
                if (inACall) {
                    first.deliver(SocketFrame.Text("""{"type":"call_status","line":true,"push":true}"""))
                    first.deliver(SocketFrame.Text("""{"type":"link","path":"/call/ZZZZZZZZZZZZZZZZZZZZZZ"}"""))
                    first.call("a", "ended", ""","reason":"caller_left"""")
                    runCurrent()
                    assertNull(setup.line.reach.value, "said by the one before")
                    assertNull(setup.line.link.value)
                }
                setup.line.close()
            }
        }
    }

    @Test
    fun `a mute from before the connection stays, and ends with the call`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.open()
        socket.call("a", "ringing")
        runCurrent()
        setup.line.answer()
        setup.line.setMuted(true)
        socket.call("a", "connected")
        runCurrent()
        val sound = assertNotNull(setup.line.sound)
        assertTrue(setup.line.isMuted.value && !sound.sendsRoom)
        setup.line.setMuted(false)
        assertTrue(sound.sendsRoom)
        setup.line.setMuted(true)
        socket.call("b", "ringing")
        socket.call("a", "ended", ""","reason":"caller_left"""")
        runCurrent()
        assertFalse(setup.phase.isConnected || setup.line.isMuted.value)
    }

    @Test
    fun `a call nobody answered here never connects`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.open()
        socket.call("a", "ringing")
        socket.call("a", "connected")
        socket.deliver(SocketFrame.Data(pcm(0.5f, 320)))
        setup.pass(5)
        assertEquals(CallPhase.Ringing(IncomingCall("a")), setup.phase)
        assertNull(setup.line.sound)
        assertTrue(socket.said.isEmpty() && socket.sentSound.isEmpty())
    }

    @Test
    fun `the caller's sound reaches only its own call`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.connect(socket)
        val first = assertNotNull(setup.line.sound)
        socket.deliver(SocketFrame.Data(pcm(0.5f, 320)))
        socket.call("a", "ended", ""","reason":"caller_left"""")
        socket.deliver(SocketFrame.Data(pcm(0.25f, 320)))
        socket.call("b", "ringing", ""","name":"Noa"""")
        socket.deliver(SocketFrame.Data(pcm(0.25f, 320)))
        runCurrent()
        assertEquals(CallPhase.Ringing(IncomingCall("b", "Noa")), setup.phase)
        setup.line.answer()
        socket.call("b", "connected")
        runCurrent()
        val second = assertNotNull(setup.line.sound)
        socket.deliver(SocketFrame.Data(pcm(0.75f, 320)))
        socket.deliver(SocketFrame.Data(byteArrayOf(1, 2, 3)))
        socket.call("b", "ended", ""","reason":"caller_left"""")
        runCurrent()
        assertEquals(0.5f, first.listen().toList().single()[0], 0.001f)
        assertEquals(0.75f, second.listen().toList().single()[0], 0.001f)
        assertEquals(8, setup.phases.size)
    }

    @Test
    fun `a quiet line is shown after five seconds and over with the first sound`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.connect(socket)
        setup.pass(4)
        assertFalse(setup.line.isQuiet.value)
        setup.pass(1)
        assertTrue(setup.line.isQuiet.value)
        socket.deliver(SocketFrame.Data(pcm(0f, 320)))
        setup.pass(1)
        assertFalse(setup.line.isQuiet.value)
        socket.call("a", "ending", ""","seconds":60""")
        runCurrent()
        assertTrue(setup.line.endsSoon.value)
    }

    @Test
    fun `a line lost in a call ends it and the line comes back`() = runTest {
        val first = CallSocket()
        val setup = Setup(this, first, CallSocket())
        setup.connect(first)
        first.drop()
        runCurrent()
        assertEquals(CallPhase.Ended(dana, CallEndReason.LineLost), setup.phase)
        assertEquals(CallLineState.Unreachable, setup.state)
        assertNull(setup.line.sound)
        setup.pass(1)
        assertEquals(CallLineState.Ready, setup.state)
        assertEquals(CallPhase.Ended(dana, CallEndReason.LineLost), setup.phase)
        setup.line.clearEnded()
        assertEquals(CallPhase.Idle, setup.phase)
    }

    @Test
    fun `what the computer says about ordinary calls is known while it is there, and no frame disturbs a call`() = runTest {
        val first = CallSocket()
        val setup = Setup(this, first, CallSocket())
        setup.connect(first)
        assertNull(setup.line.reach.value)
        first.deliver(SocketFrame.Text("""{"type":"call_status","line":true,"push":false,"message":"x","phones":2,"checked":null}"""))
        runCurrent()
        assertEquals(CallReach(line = true, push = false), setup.line.reach.value)
        for (broken in listOf(
            "", "{", "[]", "null", """{"type":7}""", """{"type":"call_status"}""", """{"type":"call_status","line":1,"push":true}""",
            """{"type":"call","id":"a"}""", """{"type":"call","id":"a","state":"dancing"}""", """{"type":"weather","line":false}""",
        )) {
            first.deliver(SocketFrame.Text(broken))
        }
        first.deliver(SocketFrame.Data(byteArrayOf(1)))
        first.deliver(SocketFrame.Data(ByteArray(0)))
        first.call("a", "ending")
        runCurrent()
        assertTrue(setup.line.endsSoon.value)
        assertTrue(setup.phase.isConnected)
        assertFalse(first.isClosed)
        assertEquals(CallReach(line = true, push = false), setup.line.reach.value)
        first.drop()
        runCurrent()
        assertNull(setup.line.reach.value)
    }

    @Test
    fun `an answer whose line drops goes out again by itself, and the call connects`() = runTest {
        val first = CallSocket()
        val second = CallSocket()
        val setup = Setup(this, first, second)
        setup.open()
        first.call("a", "ringing", ""","name":"Dana"""")
        runCurrent()
        setup.line.answer()
        runCurrent()
        assertEquals(listOf("answer a"), first.said)
        first.drop()
        runCurrent()
        assertEquals(CallPhase.Connecting(dana), setup.phase)
        setup.pass(1)
        assertEquals(CallLineState.Ready, setup.state)
        second.call("a", "ringing", ""","name":"Dana"""")
        runCurrent()
        assertEquals(listOf("answer a"), second.said)
        second.call("a", "connected")
        runCurrent()
        assertTrue(setup.phase.isConnected)
        assertEquals(3, setup.phases.size)
    }

    @Test
    fun `a computer that stops saying it is there ends the call and is connected to again`() = runTest {
        val first = CallSocket()
        val setup = Setup(this, first, CallSocket())
        setup.connect(first)
        first.deliver(SocketFrame.Text("""{"type":"alive"}"""))
        setup.pass(14)
        first.deliver(SocketFrame.Data(ByteArray(640)))
        setup.pass(14)
        assertEquals(CallPhase.Connected(dana, 1_000.0), setup.phase)
        assertFalse(first.isClosed)
        setup.pass(1)
        assertEquals(CallPhase.Ended(dana, CallEndReason.LineLost), setup.phase)
        assertNull(setup.line.sound)
        assertTrue(first.isClosed)
        setup.pass(1)
        assertEquals(CallLineState.Ready, setup.state)
        assertEquals(2, setup.connector.urls.size)
    }

    @Test
    fun `the computer hears which phone this is before anything else, and a kept answer after its ring`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.line.registerDevice("abc", sandbox = false)
        setup.line.open(IncomingCall("p", source = CallSource.Line))
        setup.line.answer()
        runCurrent()
        assertEquals(listOf("device"), socket.said)
        socket.call("p", "ringing", ""","source":"line"""")
        runCurrent()
        assertEquals(listOf("device", "answer p"), socket.said)
    }

    @Test
    fun `a call that may not ring is turned away, and text goes only in a call`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.line.mayRing = { it.source == CallSource.Line }
        setup.open()
        setup.line.say("too early", "a")
        socket.call("a", "ringing", ""","source":"link"""")
        runCurrent()
        assertEquals(listOf("decline a"), socket.said)
        assertTrue(setup.phases.isEmpty())
        socket.call("b", "ringing", ""","source":"line"""")
        runCurrent()
        setup.line.answer()
        socket.call("b", "connected")
        runCurrent()
        setup.line.say("hello", "b")
        setup.line.heard("what you said", "b")
        runCurrent()
        assertEquals(listOf("decline a", "answer b", "say b", "heard b"), socket.said)
    }

    // endregion

    // region A call a push announced

    @Test
    fun `a push rings before there is a line, and an early answer is kept`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, IOException("no internet yet"), socket)
        val call = IncomingCall("p", source = CallSource.Line, from = "0501234567")
        setup.line.open(call)
        assertEquals(CallPhase.Ringing(call), setup.phase)
        setup.line.answer()
        runCurrent()
        assertEquals(CallPhase.Connecting(call), setup.phase)
        assertEquals(CallLineState.Unreachable, setup.state)
        setup.pass(1)
        assertEquals(CallLineState.Ready, setup.state)
        assertTrue(socket.said.isEmpty())
        socket.call("p", "ringing", ""","source":"line","from":"0501234567"""")
        runCurrent()
        assertEquals(listOf("answer p"), socket.said)
        socket.call("p", "connected")
        runCurrent()
        assertTrue(setup.phase.isConnected && setup.line.sendsMicrophone)
    }

    @Test
    fun `a push with no line in time ends the call ten seconds after the answer`() = runTest {
        val setup = Setup(this)
        val call = IncomingCall("p", source = CallSource.Line)
        setup.line.open(call)
        setup.line.answer()
        setup.pass(9)
        assertEquals(CallPhase.Connecting(call), setup.phase)
        setup.pass(1)
        assertEquals(CallPhase.Ended(call, CallEndReason.LineLost), setup.phase)
    }

    @Test
    fun `a push whose caller gave up ends cleanly once the line is up`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        val call = IncomingCall("p", source = CallSource.Line)
        setup.line.open(call)
        setup.line.answer()
        setup.pass(2)
        assertEquals(CallPhase.Connecting(call), setup.phase)
        setup.pass(1)
        assertEquals(CallPhase.Ended(call, CallEndReason.CallerLeft), setup.phase)
        assertEquals(CallLineState.Ready, setup.state)
        assertTrue(socket.sentSound.isEmpty())
    }

    @Test
    fun `a push over a line that died while the app slept makes a new one`() = runTest {
        val dead = CallSocket()
        val next = CallSocket()
        val setup = Setup(this, dead, next)
        setup.open()
        dead.answersPings = false
        val call = IncomingCall("p", source = CallSource.Line)
        setup.line.open(call)
        setup.line.answer()
        setup.pass(1)
        assertFalse(dead.isClosed)
        setup.pass(1)
        assertTrue(dead.isClosed)
        assertEquals(CallPhase.Connecting(call), setup.phase)
        setup.pass(1)
        assertEquals(CallLineState.Ready, setup.state)
        next.call("p", "ringing", ""","source":"line"""")
        runCurrent()
        assertEquals(listOf("answer p"), next.said)
    }

    @Test
    fun `a push over a live line keeps it`() = runTest {
        val socket = CallSocket()
        val setup = Setup(this, socket)
        setup.open()
        val call = IncomingCall("p", source = CallSource.Line)
        setup.line.open(call)
        runCurrent()
        assertEquals(1, socket.pings)
        socket.call("p", "ringing", ""","source":"line"""")
        setup.pass(4)
        assertEquals(CallPhase.Ringing(call), setup.phase)
        assertFalse(socket.isClosed)
        setup.line.answer()
        runCurrent()
        assertEquals(listOf("answer p"), socket.said)
        assertEquals(1, setup.connector.urls.size)
    }

    // endregion

    @Test
    fun `on a slow connection old sound is dropped and text never`() {
        val outbox = CallOutbox()
        repeat(12) { step -> outbox.put(FloatArray(1_600) { step / 16f }) }
        outbox.put("one")
        outbox.put("two")
        assertEquals(SocketFrame.Text("one"), outbox.next())
        assertEquals(SocketFrame.Text("two"), outbox.next())
        assertContentEquals(pcm(2 / 16f, 1_600), (outbox.next() as SocketFrame.Data).data)
        outbox.dropSound()
        assertNull(outbox.next())
    }
}
