import java.io.IOException
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths
import java.util.Locale
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.max
import kotlin.system.exitProcess

data class ParallelResult(val values: DoubleArray, val workersUsed: Int)
data class Comparison(val maxAbsoluteDifference: Double, val matches: Boolean)
private data class WorkerResult(val firstLag: Int, val values: DoubleArray)

fun readSignal(path: Path): DoubleArray {
    val values = ArrayList<Double>()
    Files.newBufferedReader(path, Charsets.UTF_8).use { reader ->
        reader.lineSequence().forEachIndexed { lineIndex, rawLine ->
            // PowerShell and some Windows editors can add a UTF-8 BOM.
            val line = if (lineIndex == 0) rawLine.removePrefix("\uFEFF") else rawLine
            val trimmed = line.trim()
            if (trimmed.isNotEmpty()) {
                for (token in trimmed.split(Regex("\\s+"))) {
                    val value = token.toDoubleOrNull()
                    require(value != null && value.isFinite()) {
                        "Line ${lineIndex + 1}: expected a finite number, got '$token'."
                    }
                    values.add(value)
                }
            }
        }
    }
    require(values.isNotEmpty()) { "The signal file is empty." }
    return values.toDoubleArray()
}

private fun validateSignal(signal: DoubleArray, maxLag: Int) {
    require(signal.isNotEmpty()) { "The signal must contain at least one value." }
    require(signal.all { it.isFinite() }) { "All signal values must be finite." }
    require(maxLag in signal.indices) { "Max lag must satisfy 0 <= K < N." }
}

private fun correlationAt(signal: DoubleArray, lag: Int): Double {
    var sum = 0.0
    for (i in 0 until signal.size - lag) {
        if (i % 4096 == 0 && Thread.currentThread().isInterrupted) {
            throw InterruptedException("Calculation interrupted.")
        }
        sum += signal[i] * signal[i + lag]
    }
    require(sum.isFinite()) {
        "Non-finite result at lag $lag: the signal magnitude exceeds Double arithmetic."
    }
    return sum
}

fun calculateSequential(signal: DoubleArray, maxLag: Int): DoubleArray {
    validateSignal(signal, maxLag)
    return DoubleArray(maxLag + 1) { lag -> correlationAt(signal, lag) }
}

fun calculateParallel(signal: DoubleArray, maxLag: Int, threads: Int): ParallelResult {
    validateSignal(signal, maxLag)
    require(threads > 0) { "Thread count must be positive." }
    val lagCount = maxLag + 1
    val workers = minOf(threads, lagCount)
    val pool = Executors.newFixedThreadPool(workers)
    try {
        val futures = (0 until workers).map { worker ->
            pool.submit(Callable {
                // Worker w owns lags w, w+workers, w+2*workers, ... .
                // Its result array is private; the input signal is read-only.
                val count = 1 + (maxLag - worker) / workers
                val local = DoubleArray(count)
                for (index in local.indices) {
                    local[index] = correlationAt(signal, worker + index * workers)
                }
                WorkerResult(worker, local)
            })
        }
        val result = DoubleArray(lagCount)
        // Only the main thread writes the final array, after Future.get().
        for (future in futures) {
            val local = try {
                future.get()
            } catch (e: ExecutionException) {
                throw (e.cause ?: e)
            }
            for (index in local.values.indices) {
                result[local.firstLag + index * workers] = local.values[index]
            }
        }
        return ParallelResult(result, workers)
    } finally {
        // Also cancels pending work if a worker fails.
        pool.shutdownNow()
    }
}

fun compareResults(sequential: DoubleArray, parallel: DoubleArray): Comparison {
    require(sequential.size == parallel.size) { "Result sizes differ." }
    var maxDifference = 0.0
    var matches = true
    for (lag in sequential.indices) {
        val a = sequential[lag]
        val b = parallel[lag]
        require(a.isFinite() && b.isFinite()) { "Cannot compare non-finite results." }
        val difference = abs(a - b)
        val scale = max(1.0, max(abs(a), abs(b)))
        if (difference > maxDifference) maxDifference = difference
        if (difference > 1e-9 * scale) matches = false
    }
    return Comparison(maxDifference, matches)
}

private fun usage() {
    println("Usage: java -jar autocorrelation.jar <signal.txt> <max-lag> <threads>")
    println("Signal: whitespace-separated finite numbers, decimal separator '.', optional exponent.")
    println("Constraints: N >= 1, 0 <= max-lag < N, threads > 0.")
}

fun main(args: Array<String>) {
    if (args.size == 1 && args[0] == "--help") {
        usage()
        return
    }
    if (args.size != 3) {
        usage()
        exitProcess(2)
    }
    try {
        val signal = readSignal(Paths.get(args[0]))
        val maxLag = args[1].toIntOrNull()
            ?: throw IllegalArgumentException("Max lag must be an integer.")
        val threads = args[2].toIntOrNull()
            ?: throw IllegalArgumentException("Thread count must be an integer.")
        validateSignal(signal, maxLag)
        require(threads > 0) { "Thread count must be positive." }

        val sequentialStart = System.nanoTime()
        val sequential = calculateSequential(signal, maxLag)
        val sequentialNanos = System.nanoTime() - sequentialStart
        val parallelStart = System.nanoTime()
        val parallel = calculateParallel(signal, maxLag, threads)
        val parallelNanos = System.nanoTime() - parallelStart
        val comparison = compareResults(sequential, parallel.values)

        println("Signal length: ${signal.size}")
        println("Max lag: $maxLag")
        println("Threads requested: $threads; workers used: ${parallel.workersUsed}")
        println("lag\tR_sequential\tR_parallel\tabs_difference")
        for (lag in sequential.indices) {
            println(String.format(Locale.ROOT, "%d\t%.12g\t%.12g\t%.6g",
                lag, sequential[lag], parallel.values[lag],
                abs(sequential[lag] - parallel.values[lag])))
        }
        println(String.format(Locale.ROOT, "Sequential time (ms): %.3f", sequentialNanos / 1e6))
        println(String.format(Locale.ROOT, "Parallel time (ms): %.3f", parallelNanos / 1e6))
        println(String.format(Locale.ROOT, "Max absolute difference: %.12g", comparison.maxAbsoluteDifference))
        println("Comparison (relative/absolute tolerance 1e-9): ${if (comparison.matches) "PASS" else "FAIL"}")
        println("Parallel time includes pool creation, calculation and result collection.")
        if (!comparison.matches) exitProcess(1)
    } catch (e: IOException) {
        System.err.println("Input error: ${e.message}")
        exitProcess(2)
    } catch (e: IllegalArgumentException) {
        System.err.println("Error: ${e.message}")
        exitProcess(2)
    } catch (e: InterruptedException) {
        Thread.currentThread().interrupt()
        System.err.println("Calculation interrupted.")
        exitProcess(2)
    }
}
