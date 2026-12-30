## A program does not reach the memory of lengi or a foreign process, and a cache that somebody else has made does not
## lead lengi to a file elsewhere. All files are in a new temporary folder, which is deleted at the end. Run it in the
## root folder of the project, after `build.sh`.

import std / [syncio, os, envvars, strutils]
import "../../src/platform"
import "../../src/cheaders"
import "../../src/cachefiles"

{.feature: "assumeSync".}

const
  Start = "/tmp/lengi-limits-"
  Keep = "keep me\n"

var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tlimits: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc newFolder(): string =
  result = Start & "XXXXXX"
  if hostMakeFolder(cast[pointer](result.toCString)) == nil or result.len != Start.len + 6 or result.contains("XXXXXX"):
    quit "tlimits: cannot make a temporary folder", 1

let root = getEnv("PWD", "")
if not root.startsWith("/") or not fileExists(root & "/bin/lengi"): quit "tlimits: start it in the root folder", 1
let folder = newFolder()
let work = folder & "/work"
let victim = folder & "/victim"
let lengi = quoteShell(root & "/bin/lengi") & " "
let beyond = quoteShell(root & "/tests/unit/programs/c/beyond.c") & " "

proc contents(file: string): string =
  try: readFile(file) except: "missing"

proc save(file, text: string) =
  try: writeFile file, text
  except: inc errors

proc shell(command: string): int =
  ## In the work folder. The output goes to the files `out` and `err`.
  execShellCmd("cd " & work & " && { " & command & "\n} > " & folder & "/out 2> " & folder & "/err < /dev/null")

proc outcome(command: string): string =
  ## The exit code, stdout, and the first line of stderr.
  result = $shell(command) & "\n" & contents(folder & "/out")
  let err = contents(folder & "/err")
  let ending = err.find('\n')
  result.add if ending < 0: err else: err.substr(0, ending)

proc fresh() =
  discard execShellCmd("rm -rf " & work & " " & victim)
  discard execShellCmd("mkdir " & work & " " & victim & " " & victim & "/empty")
  save victim & "/kept.p.nif", Keep
  save work & "/p.c", "int main(void) { return 0; }\n"
  save work & "/v.nim", "echo \"hi\"\n"

proc planted(what, command, change: string; isRefused = true) =
  ## `command` makes the cache, then `change` runs in its folder `$b`, and the next `command` must leave the files of
  ## the victim alone.
  fresh()
  discard shell(command)
  let enter = "b=$(ls -d \"$PWD\"/nimcache/lengi/?-*) && [ -d \"$b\" ] && cd \"$b\" && "
  check what & ", the change", $shell(enter & change), "0"
  let code = shell(command)
  check what & ", the file", contents(victim & "/kept.p.nif"), Keep
  check what & ", the folder", $execShellCmd("[ -z \"$(ls -A " & victim & "/empty)\" ]"), "0"
  if isRefused:
    check what & ", the exit code", $code, "2"
    let err = contents(folder & "/err")
    if not err.contains(" is a link or no plain file"): check what & ", the message", err, "that it is a link"

proc testCache() =
  const
    Sandbox = when defined(linux): "--sandbox " else: ""
    C = Sandbox & "p.c"
    Nimony = Sandbox & "--nimony:false v.nim"
    Nim = "nim " & Sandbox & "--nim:false v.nim"
  let file = victim & "/kept.p.nif"
  let inC = lengi & C
  let whole = "../../.."
  planted "the build file of C", inC, "ln -sf " & file & " c/p.final.build.nif"
  planted "a second name of the build file", inC, "ln -f " & file & " c/p.final.build.nif"
  planted "the folder of the build file", inC, "rm -r c && ln -s " & victim & "/empty c"
  planted "the folder of the start file", inC, "rm -rf c/p/start && ln -s " & victim & "/empty c/p/start"
  planted "the folder of the program", inC, "cd .. && rm -r \"$b\" && ln -s " & victim & "/empty \"$b\""
  planted "the folder lengi", inC,
    "cd " & whole & " && rm -r nimcache/lengi && ln -s " & victim & "/empty nimcache/lengi"
  planted "the folder nimcache", inC, "cd " & whole & " && rm -r nimcache && ln -s " & victim & "/empty nimcache"
  planted "a pipe", inC, "mkfifo c/pipe"
  for (name, options) in [("Nimony", Nimony), ("Nim", Nim)]:
    let command = lengi & options
    planted "the messages of " & name, command, "ln -sf " & file & " compile.log"
    planted "a file of " & name, command, "ln -s " & file & " other.s.nif"
    planted "a folder of " & name, command, "rm -rf nim && ln -s " & victim & "/empty nim"
  planted "a list with a whole path", lengi & Nimony, "printf '1\\t%s\\tv.nim\\n' " & file & " > sources.txt", false
  planted "a list with a path upwards", lengi & Nimony,
    "printf '1\\t%s\\tv.nim\\n' \"nimcache/lengi/${b##*/}/../../../../victim/kept.p.nif\" > sources.txt", false
  fresh()
  check "a good cache", outcome(lengi & "p.c; " & lengi & "p.c"), "0\n"

