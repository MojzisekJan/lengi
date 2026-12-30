## What only the C compiler knows: the layout of a struct that a C header declares, and the value of its constants. All
## questions of a program go into one C file with an array for each header. It is compiled, but not run, and the numbers
## are read from the object file, behind a mark. A question that does not compile gets the message of the C compiler as
## its answer.

import std / [tables, strutils, os, files, dirs, paths, syncio]
import platform, cachefiles

type
  Question* = object
    name*: string            ## of the struct or constant in C
    header*: string          ## as in the pragma: `<time.h>`, `foo.h` or lines that begin with `#`
    text*: string            ## C constants with a comma between them, on one line
    count*: int              ## how many they are

  Answer* = object
    values*: seq[int64]
    problem*: string         ## why there are no values, or ""

  Answers* = Table[string, Answer]   ## by `key`

const
  Marks = [0x6c61796f75742031'u64, 0x9e3779b97f4a7c15'u64]
  NotFound = 127             ## exit code of the shell

proc hostGetpid(): int32 {.importc: "getpid", header: "<unistd.h>".}

proc unescaped*(s: string): string =
  ## Of a NIF string, where `\3A` is a colon. A backslash without two digits stays, so that no other name comes out.
  const Digits = "0123456789ABCDEF"
  result = ""
  var i = 0
  while i < s.len:
    if s[i] == '\\' and i + 2 < s.len and Digits.find(s[i + 1]) >= 0 and Digits.find(s[i + 2]) >= 0:
      result.add char(Digits.find(s[i + 1]) * 16 + Digits.find(s[i + 2]))
      i += 3
    else:
      result.add s[i]
      inc i

proc quotedParts*(s: string): seq[string] =
  ## The NIF strings in a piece of a build file.
  result = @[]
  var isInside = false
  for part in s.split('"'):
    if isInside: result.add unescaped(part)
    isInside = not isInside

proc buildFile*(dir: string): string =
  ## The text of the build file next to the folder, or "".
  let file = dir.strip(leading = false, chars = {'/'}) & ".final.build.nif"
  result = if not fileExists(path(file)): "" else: (try: readFile(file) except: "")

proc compilerCommand*(dir: string): string =
  ## The call of the C compiler in the build file next to the folder, with the include paths of the program.
  result = ""
  for command in buildFile(dir).split("(cmd "):
    if command.startsWith(":cc "):
      for part in quotedParts(command.substr(0, command.find("(args)"))): result.add quoteShell(part) & " "
  if result.len == 0: result = "cc -c "

proc includeLine*(header: string): string =
  if header.startsWith("#"): header
  elif header.startsWith("<"): "#include " & header
  else: "#include \"" & header & "\""

proc numberAt(line, prefix: string): int =
  ## N in `prefixN: ...`, else 0.
  result = 0
  if line.startsWith(prefix):
    for i in prefix.len ..< line.len:
      if line[i] notin {'0'..'9'}: break
      result = result * 10 + ord(line[i]) - ord('0')

type
  Query = object
    source: string
    headers: seq[string]
    headerOf: seq[int]       ## the index of the header of a question, -1 if the question is left out
    lineOf: seq[int]         ## of a question
    includeOf: seq[int]      ## the line of the include of a header

  Diagnostic = object
    line: int                ## of the query
    text: string

proc key*(q: Question): string = q.header & "\n" & q.text

proc answerTo*(answers: Answers; q: Question): Answer =
  answers.getOrDefault(q.key, Answer(values: @[], problem: ""))

proc choose(questions: seq[Question]; answers: Answers): Query =
  ## The open questions. When two headers declare the same name, the questions about the second header wait for the
  ## next query, because the name has one meaning in a C file.
  result = Query(source: "", headers: @[], headerOf: @[], lineOf: @[], includeOf: @[])
  var ownerOf = initTable[string, string]()
  var waiting = initTable[string, bool]()
  for q in questions:
    if not answers.hasKey(q.key):
      if ownerOf.hasKey(q.name) and ownerOf.getOrDefault(q.name) != q.header: waiting[q.header] = true
      else: ownerOf[q.name] = q.header
  for q in questions:
    var header = -1
    if not answers.hasKey(q.key):
      header = result.headers.find(q.header)
      # the first header never waits, so every query has a question
      if header < 0 and (result.headers.len == 0 or not waiting.hasKey(q.header)):
        header = result.headers.len
        result.headers.add q.header
    result.headerOf.add header
    result.lineOf.add 0

proc newQuery(questions: seq[Question]; answers: Answers): Query =
  ## Every header is followed by its questions, before the next header can define a macro again.
  result = choose(questions, answers)
  result.source = "#define _GNU_SOURCE\n"
  var line = 2
  for h in 0 ..< result.headers.len:
    let include1 = includeLine(result.headers[h])
    result.includeOf.add line
    result.source.add include1 & "\nconst unsigned long long lengi_answers" & $h & "[] = {" & $Marks[0] & "ull, " &
      $Marks[1] & "ull, " & $h & ",\n"
    line += 2 + include1.count('\n')
    for i in 0 ..< questions.len:
      if result.headerOf[i] == h:
        result.source.add questions[i].text & ",\n"
        result.lineOf[i] = line
        inc line
    result.source.add "0};\n"
    inc line

