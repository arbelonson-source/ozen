package com.arbelonson.ozen

import android.os.Build
import android.os.StrictMode
import android.os.strictmode.Violation
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executor

object StrictModeWatch {
    class Seen(val kind: String, val where: String?, val stack: String) {
        val key get() = "$kind @ $where"
    }

    val seen = CopyOnWriteArrayList<Seen>()

    @Volatile
    var paused = false

    private var before: Pair<StrictMode.ThreadPolicy, StrictMode.VmPolicy>? = null

    private val testCode = Regex("""com\.arbelonson\.ozen\.(\w*DeviceTest(Kt)?|StrictModeWatch|LoopedAudio|ClipAudio|DeviceClips|OzenTestRunner)(\$.*)?""")
    private val plumbing = setOf("invoke", "invokeSuspend", "run", "Companion", "lambda")

    fun install() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return
        val here = Executor { it.run() }
        if (before == null) before = StrictMode.getThreadPolicy() to StrictMode.getVmPolicy()
        StrictMode.setThreadPolicy(
            StrictMode.ThreadPolicy.Builder()
                .detectDiskReads()
                .detectDiskWrites()
                .detectNetwork()
                .detectCustomSlowCalls()
                .penaltyLog()
                .penaltyListener(here) { record(it) }
                .build(),
        )
        StrictMode.setVmPolicy(
            StrictMode.VmPolicy.Builder()
                .detectLeakedClosableObjects()
                .detectLeakedSqlLiteObjects()
                .detectLeakedRegistrationObjects()
                .detectActivityLeaks()
                .detectUntaggedSockets()
                .penaltyLog()
                .penaltyListener(here) { record(it) }
                .build(),
        )
    }

    fun stop() {
        val (thread, vm) = before ?: return
        StrictMode.setThreadPolicy(thread)
        StrictMode.setVmPolicy(vm)
        before = null
    }

    private fun record(violation: Violation) {
        if (paused) return
        val chain = generateSequence<Throwable>(violation) { it.cause }.toList()
        val frame = chain.flatMap { it.stackTrace.asList() }
            .firstOrNull { it.className.startsWith("com.arbelonson.ozen.") && !testCode.matches(it.className) }
        val stack = chain.joinToString("\nCaused by: ") { link -> "$link\n" + link.stackTrace.take(60).joinToString("\n") { "    at $it" } }
        seen += Seen(violation.javaClass.simpleName, frame?.let(::name), stack)
    }

    private fun name(frame: StackTraceElement): String {
        val parts = frame.className.removePrefix("com.arbelonson.ozen.").split('$')
        val method = (parts.drop(1) + frame.methodName.split('$'))
            .firstOrNull { it.isNotEmpty() && !it.first().isDigit() && it !in plumbing }
        return "${parts.first()}.${method ?: frame.methodName}"
    }
}
