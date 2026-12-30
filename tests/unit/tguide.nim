## The examples of doc/guide.md: a command `$ lengi [options] name.nim` in one block and its program in the block before.
## The output has to be the shown one. Only the help and the hint to `--track` may be left out there, and the lines
## of library files are not compared. Run it in the root folder of the project, after `build.sh`.
##
## The guide shows the numbers of the compiler that lengi is tested with. Steps, allocations and runs of the fuzzer
## depend on its standard library, so with LENGI_OTHER_COMPILER=1 no numbers are compared, only the words around them,
## and the lines may come in another order, as the rows of a table that is sorted by a number do.

import std / [syncio, os, envvars, strutils, dirs, paths]

{.feature: "assumeSync".}

const Work = "nimcache/tguide"

proc absolute(path: string): string = (if path.startsWith("/"): path else: getEnv("PWD", "") & "/" & path)

let compilerOption = " --nimony:" & quoteShell(absolute(getEnv("NIMONY", "compiler/bin/nimony")))

let anyNumbers = getEnv("LENGI_OTHER_COMPILER", "").len > 0

var errors, examples = 0

proc report(what: string) =
  inc errors
  stderr.write "tguide: " & what & "\n"

proc isLeftOut(command: string): bool =
  ## These need a folder with tests or a second program, or the time of the computer.
  for word in ["$ lengi test ", "$ lengi same ", "$ lengi --all-orders ", "$ lengi --inputs:", "$ lengi tests/", "$ timeout "]:
    if command.startsWith(word): return true
  when defined(macosx):
    if command.startsWith("$ lengi fuzz "): return true      # not supported there
  result = command.startsWith("$ lengi nim ") and getEnv("NIM", "").len == 0

proc withoutLibraryLines(line: string): string =
  ## `at std/os.nim(12, 3) in sleep` becomes `at std/os.nim in sleep`, `nimony/lib/std/os.nim(12, 3)` too.
  let words = line.split("lib/std/")
  if words.len == 2: return withoutLibraryLines(words[0].substr(0, words[0].rfind(' ')) & "std/" & words[1])
  let start = line.find("std/")
  let open = if start < 0: -1 else: line.find(".nim(", start)
  let close = if open < 0: -1 else: line.find(')', open)
  result = if close < 0: line else: line.substr(0, open + 3) & line.substr(close + 1)

proc withoutNumbers(line: string): string =
  ## `N` for every number. A line that begins with a number is a row of a table: its columns are as wide as the numbers,
  ## so one space stands for several there.
  let row = line.strip()
  let isRow = row.len > 0 and row[0] in {'0'..'9'}
  result = ""
  for c in (if isRow: row else: line):
    let last = if result.len > 0: result[result.len - 1] else: '.'
    if c in {'0'..'9'}:
      if last != 'N': result.add 'N'
    elif not isRow or c != ' ' or last != ' ': result.add c

proc comparable(line: string): string =
  ## Without the time and the branches in `found after 18 runs in 0.0 s, 126 branches`, where the library counts too.
  result = withoutLibraryLines(line.replace(getEnv("PWD", "") & "/" & Work & "/", "").replace(compilerOption, ""))
  let at = result.find(" in ")
  if result.startsWith("lengi: found after ") and at > 0: result = result.substr(0, at - 1)
  # `first_char-f91044bc.input`: the eight digits come from the paths of the files with the error, also of the library.
  var parts = result.split(".input")
  for i in 0 ..< parts.len - 1:
    let n = parts[i].len
    if n >= 9 and parts[i][n - 9] == '-': parts[i] = parts[i].substr(0, n - 9) & "KEY"
  result = parts.join(".input")
  if anyNumbers: result = withoutNumbers(result)

proc save(name, text: string) =
  try: writeFile(Work & "/" & name, text)
  except: report "cannot write " & name

proc linesOf(name: string): seq[string] =
  result = @[]
  try:
    for line in splitLines(readFile(Work & "/" & name)):
      if line.len > 0: result.add comparable(line)
  except: report "cannot read " & name

