package com.arbelonson.ozen.core

class NetworkChangeDetector {
    var conditions: NetworkConditions? = null
        private set
    private var networkId: Long? = null
    private var addresses: Set<String>? = null

    fun capabilitiesChanged(id: Long, reported: NetworkConditions): Boolean {
        val same = id == networkId && reported == conditions
        if (id != networkId) addresses = null
        networkId = id
        conditions = reported
        return !same
    }

    fun addressesChanged(id: Long, reported: Set<String>): Boolean {
        if (id != networkId) return false
        val before = addresses
        addresses = reported
        return before != null && before != reported
    }

    fun lost(id: Long): Boolean {
        if (id != networkId) return false
        networkId = null
        addresses = null
        conditions = NetworkConditions.offline
        return true
    }
}
