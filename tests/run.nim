## Runs the test programs with lengi and compares with the expected result. Start it in the root folder of the project:
##
##   nimony c -r tests/run.nim [options]
##
## bad       The first line is `# expect: <error kind> <line>`, and lengi must stop with this error. The line is that of
##           the first position in the program itself, so an error inside the standard library counts for its caller.
##           `# expect: <error kind> <line> <file>` names another file, a C file of the program in the folder `c`.
## leng      Folders with hand-written Leng, for what the compiler does not produce. The folder has the name of the
##           error kind, `expect.txt` holds the source file and the line.
## good      No report, stdout and exit code are those of the compiled program. A file NAME.input is the input of both.
## compiler  The same for the programs of the compiler's own tests that `compiler-tests.txt` names.
##
## The first two lines of a program in good and bad may also be `# lengi: <options>`, `# compile: <options>` or
## `# system: <linux or macosx>`, which leaves the program out on all other systems, or `# allocator: default`, else a
## program is compiled with mimalloc.
## The variable NIMONY_DIR is the folder of the compiler, default `compiler`. Compiled programs are kept in
## LENGI_TEST_CACHE, default `nimcache/tests`, until the program or the compiler changes.
## Exit code 0 when everything passed, 1 otherwise, 2 for a usage error.

import std / [syncio, os, dirs, paths, envvars, cmdline, strutils, parseutils, tables, algorithm, sha1, monotimes]
from std / posix / posix import flock, LOCK_EX, fork, waitpid, kill, setpgid

const
  Usage = """tests/run [options]
  --list GROUP         only good, bad, leng or compiler
  --only PATTERN       programs whose name matches the pattern or contains it
  --lengi FILE         default bin/lengi
  --timeout N          seconds for one run, default 60
  --compile-timeout N  seconds for one compile, default 300
  --memory N           address space of lengi in MB, default 4096, 0 is no limit.
                       macOS has no such limit
  --native             only compile and check the binaries, without lengi"""
  Groups = ["good", "bad", "leng", "compiler"]
  HashLen = 16
  Lengi = (error: 101, leak: 102, unsupported: 103)   ## exit codes

type
  Kind = enum
    Pass = "pass", WrongReport = "wrong report", MissedError = "missed error", WrongOutput = "wrong output",
    Unsupported = "unsupported", Timeout = "timeout", Crash = "crash", CompileError = "compile error"

  Outcome = object
    kind: Kind
    detail: string

  Program = object
    group, name, path: string
    compileArgs, lengiArgs: string   ## quoted for the shell
    error: string                    ## the expected kind, "" for a program that must run without a report
    line: int
    file: string                     ## the name of the file with the line
    skipped: bool
    defaultHeap: bool                ## compiled with the default allocator, the others with mimalloc

  Run = object
    output, err: string
    code, signal: int
    timeout: bool

  Runner = object
    lengi, compiler, cache, work: string
    compilerKey: string
    timeout, compileTimeout: float
    memory: int
    native: bool

proc system(command: cstring): cint {.importc: "system", header: "<stdlib.h>".}
  ## Tells a signal from an exit code above 128, `execShellCmd` does not.
proc getpid(): cint {.importc: "getpid", header: "<unistd.h>".}

proc execv(path: cstring; argv: pointer): cint {.importc: "execv", header: "<unistd.h>".}

when defined(macosx):
  const
    Listing = "-exec stat -L -f '%N %z %Fm' {} +"
    System = "macosx"
    Sha256 = "shasum -a 256"
else:
  const
    Listing = "-printf '%P %s %T@\\n'"
    System = "linux"
    Sha256 = "sha256sum"

proc shell(command: string): int =
  var command = command
  result = int(system(command.toCString))

proc stop(message: string) {.raises.} =
  stderr.write "tests/run: " & message & "\n"
  raise Failure

proc must(command: string) {.raises.} =
  if shell(command) != 0: stop "failed: " & command

