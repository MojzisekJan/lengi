## A run never uses an old result from nimcache/lengi: every change of a module, an included file, a C file, a header or an
## option shows in the next run, also if the new file has an older time. Run it in the root folder of the project, after
## `build.sh`.

import std / [syncio, os, envvars, strutils]
import "../../src/keephooks"

const Folder = "nimcache/tcache"

{.feature: "assumeSync".}

var errors = 0

proc save(name, text: string; old = false) =
  let file = Folder & "/" & name
  try: writeFile file, text
  except: inc errors
  if old and execShellCmd("touch -t 202001010000 " & file) != 0: inc errors

proc check(what, options, program, expected: string) =
  let nimony = quoteShell(getEnv("NIMONY", "../../compiler/bin/nimony"))
  let code = execShellCmd("cd " & Folder & " && ../../bin/lengi --nimony:" & nimony & " " & options & " " & program &
                          " > out.txt 2>&1")
  var got = try: readFile(Folder & "/out.txt") except: "no output"
  got = $code & " " & got.strip
  if got != expected:
    inc errors
    stderr.write "tcache: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

const Main = """
import std/syncio
import helper
include part
{.compile: "k.c".}
type S {.importc: "struct S", header: "s.h".} = object
  v {.importc: "v".}: cint
proc k(): cint {.importc: "k".}
const Word {.strdefine.} = "none"
echo "$1 ", one(), " ", Part, " ", k(), " ", sizeof(S), " ", Word, " ", defined(foo)
"""

discard execShellCmd("rm -rf " & Folder & " && mkdir -p " & Folder)
save "m.nim", Main.replace("$1", "a")
save "helper.nim", "proc one*(): int = 1\n"
save "part.nim", "const Part = 1\n"
save "k.c", "#include \"k.h\"\nint k(void) { return K; }\n"
save "k.h", "#define K 1\n"
save "s.h", "struct S { int v; };\n"
check "the first run", "", "m.nim", "0 a 1 1 1 4 none false"
save "m.nim", Main.replace("$1", "b"), old = true
check "the program", "", "m.nim", "0 b 1 1 1 4 none false"
save "helper.nim", "proc one*(): int = 2\n"
check "a module", "", "m.nim", "0 b 2 1 1 4 none false"
save "helper.nim", "proc one*(): int = 3\n", old = true
check "a module with an older time", "", "m.nim", "0 b 3 1 1 4 none false"
save "part.nim", "const Part = 2\n", old = true
check "an included file", "", "m.nim", "0 b 3 2 1 4 none false"
save "k.c", "#include \"k.h\"\nint k(void) { return K + 1; }\n", old = true
check "a C file", "", "m.nim", "0 b 3 2 2 4 none false"
save "k.h", "#define K 5\n", old = true
check "a header of a C file", "", "m.nim", "0 b 3 2 6 4 none false"
save "s.h", "struct S { long x; int v; };\n", old = true
check "a header of a struct", "", "m.nim", "0 b 3 2 6 16 none false"
check "an option", "-d:foo -d:Word=x", "m.nim", "0 b 3 2 6 16 x true"
check "without the option", "", "m.nim", "0 b 3 2 6 16 none false"
save "helper.nim", "proc one*(): int = oops\n"
check "a module with an error", "", "missing.nim", "2 lengi: no file missing.nim"
discard execShellCmd("cd " & Folder & " && ../../bin/lengi --nimony:" &
                     quoteShell(getEnv("NIMONY", "../../compiler/bin/nimony")) & " m.nim > out.txt 2>&1")
save "helper.nim", "proc one*(): int = 3\n", old = true
check "the old module is back after an error", "", "m.nim", "0 b 3 2 6 16 none false"

save "q.c", "#include <stdio.h>\n#include \"k.h\"\nint main(void) { printf(\"%d %d\\n\", K, Z); }\n"
check "a program in C", "--c-option:-DZ=1", "q.c", "0 5 1"
save "k.h", "#define K 6\n", old = true
check "a header of a program in C", "--c-option:-DZ=1", "q.c", "0 6 1"
check "an option of the preprocessor", "--c-option:-DZ=2", "q.c", "0 6 2"

# Two starts at the same time. The compiler of this test notes when it begins and ends.
save "together.nim", "import std/syncio\nproc change(x: var int) = x = x + 1\nvar n = 0\nchange n\necho n\n"
save "compiler", "#!/bin/sh\necho begin >> order.txt\n" & quoteShell(getEnv("NIMONY", "../../compiler/bin/nimony")) &
  " \"$@\"\ncode=$?\nsleep 1\necho end >> order.txt\nexit $code\n"
const Start = "../../bin/lengi --nimony:./compiler --exclusive together.nim"
discard execShellCmd("cd " & Folder & " && chmod +x compiler && (" & Start & " > one.txt 2>&1 & " & Start &
                     " > two.txt 2>&1; wait)")
let order = try: readFile(Folder & "/order.txt") except: ""
if order.len == 0 or order.replace("begin\nend\n", "").len > 0:
  inc errors
  stderr.write "tcache: two starts compile at the same time:\n" & order
for name in ["one.txt", "two.txt"]:
  let got = try: readFile(Folder & "/" & name) except: "no output"
  if got != "1\n":
    inc errors
    stderr.write "tcache: two starts at the same time: got\n" & got & "\n"

# lengi cannot change one of two files of the compiler: neither may stay changed, and the next start works.
save "first.nim", "proc one*(x: var int) = x = x + 1\n"
save "second.nim", "proc two*(x: var int) = x = x + 2\n"
for module in ["first", "second"]:
  save "both.nim", "import std/syncio\nimport first, second\nvar n = 0\none n\ntwo n\necho n\n"
  save "locking", "#!/bin/sh\n" & quoteShell(getEnv("NIMONY", "../../compiler/bin/nimony")) & """ "$@" || exit 1
cd nimcache/lengi/both-*-exclusive && mkdir -p saved && cp *.s.nif saved && chmod a-w $(grep -l 'proc :""" &
    (if module == "first": "one" else: "two") & ".' *.s.nif)\n"
  let differ = execShellCmd("cd " & Folder & """ && rm -rf nimcache/lengi/both-* && chmod +x locking &&
    ! ../../bin/lengi --nimony:./locking --exclusive both.nim > out.txt 2>&1 && grep -q "cannot change the files" out.txt &&
    cd nimcache/lengi/both-*-exclusive && for f in *.s.nif; do cmp $f saved/$f || exit 1; done""")
  if differ != 0:
    inc errors
    stderr.write "tcache: a file stays changed when that of " & module & " cannot be changed\n"
  check "the start after that", "--exclusive", "both.nim", "0 3"

when defined(linux):     # there is no /dev/full elsewhere
  if execShellCmd("ln -s /dev/full " & Folder & "/full") != 0 or rewrite(Folder & "/full", "a") or
      execShellCmd("test -L " & Folder & "/full") == 0:
    inc errors
    stderr.write "tcache: a file on a full disk is kept\n"

echo "tcache: ", errors, " errors"
if errors > 0: quit 1
