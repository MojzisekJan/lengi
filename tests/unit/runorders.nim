## Runs `programs/orders.nim` with --all-orders and reads what lengi says about it, for torders.nim and tmodel.nim.

import std / [syncio, os, envvars, strutils, algorithm, dirs, paths]

{.feature: "assumeSync".}

const
  Program = "tests/unit/programs/orders.nim"
  Every* = "--max-switches:1000000"

var name = ""
var Work* = ""
var errors* = 0

type Result* = object
  code*: int
  lines*: seq[string]     ## of lengi, on stderr
  text*: string

proc contents*(file: string): string =
  result = ""
  try: result = readFile(file)
  except: discard

proc start*(options, arguments: string): Result =
  let command = "bin/lengi --color:never " & options & " " & arguments & " >" & Work & "/out 2>" & Work &
    "/err </dev/null"
  result = Result(code: execShellCmd(command), lines: @[], text: "")
  try:
    result.text = readFile(Work & "/err")
    for line in splitLines(result.text):
      if line.startsWith("lengi: "): result.lines.add line.substr(7)
  except: discard

var target* = ""    ## the folder with the Leng files of `Program`

proc compile*(program: string): string =
  ## Returns the folder with the Leng files of a program, which also has the binary.
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  let cache = Work & "/" & splitFile(program).name
  result = ""
  let build = nimony & " c -d:useMimalloc --nimcache:" & cache & " " & program & " >" & Work & "/log 2>&1"
  if execShellCmd("rm -rf " & cache & "; mkdir -p " & cache & "; " & build) != 0: quit name & ": cannot compile " & program
  try:
    for kind, path in walkDir(paths.path(cache & "/c")):
      if kind == pcDir and fileExists($path & "/" & splitFile($path).name & ".c.nif"): result = $path
  except: discard

proc prepare*(test: string) =
  name = test
  Work = "nimcache/" & test
  discard execShellCmd("mkdir -p " & Work)
  target = compile(Program)

proc scripts*(threads: openArray[string]): string =
  result = target
  for t in threads: result.add " " & quoteShell(t)

proc check*(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write name & ": " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc count*(r: Result): string =
  ## "all 6" from the last line.
  result = ""
  for line in r.lines:
    if line.contains("order") and line.contains("tried"):
      result = if line.startsWith("the only order"): "1"
               elif line.startsWith("all "): split(line, ' ')[1]
               else: "not all"

proc outcomes*(r: Result): seq[string] =
  ## What the program printed or the kind of the error, each once.
  result = @[]
  var i = 0
  let lines = splitLines(r.text)
  while i < lines.len:
    let at = lines[i].find(" --order:")
    if lines[i].startsWith("lengi: ") and at >= 0 and lines[i].contains(", for example"):
      var text = lines[i].substr(lines[i].find(": ", at) + 2)
      let isError = text.startsWith("lengi: error: ")
      if isError: text = "error"
      inc i
      while i < lines.len and not lines[i].startsWith("lengi: "):
        if not isError and lines[i].len > 0: text.add " | " & lines[i]
        inc i
      if result.find(text) < 0: result.add text
    else: inc i
  sort result

proc finish*() =
  echo name, ": ", errors, " errors"
  if errors > 0: quit 1