proc quotedWords(s: string): string =
  result = ""
  for word in s.splitWhitespace: result.add " " & quoteShell(word)

proc watch(seconds: float; command: string): int =
  ## What `timeout -s KILL` does, which macOS does not have. The result is the exit code.
  const
    NoHang = cint(1)
    Kill = cint(9)
  let child = fork()
  if child == 0:
    discard setpgid(0, 0)
    var sh = "/bin/sh"
    var option = "-c"
    var line = "exec " & command
    var args: array[4, nil cstring] = [sh.toCString, option.toCString, line.toCString, nil]
    discard execv(sh.toCString, cast[pointer](addr args[0]))
    quit 127
  let start = getMonoTime()
  var status = cint(0)
  while waitpid(child, status, NoHang) == 0:
    if float(ticks(getMonoTime()) - ticks(start)) / 1e9 >= seconds:
      discard kill(-child, Kill)
      discard kill(getpid(), Kill)
    sleep 5
  let signal = status and 127
  if signal != 0: discard kill(getpid(), signal)
  result = int((status shr 8) and 255)

proc limited(seconds: float; command: string): string =
  ## The command with a time limit. It is quoted already.
  when defined(macosx):
    quoteShell(getAppFilename()) & " --watch " & $seconds & " " & quoteShell(command)
  else: "timeout -s KILL " & $seconds & " " & command

proc execute(r: Runner; command, folder: string; seconds: float; memory = 0; input = "/dev/null"): Run {.raises.} =
  ## The command has to be quoted. The time limit ends the whole process group.
  ## A signal that ends the program ends the shell too.
  let output = r.work & "/out"
  let err = r.work & "/err"
  var line = "cd " & quoteShell(folder) & " && ulimit -c 0 && ulimit -f 2097152 && "   # 1 GB of output
  if memory > 0 and not defined(macosx): line.add "ulimit -v " & $(memory * 1024) & " && "
  line.add "exec nice -n 19 " & limited(seconds, command) & " <" & quoteShell(input) & " >" &
           quoteShell(output) & " 2>" & quoteShell(err)
  let start = getMonoTime()
  let status = shell(line)
  let elapsed = float(ticks(getMonoTime()) - ticks(start)) / 1e9
  result = Run(output: readFile(output), err: readFile(err), code: (status shr 8) and 255, signal: status and 127,
               timeout: false)
  result.timeout = result.signal == 9 and elapsed >= seconds

proc lastLines(text: string; count = 3): string =
  var lines: seq[string] = @[]
  var errors: seq[string] = @[]
  for line in text.splitLines:
    let s = line.strip()
    if s.len > 0: lines.add s
    if s.contains("Error") or s.contains("error:"): errors.add s
  if errors.len > 0: lines = errors
  result = ""
  for i in max(0, lines.len - count) ..< lines.len:
    if result.len > 0: result.add " | "
    result.add lines[i]
  if result.len == 0: result = "no message"
  elif result.len > 400: result.setLen 400

proc findReport(err: string; kind, detail: var string): bool =
  ## The first line `lengi: error: KIND: DETAIL`.
  const Start = "lengi: error: "
  for line in err.split('\n'):
    if not line.startsWith(Start): continue
    var i = Start.len
    while i < line.len and line[i] in {'a'..'z', '-'}: inc i
    if i == Start.len: continue
    let rest = line.substr(i)
    if rest.len == 0 or rest.startsWith(": "):
      kind = line.substr(Start.len, i - 1)
      detail = rest.substr(2)
      return true
  result = false

proc parsePosition(line: string; file: var string; number: var int): bool =
  ## `  called from FILE(LINE, COL)`. Source lines have a number or a bar in front and do not match.
  result = false
  let open = line.find('(')
  if open < 0 or not line.startsWith(" "): return
  let digits = parseInt(line, number, open + 1)
  if digits == 0 or not line.substr(open + 1 + digits).startsWith(","): return
  let start = line.rfind(' ', 0, open)
  if start < 0: return
  let words = line.substr(0, start).strip()
  for c in words:
    if c notin {'a'..'z', '0'..'9', ' '}: return
  file = line.substr(start + 1, open - 1)
  result = words.len > 0 and words != "freed at" and file.len > 0

