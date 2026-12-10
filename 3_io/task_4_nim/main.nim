import std/[os, strutils, tables, algorithm, unicode]

proc readUtf8(path: string): string =
  result = readFile(path)
  if validateUtf8(result) != -1:
    raise newException(ValueError, "File must contain valid UTF-8.")
  if result.startsWith("\xEF\xBB\xBF"):
    result = result[3 .. ^1]

proc textLines(text: string): seq[string] =
  if text.len == 0: return @[]
  result = text.splitLines()
  if text.endsWith("\n") or text.endsWith("\r"):
    result.setLen(result.len - 1)

proc natural(token: string): int =
  if token.len == 0: raise newException(ValueError, "Expected a positive integer.")
  for ch in token:
    if ch notin {'0'..'9'}: raise newException(ValueError, "Expected a positive integer.")
  result = parseInt(token)
  if result <= 0: raise newException(ValueError, "Expected a positive integer.")

proc validName(name: string): bool =
  if name.len == 0: return false
  for ch in name:
    if ch notin {'a'..'z', 'A'..'Z', '0'..'9', '_'}: return false
  true

proc loadMarks(path: string, lineCount: int): Table[string, int] =
  result = initTable[string, int]()
  if not fileExists(path):
    if dirExists(path) or symlinkExists(path):
      raise newException(ValueError, "Bookmark path is not a regular file.")
    return
  for line in textLines(readUtf8(path)):
    let fields = line.split('\t')
    if fields.len != 2 or not validName(fields[0]):
      raise newException(ValueError, "Invalid bookmark record.")
    let position = natural(fields[1])
    if position > lineCount or result.hasKey(fields[0]):
      raise newException(ValueError, "Duplicate bookmark or line outside the text.")
    result[fields[0]] = position

proc saveMarks(path: string, marks: Table[string, int]) =
  var names: seq[string] = @[]
  for name in marks.keys: names.add(name)
  names.sort()
  var data = ""
  for name in names: data.add(name & "\t" & $marks[name] & "\n")
  let temporary = path & ".tmp"
  if fileExists(temporary) or dirExists(temporary) or symlinkExists(temporary):
    raise newException(ValueError, "Temporary bookmark file already exists.")
  try:
    writeFile(temporary, data)
    moveFile(temporary, path)
  finally:
    if fileExists(temporary): removeFile(temporary)

proc showPage(lines: seq[string], current, pageSize: int) =
  if lines.len == 0:
    echo "Empty file."
    return
  let last = current + min(pageSize, lines.len - current + 1) - 1
  echo "Lines ", current, "-", last, " / ", lines.len
  for i in current .. last: echo i, ": ", lines[i - 1]

proc browse(lines: seq[string], marksPath: string, pageSize: int,
            marks: var Table[string, int]) =
  var current = 1
  showPage(lines, current, pageSize)
  echo "Commands: next, prev, goto N, mark name, jump name, marks, quit"
  var command: string
  while true:
    stdout.write("> ")
    stdout.flushFile()
    if not stdin.readLine(command): break
    let args = strutils.splitWhitespace(command)
    try:
      if args.len == 1 and args[0] == "quit": break
      elif args.len == 1 and args[0] == "marks":
        var names: seq[string] = @[]
        for name in marks.keys: names.add(name)
        names.sort()
        if names.len == 0: echo "No bookmarks."
        for name in names: echo name, " -> ", marks[name]
      elif args.len == 2 and args[0] == "mark":
        if not validName(args[1]) or lines.len == 0:
          raise newException(ValueError, "Invalid bookmark name or empty text.")
        var updated = initTable[string, int]()
        for name, position in marks: updated[name] = position
        updated[args[1]] = current
        saveMarks(marksPath, updated)
        marks = updated
        echo "Bookmark saved: ", args[1], " -> ", current
      else:
        var target = current
        if args.len == 1 and args[0] == "next":
          if lines.len == 0 or pageSize > lines.len - current:
            raise newException(ValueError, "Already at the last page.")
          target = current + pageSize
        elif args.len == 1 and args[0] == "prev":
          if current == 1: raise newException(ValueError, "Already at the first page.")
          target = max(1, current - min(current - 1, pageSize))
        elif args.len == 2 and args[0] == "goto": target = natural(args[1])
        elif args.len == 2 and args[0] == "jump":
          if not marks.hasKey(args[1]): raise newException(ValueError, "Unknown bookmark.")
          target = marks[args[1]]
        else: raise newException(ValueError, "Unknown command or wrong arguments.")
        if target < 1 or target > lines.len:
          raise newException(ValueError, "Line is outside the text.")
        current = target
        showPage(lines, current, pageSize)
    except CatchableError as error:
      echo "Error: ", error.msg

proc main() =
  let args = commandLineParams()
  if args == @["--help"]:
    echo "Usage: pager.exe <text.txt> <bookmarks.tsv> <page_size>"
    return
  if args.len != 3:
    raise newException(ValueError, "Usage: pager.exe <text.txt> <bookmarks.tsv> <page_size>")
  if normalizedPath(absolutePath(args[0])).toLowerAscii == normalizedPath(absolutePath(args[1])).toLowerAscii:
    raise newException(ValueError, "Text and bookmark paths must differ.")
  if fileExists(args[1]) and sameFile(args[0], args[1]):
    raise newException(ValueError, "Bookmarks must not replace the text.")
  if symlinkExists(args[1]):
    raise newException(ValueError, "Bookmark file must not be a symbolic link.")
  let pageSize = natural(args[2])
  let lines = textLines(readUtf8(args[0]))
  var marks = loadMarks(args[1], lines.len)
  browse(lines, args[1], pageSize, marks)

try:
  main()
except CatchableError as error:
  stderr.writeLine("Error: " & error.msg)
  quit(2)
