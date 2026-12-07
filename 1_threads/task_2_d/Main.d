import core.thread : Thread;
import std.algorithm.sorting : sort;
import std.conv : ConvException, to;
import std.datetime.stopwatch : AutoStart, StopWatch;
import std.exception : enforce;
import std.file : readText;
import std.format : format;
import std.stdio : stderr, writeln, writefln;
import std.string : split, splitLines, strip;

struct Matrix
{
    size_t rows;
    size_t columns;
    immutable(long)[] values;

    long at(size_t row, size_t column) const
    {
        return values[row * columns + column];
    }
}

struct SaddlePoint
{
    size_t row;
    size_t column;
    long value;
}

struct ParallelResult
{
    SaddlePoint[] points;
    size_t workersUsed;
}

size_t positiveInteger(string token, string name)
{
    try
    {
        auto value = to!ulong(token);
        enforce(value > 0 && value <= size_t.max,
            name ~ " must be a positive integer within the supported range.");
        return cast(size_t) value;
    }
    catch (ConvException)
    {
        throw new Exception(name ~ " must be a positive integer.");
    }
}

Matrix readMatrix(string path)
{
    auto text = readText(path);
    if (text.length >= 3 && text[0 .. 3] == "\xEF\xBB\xBF")
        text = text[3 .. $];
    string[] lines;
    foreach (line; text.splitLines())
    {
        auto trimmed = line.strip();
        if (trimmed.length != 0)
            lines ~= trimmed;
    }
    enforce(lines.length != 0, "The matrix file is empty.");
    auto header = lines[0].split();
    enforce(header.length == 2, "The first line must contain two dimensions: M N.");
    auto rows = positiveInteger(header[0], "Row count");
    auto columns = positiveInteger(header[1], "Column count");
    enforce(rows <= size_t.max / columns, "Matrix dimensions are too large.");
    enforce(lines.length - 1 == rows, "The number of matrix rows does not match M.");

    long[] values;
    foreach (row; 0 .. rows)
    {
        auto fields = lines[row + 1].split();
        enforce(fields.length == columns,
            format("Matrix row %s must contain %s integers.", row + 1, columns));
        foreach (column, token; fields)
        {
            try
            {
                values ~= to!long(token);
            }
            catch (ConvException)
            {
                throw new Exception(format("Invalid integer at row %s, column %s: %s",
                    row + 1, column + 1, token));
            }
        }
    }
    // Immutable storage may be safely read by all worker threads.
    return Matrix(rows, columns, values.idup);
}

immutable(long)[] columnMaxima(const Matrix matrix)
{
    auto maxima = new long[matrix.columns];
    foreach (column; 0 .. matrix.columns)
    {
        auto highest = matrix.at(0, column);
        foreach (row; 1 .. matrix.rows)
            if (matrix.at(row, column) > highest)
                highest = matrix.at(row, column);
        maxima[column] = highest;
    }
    return maxima.idup;
}

SaddlePoint[] findRows(const Matrix matrix, immutable(long)[] maxima,
    size_t firstRow, size_t step)
{
    SaddlePoint[] points;
    for (size_t row = firstRow; row < matrix.rows; row += step)
    {
        auto lowest = matrix.at(row, 0);
        foreach (column; 1 .. matrix.columns)
            if (matrix.at(row, column) < lowest)
                lowest = matrix.at(row, column);
        foreach (column; 0 .. matrix.columns)
        {
            auto value = matrix.at(row, column);
            if (value == lowest && value == maxima[column])
                points ~= SaddlePoint(row + 1, column + 1, value);
        }
    }
    return points;
}

class SearchWorker : Thread
{
    private Matrix matrix;
    private immutable(long)[] maxima;
    private size_t firstRow;
    private size_t step;
    SaddlePoint[] points;

    this(Matrix matrix, immutable(long)[] maxima, size_t firstRow, size_t step)
    {
        super(&search);
        this.matrix = matrix;
        this.maxima = maxima;
        this.firstRow = firstRow;
        this.step = step;
    }

    private void search()
    {
        // Each worker owns its own result array.
        points = findRows(matrix, maxima, firstRow, step);
    }
}

ParallelResult findParallel(Matrix matrix, immutable(long)[] maxima, size_t requested)
{
    const workerCount = requested < matrix.rows ? requested : matrix.rows;
    SearchWorker[] workers;
    workers.reserve(workerCount);
    size_t joined;
    // Wait for already-started threads if starting or joining another one fails.
    scope (exit)
        foreach (index; joined .. workers.length)
            workers[index].join(false);

    foreach (index; 0 .. workerCount)
    {
        auto worker = new SearchWorker(matrix, maxima, index, workerCount);
        worker.start();
        workers ~= worker;
    }

    SaddlePoint[] points;
    while (joined < workers.length)
    {
        auto worker = workers[joined];
        auto failure = worker.join(false);
        joined++;
        if (failure !is null)
            throw failure;
        points ~= worker.points;
    }
    sort!((a, b) => a.row == b.row ? a.column < b.column : a.row < b.row)(points);
    return ParallelResult(points, workerCount);
}

void usage()
{
    writeln("Usage: saddle.exe <matrix.txt> <threads>");
    writeln("File: M N on the first line, followed by M rows of N integers.");
    writeln("Dimensions and thread count must be positive.");
}

int main(string[] args)
{
    if (args.length == 2 && args[1] == "--help")
    {
        usage();
        return 0;
    }
    if (args.length != 3)
    {
        usage();
        return 2;
    }
    try
    {
        auto matrix = readMatrix(args[1]);
        auto threads = positiveInteger(args[2], "Thread count");
        auto maxima = columnMaxima(matrix);

        auto timer = StopWatch(AutoStart.yes);
        auto sequential = findRows(matrix, maxima, 0, 1);
        timer.stop();
        auto sequentialMs = timer.peek.total!"nsecs" / 1_000_000.0;
        timer.reset();
        timer.start();
        auto parallel = findParallel(matrix, maxima, threads);
        timer.stop();
        auto parallelMs = timer.peek.total!"nsecs" / 1_000_000.0;
        bool matches = sequential == parallel.points;

        writefln("Matrix: %s x %s", matrix.rows, matrix.columns);
        writefln("Threads requested: %s; workers used: %s", threads, parallel.workersUsed);
        writefln("Saddle points: %s", parallel.points.length);
        if (parallel.points.length == 0)
            writeln("No saddle points.");
        else
        {
            writeln("row\tcolumn\tvalue");
            foreach (point; parallel.points)
                writefln("%s\t%s\t%s", point.row, point.column, point.value);
        }
        writefln("Sequential search time (ms): %.3f", sequentialMs);
        writefln("Parallel search time (ms): %.3f", parallelMs);
        writeln("Comparison: ", matches ? "PASS" : "FAIL");
        writeln("Column maxima are computed once before both timed searches.");
        return matches ? 0 : 1;
    }
    catch (Exception error)
    {
        stderr.writeln("Error: ", error.msg);
        return 2;
    }
}
