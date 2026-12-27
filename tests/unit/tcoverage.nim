## Tests of `--coverage`. Run it in the root folder of the project, after `build.sh`.

import std / [syncio, os, envvars, strutils]

const
  Out = "nimcache/tcoverage.out"
  Folder = "tests/unit/programs/"

{.feature: "assumeSync".}

let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
var errors = 0

proc missed(args: string): string =
  ## The list that `--coverage` prints, with short names of the files.
  let code = execShellCmd("bin/lengi --nimony:" & nimony & " --coverage " & args & " >/dev/null 2>" & Out)
  result = if code == 0: "" else: "exit code " & $code & "\n"
  let folder = getEnv("PWD", "") & "/" & Folder
  var shown = false
  try:
    for line in splitLines(readFile(Out)):
      if line.contains(" ran") or line.startsWith("{"): shown = true
      if shown and line.len > 0: result.add line.replace(folder, "").replace(Folder, "") & "\n"
  except: result.add "no output"

proc check(what, args, expected: string) =
  let got = missed(args)
  if got != expected:
    inc errors
    stderr.write "tcoverage: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

check "one run", Folder & "lines.nim", """
lengi: 25 of 38 lines ran, these did not:
  lines.nim(10-11)  echo "large"
  lines.nim(13)     echo "negative"
  lines.nim(17-20)  neverCalled was not called
  lines.nim(36-38)  except:
  lines.nim(43)     echo "not"
  shapes.nim(12)    result = 3 * s.r * s.r
  shapes.nim(17)    unusedHere was not called
"""
check "a second run of the same program", "--many-seeds:3 " & Folder & "lines.nim", """
lengi: 25 of 38 lines ran, these did not:
  lines.nim(10-11)  echo "large"
  lines.nim(13)     echo "negative"
  lines.nim(17-20)  neverCalled was not called
  lines.nim(36-38)  except:
  lines.nim(43)     echo "not"
  shapes.nim(12)    result = 3 * s.r * s.r
  shapes.nim(17)    unusedHere was not called
"""
check "hooks and branches", Folder & "lines_hooks.nim", """
lengi: 17 of 22 lines ran, these did not:
  lines_hooks.nim(15)     =copy was not called
  lines_hooks.nim(20-21)  let q = Never(s: @["1"])
  lines_hooks.nim(34)     of 0: echo "none"
  lines_hooks.nim(36)     else: discard
"""
for option in ["", "--contracts "]:
  check "calls that the compiler has proven " & option, option & Folder & "lines_split.nim", """
lengi: 3 of 5 lines ran, these did not:
  lines_split.nim(7)   never was not called
  lines_split.nim(11)  echo never(1)
"""
check "what is taken for granted", Folder & "lines_granted.nim", """
lengi: 9 of 14 lines ran, these did not:
  lines_granted.nim(3)      proc bits(x: float): uint64 = cast[uint64](x)
  lines_granted.nim(15)     unused was not called
  lines_granted.nim(20-21)  let q = addr k
  lines_granted.nim(23)     echo bits(1.5)
lengi: nothing tested these assumptions, see --contracts:
  lines_granted.nim(10)  {.assume: n < 10.}
lengi: these lines with `cast`, `addr` or an index into a pointer did not run:
  lines_granted.nim(3)  proc bits(x: float): uint64 = cast[uint64](x)
  lines_granted.nim(15)  result = c[1]
  lines_granted.nim(20)  let q = addr k
"""
check "what is taken for granted, with the contracts tested", "--contracts --format:json " & Folder & "lines_granted.nim", """
{"note":"contracts","procs":0,"skipped":[]}
{"kind":"coverage","lines":14,"ran":9,"missed":[{"file":"lines_granted.nim","first":3,"last":3,"uncalled":null},{"file":"lines_granted.nim","first":15,"last":15,"uncalled":"unused"},{"file":"lines_granted.nim","first":20,"last":21,"uncalled":null},{"file":"lines_granted.nim","first":23,"last":23,"uncalled":null}],"untested":[],"unsafe":[{"file":"lines_granted.nim","line":3},{"file":"lines_granted.nim","line":15},{"file":"lines_granted.nim","line":20}]}
"""
check "C", Folder & "lines.c", """
lengi: 9 of 16 lines ran, these did not:
  lines.c(5-7)    never was not called
  lines.c(13-15)  puts("two");
  lines.c(19)     puts("five");
"""
check "child processes", Folder & "lines_again.nim", """
lengi: 15 of 18 lines ran, these did not:
  lines_again.nim(9)   nowhere was not called
  lines_again.nim(12)  else: nowhere()
  lines_again.nim(24)  except: echo "failed"
"""
check "JSON", "--format:json " & Folder & "lines_hooks.nim", """
{"kind":"coverage","lines":22,"ran":17,"missed":[{"file":"lines_hooks.nim","first":15,"last":15,"uncalled":"=copy"},{"file":"lines_hooks.nim","first":20,"last":21,"uncalled":null},{"file":"lines_hooks.nim","first":34,"last":34,"uncalled":null},{"file":"lines_hooks.nim","first":36,"last":36,"uncalled":null}],"untested":[],"unsafe":[]}
"""
check "lengi test", "test tests/unit/coverage", """
lengi: 9 of 12 lines ran, these did not:
  shapes.nim(20-23)  largest was not called
"""
echo "tcoverage: ", errors, " errors"
if errors > 0: quit 1
