package com.arbelonson.ozen.core

import java.lang.management.ManagementFactory

private val threads = ManagementFactory.getThreadMXBean()

private fun threadNanoseconds(): Long =
    threads.currentThreadCpuTime.also { check(it >= 0) { "this Java cannot tell how long the calling thread ran" } }

private fun milliseconds(work: () -> Unit): Double {
    val before = threadNanoseconds()
    work()
    return (threadNanoseconds() - before) / 1e6
}

internal fun medianMilliseconds(work: () -> Unit): Double {
    repeat(2) { work() }
    return List(7) { milliseconds(work) }.sorted()[3]
}

internal fun LongLecture.medianTimes(work: (TranscriptSessionRecord) -> Unit): Pair<Double, Double> {
    val quarter = record(500)
    val wholeLecture = record()
    repeat(2) {
        work(quarter)
        work(wholeLecture)
    }

    val small = mutableListOf<Double>()
    val whole = mutableListOf<Double>()
    fun timeQuarter() { small += milliseconds { repeat(4) { work(quarter) } } / 4 }
    fun timeWhole() { whole += milliseconds { work(wholeLecture) } }
    repeat(7) { round ->
        if (round % 2 == 0) {
            timeQuarter()
            timeWhole()
        } else {
            timeWhole()
            timeQuarter()
        }
    }
    return small.sorted()[3] to whole.sorted()[3]
}
