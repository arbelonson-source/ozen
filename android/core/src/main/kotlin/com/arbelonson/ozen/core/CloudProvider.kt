package com.arbelonson.ozen.core

import kotlin.time.TimeSource

enum class CloudProvider(val rawValue: String) {
    Soniox("soniox"),
    Deepgram("deepgram"),
    OpenAI("openAI"),
    Groq("groq"),
    ElevenLabs("elevenLabs"),
    Gemini("gemini"),
    Speechmatics("speechmatics"),
    AssemblyAI("assemblyAI"),
    OpenRouter("openRouter"),
    ;

    val displayName: String
        get() = when (this) {
            Soniox -> "Soniox"
            Deepgram -> "Deepgram"
            OpenAI -> "OpenAI"
            Groq -> "Groq"
            ElevenLabs -> "ElevenLabs"
            Gemini -> "Google Gemini"
            Speechmatics -> "Speechmatics"
            AssemblyAI -> "AssemblyAI"
            OpenRouter -> "OpenRouter"
        }

    /**
     * Where a key for the service is made, the same pages as
     * docs/cloud-services.md: nothing in the cloud settings said what a key
     * is or where to get one.
     */
    val keyPage: String
        get() = when (this) {
            Soniox -> "https://console.soniox.com/signup"
            Deepgram -> "https://console.deepgram.com/signup"
            OpenAI -> "https://platform.openai.com/api-keys"
            Groq -> "https://console.groq.com/keys"
            ElevenLabs -> "https://elevenlabs.io"
            Gemini -> "https://aistudio.google.com/apikey"
            Speechmatics -> "https://portal.speechmatics.com"
            AssemblyAI -> "https://www.assemblyai.com/dashboard/signup"
            OpenRouter -> "https://openrouter.ai/settings/keys"
        }

    val models: List<String>
        get() = if (this == OpenRouter) CloudSpeech.models else listOf(defaultModel)

    val defaultModel: String
        get() = when (this) {
            Soniox -> SonioxSpeech.model
            Deepgram -> DeepgramSpeech.MODEL
            OpenAI -> OpenAICompatibleSpeech.openAI.model
            Groq -> OpenAICompatibleSpeech.groq.model
            ElevenLabs -> ElevenLabsSpeech.MODEL
            Gemini -> GeminiSpeech.MODEL
            Speechmatics -> SpeechmaticsSpeech.model
            AssemblyAI -> AssemblyAISpeech.model
            OpenRouter -> CloudSpeech.ACCURATE_MODEL
        }

    val keychainService: String
        get() = if (this == OpenRouter) "com.arbelonson.ozen.openrouter" else "com.arbelonson.ozen.cloud.$rawValue"

    fun covers(languageCode: String): Boolean = plainCode(languageCode).let { code -> when (this) {
        Soniox -> code in SonioxSpeech.languages
        Deepgram -> code in DeepgramSpeech.languages
        Gemini -> GeminiSpeech.languageTags[code] != null
        Speechmatics -> SpeechmaticsSpeech.languages[code] != null
        AssemblyAI -> code in AssemblyAISpeech.languages
        OpenAI, Groq, ElevenLabs, OpenRouter -> true
    } }

    val streams: Boolean
        get() = this == Soniox || this == Speechmatics || this == AssemblyAI

    val livePasses: Boolean
        get() = this != Groq

    fun engine(
        model: String? = null,
        http: CloudHTTP = UrlConnectionCloudHTTP(),
        connector: CloudSocketConnecting,
        timeSource: TimeSource = TimeSource.Monotonic,
        apiKey: () -> String?,
    ): TranscriptionEngine = when (this) {
        Soniox -> SonioxEngine(http = http, connector = connector, timeSource = timeSource, apiKey = apiKey)
        Speechmatics -> SpeechmaticsEngine(http = http, connector = connector, timeSource = timeSource, apiKey = apiKey)
        AssemblyAI -> AssemblyAIEngine(http = http, connector = connector, timeSource = timeSource, apiKey = apiKey)
        Deepgram, OpenAI, Groq, ElevenLabs, Gemini, OpenRouter ->
            CloudSpeechEngine(provider = this, model = model, http = http, timeSource = timeSource, apiKey = apiKey)
    }