proc firstPosition(err, wanted: string; file: var string): int =
  ## The line number of the first position, in the file `wanted` unless that is "". 0 if there is none.
  result = 0
  for line in err.split('\n'):
    if parsePosition(line, file, result) and (wanted.len == 0 or extractFilename(file) == wanted): return
  result = 0

proc shorten(lines: seq[string]; i: int): string =
  if i >= lines.len: "the end"
  elif lines[i].len > 80: escape(lines[i].substr(0, 76) & "...")
  else: escape(lines[i])

proc firstDifference(want, got: string): string =
  let a = want.split('\n')
  let b = got.split('\n')
  var i = 0
  while i < a.len and i < b.len and a[i] == b[i]: inc i
  result = "stdout line " & $(i + 1) & ": expected " & shorten(a, i) & ", got " & shorten(b, i)

proc readHeader(p: var Program) {.raises.} =
  let lines = readFile(p.path).split('\n')
  if p.group == "bad":
    let words = lines[0].splitWhitespace()
    if words.len < 4 or words.len > 5 or words[0] != "#" or words[1] != "expect:":
      stop p.path & ": the first line must be `# expect: <error kind> <line>`"
    p.error = words[2]
    p.line = strutils.parseInt(words[3])
    if words.len == 5: p.file = words[4]
  for i in 0 ..< min(lines.len, 2):
    if lines[i].startsWith("# lengi:"): p.lengiArgs = quotedWords(lines[i].substr("# lengi:".len))
    if lines[i].startsWith("# system:"): p.skipped = lines[i].substr("# system:".len).strip() != System
    if lines[i] == "# allocator: default": p.defaultHeap = true
    if lines[i].startsWith("# compile:"): p.compileArgs = quotedWords(lines[i].substr("# compile:".len))

proc newProgram(group, name, path: string): Program =
  Program(group: group, name: name, path: path, compileArgs: "", lengiArgs: "", error: "", line: 0,
          file: extractFilename(path), skipped: false, defaultHeap: false)

proc entries(folder: string): seq[string] {.raises.} =
  result = @[]
  for _, p in walkDir(path(folder), relative = true, checkDir = true): result.add $p
  sort result

proc ownPrograms(group: string; dest: var seq[Program]) {.raises.} =
  for file in entries("tests/" & group):
    if not file.endsWith(".nim"): continue
    var p = newProgram(group, file.substr(0, file.len - 5), "tests/" & group & "/" & file)
    readHeader p
    if not p.skipped: dest.add p

proc lengPrograms(dest: var seq[Program]) {.raises.} =
  for kind in entries("tests/leng"):
    let folder = "tests/leng/" & kind
    let words = readFile(folder & "/expect.txt").splitWhitespace()
    var p = newProgram("leng", kind, folder & "/" & words[0])
    p.error = kind
    p.line = strutils.parseInt(words[1])
    dest.add p

proc listing(r: Runner; folder: string): string {.raises.} =
  ## Size and time of all files.
  let list = r.work & "/list"
  must "cd " & quoteShell(folder) & " && find -L . -type f " & Listing & " | LC_ALL=C sort >" & quoteShell(list)
  result = readFile(list)

proc copyFolder(r: Runner; source, dest: string) {.raises.} =
  if dirExists(path(dest)) and listing(r, source) == listing(r, dest): return
  must "rm -rf " & quoteShell(dest) & " && mkdir -p " & quoteShell(dest) & " && cp -rp " & quoteShell(source) & "/. " &
       quoteShell(dest)

