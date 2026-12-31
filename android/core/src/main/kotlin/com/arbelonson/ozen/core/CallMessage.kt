package com.arbelonson.ozen.core

import java.net.URI
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/**
 * What the home computer says about calls. Anything unknown or malformed
 * is no message at all: the line carries on as if it never came.
 */
internal sealed interface CallMessage {
    /** The answer to the hello; no path when the computer's Ozen is from before calls. */
    data class Ready(val path: String?) : CallMessage

    data class Refused(val code: String) : CallMessage

    data class Link(val path: String) : CallMessage

    data class Ringing(val call: IncomingCall) : CallMessage

    data class Connected(val id: String) : CallMessage

    /** The longest call the computer allows is nearly over. */
    data class Ending(val id: String) : CallMessage

    data class Ended(val id: String, val reason: CallEndReason) : CallMessage

    /** Every few seconds while a call rings or goes on here. Computers from before it never say so. */
    data object Alive : CallMessage

    /** Whether ordinary calls can get here; see [CallReach]. */
    data class Reach(val reach: CallReach) : CallMessage

    companion object {
        private fun flag(value: JsonElement?): Boolean? = (value as? JsonPrimitive)?.takeIf { !it.isString }?.booleanOrNull

        const val LONGEST_NAME = 40
        const val LONGEST_TEXT = 500

        // The link's own part of the address. It ends up in a link the
        // person sends to their family, so only the shape the computer
        // makes counts.
        private val callPath = Regex("/call/[A-Za-z0-9_-]{16,64}")
        private val dialable = Regex("\\+?[0-9*#]{2,20}")
        private val blankLetters = setOf(0x115F, 0x1160, 0x2800, 0x3164, 0xFFA0)

        fun parse(json: String): CallMessage? {
            val frame = try {
                Json.parseToJsonElement(json) as? JsonObject
            } catch (_: SerializationException) {
                null
            } catch (_: IllegalArgumentException) {
                null
            } ?: return null
            return when (text(frame["type"])) {
                "ready" -> Ready(path((frame["calls"] as? JsonObject)?.get("path")))
                "error" -> Refused(text(frame["code"]) ?: "")
                "link" -> path(frame["path"])?.let(::Link)
                "alive" -> Alive
                "call_status" -> flag(frame["line"])?.let { line -> flag(frame["push"])?.let { push -> Reach(CallReach(line, push)) } }
                "call" -> call(frame)
                else -> null
            }
        }

        private fun call(frame: JsonObject): CallMessage? {
            val id = text(frame["id"])?.takeIf { it.isNotEmpty() } ?: return null
            return when (text(frame["state"])) {
                "ringing" -> {
                    val source = CallSource.entries.firstOrNull { it.rawValue == text(frame["source"]) } ?: CallSource.Link
                    Ringing(IncomingCall(id, plain(text(frame["name"]) ?: ""), source, phoneNumber(text(frame["from"]))))
                }
                "connected" -> Connected(id)
                "ending" -> Ending(id)
                // An end is an end, whatever a newer computer calls the reason.
                "ended" -> Ended(id, CallEndReason.entries.firstOrNull { it.rawValue == text(frame["reason"]) } ?: CallEndReason.LineLost)
                else -> null
            }
        }

        private fun text(element: JsonElement?): String? = (element as? JsonPrimitive)?.takeIf { it.isString }?.content

        private fun path(element: JsonElement?): String? = text(element)?.takeIf { callPath.matches(it) }

        /**
         * A name as one short line with nothing in it that hides or reorders
         * other text: a stranger typed it. The computer does the same; the
         * phone doesn't count on it.
         */
        fun plain(text: String): String {
            val words = StringBuilder()
            for (point in text.codePoints().limit(LONGEST_NAME * 8L)) {
                when (Character.getType(point).toByte()) {
                    Character.SPACE_SEPARATOR, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR -> words.append(' ')
                    Character.CONTROL -> if (point in 0x09..0x0D || point in 0x1C..0x1F || point == 0x85) words.append(' ')
                    // Joiners are part of spelling in some languages and of some emoji.
                    Character.FORMAT -> if (point == 0x200C || point == 0x200D) words.appendCodePoint(point)
                    Character.SURROGATE, Character.PRIVATE_USE -> Unit
                    else -> if (point in blankLetters) words.append(' ') else words.appendCodePoint(point)
                }
            }
            val line = words.split(' ').filter { it.isNotEmpty() }.joinToString(" ").codePoints().toArray().take(LONGEST_NAME)
            return if (line.any(::shows)) joined(line) else ""
        }

        private fun shows(point: Int): Boolean = when (Character.getType(point).toByte()) {
            Character.CONTROL, Character.FORMAT, Character.SPACE_SEPARATOR, Character.NON_SPACING_MARK,
            Character.COMBINING_SPACING_MARK, Character.ENCLOSING_MARK, Character.UNASSIGNED,
            -> false
            else -> true
        }

        /** A number to dial, or nothing: a caller who hides theirs can arrive as a word. */
        fun phoneNumber(text: String?): String? = text?.filterNot { it in " -()." }?.takeIf { dialable.matches(it) }

        // region What the phone says

        fun hello(token: String, client: String, name: String): String = buildJsonObject {
            put("type", "hello")
            put("version", HomeServer.PROTOCOL_VERSION)
            put("token", token)
            put("purpose", "calls")
            put("client", client)
            plain(name).takeIf { it.isNotEmpty() }?.let { put("name", it) }
        }.toString()

        fun answer(id: String): String = about("answer", id)

        fun decline(id: String): String = about("decline", id)

        fun hangUp(id: String): String = about("hang_up", id)

        const val NEW_LINK = """{"type":"new_link"}"""

        fun device(pushToken: String?, sandbox: Boolean): String = buildJsonObject {
            put("type", "device")
            put("push", pushToken?.let(::JsonPrimitive) ?: JsonNull)
            if (pushToken != null) put("sandbox", sandbox)
        }.toString()

        /**
         * The computer cuts a text past [LONGEST_TEXT], so a longer one goes
         * as several, split between words: nothing the person typed is lost.
         */
        fun say(id: String, text: String): List<String> = parts(text).map { about("say", id, it) }

        fun parts(text: String): List<String> {
            val parts = mutableListOf<String>()
            var rest = text.trim().codePoints().toArray().toList()
            while (rest.size > LONGEST_TEXT) {
                val space = rest.subList(0, LONGEST_TEXT).indexOfLast(Character::isWhitespace)
                val cut = if (space > 0) space else LONGEST_TEXT
                parts.add(joined(rest.subList(0, cut)))
                rest = joined(rest.subList(cut, rest.size)).codePoints().toArray().toList()
            }
            parts.add(joined(rest))
            return parts.filter { it.isNotEmpty() }
        }

        /** The end of it when it is long: the caller checks the words they said last. */
        fun heard(id: String, text: String): String = about("heard", id, joined(text.codePoints().toArray().toList().takeLast(LONGEST_TEXT)))

        // endregion

        private fun joined(points: List<Int>): String = buildString { points.forEach(::appendCodePoint) }.trim()

        private fun about(type: String, id: String, text: String? = null): String = buildJsonObject {
            put("type", type)
            put("id", id)
            text?.let { put("text", it) }
        }.toString()
    }
}

