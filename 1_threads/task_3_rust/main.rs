use std::env;
use std::fs;
use std::process::ExitCode;
use std::thread;
use std::time::Instant;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct PairResult {
    first: usize,
    second: usize,
    prefix_length: usize,
}

fn read_lines(path: &str) -> Result<Vec<Vec<char>>, String> {
    let text = fs::read_to_string(path).map_err(|e| format!("Cannot read UTF-8 file: {e}"))?;
    let text = text.strip_prefix('\u{feff}').unwrap_or(&text);
    Ok(text.lines().map(|line| line.chars().collect()).collect())
}

fn make_pairs(line_count: usize) -> Result<Vec<(usize, usize)>, String> {
    let count = line_count
        .checked_mul(line_count.saturating_sub(1))
        .ok_or("Too many pairs.")?
        / 2;
    let mut pairs = Vec::new();
    pairs.try_reserve_exact(count).map_err(|_| "Not enough memory for pairs.")?;
    for first in 0..line_count {
        for second in first + 1..line_count {
            pairs.push((first, second));
        }
    }
    Ok(pairs)
}

fn common_prefix(first: &[char], second: &[char]) -> usize {
    first.iter().zip(second).take_while(|(a, b)| a == b).count()
}

fn calculate_pair(lines: &[Vec<char>], first: usize, second: usize) -> PairResult {
    PairResult {
        first: first + 1,
        second: second + 1,
        prefix_length: common_prefix(&lines[first], &lines[second]),
    }
}

fn find_sequential(lines: &[Vec<char>], pairs: &[(usize, usize)]) -> Vec<PairResult> {
    pairs.iter().map(|&(a, b)| calculate_pair(lines, a, b)).collect()
}

fn find_parallel(
    lines: &[Vec<char>],
    pairs: &[(usize, usize)],
    requested: usize,
) -> Result<(Vec<PairResult>, usize), String> {
    let workers = requested.min(pairs.len());
    if workers == 0 {
        return Ok((Vec::new(), 0));
    }
    let results = thread::scope(|scope| -> Result<Vec<PairResult>, String> {
        let mut handles = Vec::new();
        for worker in 0..workers {
            let handle = thread::Builder::new()
                .name(format!("prefix-{worker}"))
                .spawn_scoped(scope, move || {
                    // Every worker owns its local output vector and only borrows input.
                    pairs.iter().skip(worker).step_by(workers)
                        .map(|&(a, b)| calculate_pair(lines, a, b))
                        .collect::<Vec<_>>()
                })
                .map_err(|e| format!("Cannot start worker: {e}"))?;
            handles.push(handle);
        }
        let mut output = Vec::with_capacity(pairs.len());
        let mut failed = false;
        for handle in handles {
            match handle.join() {
                Ok(local) => output.extend(local),
                Err(_) => failed = true,
            }
        }
        if failed {
            return Err("A worker thread failed.".to_owned());
        }
        output.sort_unstable_by_key(|point| (point.first, point.second));
        Ok(output)
    })?;
    Ok((results, workers))
}

fn run() -> Result<bool, String> {
    let args: Vec<String> = env::args().collect();
    if args.len() == 2 && args[1] == "--help" {
        println!("Usage: prefixes.exe <strings.txt> <threads>");
        println!("UTF-8 file: one string per line. Thread count must be positive.");
        return Ok(true);
    }
    if args.len() != 3 {
        return Err("Usage: prefixes.exe <strings.txt> <threads>".to_owned());
    }
    let requested: usize = args[2].parse().map_err(|_| "Thread count must be a positive integer.")?;
    if requested == 0 {
        return Err("Thread count must be positive.".to_owned());
    }
    let lines = read_lines(&args[1])?;
    let pairs = make_pairs(lines.len())?;

    let started = Instant::now();
    let sequential = find_sequential(&lines, &pairs);
    let sequential_ms = started.elapsed().as_secs_f64() * 1000.0;
    let started = Instant::now();
    let (parallel, workers) = find_parallel(&lines, &pairs, requested)?;
    let parallel_ms = started.elapsed().as_secs_f64() * 1000.0;
    let matches = sequential == parallel;

    println!("Lines: {}", lines.len());
    println!("Pairs: {}", pairs.len());
    println!("Threads requested: {requested}; workers used: {workers}");
    if parallel.is_empty() {
        println!("No pairs.");
    } else {
        println!("first\tsecond\tprefix_length");
        for pair in parallel {
            println!("{}\t{}\t{}", pair.first, pair.second, pair.prefix_length);
        }
    }
    println!("Sequential time (ms): {sequential_ms:.3}");
    println!("Parallel time (ms): {parallel_ms:.3}");
    println!("Comparison: {}", if matches { "PASS" } else { "FAIL" });
    Ok(matches)
}

fn main() -> ExitCode {
    match run() {
        Ok(true) => ExitCode::SUCCESS,
        Ok(false) => ExitCode::from(1),
        Err(error) => {
            eprintln!("Error: {error}");
            ExitCode::from(2)
        }
    }
}
