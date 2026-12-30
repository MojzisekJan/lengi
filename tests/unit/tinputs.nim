## Tests of `--inputs` and `lengi fuzz`. Run it in the root folder of the project, after `build.sh`.

import std / [syncio, os, envvars, strutils]
import "../../src/platform"
import "../../src/inputs"
import "../../src/hostfiles"
import "../../src/fuzz"

const
  Out = "nimcache/tinputs.out"
  Err = "nimcache/tinputs.err"
  Program = "tests/unit/programs/settings.nim"
  Inputs = "tests/unit/inputs"

{.feature: "assumeSync".}

var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tinputs: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc contents(file: string): string =
  result = ""
  try: result = readFile(file)
  except: discard

proc lengi(args: string; input = "/dev/null"): string =
  ## The exit code and stdout.
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  let code = execShellCmd("bin/lengi " & args.replace("OPT", "--nimony:" & nimony) & " <" & input & " >" & Out &
                          " 2>" & Err)
  result = $code & "\n" & contents(Out)

proc lines(starts: openArray[string]): string =
  ## Those of stderr that begin like one of `starts`.
  result = ""
  for line in splitLines(contents(Err)):
    for start in starts:
      if line.startsWith(start): result.add line & "\n"

when defined(macosx):
  echo "tinputs: skipped, macOS has neither --inputs nor fuzz"
  quit 0

check "inputs", lengi("OPT --inputs:" & Inputs & " " & Program), """101
tests/unit/inputs/2-percent: error
tests/unit/inputs/4-percent-again: same as tests/unit/inputs/2-percent
tests/unit/inputs/5-no-digits: error
width of 0 digits, the first is 
5 inputs: 2 ok, 3 failed, 0 unsupported, 2 different reports
"""
check "reports", lines(["lengi: error"]), """
lengi: error: out-of-bounds: 1-byte read at offset 3 of heap block of 3 bytes
lengi: error: panic: a check in the program failed
"""
check "one good file", lengi("OPT --inputs:" & Inputs & "/1-good " & Program),
  "0\n1 input: 1 ok, 0 failed, 0 unsupported\n"
check "no files", lengi("OPT --inputs:tests/unit/nothing " & Program), "2\n"
check "together", lengi("test OPT --inputs:" & Inputs & " " & Program), "2\n"
check "a file name", lengi("OPT --inputs:" & Inputs & " tests/unit/programs/readfile.nim @@"), """101
tests/unit/inputs/5-no-digits: error
5 inputs: 4 ok, 1 failed, 0 unsupported, 1 different report
"""
discard execShellCmd("rm -rf nimcache/unread && mkdir -p nimcache/unread && cp " & Inputs & "/1-good nimcache/unread/1 && " &
  "ln -s nothing nimcache/unread/2 && cp " & Inputs & "/5-no-digits nimcache/unread/3")
check "a file that cannot be read", lengi("OPT --inputs:nimcache/unread tests/unit/programs/readfile.nim @@"), """101
nimcache/unread/3: error
3 inputs: 1 ok, 1 failed, 0 unsupported, 1 not read, 1 different report
"""
check "its message", lines(["lengi: cannot"]), "lengi: cannot read nimcache/unread/2\n"
discard execShellCmd("rm nimcache/unread/3")
check "no error and a file that cannot be read", lengi("OPT --inputs:nimcache/unread tests/unit/programs/readfile.nim @@"),
  "2\n2 inputs: 1 ok, 0 failed, 0 unsupported, 1 not read\n"
check "without input", lengi("OPT --inputs:" & Inputs & " tests/unit/programs/silent.nim"), "2\n"

proc failingInput(): string =
  ## The name of the file that the last search has saved.
  let command = lines(["lengi: repeat with: "]).strip()
  result = command.substr(command.rfind(' ') + 1)

