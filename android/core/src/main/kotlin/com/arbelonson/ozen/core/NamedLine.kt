package com.arbelonson.ozen.core

sealed interface NamedLine {
    class Voice(val print: FloatArray) : NamedLine
    data object MovedWithoutVoice : NamedLine
    data object NotNamed : NamedLine
}