proc run(command: string) =
  ## `command` is the line in the guide.
  let root = getEnv("PWD", "")
  let isNim = command.startsWith("$ lengi nim ")
  let options = command.substr(len("$ lengi "))
  discard execShellCmd("cd " & Work & " && " & quoteShell(root & "/bin/lengi") & " " &
    (if options.startsWith("fuzz "): "fuzz" & compilerOption & options.substr(4)
     elif isNim: options
     else: compilerOption.substr(1) & " " & options) & " > out.txt 2> err.txt < /dev/null")

proc mayBeMissing(line: string): bool = line.startsWith("  help: ") or line.startsWith("  see ")

proc next(lines: seq[string]; first: int; want: string; jumps: bool): int =
  ## The line `want` from `first` on, -1 if another line comes before it that has to be shown.
  result = -1
  for i in first ..< lines.len:
    if lines[i] == want: return i
    if not (jumps or mayBeMissing(lines[i])): return -1

proc take(lines: var seq[string]; want: string): bool =
  result = false
  for i in 0 ..< lines.len:
    if lines[i] == want:
      lines.delete i
      return true

proc compareAnyOrder(command: string; shown: seq[string]; printed, reported: sink seq[string]) =
  ## Every shown line has to be there, and every line that is there has to be shown.
  var isShort = false
  for line in shown:
    let want = comparable(line)
    if want == "...": isShort = true
    elif want.len > 0 and not take(reported, want) and not take(printed, want):
      report command & "\n  shown " & want & "\n  real  " & join(reported, "\n        ")
      return
  if isShort: return
  for line in reported:
    if not mayBeMissing(line): report command & "\n  not shown: " & line
  if printed.len > 0: report command & "\n  not shown: " & printed[0]

proc compare(command: string; shown: seq[string]) =
  ## The guide shows stdout and stderr in the order of a terminal, here each has a file. `...` stands for any lines.
  inc examples
  run command
  let printed = linesOf("out.txt")
  let reported = linesOf("err.txt")
  if anyNumbers:
    compareAnyOrder command, shown, printed, reported
    return
  var p, r = 0
  var jumps, isShort = false
  for line in shown:
    let want = comparable(line)
    if want.len == 0: continue
    if want == "...":
      jumps = true
      isShort = true
      continue
    var at = next(reported, r, want, jumps)
    if at >= 0: r = at + 1
    else:
      at = next(printed, p, want, jumps)
      if at >= 0: p = at + 1
    if at < 0:
      report command & "\n  shown " & want & "\n  real  " & join(reported, "\n        ")
      return
    jumps = false
  for i in r ..< reported.len:
    if not (jumps or mayBeMissing(reported[i])): report command & "\n  not shown: " & reported[i]
  if not isShort and p < printed.len: report command & "\n  not shown: " & printed[printed.len - 1]

proc compiledFile(program: string): string =
  ## The name in `{.compile: "helper.c".}`, or "".
  const Pragma = "{.compile: \""
  let at = program.find(Pragma)
  result = if at < 0: "" else: program.substr(at + Pragma.len, program.find('"', at + Pragma.len) - 1)

proc testGuide(text: string) =
  var program, helper = ""      # the last blocks with Nim and C
  var language = ""
  var lines: seq[string] = @[]
  var isInside = false
  for line in splitLines(text):
    if not line.startsWith("```"):
      if isInside: lines.add line
      continue
    isInside = not isInside
    if isInside:
      language = line.substr(3)
      lines = @[]
    elif language == "nim": program = join(lines, "\n") & "\n"
    elif language == "c": helper = join(lines, "\n") & "\n"
    elif lines.len > 1 and lines[0].startsWith("$ ") and not isLeftOut(lines[0]):
      save split(lines[0], ' ')[^1], program
      let file = compiledFile(program)
      if file.len > 0: save file, helper
      let command = lines[0]
      lines.delete 0
      compare command, lines

discard execShellCmd("rm -rf " & Work & " && mkdir -p " & Work)
testGuide(try: readFile("doc/guide.md") except: "")
if examples < 40: report "only " & $examples & " examples found"
echo "tguide: ", examples, " examples, ", errors, " errors"
quit(if errors > 0: 1 else: 0)
