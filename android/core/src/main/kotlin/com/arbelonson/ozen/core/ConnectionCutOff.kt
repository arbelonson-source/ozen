package com.arbelonson.ozen.core

import java.io.IOException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException

class CellularDownloadStopped : IOException("Wi-Fi went, and downloads on cellular data are off")

object ConnectionCutOff {
    fun isCutOff(error: Throwable): Boolean =
        generateSequence(error) { it.cause.takeIf { cause -> cause !== it } }.take(8).any {
            it is CellularDownloadStopped || it is SocketException || it is SocketTimeoutException || it is UnknownHostException
        }
}
