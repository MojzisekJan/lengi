## Tests of `lengi test --budget`. Run it in the root folder of the project, after `build.sh`.

import std / [syncio, os, dirs, paths, envvars, strutils]

const
  Folder = "nimcache/tbudget"
  File = Folder & "/costs.txt"
  Out = "nimcache/tbudget.out"
  Err = "nimcache/tbudget.err"

{.feature: "assumeSync".}

let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tbudget: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc check(what: string; got: bool) = check what, $got, "true"

proc contents(file: string): string =
  result = try: readFile(file) except: "no file"

proc write(file, text: string) =
  try: writeFile file, text
  except: check "write " & file, "failed", ""

proc test(options: string; before = ""): string =
  ## The exit code and stdout, without the folder.
  let code = execShellCmd(before & "bin/lengi test --nimony:" & nimony & " " & options & " " & Folder & " >" & Out & " 2>" & Err)
  result = $code & "\n" & contents(Out).replace(Folder & "/", "")

proc lineOf(text, start: string): string =
  ## The first one that begins like that.
  result = ""
  for line in text.splitLines():
    if line.startsWith(start): return line

const AllOk = """0
titems.nim: ok
trandom.nim: ok
tthreads.nim: ok
3 programs: 3 ok, 0 failed, 0 unsupported
"""

try: createDir path(Folder)
except: discard
for name in ["titems.nim", "trandom.nim", "tthreads.nim"]:
  write Folder & "/" & name, contents("tests/unit/budget/" & name)
write File, ""
discard execShellCmd("rm " & File)

discard test("--budget")
check "no file", contents(Err), "lengi: no file nimcache/tbudget/costs.txt, --budget:accept makes it\n"
check "first numbers", test("--budget:accept"), """0
titems.nim: ok, stored
trandom.nim: ok, stored
tthreads.nim: ok, stored
3 programs: 3 ok, 0 failed, 0 unsupported
"""
let first = contents(File)
check "numbers that do not repeat", lineOf(first, "trandom.nim: ").contains("bytes varies")
check "those of threads do", not lineOf(first, "tthreads.nim: ").contains("varies")
check "no space at the end of a line", not first.contains(" \n")
check "the same numbers", test("--budget"), AllOk
check "with a leak check", test("--budget --leaks"), AllOk
check "accepted without a change", test("--budget:accept"), AllOk
check "the file has not changed", contents(File), first

let strict = first.replace("steps 5 %", "steps 0 %")
write File, strict
for run in 1 .. 3: check "steps in run " & $run, test("--budget"), AllOk
check "another environment", test("--budget", "env USER=nobody TZ=Asia/Tokyo MORE=" & repeat('x', 3000) & " "), AllOk
write File, first

let more = test("--budget -d:copies -d:rounds")
check "costs more", more.startsWith("101\ntitems.nim: costs more\n  blocks ")
check "new copies", more.contains("needless 0 -> 180, steps ")
check "the line of the copies", more.contains("\n  titems.nim(11)  let it = items[i]\n") and
  more.contains(" blocks 0 -> 180, bytes 0 -> 2880, copied 0 -> 2880, needless 0 -> 180\n")
check "the proc with the steps", more.contains("\n  titems.nim(7)   proc total\n")
check "a line with a small change", not more.contains("proc main")
check "the end", more.endsWith("\ntrandom.nim: ok\ntthreads.nim: ok\n3 programs: 2 ok, 1 failed, 0 unsupported\n")

let steps = test("--budget -d:rounds")
check "only steps", steps.startsWith("101\ntitems.nim: costs more\n  steps ")
check "JSON has no text on stdout", test("--budget -d:copies --format:json"), """101
titems.nim: costs more
trandom.nim: ok
tthreads.nim: ok
3 programs: 2 ok, 1 failed, 0 unsupported
"""
let json = contents(Err)
check "JSON", json.startsWith("{\"kind\":\"budget\",\"program\":\"nimcache/tbudget/titems.nim\",\"costs\":{\"blocks\":[")
check "the line in JSON", json.contains("{\"file\":\"titems.nim\",\"line\":11,\"text\":\"let it = items[i]\",\"costs\":{\"blocks\":[0,60],")

check "costs less", test("--budget -d:fewer"), AllOk &
  "1 program costs less than stored, --budget:accept keeps the lower numbers as the limit\n"

write File, first.replace("compiler: ", "compiler: 0.0.1 and not ").replace("steps 5 %", "steps 1000 %")
check "more steps are allowed", test("--budget -d:rounds"), AllOk
let other = test("--budget -d:copies")
check "another compiler", other.contains("\nlengi: the stored costs are of the compiler 0.0.1 and not ")
let accepted = test("--budget:accept -d:copies")
check "accept says what has changed", accepted.startsWith("0\ntitems.nim: ok\n  blocks ")
let second = contents(File)
check "the limit stays", second.contains("steps 1000 %")
check "the compiler is a new one", lineOf(second, "compiler: "), lineOf(first, "compiler: ")
check "the new numbers", test("--budget -d:copies"), AllOk

write File, first.replace("titems.nim: ", "told.nim: ")
check "a program without numbers", test("--budget"), """101
titems.nim: not in the file with the costs
trandom.nim: ok
tthreads.nim: ok
3 programs: 2 ok, 1 failed, 0 unsupported
"""
discard test("--budget:accept")
check "a program that is gone", contents(File), first
write File, first.replace("blocks 0 %", "blocks many %")
discard test("--budget")
check "an error in the file", contents(Err), "lengi: nimcache/tbudget/costs.txt has an error in line 4\n"
discard test("--budget:accept")
check "it is not overwritten then", contents(File).contains("many")
write File, first

discard test("--budget --many-seeds:2")
check "options that do not fit", contents(Err).startsWith("lengi: --budget cannot be used with --seed")
discard test("--budget --contracts")
check "with contracts", contents(Err).startsWith("lengi: --budget cannot be used with --seed")
discard execShellCmd("bin/lengi --budget " & Folder & "/titems.nim 2>" & Err)
check "without test", contents(Err), "lengi: --budget needs `lengi test FOLDER`\n"
when defined(linux):
  if execShellCmd("bwrap --ro-bind / / true 2>/dev/null") == 0: check "in the sandbox", test("--budget --sandbox"), AllOk
  else:
    echo "tbudget: the sandbox does not work here, no test with it"
    if getEnv("LENGI_ALL_TESTS", "").len > 0: inc errors

echo "tbudget: ", errors, " errors"
if errors > 0: quit 1