    /**
     * Whether the names go to the service as text the model reads before the
     * audio, which it can then write back on silence. The others take them as
     * terms to listen for, and what comes back was heard.
     */
    internal val readsNamesAsText: Boolean
        get() = when (this) {
            OpenAI, Groq, OpenRouter -> true
            Soniox, Deepgram, ElevenLabs, Gemini, Speechmatics, AssemblyAI -> false
        }

    fun transcriptionRequest(model: String, apiKey: String, wav: ByteArray, languageCode: String, vocabulary: List<String>): CloudHTTPRequest? =
        when (this) {
            Soniox, Speechmatics, AssemblyAI -> null
            Deepgram -> DeepgramSpeech.request(model, apiKey, wav, languageCode, vocabulary)
            OpenAI -> OpenAICompatibleSpeech.request(OpenAICompatibleSpeech.openAI, model, apiKey, wav, languageCode, vocabulary)
            Groq -> OpenAICompatibleSpeech.request(OpenAICompatibleSpeech.groq, model, apiKey, wav, languageCode, vocabulary)
            ElevenLabs -> ElevenLabsSpeech.request(model, apiKey, wav, languageCode, vocabulary)
            Gemini -> GeminiSpeech.request(model, apiKey, wav, languageCode, vocabulary)
            OpenRouter -> CloudSpeech.completionRequest(model, apiKey, wav, languageCode, vocabulary)
        }

    fun transcript(response: CloudHTTPResponse): String = when (this) {
        Soniox, Speechmatics, AssemblyAI -> throw CloudSpeechError.BadReply
        Deepgram -> DeepgramSpeech.transcript(response)
        OpenAI, Groq -> OpenAICompatibleSpeech.transcript(response)
        ElevenLabs -> ElevenLabsSpeech.transcript(response)
        Gemini -> GeminiSpeech.transcript(response)
        OpenRouter -> CloudSpeech.transcript(response)
    }

    fun failure(response: CloudHTTPResponse): CloudSpeechError = when (this) {
        Soniox -> SonioxSpeech.failure(response)
        Speechmatics -> SpeechmaticsSpeech.failure(response)
        AssemblyAI -> AssemblyAISpeech.failure(response)
        Deepgram -> DeepgramSpeech.failure(response)
        OpenAI, Groq -> OpenAICompatibleSpeech.failure(response)
        ElevenLabs -> ElevenLabsSpeech.failure(response)
        Gemini -> GeminiSpeech.failure(response)
        OpenRouter -> CloudSpeech.failure(response)
    }

    fun keyCheckRequest(apiKey: String): CloudHTTPRequest = when (this) {
        Soniox -> SonioxSpeech.keyCheckRequest(apiKey)
        Speechmatics -> SpeechmaticsSpeech.keyCheckRequest(apiKey)
        AssemblyAI -> AssemblyAISpeech.keyCheckRequest(apiKey)
        Deepgram -> DeepgramSpeech.keyCheckRequest(apiKey)
        OpenAI -> OpenAICompatibleSpeech.keyCheckRequest(OpenAICompatibleSpeech.openAI, apiKey)
        Groq -> OpenAICompatibleSpeech.keyCheckRequest(OpenAICompatibleSpeech.groq, apiKey)
        ElevenLabs -> ElevenLabsSpeech.keyCheckRequest(apiKey)
        Gemini -> GeminiSpeech.keyCheckRequest(apiKey)
        OpenRouter -> CloudSpeech.keyCheckRequest(apiKey)
    }

    internal fun modelListingDenied(response: CloudHTTPResponse): Boolean =
        response.status == 403 && (this == OpenAI || this == Groq)

    fun acceptsKeyCheck(response: CloudHTTPResponse): Boolean =
        if (this == ElevenLabs) ElevenLabsSpeech.keyCheckPasses(response) else response.status in 200 until 300

    fun hasCreditLeft(keyCheck: CloudHTTPResponse): Boolean =
        if (this == OpenRouter) CloudSpeech.hasCreditLeft(keyCheck) else true
}

internal fun plainCode(languageCode: String): String = UILanguage.match(languageCode)?.languageCode ?: languageCode