proc testFiles() =
  fresh()
  let file = victim & "/kept.p.nif"
  let name = work & "/name"
  discard shell("ln -s " & file & " name")
  check "a new file", $createNew(name) & " " & contents(name) & " " & contents(file), "true  " & Keep
  discard shell("ln -sf " & file & " name")
  check "another text", $replaceFile(name, "new") & " " & contents(name) & " " & contents(file), "true new " & Keep
  check "a file in the cache", $isInside("a/b/c.p.nif", "a/b"), "true"
  for other in ["a/bc.p.nif", "a/b/../c.p.nif", "a/b/..", "/a/b/c.p.nif", ""]:
    check "a file outside of the cache " & other, $isInside(other, "a/b"), "false"
  check "an escape", unescaped("a\\3Ab"), "a:b"
  for text in ["a\\ZZb", "a\\3Zb", "a\\Z3b", "a\\3"]: check "a wrong escape", unescaped(text), text

proc testBuildFile() =
  fresh()
  discard shell("mkdir e")
  save work & "/e.final.build.nif", "(.nif27)\n(stmts (cprogram) (nim ))\n"
  check "a build file without the library of Nim", outcome(lengi & "e"),
    "2\nlengi: the build file of e does not name the library of Nim\n"

proc testPipes() =
  ## A pipe among the files of a program: nobody writes to it, so a read would wait forever.
  fresh()
  const Limit = "perl -e 'alarm 20; exec @ARGV' "       # macOS has no timeout command
  discard shell("mkdir d && mkfifo d/a.c.nif")
  check "a pipe among the modules", outcome(Limit & lengi & "d"), "2\nlengi: d/a.c.nif is no plain file\n"
  save work & "/v.nim", "import std/syncio\nproc f() =\n  var p = alloc(8)\n  echo p != nil\nf()\n"
  discard shell(lengi & "v.nim && cp -r nimcache/lengi/v-*/c/v* .")
  discard shell("d=$(ls -d v*/ | head -n 1) && mv $d w && rm -f *.final.build.nif && mkfifo w.final.build.nif w/a.s.nif")
  check "a pipe as the build file", outcome(Limit & lengi & "w"), "0\ntrue\n"
  discard shell("rm v.nim && mkfifo v.nim")
  check "a pipe as the source", $outcome(Limit & lengi & "--leaks w").contains("error: leak"), "true"

proc error(text: string): string = "lengi: error: " & text & "\n"

proc testCalls() =
  fresh()
  let run = lengi & beyond
  check "a FILE as DIR", outcome(run & "a"), "101\n" & error("bad-call: readdir of a pointer that is no open DIR")
  check "free of a FILE", outcome(run & "b"), "101\n" & error("invalid-free: free of an open FILE")
  check "realloc of a FILE", outcome(run & "c"), "101\n" & error("invalid-free: realloc of an open FILE")
  check "a library that does not exist", outcome(run & "d ./libnone.so"), "0\n1\n"
  save work & "/lib.c", "#include <unistd.h>\n" &
    "__attribute__((constructor)) static void start(void) { write(1, \"runs\\n\", 5); }\n"
  check "a library", $shell("cc -shared -fPIC -o libown.so lib.c"), "0"
  check "a library that exists", outcome(run & "d ./libown.so"),
    "103\n" & error("unsupported: a call of dlopen for ./libown.so")
  check "a signal to a parent that has ended", outcome(run & "e"), "0\n-1 1\n"
  check "a signal to the process behind it", outcome(run & "f"),
    "103\n" & error("unsupported: kill of a process that this program has not started")
  check "an option with a number", outcome(run & "h"), "0\n0\n"

proc testLinux() =
  let run = lengi & beyond
  discard shell("mkdir in && printf 5 > in/\"$(printf 'x\\033[31my')\"")
  discard shell(lengi & "--inputs:in " & beyond & "g")
  let shown = contents(folder & "/out")
  if shown.contains("\e") or not shown.contains("in/x\\x1b[31my: "):
    check "the name of an input", shown, "without colours"      # `--inputs` needs Linux
  check "a FILE as a converter", outcome(run & "i"),
    "101\n" & error("bad-call: iconv_close of a pointer that is no open converter")
  check "open of the own memory", outcome(run & "j"),
    "103\n" & error("unsupported: open of the memory of a process in /proc")
  check "fopen of the own memory", outcome(run & "k"),
    "103\n" & error("unsupported: fopen of the memory of a process in /proc")
  check "an option with a pointer", outcome(run & "l"),
    "103\n" & error("unsupported: setsockopt with option 26 of level 1")
  discard shell("mkfifo pipe")
  check "notes of the program", $shell("timeout 60 " & lengi & "--coverage " & beyond & "m \"$PWD/pipe\""), "0"
  let notes = contents(folder & "/err")
  if not notes.contains(" lines ran") or not notes.contains("/pipe(") or notes.contains("9999999999"):
    check "the list of the lines", notes, "all lines, and the pipe without a text"

testCache()
testFiles()
testPipes()
testBuildFile()
testCalls()
when defined(linux): testLinux()
discard execShellCmd("rm -rf " & quoteShell(folder))
echo "tlimits: ", errors, " errors"
if errors > 0: quit 1
