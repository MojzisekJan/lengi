## Tests of programs in C and in Nim 2. Run it in the root folder of the project, after `build.sh`. The part for Nim 2 needs
## a compiler of Nim 2 in the variable `NIM`.

import std / [syncio, os, envvars, strutils]

const
  Out = "nimcache/tcprogram.out"
  Folder = "tests/unit/programs"

{.feature: "assumeSync".}

var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tcprogram: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc lengi(args: string; lines = 100): string =
  ## The exit code and the first lines of stdout and stderr.
  result = $execShellCmd("bin/lengi " & args & " >" & Out & " 2>&1") & "\n"
  var left = lines
  try:
    for line in splitLines(readFile(Out)):
      if left == 0 or line.len == 0: break
      result.add line.replace(getEnv("PWD", "") & "/", "") & "\n"
      dec left
  except: result.add "no output"

check "several files, options and arguments",
  lengi("--leaks --c-file:" & Folder & "/c/add.c --c-option:-DEXTRA=10 " & Folder & "/c/words.c a \"b c\""),
  "3\na b c hello 12 llo\n"
check "a macro that is missing", lengi("--c-file:" & Folder & "/c/add.c " & Folder & "/c/words.c", 0), "103\n"
check "an error in C", lengi(Folder & "/c/bounds.c", 3),
  "101\nlengi: error: out-of-bounds: 4-byte write at offset 16 of heap block of 16 bytes\n" &
  "  at " & Folder & "/c/bounds.c(4, 33) in main\n" &
  "    4 |   for (int i = 0; i <= 4; i++) p[i] = i;\n"
check "C without main", lengi(Folder & "/c/add.c", 0), "2\n"
check "a missing file", lengi(Folder & "/c/none.c"), "2\nlengi: no file " & Folder & "/c/none.c\n"
check "hooks in C", lengi("--hooks " & Folder & "/c/bounds.c"),
  "2\nlengi: --hooks, --laws and --exclusive are for programs in Nimony\n"

if getEnv("NIM", "").len > 0:
  check "an error in Nim 2", lengi("nim " & Folder & "/nim2/bounds.nim", 6),
    "101\nlengi: error: out-of-bounds: 8-byte write at offset 32 of heap block of 32 bytes\n" &
    "  at " & Folder & "/nim2/bounds.nim(5) in fill\n    5 |     b.data[i] = i\n" &
    "  called from " & Folder & "/nim2/bounds.nim(8) in main\n" &
    "  called from " & Folder & "/nim2/bounds.nim(10) in the top level of bounds.nim\n" &
    "  allocated at " & Folder & "/nim2/bounds.nim(7)\n"
  check "a global in Nim 2", lengi("nim " & Folder & "/nim2/global.nim"),
    "101\nlengi: error: out-of-bounds: 4-byte write at offset 12 of global plain of 12 bytes\n" &
    "  at " & Folder & "/nim2/global.nim(4) in fill\n    4 |   for i in 0 ..< n: p[i] = int32(i)\n" &
    "  called from " & Folder & "/nim2/global.nim(6) in the top level of global.nim\n" &
    "  help: check the index and the size that was allocated. Raw pointers and slices of them have no bounds checks.\n"
  check "tables and hashes", lengi("nim --leaks --mm:orc -d:release " & Folder & "/nim2/tables.nim"),
    "0\n5 4328536765788902069 -8347672646840470193 -3187588326247851814 3\n"
  check "programs that osproc starts", lengi("nim --leaks --mm:orc " & Folder & "/nim2/processes.nim"),
    "0\n(output: \"out\\nerr\\n\", exitCode: 3)\nthrough a pipe\n0\nvalue\n/\n"
  check "lines of Nim 2 that did not run", lengi("nim --coverage " & Folder & "/nim2/lines.nim"),
    "0\nFEW\nlengi: 8 of 9 lines ran, these did not:\n  " & Folder & "/nim2/lines.nim(10)  echo \"nine\"\n"
  check "a data race in Nim 2", lengi("nim " & Folder & "/nim2/race.nim", 1),
    "101\nlengi: error: data-race: read of 8 bytes of global total of 8 bytes races with the write by thread 1\n"
  check "an option that nobody knows", lengi("nim --leakz " & Folder & "/nim2/race.nim", 0), "2\n"
else: echo "tcprogram: NIM is not set, no tests of Nim 2"
echo "tcprogram: ", errors, " errors"
if errors > 0: quit 1