proc compilerPrograms(r: Runner; dest: var seq[Program]) {.raises.} =
  ## Works on a copy, so that nothing is ever written next to the originals.
  let copy = r.cache & "/nimony-tests"
  var last = ""
  for line in readFile("tests/compiler-tests.txt").split('\n'):
    let name = line.split('#')[0].strip()
    if name.len == 0: continue
    let folder = splitPath(name).head
    if folder != last: copyFolder r, r.compiler & "/tests/nimony/" & folder, copy & "/" & folder
    last = folder
    var p = newProgram("compiler", name, copy & "/" & name & ".nim")
    let argsFile = copy & "/" & folder & "/nimony.args"
    if fileExists(argsFile): p.compileArgs = quotedWords(readFile(argsFile))
    dest.add p

proc hash(s: string): string =
  var state = newSha1State()
  update state, s
  result = toLowerAscii($SecureHash(finalize(state))).substr(0, HashLen - 1)

proc findCompilerKey(r: Runner): string {.raises.} =
  let sums = r.work & "/sums"
  must "cd " & quoteShell(r.compiler & "/bin") &
       " && " & Sha256 & " nimony nimsem nifler nifmake shoggoth lengc niflink >" & quoteShell(sums)
  result = hash(readFile(sums) & r.compiler & listing(r, r.compiler & "/lib"))

proc cacheFolder(r: Runner; p: Program): string {.raises.} =
  var key = r.compilerKey & p.compileArgs & "\n" & readFile(p.path)
  let ownC = splitPath(p.path).head & "/c/" & p.name & ".c"
  if fileExists(ownC): key.add readFile(ownC)
  if p.group == "compiler": key.add listing(r, splitPath(p.path).head)   # its imports are there
  result = r.cache & "/" & p.group & "/" & p.name.replace("/", "-") & "-" & hash(key)

proc findBinary(folder, name: string): string {.raises.} =
  result = ""
  if dirExists(path(folder & "/c")):
    for sub in entries(folder & "/c"):
      let exe = folder & "/c/" & sub & "/" & name
      if fileExists(exe): return exe

proc build(r: Runner; p: Program; folder: string): string {.raises.} =
  ## Returns the message if the program does not compile.
  let older = quoteShell(folder.substr(0, folder.len - HashLen - 1)) & repeat("[0-9a-f]", HashLen)
  must "rm -rf " & older & " && mkdir -p " & quoteShell(folder)
  let run = execute(r, quoteShell(r.compiler & "/bin/nimony") & " c --parallelBuild:1" &
                       (if p.defaultHeap: "" else: " -d:useMimalloc") & " --nimcache:" &
                       quoteShell(folder) & p.compileArgs & " " & quoteShell(p.path), ".", r.compileTimeout)
  if run.timeout: return "the compiler did not finish"
  let exe = findBinary(folder, extractFilename(p.name))
  if run.code != 0 or run.signal != 0 or exe.len == 0: return lastLines(run.output & "\n" & run.err)
  writeFile folder & "/done", exe
  result = ""

proc compile(r: Runner; p: Program; exe: var string): string {.raises.} =
  ## Runners in several folders may share the cache.
  let folder = cacheFolder(r, p)
  let lock = open(r.cache & "/lock", fmWrite)
  discard flock(cint(getFileHandle(lock)), LOCK_EX)
  result = if fileExists(folder & "/done"): "" else: build(r, p, folder)
  close lock
  if result.len == 0: exe = readFile(folder & "/done")

proc outcome(kind: Kind; detail = ""): Outcome = Outcome(kind: kind, detail: detail)

proc unsupported(run: Run): Outcome =
  var kind, detail = ""
  if not findReport(run.err, kind, detail) or detail.len == 0: detail = lastLines(run.err, 1)
  result = outcome(Unsupported, detail)

proc judgeBad(p: Program; run: Run): Outcome =
  if run.code == Lengi.unsupported and p.error != "unsupported": return unsupported(run)
  let expected = "expected " & p.error & " in line " & $p.line & ", "
  var kind, detail, file = ""
  if not findReport(run.err, kind, detail):
    return outcome(MissedError, expected & "exit code " & $run.code & ", " & lastLines(run.err))
  let line = firstPosition(run.err, p.file, file)
  if kind != p.error or line != p.line:
    return outcome(WrongReport, expected & "got " & kind & " in line " & $line & ": " & detail)
  let code = case kind
             of "leak": Lengi.leak
             of "unsupported": Lengi.unsupported
             else: Lengi.error
  if run.code != code:
    return outcome(WrongReport, "right report, but exit code " & $run.code & " instead of " & $code)
  result = outcome(Pass)

