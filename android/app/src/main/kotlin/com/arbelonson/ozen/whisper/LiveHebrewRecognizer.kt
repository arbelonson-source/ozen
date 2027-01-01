package com.arbelonson.ozen.whisper

import com.arbelonson.ozen.core.RecognitionLine
import com.arbelonson.ozen.core.StreamingPasses
import com.k2fsa.sherpa.onnx.OnlineRecognizer
import com.k2fsa.sherpa.onnx.OnlineRecognizerConfig
import java.io.File

internal class LiveHebrewRecognizer(folder: File, threads: Int) : AutoCloseable {
    private val recognizer = OnlineRecognizer(null, OnlineRecognizerConfig().apply {
        enableEndpoint = false
        decodingMethod = "greedy_search"
        modelConfig.apply {
            numThreads = threads
            modelType = "zipformer2"
            tokens = folder.resolve("tokens.txt").path
            transducer.encoder = folder.resolve("encoder.int8.onnx").path
            transducer.decoder = folder.resolve("decoder.int8.onnx").path
            transducer.joiner = folder.resolve("joiner.int8.onnx").path
        }
    })

    val passes = StreamingPasses {
        val stream = recognizer.createStream()
        object : RecognitionLine {
            override fun accept(audio: FloatArray, finish: Boolean): String {
                stream.acceptWaveform(audio, 16_000)
                if (finish) stream.inputFinished()
                while (recognizer.isReady(stream)) recognizer.decode(stream)
                return recognizer.getResult(stream).text
            }

            override fun close() = stream.release()
        }
    }

    override fun close() {
        passes.close()
        recognizer.release()
    }
}
