import java.nio.file.Files
import kotlin.math.abs
import kotlin.math.max

private var checksPassed = 0

private fun assertClose(actual: DoubleArray, expected: DoubleArray, label: String) {
    check(actual.size == expected.size) { "$label: wrong size" }
    for (i in expected.indices) {
        val scale = max(1.0, abs(expected[i]))
        check(actual[i].isFinite() && abs(actual[i] - expected[i]) <= 1e-9 * scale) {
            "$label: lag $i, got ${actual[i]}, expected ${expected[i]}"
        }
    }
    checksPassed++
}

private fun checkSignal(signal: DoubleArray, expected: DoubleArray, label: String) {
    val maxLag = expected.lastIndex
    assertClose(calculateSequential(signal, maxLag), expected, "$label sequential")
    for (threads in listOf(1, 2, 3, 8)) {
        val result = calculateParallel(signal, maxLag, threads)
        check(result.workersUsed == minOf(threads, expected.size))
        assertClose(result.values, expected, "$label P=$threads")
    }
}

private fun mustReject(label: String, block: () -> Unit) {
    var rejected = false
    try {
        block()
    } catch (e: IllegalArgumentException) {
        rejected = true
    }
    check(rejected) { "$label: invalid input was accepted" }
    checksPassed++
}

fun main() {
    checkSignal(doubleArrayOf(1.0, 2.0, 3.0), doubleArrayOf(14.0, 8.0, 3.0), "statement example")
    checkSignal(doubleArrayOf(2.0, -1.0, 0.0, 3.0), doubleArrayOf(14.0, -2.0, -3.0, 6.0), "mixed signs")
    checkSignal(doubleArrayOf(-2.5), doubleArrayOf(6.25), "one sample")
    checkSignal(DoubleArray(17), DoubleArray(17), "zero signal")
    checkSignal(DoubleArray(13) { 2.0 }, DoubleArray(13) { 4.0 * (13 - it) }, "constant signal")
    checkSignal(DoubleArray(19) { if (it % 2 == 0) 1.0 else -1.0 },
        DoubleArray(19) { (19 - it).toDouble() * if (it % 2 == 0) 1.0 else -1.0 }, "alternating signal")
    checkSignal(doubleArrayOf(1.0, 2.0, 3.0), doubleArrayOf(14.0), "K=0, excess threads")

    // Independent analytic oracle for x[i] = i+1: sum(j*j) + k*sum(j).
    for (n in listOf(2, 7, 31, 100)) {
        val signal = DoubleArray(n) { (it + 1).toDouble() }
        val expected = DoubleArray(n) { k ->
            val m = (n - k).toDouble()
            m * (m + 1) * (2 * m + 1) / 6 + k * m * (m + 1) / 2
        }
        checkSignal(signal, expected, "arithmetic signal N=$n")
    }

    // Repeated runs exercise different scheduling without relying on result order.
    repeat(20) {
        assertClose(calculateParallel(doubleArrayOf(1.0, 2.0, 3.0), 2, 2).values,
            doubleArrayOf(14.0, 8.0, 3.0), "repeated run $it")
    }
    mustReject("empty signal") { calculateSequential(doubleArrayOf(), 0) }
    mustReject("negative lag") { calculateSequential(doubleArrayOf(1.0), -1) }
    mustReject("lag >= N") { calculateParallel(doubleArrayOf(1.0), 1, 1) }
    mustReject("zero threads") { calculateParallel(doubleArrayOf(1.0), 0, 0) }
    mustReject("negative threads") { calculateParallel(doubleArrayOf(1.0), 0, -1) }
    mustReject("NaN input") { calculateSequential(doubleArrayOf(Double.NaN), 0) }
    mustReject("infinite input") { calculateParallel(doubleArrayOf(Double.POSITIVE_INFINITY), 0, 1) }
    mustReject("sequential overflow") { calculateSequential(doubleArrayOf(1e308), 0) }
    mustReject("worker overflow is propagated") { calculateParallel(doubleArrayOf(1e308), 0, 2) }
    mustReject("different result sizes") { compareResults(doubleArrayOf(1.0), doubleArrayOf()) }
    mustReject("non-finite comparison") { compareResults(doubleArrayOf(Double.NaN), doubleArrayOf(1.0)) }
    check(compareResults(doubleArrayOf(1.0), doubleArrayOf(1.0 + 5e-10)).matches)
    check(!compareResults(doubleArrayOf(1.0), doubleArrayOf(1.001)).matches)
    check(!compareResults(doubleArrayOf(1e308), doubleArrayOf(-1e308)).matches)
    checksPassed += 3

    val temp = Files.createTempFile("autocorrelation-input-", ".txt")
    try {
        Files.write(temp, "\uFEFF1\t2\n3e0\n\n".toByteArray(Charsets.UTF_8))
        assertClose(readSignal(temp), doubleArrayOf(1.0, 2.0, 3.0), "UTF-8 BOM, spaces, exponent")
        for (invalid in listOf("", " \t\n", "1 text 2", "NaN", "Infinity", "1e309")) {
            Files.write(temp, invalid.toByteArray(Charsets.UTF_8))
            mustReject("invalid file '$invalid'") { readSignal(temp) }
        }
    } finally {
        Files.deleteIfExists(temp)
    }
    println("PASS: $checksPassed checks (known values, analytic oracle, threads, input and overflow).")
}