proc search(options: string; program = Program): string =
  ## The kind of the error, the failing input, and what a plain run makes of it.
  result = lengi("fuzz OPT " & options & " " & program)
  let file = failingInput()
  result.add lines(["lengi: error"])
  if file.len == 0: return
  result.add contents(file) & "\n"
  let again = lengi("OPT " & program, file)
  result.add if again.startsWith("0\n"): "a plain run is good\n" else: "a plain run fails\n"
  discard execShellCmd("rm -f " & quoteShell(file))

let first = search("--runs:20000 --seed:1")
check "fuzz finds an error", $(first.startsWith("101\n") and first.endsWith("a plain run fails\n")), "true"
check "the same search again", search("--runs:20000 --seed:1"), first
discard lengi("fuzz OPT --runs:1000 tests/unit/programs/decode.nim")
let input = lines(["lengi: input: "])
# `%` reads the first missing byte and `%0` the second one. The code of the compiler decides which error is found first.
proc isExample(text: string): bool = text == "%" or text == "%0"
let example = input.substr(0, input.find(", saved") - 1)
check "the example of the guide", (if example == "lengi: input: \"%\"" or example == "lengi: input: \"%0\"": "good" else: example), "good"
discard execShellCmd("rm -f " & quoteShell(failingInput()))
let kept = search("--runs:1000", "tests/unit/programs/kept_lock.nim")
let isKept = kept.find("lengi: error: held-lock") > 0 and kept.endsWith("a plain run fails\n")
check "a lock that is kept", $isKept, "true"
check "no error", lengi("fuzz OPT --runs:300 tests/unit/programs/tgood.nim"), "0\n"

proc answered(text: string): string =
  ## What the process outside of the sandbox takes from this answer.
  let file = hostMemoryFile()
  var options, name, input = ""
  if not writeAll(file, text): return "cannot write"
  if not readAnswer(file, Repeat(steps: "--max-steps:5", heap: ""), options, name, input): return "refused"
  result = options & "|" & name & "|" & input

check "answer", answered("\n0123abcd\na\nb"), "|0123abcd|a\nb"
check "answer with a limit", answered("--max-steps:5\n0123abcd\n"), "--max-steps:5|0123abcd|"
for text in ["", "\n", "\n0123abcd", "X; echo Y\n0123abcd\na", "--max-steps:6\n0123abcd\na", "\n../../ab\na",
             "\n0123ABCD\na", "\n0123abcde\na"]:
  check "changed answer " & escape(text), answered(text), "refused"

# a program that writes its own answer, and has a link with the name of the input that it wants to be saved
discard execShellCmd("echo old > nimcache/kept.txt && ln -sf nimcache/kept.txt change_answer-aaaaaaaa.input")
check "a program that changes the answer", lengi("fuzz OPT --runs:20 tests/unit/programs/change_answer.nim"), "0\n"
check "nothing is saved", lines(["lengi: input", "lengi: repeat"]), ""
check "the target of the link", contents("nimcache/kept.txt"), "old\n"
discard execShellCmd("rm -f change_answer-aaaaaaaa.input")

# the name of the failing input is a link
discard lengi("fuzz OPT --runs:1000 tests/unit/programs/decode.nim")
let saved = failingInput()
discard execShellCmd("rm -f " & quoteShell(saved) & " && ln -s nimcache/kept.txt " & quoteShell(saved))
discard lengi("fuzz OPT --runs:1000 tests/unit/programs/decode.nim")
check "a link is replaced", (if isExample(contents(saved)): "good" else: contents(saved)), "good"
check "its target", contents("nimcache/kept.txt"), "old\n"
discard execShellCmd("rm -f " & quoteShell(saved))

check "a run that waits", lengi("fuzz OPT --time:2 tests/unit/programs/wait_long.nim"), "0\n"
check "its input", lines(["lengi: the last run"]), "lengi: the last run was still waiting, its input: \"\"\n"

echo "tinputs: ", errors, " errors"
if errors > 0: quit 1
