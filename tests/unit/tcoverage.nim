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
{"kind":"coverage","lines":22,"ran":17,"missed":[{"file":"lines_hooks.nim","first":15,"last":15,"uncalled":"=copy"},{"file":"lines_hooks.nim","first":20,"last":21,"uncalled":null},{"file":"lines_hooks.nim","first":34,"last":34,"uncalled":null},{"file":"lines_hooks.nim","first":36,"last":36,"uncalled":null}]}
"""
check "lengi test", "test tests/unit/coverage", """
lengi: 9 of 12 lines ran, these did not:
  shapes.nim(20-23)  largest was not called
"""
echo "tcoverage: ", errors, " errors"
if errors > 0: quit 1
