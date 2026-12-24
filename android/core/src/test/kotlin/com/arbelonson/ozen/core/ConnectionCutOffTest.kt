package com.arbelonson.ozen.core

import java.io.IOException
import java.net.ConnectException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLException
import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ConnectionCutOffTest {
    @Test
    fun `a connection that dropped, timed out or never came is a cut-off`() {
        assertTrue(ConnectionCutOff.isCutOff(SocketException("Software caused connection abort")))
        assertTrue(ConnectionCutOff.isCutOff(SocketTimeoutException("Read timed out")))
        assertTrue(ConnectionCutOff.isCutOff(UnknownHostException("github.com")))
        assertTrue(ConnectionCutOff.isCutOff(ConnectException("failed to connect")))
        assertTrue(ConnectionCutOff.isCutOff(SSLException("Read error", SocketException("Connection reset"))))
    }

    @Test
    fun `Wi-Fi going with mobile-data downloads off stops the download for want of a connection`() {
        assertTrue(ConnectionCutOff.isCutOff(CellularDownloadStopped()))
        assertFalse(ConnectionCutOff.isCutOff(IOException("Wi-Fi went, and downloads on cellular data are off")))
    }

    @Test
    fun `a damaged file or a server's refusal is not a cut-off`() {
        assertFalse(ConnectionCutOff.isCutOff(PhoneModelDownloader.ChecksumMismatch("ggml-base-q5_1.bin")))
        assertFalse(ConnectionCutOff.isCutOff(IOException("HTTP 503 from github.com")))
        assertFalse(ConnectionCutOff.isCutOff(IOException("github.com redirected off https")))
        assertFalse(ConnectionCutOff.isCutOff(SSLException("certificate not trusted")))
    }
}
