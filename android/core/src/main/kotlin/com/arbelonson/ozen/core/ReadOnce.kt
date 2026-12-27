package com.arbelonson.ozen.core

import kotlin.reflect.KProperty

internal class ReadOnce<T>(read: () -> T) {
    private val value = lazy(read)

    fun get(): T = if (value.isInitialized()) value.value else StartupResources.awayFromMain { value.value }

    operator fun getValue(owner: Any?, property: KProperty<*>): T = get()
}
