package com.arbelonson.ozen

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import com.arbelonson.ozen.core.NetworkChangeDetector
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.NetworkMonitoring

class AndroidNetworkMonitor(context: Context) : NetworkMonitoring {
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)

    override var current: NetworkConditions? = null
        private set

    override var onChange: ((NetworkConditions) -> Unit)? = null

    var alsoOnChange: ((NetworkConditions) -> Unit)? = null

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
            val reported = conditions(capabilities)
            if (detector.capabilitiesChanged(network.networkHandle, reported)) publish(reported)
        }

        override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) {
            val addresses = linkProperties.linkAddresses.map { it.address.hostAddress.orEmpty() }.toSet()
            val reported = current
            if (detector.addressesChanged(network.networkHandle, addresses) && reported != null) publish(reported)
        }

        override fun onLost(network: Network) {
            if (detector.lost(network.networkHandle)) publish(NetworkConditions.offline)
        }
    }

    init {
        connectivity.registerDefaultNetworkCallback(callback, Handler(Looper.getMainLooper()))
    }

    fun close() = connectivity.unregisterNetworkCallback(callback)

    private val detector = NetworkChangeDetector()

    private fun publish(conditions: NetworkConditions) {
        current = conditions
        onChange?.invoke(conditions)
        alsoOnChange?.invoke(conditions)
    }

    private fun conditions(capabilities: NetworkCapabilities): NetworkConditions {
        val metered = !capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        return NetworkConditions(
            isConnected = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET),
            isExpensive = metered,
            isConstrained = metered && connectivity.restrictBackgroundStatus == ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED,
        )
    }
}
