## Tests of `--growth`. Run it in the root folder of the project, after `build.sh`. The test in Nim 2 needs a compiler of
## Nim 2 in the variable `NIM`.

import std / [syncio, os, envvars, strutils]

const
  Err = "nimcache/tgrowth.err"
  Folder = "tests/unit/programs/"

{.feature: "assumeSync".}

let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tgrowth: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc growth(args: string): string =
  ## What goes to stderr.
  let code = execShellCmd("bin/lengi --nimony:" & nimony & " " & args & " >/dev/null 2>" & Err)
  result = if code == 0: "" else: "exit code " & $code & "\n"
  try: result.add readFile(Err)
  except: result.add "no output"

proc claims(text: string): string =
  ## The power and the name of each proc in the table.
  result = ""
  for line in text.splitLines():
    let name = line.find(" at ")
    if line.startsWith("  ") and name > 0:
      let words = line.substr(0, name).splitWhitespace()
      result.add words[0] & " " & words[words.len - 1] & "\n"

check "known cases", claims(growth("--growth " & Folder & "growth.nim")), """
n^3 allTriples
n^2 hasTwice
n^2 inBoth
n^2 joined
"""
check "C", claims(growth("--growth " & Folder & "growth.c")), "n^2 twice\nn^2 count\n"
if getEnv("NIM", "").len > 0:
  let text = growth("nim --growth " & Folder & "nim2/growth.nim")
  check "Nim 2", claims(text), "n^2 hasTwice\nn^2 pairsOf\n"
  check "a place in Nim 2", $text.contains("/nim2/growth.nim(13), called from "), "true"
else:
  echo "tgrowth: NIM is not set, no test of Nim 2"
  if getEnv("LENGI_ALL_TESTS", "").len > 0: inc errors
let json = growth("--growth --format:json " & Folder & "growth.nim")
check "JSON", json.substr(0, 26), "{\"kind\":\"growth\",\"checked\":"
check "a proc in JSON", $json.contains("{\"proc\":\"hasTwice\",\"file\":\"tests/unit/programs/growth.nim\",\"line\":14,\"power\":2."), "true"
check "without the option", growth(Folder & "growth.nim"), ""
let queue = growth("--growth tests/good/threads_queue.nim")
check "threads", (if queue.startsWith("lengi: "): claims(queue) else: queue), ""
check "few calls", growth("--growth " & Folder & "tgood.nim").substr(0, 67),
  "lengi: no proc has steps that grow clearly faster than its input. Of"
check "options that do not fit", growth("--growth --hooks " & Folder & "tgood.nim").substr(0, 41),
  "exit code 2\nlengi: --growth is for one run"
check "with contracts", growth("--growth --contracts " & Folder & "tgood.nim").substr(0, 41),
  "exit code 2\nlengi: --growth is for one run"
echo "tgrowth: ", errors, " errors"
if errors > 0: quit 1