proc addBytes(s: var string; x: uint64) =
  for i in 0 .. 7: s.add char((x shr uint64(8 * i)) and 0xff'u64)

proc readAnswers(objectFile: string; questions: seq[Question]; q: Query; answers: var Answers): bool =
  let bytes = try: readFile(objectFile) except: ""
  for h in 0 ..< q.headers.len:
    var mark = ""
    for m in Marks: mark.addBytes m
    mark.addBytes uint64(h)
    var at = bytes.find(mark)
    if at < 0: return false
    at += mark.len
    for i in 0 ..< questions.len:
      if q.headerOf[i] == h:
        var a = Answer(values: @[], problem: "")
        for _ in 1 .. questions[i].count:
          if at + 8 > bytes.len: return false
          var v = 0'u64
          for k in 0 .. 7: v = v or (uint64(ord(bytes[at + k])) shl uint64(8 * k))
          a.values.add cast[int64](v)
          at += 8
        answers[questions[i].key] = a
  result = true

proc diagnostics(log, source: string): seq[Diagnostic] =
  ## The errors in the output of gcc or clang with their lines in `source`, 0 if there is none. An error in a header
  ## has its line above it, in `In file included from`. One in a macro of a header has it below, in the note
  ## `in expansion of macro`, so the last include and the last text are kept.
  result = @[]
  var included = 0
  var text = ""
  for line in splitLines(log):
    let own = numberAt(line, source & ":")
    let outer = max(numberAt(line, "In file included from " & source & ":"),
                    numberAt(line.strip, "from " & source & ":"))    # below a header that includes another one
    if outer > 0: included = outer
    let e = line.find("error: ")
    if e >= 0:
      text = line.substr(e + len("error: "))
      result.add Diagnostic(line: if own > 0: own else: included, text: text)
    elif own > 0 and text.len > 0 and line.contains("in expansion of macro"):
      result.add Diagnostic(line: own, text: text)

proc blame(errors: seq[Diagnostic]; questions: seq[Question]; q: Query; answers: var Answers) =
  ## Gives the first message to every question that caused one. An error of a header belongs to all of its questions.
  for e in errors:
    for i in 0 ..< questions.len:
      let h = q.headerOf[i]
      if h >= 0 and e.line > 0 and (q.lineOf[i] == e.line or q.includeOf[h] == e.line):
        if not answers.hasKey(questions[i].key): answers[questions[i].key] = Answer(values: @[], problem: e.text)

proc refuse(answers: var Answers; questions: seq[Question]; q: Query; problem: string) =
  ## Every question of a query that has no answer yet gets the problem.
  for i in 0 ..< questions.len:
    if q.headerOf[i] >= 0 and not answers.hasKey(questions[i].key):
      answers[questions[i].key] = Answer(values: @[], problem: problem)

const Endings = [".c", ".o", ".log"]

proc removeFiles*(name: string) =
  for ending in Endings: discard tryRemoveFile(path(name & ending))
  if name.endsWith("/headers"): discard tryRemoveFinalDir(path(name.substr(0, name.len - len("/headers") - 1)))

proc writableName*(dir: string): string =
  ## For files that `removeFiles` deletes, their names have one of `Endings`. The folder of the program is read-only in
  ## a sandbox. In a folder for all users the files are in one of their own, where nobody else can put a link.
  result = dir & "/headers-" & $hostGetpid()
  removeFiles result           # links with these names
  if not createNew(result & ".c"):
    result = getEnv("TMPDIR", "/tmp") & "/lengi-XXXXXX"
    discard hostMakeFolder(cast[pointer](result.toCString))   # without a folder no file can be written, and that is reported
    result.add "/headers"

proc ask*(questions: seq[Question]; dir: string): Answers =
  ## `dir` is the folder with the Leng files. No question may be there twice.
  result = initTable[string, Answer]()
  let name = writableName(dir)
  let source = name & ".c"
  let command = compilerCommand(dir)
  while result.len < questions.len:
    let known = result.len
    let q = newQuery(questions, result)
    try: writeFile source, q.source
    except:
      refuse result, questions, q, "cannot write " & source
      continue
    let code = execShellCmd("LC_ALL=C " & command & "-w -fno-lto -o " & quoteShell(name & ".o") & " " &
                            quoteShell(source) & " > " & quoteShell(name & ".log") & " 2>&1")
    if code == 0:
      if not readAnswers(name & ".o", questions, q, result):
        refuse result, questions, q, "the object file has no answer"
    elif code == NotFound:
      refuse result, questions, q, "cannot run " & command.substr(0, command.find(' ') - 1)
    else:
      let log = try: readFile(name & ".log") except: ""
      let errors = diagnostics(log, source)
      blame errors, questions, q, result
      if result.len == known:
        refuse result, questions, q, (if errors.len > 0: errors[0].text else: "exit code " & $code)
  removeFiles name
