open System
open System.IO
open System.Net
open System.Net.Sockets
open System.Text
open System.Globalization
open System.Threading.Tasks

exception RequestError of string

let parsePort (text: string) =
    match Int32.TryParse(text, NumberStyles.None, CultureInfo.InvariantCulture) with
    | true, port when port >= 1 && port <= 65535 -> port
    | _ -> invalidArg "port" "Port must be from 1 to 65535"

let parseRequest (tokens: string array) =
    let mutable index = 1
    let readInt low high =
        if index >= tokens.Length then raise (RequestError "FORMAT")
        let token = tokens[index]
        index <- index + 1
        match Int32.TryParse(token, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture) with
        | true, value when value >= low && value <= high -> value
        | true, _ -> raise (RequestError "RANGE")
        | _ -> raise (RequestError "FORMAT")
    let first = readInt 0 1440
    let last = readInt 0 1440
    if first >= last then raise (RequestError "RANGE")
    let minimum = readInt 1 Int32.MaxValue
    let readSchedule () =
        let count = readInt 0 Int32.MaxValue
        if count > (tokens.Length - index) / 2 then raise (RequestError "FORMAT")
        [ for _ in 1 .. count do
            let start = readInt first last
            let finish = readInt first last
            if start >= finish then raise (RequestError "RANGE")
            yield start, finish ]
    let a = readSchedule ()
    let b = readSchedule ()
    if index <> tokens.Length then raise (RequestError "FORMAT")
    first, last, minimum, a @ b

let mergeIntervals intervals =
    intervals
    |> List.sortBy (fun (start, finish) -> start, finish)
    |> List.fold (fun merged (start, finish) ->
        match merged with
        | (previousStart, previousEnd) :: rest when start <= previousEnd ->
            (previousStart, max previousEnd finish) :: rest
        | _ -> (start, finish) :: merged) []
    |> List.rev

let freeIntervals first last minimum intervals =
    let merged = mergeIntervals intervals
    let mutable cursor = first
    let result = ResizeArray<int * int>()
    for start, finish in merged do
        if start - cursor >= minimum then result.Add(cursor, start)
        cursor <- finish
    if last - cursor >= minimum then result.Add(cursor, last)
    result |> Seq.toList

let response (line: string) =
    let tokens = line.Split([|' '; '\t'; '\r'; '\n'|], StringSplitOptions.RemoveEmptyEntries)
    try
        match tokens with
        | [|"QUIT"|] -> "BYE", true
        | [||] -> "ERR COMMAND", false
        | _ when tokens[0] = "FREE" ->
            let first, last, minimum, intervals = parseRequest tokens
            let available = freeIntervals first last minimum intervals
            let fields = [ yield "OK"; yield string available.Length
                           for start, finish in available do
                               yield string start
                               yield string finish ]
            String.concat " " fields, false
        | _ when tokens[0] = "QUIT" -> "ERR FORMAT", false
        | _ -> "ERR COMMAND", false
    with RequestError code -> "ERR " + code, false

// Bounded UTF-8 line framing. The rest of a long line is never treated as a command.
let readLine (stream: Stream) =
    use buffer = new MemoryStream()
    let mutable finished = false
    let mutable eof = false
    while not finished do
        let value = stream.ReadByte()
        if value = -1 then
            if buffer.Length <> 0L then raise (IOException "Incomplete request line")
            eof <- true
            finished <- true
        elif value = 10 then finished <- true
        elif buffer.Length >= 16384L then raise (IOException "Request line too long")
        else buffer.WriteByte(byte value)
    if eof then None
    else Some(UTF8Encoding(false, true).GetString(buffer.ToArray()).TrimEnd('\r'))

let sendLine (stream: Stream) (line: string) =
    let bytes = Encoding.UTF8.GetBytes(line + "\n")
    stream.Write(bytes, 0, bytes.Length)
    stream.Flush()

let handleClient (connection: TcpClient) =
    use owned = connection
    owned.SendTimeout <- 5000
    try
        use stream = owned.GetStream()
        let mutable connected = true
        while connected do
            match readLine stream with
            | None -> connected <- false
            | Some line ->
                let reply, quit = response line
                sendLine stream reply
                if quit then connected <- false
    with
    | :? IOException -> ()
    | :? SocketException -> ()
    | :? DecoderFallbackException -> ()

let server port =
    use listener = new TcpListener(IPAddress.Loopback, port)
    listener.Start()
    printfn "Schedule server: 127.0.0.1:%d" port
    while true do
        let connection = listener.AcceptTcpClient()
        Task.Run(fun () -> handleClient connection) |> ignore

let client (host: string) (port: int) =
    use socket = new TcpClient()
    let pending = socket.ConnectAsync(host, port)
    if not (pending.Wait(5000)) then raise (IOException "Connection timed out")
    socket.ReceiveTimeout <- 10000
    use stream = socket.GetStream()
    printfn "Connected. Commands: FREE day_start day_end min_duration count_a ... count_b ..., QUIT"
    let mutable connected = true
    while connected do
        printf "> "
        let line = Console.ReadLine()
        if isNull line then connected <- false
        else
            sendLine stream line
            match readLine stream with
            | None -> printfn "Server disconnected."; connected <- false
            | Some reply -> printfn "%s" reply; if reply = "BYE" then connected <- false

let main args =
    match args with
    | [|"server"; port|] -> server (parsePort port)
    | [|"client"; host; port|] -> client host (parsePort port)
    | [|"--help"|] -> printfn "Usage: dotnet fsi schedule.fsx server <port>\n       dotnet fsi schedule.fsx client <host> <port>"
    | _ -> invalidArg "arguments" "Use --help for arguments"

try
    main fsi.CommandLineArgs[1..]
with error ->
    eprintfn "Error: %s" error.Message
    exit 2
