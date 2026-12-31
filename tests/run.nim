## Runs the test programs with lengi and compares with the expected result. Start it in the root folder of the project:
##
##   nimony c -r tests/run.nim [options]
##
## bad       The first line is `# expect: <error kind> <line>`, and lengi must stop with this error. The line is that of
##           the first position in the program itself, so an error inside the standard library counts for its caller.
##           `# expect: <error kind> <line> <file>` names another file, a C file of the program in the folder `c`.
## leng      Folders with hand-written Leng, for what the compiler does not produce. `expect.txt` in the folder says
##           what lengi must do with it:
##             FILE LINE KIND   stop with this error at this line of the source file. Without KIND it is the name of
##                              the folder
##             exit CODE        run the program without a report, it ends with this exit code
##             rejected         refuse the input as malformed, with a message and the exit code 2, before any output
##             unsupported      stop with the error `unsupported` at any line
##           `tests/leng/spec` holds the cases written from the specification, a folder with one Leng file each. Their
##           expectations are the lines `FOLDER EXPECTATION` of `tests/leng/spec/expect.txt`, and they have no
##           report file.
## good      No report, stdout and exit code are those of the compiled program, which must end with 0 or the code in a
##           line `# exit: <code>`. A file NAME.input is the input of both.
## compiler  The same for the programs of the compiler's own tests that `compiler-tests.txt` names.
##
## The comment at the start of a program in good and bad may have more lines of the form `# <name>: <value>`:
##   lengi      options for lengi. Programs in good and those with a leak run with `--leaks` in any case
##   compile    options for the compiler
##   exit       the exit code of the compiled program, default 0
##   system     `linux` or `macosx`, the program is left out on all other systems
##   allocator  `default`, else a program is compiled with mimalloc
##
## The file NAME.report has what lengi writes on stderr, in the group leng it is `report.txt`. Without this file a
## program in good must run without any message, and one in bad fails. `--accept` writes the files. Source lines, the
## places in the standard library and the folder of the project are left out. A last line `...` stands for a rest that
## differs from run to run.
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
  --reports full       compare the whole report with the stored one, the default on Linux
  --reports messages   compare only the lines that begin with `lengi:`, without the numbers. For another compiler or
                       system
  --accept             store the reports
  --native             only compile and check the binaries, without lengi"""
  Groups = ["good", "bad", "leng", "compiler"]
  HashLen = 16
  Lengi = (error: 101, leak: 102, unsupported: 103, usage: 2)   ## exit codes
  Rejected = "rejected"     ## `error` of Leng that lengi must refuse
  Exits = "exit"            ## and of Leng that must run to its end
  AnyLine = -1              ## `line` of an error whose place is not checked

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
    exitCode: int                    ## of the compiled program
    file: string                     ## the name of the file with the line
    skipped: bool
    defaultHeap: bool                ## compiled with the default allocator, the others with mimalloc
    noReport: bool                   ## no report file is kept for it

  Run = object
    output, err: string
    code, signal: int
    timeout: bool

  Runner = object
    lengi, compiler, cache, work: string
    compilerKey: string
    timeout, compileTimeout: float
    memory: int
    native, accept, messagesOnly: bool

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

proc optionsOfFile(text: string): string =
  ## The options of a `nimony.args`. A newer compiler has lines `name value` there, an older one command line options.
  result = ""
  for raw in text.splitLines:
    let line = raw.strip()
    if line.len == 0 or line[0] == '#': continue
    if line[0] == '-':
      result.add quotedWords(line)
      continue
    let space = line.find(' ')
    var option = "--" & (if space < 0: line else: line.substr(0, space - 1))
    var value = if space < 0: "" else: line.substr(space + 1).strip()
    if value.len >= 2 and value[0] == '"' and value[value.len - 1] == '"':
      value = value.substr(1, value.len - 2).replace("\\^", "\"").replace("\\|", "\\")
    if value.len > 0: option.add ":" & value
    result.add " " & quoteShell(option)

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

proc firstDifference(want, got: string; what = "stdout"): string =
  let a = want.split('\n')
  let b = got.split('\n')
  var i = 0
  while i < a.len and i < b.len and a[i] == b[i]: inc i
  result = what & " line " & $(i + 1) & ": expected " & shorten(a, i) & ", got " & shorten(b, i)

proc headerName(line: string): string =
  ## `exit` for a line `# exit: 7`, "" for any other line.
  var i = 2
  while i < line.len and line[i] in {'a'..'z'}: inc i
  result = if line.startsWith("# ") and i > 2 and i < line.len and line[i] == ':': line.substr(2, i - 1) else: ""

proc readHeader(p: var Program) {.raises.} =
  let lines = readFile(p.path).split('\n')
  if p.group == "bad":
    let words = lines[0].splitWhitespace()
    if words.len < 4 or words.len > 5 or words[0] != "#" or words[1] != "expect:":
      stop p.path & ": the first line must be `# expect: <error kind> <line>`"
    p.error = words[2]
    p.line = strutils.parseInt(words[3])
    if words.len == 5: p.file = words[4]
  for i in 0 ..< lines.len:
    if not lines[i].startsWith("#"): break
    let name = headerName(lines[i])
    if name.len == 0 or (name == "expect" and i == 0 and p.group == "bad"): continue
    let value = lines[i].substr(name.len + 3).strip()
    case name
    of "lengi": p.lengiArgs = quotedWords(value)
    of "compile": p.compileArgs = quotedWords(value)
    of "exit": p.exitCode = strutils.parseInt(value)
    of "system":
      if value != "linux" and value != "macosx": stop p.path & ": no system " & value
      p.skipped = value != System
    of "allocator":
      if value != "default": stop p.path & ": no allocator " & value
      p.defaultHeap = true
    else: stop p.path & ": unknown line `" & lines[i] & "`"

proc newProgram(group, name, path: string): Program =
  Program(group: group, name: name, path: path, compileArgs: "", lengiArgs: "", error: "", line: 0, exitCode: 0,
          file: extractFilename(path), skipped: false, defaultHeap: false, noReport: false)

proc entries(folder: string): seq[string] {.raises.} =
  result = @[]
  for _, p in walkDir(path(folder), relative = true, checkDir = true): result.add $p
  sort result

proc ownPrograms(group: string; dest: var seq[Program]) {.raises.} =
  for file in entries("tests/" & group):
    if file.endsWith(".report") and not fileExists("tests/" & group & "/" & file.replace(".report", ".nim")):
      stop "tests/" & group & "/" & file & " belongs to no program"
    if not file.endsWith(".nim"): continue
    var p = newProgram(group, file.substr(0, file.len - 5), "tests/" & group & "/" & file)
    readHeader p
    dest.add p

proc lengProgram(name, folder: string; words: seq[string]; where: string): Program {.raises.} =
  ## `words` are those of an expectation, see the top of this file.
  const Form = " must be `FILE LINE KIND`, `exit CODE`, `rejected` or `unsupported`"
  if words.len == 1 and (words[0] == Rejected or words[0] == "unsupported"):
    result = newProgram("leng", name, folder & "/input")
    result.error = words[0]
    result.line = AnyLine
  elif words.len == 2 and words[0] == Exits:
    result = newProgram("leng", name, folder & "/input")
    result.error = Exits
    result.exitCode = strutils.parseInt(words[1])
  elif words.len == 2 or words.len == 3:
    result = newProgram("leng", name, folder & "/" & words[0])
    result.error = if words.len == 3: words[2] else: name
    result.line = strutils.parseInt(words[1])
  else:
    result = newProgram("leng", name, folder)
    stop where & Form

proc lengPrograms(dest: var seq[Program]) {.raises.} =
  const Spec = "tests/leng/spec"
  for kind in entries("tests/leng"):
    let folder = "tests/leng/" & kind
    if folder == Spec: continue
    dest.add lengProgram(kind, folder, readFile(folder & "/expect.txt").splitWhitespace(), folder & "/expect.txt")
  if not fileExists(Spec & "/expect.txt"): return
  var listed: seq[string] = @[]
  for line in readFile(Spec & "/expect.txt").split('\n'):
    let words = line.splitWhitespace()
    if words.len == 0: continue
    let folder = Spec & "/" & words[0]
    if not dirExists(path(folder)): stop Spec & "/expect.txt names " & words[0] & ", there is no such folder"
    var expectation: seq[string] = @[]
    for i in 1 ..< words.len: expectation.add words[i]
    var p = lengProgram("spec/" & words[0], folder, expectation, "the line of " & words[0] & " in " & Spec &
                        "/expect.txt")
    p.noReport = true
    listed.add words[0]
    dest.add p
  sort listed
  var i = 0
  for name in entries(Spec):      # sorted too
    if name == "expect.txt": continue
    while i < listed.len and listed[i] < name: inc i
    if i >= listed.len or listed[i] != name: stop Spec & "/" & name & " is not in " & Spec & "/expect.txt"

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
    if fileExists(argsFile): p.compileArgs = optionsOfFile(readFile(argsFile))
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
  let line = if p.line == AnyLine: AnyLine else: firstPosition(run.err, p.file, file)
  if kind != p.error or line != p.line:
    return outcome(WrongReport, expected & "got " & kind & " in line " & $line & ": " & detail)
  let code = case kind
             of "leak": Lengi.leak
             of "unsupported": Lengi.unsupported
             else: Lengi.error
  if run.code != code:
    return outcome(WrongReport, "right report, but exit code " & $run.code & " instead of " & $code)
  result = outcome(Pass)

proc judgeLeng(p: Program; run: Run): Outcome =
  ## For input that lengi must refuse, and for a program that must end with an exit code.
  var kind, detail = ""
  if findReport(run.err, kind, detail):
    return outcome(WrongReport, "expected " & (if p.error == Rejected: "a refused input" else: "exit code " &
                   $p.exitCode) & ", got " & kind & ": " & detail)
  if p.error == Exits:
    if run.code == p.exitCode: return outcome(Pass)
    return outcome(WrongOutput, "exit code " & $run.code & " instead of " & $p.exitCode & ", " & lastLines(run.err))
  if run.code != Lengi.usage:
    return outcome(MissedError, "expected a refused input with exit code " & $Lengi.usage & ", got exit code " &
                   $run.code & ", " & lastLines(run.err))
  if not run.err.startsWith("lengi: ") or run.err.strip().contains('\n'):
    return outcome(WrongReport, "expected one line `lengi: ...`, got " & lastLines(run.err))
  if run.output.len > 0: return outcome(WrongOutput, "a refused input, but output: " & lastLines(run.output))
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

proc isSourceLine(line: string): bool =
  ## `    4 | dealloc p` or the line with the mark below it.
  var i = 0
  while i < line.len and line[i] in {' ', '0'..'9'}: inc i
  result = i > 0 and i < line.len and line[i] == '|'

proc withoutLibraryPlaces(line: string): string =
  ## `std/locks.nim(31, 3)` becomes `std/locks.nim`.
  result = ""
  var i = 0
  while i >= 0 and i < line.len:
    let start = line.find("std/", i)
    let open = if start < 0: -1 else: line.find(".nim(", start)
    let close = if open < 0: -1 else: line.find(')', open)
    if close < 0: break
    result.add line.substr(i, open + 3)
    i = close + 1
  result.add line.substr(i)

proc withoutFolder(line: string): string =
  ## `/home/me/lengi/tests/bad/c/free.c` becomes `tests/bad/c/free.c`. The compiled programs of all worktrees are in one
  ## folder, so the name of a C file can come from another one.
  let at = line.find("/tests/bad/c/")
  if at < 0: return line
  var start = at
  while start > 0 and line[start - 1] != ' ': dec start
  result = line.substr(0, start - 1) & line.substr(at + 1)

proc withoutAddress(line: string): string =
  ## The address in an `invalid-pointer` depends on the sizes of all blocks before it.
  const Before = " at address "
  let at = line.find(Before)
  if at < 0 or not line.contains("which is not a pointer"): return line
  let ends = line.find(',', at)
  result = if ends < 0: line else: line.substr(0, at + Before.len - 1) & "N" & line.substr(ends)

proc withoutRoot(text, root: string): string =
  ## The compiler writes some paths relative to the current folder: `../../../home/me/lengi/tests/bad/leak.nim`.
  result = ""
  let parts = text.split(root)
  for i in 0 ..< parts.len:
    var part = parts[i]
    if i + 1 < parts.len:
      part = part.strip(leading = false, chars = {'.', '/'}) & "tests"
    result.add part

proc reportOf(r: Runner; err, folder: string): string {.raises.} =
  ## What lengi has written, without the lines of the program itself.
  result = ""
  let root = $absolutePath(path("tests"))
  let text = withoutRoot(err.replace(folder, "PROGRAM").replace(r.work, "WORK"), root)
  var isReport = false
  for line in text.split('\n'):
    if not line.startsWith(" "): isReport = line.startsWith("lengi:")
    if isReport and not isSourceLine(line): result.add withoutAddress(withoutFolder(withoutLibraryPlaces(line))) & "\n"

proc messagesOf(report: string): string =
  ## Only the lines that begin with `lengi:`, with N for every number.
  result = ""
  for line in report.split('\n'):
    if not line.startsWith("lengi:"): continue
    for i in 0 ..< line.len:
      if line[i] notin {'0'..'9'}: result.add line[i]
      elif i == 0 or line[i-1] notin {'0'..'9'}: result.add 'N'
    result.add '\n'
  result = result.replace(" more leaks of", " more leak of")      # their number can be another one there too

proc reportFile(p: Program): string =
  if p.group == "leng": splitPath(p.path).head & "/report.txt" else: p.path.substr(0, p.path.len - 5) & ".report"

proc judgeReport(r: Runner; p: Program; report: string): Outcome {.raises.} =
  const Rest = "...\n"
  let file = reportFile(p)
  if p.noReport: return outcome(Pass)
  if not fileExists(file) and p.error.len > 0 and p.error != Exits:
    return outcome(WrongReport, "there is no " & file & ", write it with --accept")
  var want = if fileExists(file): readFile(file) else: ""
  var got = report
  if want == Rest or want.endsWith("\n" & Rest):
    want = want.substr(0, want.len - Rest.len - 1)
    got = got.substr(0, want.len - 1)
  if r.messagesOnly:
    want = messagesOf(want)
    got = messagesOf(got)
  result = if want == got: outcome(Pass) else: outcome(WrongReport, firstDifference(want, got, "report"))

proc acceptReport(p: Program; first, second: string) {.raises.} =
  ## Keeps the lines that both runs have at the start.
  let file = reportFile(p)
  if p.noReport: return
  var text = first
  if first != second:
    text = ""
    let a = first.split('\n')
    let b = second.split('\n')
    var i = 0
    while i < a.len and i < b.len and a[i] == b[i]:
      text.add a[i] & "\n"
      inc i
    text.add "...\n"
  if text.len > 0: writeFile file, text
  elif fileExists(file): must "rm " & quoteShell(file)

proc emptyFolder(r: Runner): string {.raises.} =
  result = r.work & "/cwd"
  must "rm -rf " & quoteShell(result) & " && mkdir " & quoteShell(result)

proc judgeNative(p: Program; run: Run): Outcome {.raises.} =
  ## The compiled program must end normally and match its .output file. Without the exit code a failed `assert` would
  ## count as passed when lengi fails at the same one.
  if run.timeout: return outcome(Timeout, "the compiled program did not finish")
  if run.signal != 0: return outcome(Crash, "the compiled program died with signal " & $run.signal)
  if run.code != p.exitCode:
    return outcome(WrongOutput, "the compiled program ended with exit code " & $run.code & " instead of " &
                   $p.exitCode & ", " & lastLines(run.output & "\n" & run.err))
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
  let cwd = if p.noReport: r.work & "/cwd" else: emptyFolder(r)      # Leng from the specification writes no files
  let inputFile = p.path.substr(0, p.path.len - 5) & ".input"
  let input = if fileExists(inputFile): $absolutePath(path(inputFile)) else: "/dev/null"
  var native = Run(output: "", err: "", code: 0, signal: 0, timeout: false)
  if p.error.len == 0:
    native = execute(r, quoteShell(exe), cwd, r.timeout, 0, input)
    result = judgeNative(p, native)
    if result.kind != Pass: return
  if r.native: return outcome(Pass)
  let leaks = if p.error == "leak" or p.group == "good": " --leaks " else: " "
  let needsSource = p.lengiArgs.contains("--contracts")
  let target = if needsSource: "--nimony:" & quoteShell(r.compiler & "/bin/nimony") & p.compileArgs & " " &
                                 quoteShell($absolutePath(path(p.path)))
               else: quoteShell(folder)
  let command = quoteShell(r.lengi) & p.lengiArgs & leaks & target
  let seconds = r.timeout + (if needsSource: r.compileTimeout else: 0.0)
  if p.error.len == 0: discard emptyFolder(r)      # the compiled program may have left files
  let run = execute(r, command, cwd, seconds, r.memory, input)
  if run.timeout: result = outcome(Timeout, "more than " & $r.timeout & " s")
  elif run.signal != 0:
    result = outcome(Crash, "lengi died with signal " & $run.signal & ", " & lastLines(run.err))
  elif p.error == Rejected or p.error == Exits: result = judgeLeng(p, run)
  elif p.error.len > 0: result = judgeBad(p, run)
  else: result = judgeGood(run, native)
  if result.kind != Pass or p.group == "compiler": return
  let report = reportOf(r, run.err, folder)
  if r.accept:
    discard emptyFolder(r)
    acceptReport p, report, reportOf(r, execute(r, command, cwd, seconds, r.memory, input).err, folder)
  else: result = judgeReport(r, p, report)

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
    if option == "--native" or option == "--accept":
      if option == "--native": r.native = true else: r.accept = true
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
    of "--reports":
      if value != "full" and value != "messages": stop "--reports needs full or messages, not " & value
      r.messagesOnly = value == "messages"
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
  must "mkdir -p " & quoteShell(r.work & "/cwd") & " " & quoteShell(r.cache)
  r.compilerKey = findCompilerKey(r)
  var programs: seq[Program] = @[]
  for g in Groups:
    if group.len > 0 and g != group: continue
    case g
    of "leng": lengPrograms programs
    of "compiler": compilerPrograms r, programs
    else: ownPrograms g, programs
  var chosen: seq[Program] = @[]
  var skipped = ""
  for p in programs:
    if pattern.len > 0 and not matches(p.name, pattern) and not contains(p.group & "/" & p.name, pattern): continue
    if p.skipped: skipped.add " " & p.group & "/" & p.name
    else: chosen.add p
  if skipped.len > 0: echo "for another system, left out:", skipped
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
                   memory: 4096, native: false, accept: false, messagesOnly: System != "linux")
    try: result = main(r)
    finally: discard shell("rm -rf " & quoteShell(r.work))
  except ErrorCode as e:
    if e != Failure: stderr.write "tests/run: " & $e & "\n"

quit start()
