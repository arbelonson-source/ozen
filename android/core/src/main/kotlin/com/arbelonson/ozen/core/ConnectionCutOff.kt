package com.arbelonson.ozen.core

import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException

object ConnectionCutOff {
    fun isCutOff(error: Throwable): Boolean =
        generateSequence(error) { it.cause.takeIf { cause -> cause !== it } }.take(8).any {
            it is SocketException || it is SocketTimeoutException || it is UnknownHostException
        }
}
