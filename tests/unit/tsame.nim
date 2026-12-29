## Tests of `lengi same`. Run it in the root folder of the project, after `build.sh`. Linux only.
## The test in Nim 2 needs a compiler of Nim 2 in the variable `NIM`.

import std / [syncio, os, envvars, strutils]

const
  Err = "nimcache/tsame.err"
  Folder = "tests/unit/same/"

{.feature: "assumeSync".}

let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tsame: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc same(args: string; input = "</dev/null"; command = "same"): string =
  ## The exit code and stderr, without the folder, the time and the last lines with the command.
  let code = execShellCmd("bin/lengi " & command & " --nimony:" & nimony & " " & args & " " & input & " 2>" & Err)
  result = $code & "\n"
  let text = try: readFile(Err) except: "no output"
  for line in text.splitLines():
    if line.len == 0 or line.startsWith("lengi: found after") or line.startsWith("lengi: repeat with: ") or
        line.startsWith("lengi: there is no sandbox") or line.endsWith(" branches") and line[7] in {'0'..'9'}: continue
    result.add line.replace(Folder, "") & "\n"

proc pair(a, b: string): string = Folder & a & " " & Folder & b

check "another output", same(pair("old.nim", "new.nim")), """101
lengi: the outputs differ in line 1
  old.nim  "2"
  new.nim  "1"
lengi: input: ",", saved as new-2dac1cd6.input
"""
check "the input again", same("--runs:1 " & pair("old.nim", "new.nim"), "< new-2dac1cd6.input"), """101
lengi: the outputs differ in line 1
  old.nim  "2"
  new.nim  "1"
lengi: input: ",", saved as new-2dac1cd6.input
"""
check "another exit code", same("--runs:4000 " & pair("old.nim", "quits.nim")), """101
lengi: old.nim ends with exit code 0, quits.nim ends with exit code 3
lengi: input: "=x", saved as quits-2dac19d6.input
"""
check "an error in the new version", same("--runs:4000 " & pair("old.nim", "behind.nim")).substr(0, 106), """101
lengi: old.nim ends with exit code 0, behind.nim ends with the report out-of-bounds
lengi: error: out-o"""
check "an error in colour", same("--runs:4000 --color:always " & pair("old.nim", "behind.nim")).splitLines()[1],
  "lengi: old.nim ends with exit code 0, behind.nim ends with the report out-of-bounds"
check "a given input is made shorter", same("--runs:1 " & pair("old.nim", "quits.nim"), "< " & Folder & "example"), """101
lengi: old.nim ends with exit code 0, quits.nim ends with exit code 3
lengi: input: "=x", saved as quits-2dac19d6.input
"""
proc start(text: string): string = text.substr(0, text.find(". ") + 1)
check "the same program", start(same("--runs:300 " & pair("old.nim", "old.nim"))), "0\nlengi: no difference. "
check "input that nobody reads", same("--time:20 " & Folder & "../programs/tgood.nim " & Folder & "../programs/tgood.nim").
  substr(0, 60), "0\nlengi: no difference. Neither program reads stdin, so other"
check "as a file", same("--runs:4000 " & pair("file_old.nim", "file_new.nim") & " @@"), """101
lengi: the outputs differ in line 1
  file_old.nim  "1"
  file_new.nim  "0"
lengi: input: "0", saved as file_new-2dac1cd6.input
"""
check "random output", same("--runs:100 " & pair("random.nim", "old.nim")).substr(0, 73), """2
lengi: random.nim has written something else in two runs with the input """
check "C", same(pair("old.c", "new.c")), """101
lengi: the outputs differ in line 1
  old.c  "3"
  new.c  "2"
lengi: input: ",,", saved as new-2dac1cd6.input
"""
if getEnv("NIM", "").len > 0:
  check "Nim 2", same(pair("nim2/old.nim", "nim2/new.nim"), command = "nim same"), """101
lengi: the outputs differ in line 1
  nim2/old.nim  "3"
  nim2/new.nim  "2"
lengi: input: ",,", saved as new-2dac1cd6.input
"""
else:
  echo "tsame: NIM is not set, no test of Nim 2"
  if getEnv("LENGI_ALL_TESTS", "").len > 0: inc errors
check "contracts", same("--contracts --runs:2000 " & pair("half_old.nim", "half_new.nim")).substr(0, 158),
  """101
lengi: half_old.nim ends with exit code 0, half_new.nim ends with the report broken-contract
lengi: error: broken-contract: half breaks its ensures: result"""
check "contracts in C", same("--contracts " & pair("old.c", "new.c")),
  "2\nlengi: --hooks, --laws, --contracts and --exclusive are for programs in Nimony\n"
check "one program", same(Folder & "old.nim").substr(0, 1), "2\n"
check "no file", same(pair("old.nim", "none.nim")), "2\nlengi: no file none.nim\n"
for name in ["new-2dac1cd6", "quits-2dac19d6", "file_new-2dac1cd6", "behind-2dac1ad6", "half_new-2dac1ad6"]:
  discard execShellCmd("rm -f " & name & ".input")
echo "tsame: ", errors, " errors"
if errors > 0: quit 1