proc judgeGood(run, native: Run): Outcome =
  if run.code == Lengi.unsupported and native.code != Lengi.unsupported: return unsupported(run)
  var kind, detail, file = ""
  if findReport(run.err, kind, detail):
    let line = firstPosition(run.err, "", file)
    return outcome(WrongReport, kind & ": " & detail & (if line > 0: " at " & file & "(" & $line & ")" else: ""))
  let tail = if run.err.strip().len > 0: "; stderr: " & lastLines(run.err) else: ""
  if run.output != native.output: return outcome(WrongOutput, firstDifference(native.output, run.output) & tail)
  if run.code != native.code:
    return outcome(WrongOutput, "exit code " & $run.code & " instead of " & $native.code & tail)
  result = outcome(Pass)

proc judgeNative(p: Program; run: Run): Outcome {.raises.} =
  ## The compiled program must end normally and match its .output file.
  if run.timeout: return outcome(Timeout, "the compiled program did not finish")
  if run.signal != 0: return outcome(Crash, "the compiled program died with signal " & $run.signal)
  let golden = p.path.substr(0, p.path.len - 5) & ".output"
  if p.group == "compiler" and fileExists(golden):
    let want = readFile(golden).strip()
    let got = run.output.strip()
    if want != got: return outcome(WrongOutput, "compiled program: " & firstDifference(want, got))
  result = outcome(Pass)

proc test(r: Runner; p: Program): Outcome {.raises.} =
  var exe = ""
  var folder = splitPath(p.path).head
  if p.group == "leng": folder = $absolutePath(path(folder))
  else:
    let message = compile(r, p, exe)
    if message.len > 0: return outcome(CompileError, message)
    folder = splitPath(exe).head
  let cwd = r.work & "/cwd"
  must "rm -rf " & quoteShell(cwd) & " && mkdir " & quoteShell(cwd)
  let inputFile = p.path.substr(0, p.path.len - 5) & ".input"
  let input = if fileExists(inputFile): $absolutePath(path(inputFile)) else: "/dev/null"
  var native = Run(output: "", err: "", code: 0, signal: 0, timeout: false)
  if p.error.len == 0:
    native = execute(r, quoteShell(exe), cwd, r.timeout, 0, input)
    result = judgeNative(p, native)
    if result.kind != Pass: return
  if r.native: return outcome(Pass)
  let leaks = if p.error == "leak": " --leaks " else: " "
  let needsSource = p.lengiArgs.contains("--contracts")
  let target = if needsSource: "--nimony:" & quoteShell(r.compiler & "/bin/nimony") & p.compileArgs & " " &
                                 quoteShell($absolutePath(path(p.path)))
               else: quoteShell(folder)
  let run = execute(r, quoteShell(r.lengi) & p.lengiArgs & leaks & target, cwd,
                    r.timeout + (if needsSource: r.compileTimeout else: 0.0), r.memory, input)
  if run.timeout: result = outcome(Timeout, "more than " & $r.timeout & " s")
  elif run.signal != 0:
    result = outcome(Crash, "lengi died with signal " & $run.signal & ", " & lastLines(run.err))
  elif p.error.len > 0: result = judgeBad(p, run)
  else: result = judgeGood(run, native)

proc matches(name, pattern: string): bool =
  ## `*` stands for any text, `?` for one character.
  if pattern.len == 0: name.len == 0
  elif pattern[0] == '*':
    matches(name, pattern.substr(1)) or (name.len > 0 and matches(name.substr(1), pattern))
  else: name.len > 0 and pattern[0] in {'?', name[0]} and matches(name.substr(1), pattern.substr(1))

