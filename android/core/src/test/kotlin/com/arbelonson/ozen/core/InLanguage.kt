package com.arbelonson.ozen.core

import java.util.Locale

internal fun <T> inLanguage(language: UILanguage, block: () -> T): T =
    Localization.withLanguage(language) { Localization.withRegionOf(Locale.forLanguageTag("en-MA"), block) }
