function input_error(line, message)
    error("Line $line: $message")
end

function read_events(path)
    text = read(path, String)
    isvalid(text) || input_error(1, "input must be valid UTF-8")
    text = chopprefix(text, "\ufeff")
    events = NamedTuple{(:start, :text, :line, :order), Tuple{BigInt, String, Int, Int}}[]
    for (number, raw) in enumerate(split(replace(text, "\r\n" => "\n"), '\n'; keepempty=true))
        isempty(strip(raw)) && continue
        occursin('\r', raw) && input_error(number, "use LF or CRLF line endings")
        rest = String(lstrip(raw))
        match(r"^\[(ar|ti|al|by):[^\]]*\]\s*$", rest) !== nothing && continue
        times = BigInt[]
        while startswith(rest, "[")
            tag = match(r"^\[([0-9]{2,}):([0-9]{2})\.([0-9]{2,3})\]", rest)
            tag === nothing && input_error(number, "invalid timestamp or unsupported tag")
            minutes = parse(BigInt, tag.captures[1])
            seconds = parse(Int, tag.captures[2])
            seconds < 60 || input_error(number, "seconds must be from 00 to 59")
            fraction = tag.captures[3]
            milliseconds = parse(Int, fraction) * (length(fraction) == 2 ? 10 : 1)
            push!(times, minutes * 60000 + seconds * 1000 + milliseconds)
            rest = rest[ncodeunits(tag.match)+1:end]
        end
        isempty(times) && input_error(number, "a timed line must start with a timestamp")
        isempty(strip(rest)) && input_error(number, "timed text must not be empty")
        occursin(r"\[[^\]]*\]|<[^>]*>", rest) && input_error(number, "inline tags and markup are unsupported")
        for start in times
            push!(events, (start=start, text=rest, line=number, order=length(events)+1))
        end
    end
    isempty(events) && input_error(1, "no timed lines found")
    sort!(events; by=event -> (event.start, event.order))
    events
end

function timestamp(milliseconds)
    hours, rest = divrem(milliseconds, 3600000)
    minutes, rest = divrem(rest, 60000)
    seconds, fraction = divrem(rest, 1000)
    lpad(string(hours), 2, '0') * ":" * lpad(string(minutes), 2, '0') * ":" *
        lpad(string(seconds), 2, '0') * "," * lpad(string(fraction), 3, '0')
end

function build_srt(events, duration)
    duration > events[end].start || input_error(events[end].line, "duration must exceed the last timestamp")
    output = IOBuffer()
    index, block = 1, 0
    while index <= length(events)
        first = index
        start = events[index].start
        while index <= length(events) && events[index].start == start
            index += 1
        end
        finish = index <= length(events) ? events[index].start : duration
        block += 1
        println(output, block)
        println(output, timestamp(start), " --> ", timestamp(finish))
        for event in events[first:index-1]
            println(output, event.text)
        end
        println(output)
    end
    String(take!(output)), block
end

function save_new(path, text)
    ispath(path) && error("output already exists; choose a new file name")
    parent = dirname(abspath(path))
    isdir(parent) || error("output directory does not exist")
    temporary, stream = mktemp(parent)
    try
        write(stream, text)
        close(stream)
        mv(temporary, path; force=false)
    finally
        isopen(stream) && close(stream)
        ispath(temporary) && rm(temporary)
    end
end

function main(args)
    if args == ["--help"]
        println("Usage: julia main.jl <input.lrc> <output.srt> <duration_ms>")
        return
    end
    length(args) == 3 || error("use --help for arguments")
    occursin(r"^[0-9]+$", args[3]) || error("duration must be a positive integer in milliseconds")
    duration = parse(BigInt, args[3])
    duration > 0 || error("duration must be positive")
    events = read_events(args[1])
    result, blocks = build_srt(events, duration)
    save_new(args[2], result)
    println("Saved: ", args[2], "; blocks: ", blocks)
end

try
    main(ARGS)
catch exception
    println(stderr, "Error: ", sprint(showerror, exception))
    exit(2)
end