proc parseSeconds(option, value: string): float {.raises.} =
  result = 0.0
  try: result = parseFloat(value)
  except: discard
  if not (result > 0.0): stop option & " needs a number of seconds above 0, not " & value

proc parseMegabytes(option, value: string): int {.raises.} =
  result = -1
  try: result = parseInt(value)
  except: discard
  if result < 0: stop option & " needs a whole number of MB, not " & value

proc parseOptions(r: var Runner; group, pattern: var string) {.raises.} =
  var i = 1
  while i <= paramCount():
    let option = paramStr(i)
    if option == "--native":
      r.native = true
      inc i
      continue
    if i == paramCount(): stop "no value for " & option & "\n" & Usage
    let value = paramStr(i + 1)
    case option
    of "--list":
      if value notin Groups: stop "no group " & value
      group = value
    of "--only": pattern = value
    of "--lengi": r.lengi = value
    of "--timeout": r.timeout = parseSeconds(option, value)
    of "--compile-timeout": r.compileTimeout = parseSeconds(option, value)
    of "--memory": r.memory = parseMegabytes(option, value)
    else: stop "unknown option " & option & "\n" & Usage
    inc i, 2

proc runAll(r: Runner; programs: seq[Program]): int {.raises.} =
  var counts = default(array[Kind, int])
  var missing: seq[string] = @[]
  for p in programs:
    let o = test(r, p)
    inc counts[o.kind]
    if o.kind == Unsupported: missing.add o.detail
    if o.kind != Pass:
      echo p.group, "/", p.name, ": ", $o.kind, ": ", o.detail
      flushFile stdout
  var summary = ""
  for kind in low(Kind) .. high(Kind):
    if counts[kind] > 0: summary.add (if summary.len > 0: ", " else: "") & $counts[kind] & " " & $kind
  sort missing
  var i = 0
  if missing.len > 0: echo "unsupported:"
  while i < missing.len:
    let start = i
    while i < missing.len and missing[i] == missing[start]: inc i
    echo align($(i - start), 6), " ", missing[start]
  echo programs.len, " programs: ", summary
  result = if counts[Pass] == programs.len: 0 else: 1

proc main(r: var Runner): int {.raises.} =
  var group, pattern = ""
  parseOptions r, group, pattern
  r.lengi = $absolutePath(path(r.lengi))
  if not r.native and not fileExists(r.lengi): stop "no interpreter at " & r.lengi
  must "mkdir -p " & quoteShell(r.work) & " " & quoteShell(r.cache)
  r.compilerKey = findCompilerKey(r)
  var programs: seq[Program] = @[]
  for g in Groups:
    if group.len > 0 and g != group: continue
    case g
    of "leng": lengPrograms programs
    of "compiler": compilerPrograms r, programs
    else: ownPrograms g, programs
  var chosen: seq[Program] = @[]
  for p in programs:
    if pattern.len == 0 or matches(p.name, pattern) or contains(p.group & "/" & p.name, pattern): chosen.add p
  if chosen.len == 0: stop "no program matches"
  result = runAll(r, chosen)

proc start(): int =
  result = 2
  if paramCount() == 3 and paramStr(1) == "--watch":
    try: return watch(parseFloat(paramStr(2)), paramStr(3))
    except: return
  try:
    var r = Runner(lengi: "bin/lengi", compiler: $absolutePath(path(getEnv("NIMONY_DIR", "compiler"))),
                   cache: $absolutePath(path(getEnv("LENGI_TEST_CACHE", "nimcache/tests"))),
                   work: getEnv("TMPDIR", "/tmp") & "/lengi-test-" & $getpid(),
                   compilerKey: "", timeout: 60.0, compileTimeout: 300.0,
                   memory: 4096, native: false)
    try: result = main(r)
    finally: discard shell("rm -rf " & quoteShell(r.work))
  except ErrorCode as e:
    if e != Failure: stderr.write "tests/run: " & $e & "\n"

quit start()