/**
 * The link the person hands out, or why there is none: a browser gives a
 * page the microphone only over https with a certificate it trusts, and a
 * relative can only open an address that works outside the home.
 */
internal object CallLink {
    fun url(address: String, pin: String?, path: String): String? {
        val base: URI = HomeServer.url(address) ?: return null
        val host = base.host?.lowercase() ?: return null
        if (pin != null || base.scheme?.lowercase() != "wss") return null
        if (!host.endsWith(".ts.net") && HomeServer.isPrivate(host)) return null
        val port = if (base.port > 0 && base.port != 443) ":${base.port}" else ""
        return "https://$host$port$path"
    }
}

/** A call's sound on the wire: 16-bit little-endian PCM, 20 to 200 ms a frame. */
internal object CallPCM {
    const val SHORTEST_FRAME = 320
    const val LONGEST_FRAME = 3_200
    private const val MOST_BYTES = 32_000

    /** Null for a frame that can't be sound. */
    fun samples(data: ByteArray): FloatArray? {
        if (data.isEmpty() || data.size > MOST_BYTES || data.size % 2 != 0) return null
        return FloatArray(data.size / 2) { index ->
            val low = data[index * 2].toInt() and 0xFF
            val high = data[index * 2 + 1].toInt()
            ((high shl 8) or low) / 32_768f
        }
    }

    /**
     * Microphones deliver chunks of any size. Whole frames, and what is
     * left of [waiting] until there is enough for another.
     */
    fun frames(waiting: FloatArray): Pair<List<ByteArray>, FloatArray> {
        val frames = mutableListOf<ByteArray>()
        var from = 0
        while (waiting.size - from >= SHORTEST_FRAME) {
            val to = minOf(waiting.size, from + LONGEST_FRAME)
            frames.add(HomeServer.pcm16(waiting.copyOfRange(from, to)))
            from = to
        }
        return frames to waiting.copyOfRange(from, waiting.size)
    }
}
