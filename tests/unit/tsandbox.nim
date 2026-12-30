## Tests of `--sandbox`, with a program that tries to change files both without it and in it. Run it in the root folder
## of the project, after `build.sh`.

import std / [syncio, os, envvars, dirs, paths, strutils]

{.feature: "assumeSync".}

type Address = object
  family, port: uint16
  ip: uint32
  rest: uint64

proc socket(family, kind, protocol: cint): cint {.importc, header: "<sys/socket.h>".}
proc listen(fd, count: cint): cint {.importc, header: "<sys/socket.h>".}
proc getsockname(fd: cint; address: pointer; size: ptr cuint): cint {.importc, header: "<sys/socket.h>".}

const
  Folder = "nimcache/tsandbox"
  Files = Folder & "/files"
  Out = Folder & "/out"
  Actions = ["create", "truncate", "chmod", "link", "rename", "mkdir", "rmdir", "symlink", "unlink", "through a link",
             "in a child", "in another program", "connect"]

var errors = 0

proc check(what, got, expected: string) =
  if got != expected:
    inc errors
    stderr.write "tsandbox: " & what & ": got\n" & got & "\nexpected\n" & expected & "\n"

proc shell(command: string): string =
  ## The exit code and all output.
  let code = execShellCmd("{ " & command & "\n} > " & Out & " 2>&1")
  result = $code & "\n"
  try: result.add readFile(Out)
  except: discard

proc freshFiles() =
  discard shell("rm -rf " & Files & " && mkdir -p " & Files & "/empty && echo keep > " & Files & "/a && echo keep > " &
                Files & "/gone && chmod 600 " & Files & "/a")

proc listing(): string = shell("cd " & Files & " && ls -lR --time-style=+ && cat a gone")

proc freePort(): int =
  ## Something listens there until the end of this program.
  let fd = socket(2'i32, 1'i32, 0'i32)
  discard listen(fd, 8'i32)
  var address = Address(family: 0'u16, port: 0'u16, ip: 0'u32, rest: 0'u64)
  var size = 16'u32
  discard getsockname(fd, addr address, addr size)
  result = int(address.port and 255'u16) * 256 + int(address.port shr 8'u16)

proc expected(answer: string): string =
  result = "0\n"
  for action in Actions: result.add action & ": " & answer & "\n"
  result.add "temporary file: done\n"

let port = $freePort()

proc probe(option, program, folder: string): string =
  let nimony = quoteShell(getEnv("NIMONY", "compiler/bin/nimony"))
  shell("bin/lengi " & option & " --nimony:" & nimony & " " & program & " \"$PWD/" & folder & "\" " & port)

proc main() =
  const Probe = "tests/unit/sandbox/probe.nim"
  try: createDir path(Folder)
  except: discard
  when defined(macosx):
    const Refused = "2\nlengi: --sandbox works only on Linux\n"
    check "only on Linux", probe("--sandbox", Probe, Files), Refused
    check "lengi test only on Linux", shell("bin/lengi test --sandbox tests/unit/programs"), Refused
  freshFiles()
  let before = listing()
  let first = probe("--sandbox", Probe, Files)
  if first.contains("lengi: --sandbox "):
    echo "tsandbox: skipped, the sandbox does not work here"
    when not defined(macosx):
      if getEnv("LENGI_ALL_TESTS", "").len > 0: inc errors
    return
  check "refused", first, expected("refused")
  check "files", listing(), before
  check "two seeds", probe("--sandbox --many-seeds:2", Probe, Files),
    expected("refused").replace("0\n", "0\nlengi: 2 seeds without an error\n")
  check "files after two seeds", listing(), before
  check "without the sandbox", probe("", Probe, Files), expected("done")
  freshFiles()
  let allowed = probe("--sandbox:" & Files, Probe, Files)
  check "allowed folder", allowed, expected("done").replace("connect: done", "connect: refused")
  check "missing folder", $probe("--sandbox:nothing", Probe, Files).startsWith("2\nlengi: no folder "), "true"
  let tests = shell("bin/lengi test --sandbox --nimony:" & quoteShell(getEnv("NIMONY", "compiler/bin/nimony")) &
                    " tests/unit/programs 2> /dev/null")
  check "lengi test", $tests.contains("4 programs: 2 ok, 2 failed, 0 unsupported"), "true"
  let endings = shell("bin/lengi test --sandbox --nimony:" & quoteShell(getEnv("NIMONY", "compiler/bin/nimony")) &
                      " tests/unit/endings 2> /dev/null")
  check "exit codes of the program", $endings.contains("4 programs: 0 ok, 3 failed, 1 unsupported"), "true"
  let compiler = " --nimony:" & quoteShell(getEnv("NIMONY", "compiler/bin/nimony")) & " "
  let orders = shell("bin/lengi --sandbox --all-orders" & compiler & "tests/good/orders_cond.nim")
  check "all orders", $(orders.startsWith("0\n") and
    orders.contains("lengi: all 16 orders of the threads were tried")), "true"
  let failing = shell("bin/lengi --sandbox --all-orders" & compiler & "tests/bad/orders_held_lock.nim")
  check "an order that fails", $(failing.startsWith("101\nlengi: order ") and failing.contains("held-lock")), "true"
  let tested = shell("mkdir -p " & Folder & "/orders && cp tests/bad/orders_held_lock.nim " &
                     Folder & "/orders/t.nim && bin/lengi test --sandbox --all-orders" &
                     compiler & Folder & "/orders 2> /dev/null")
  check "lengi test with all orders", $tested.contains("t.nim: error\n"), "true"
  const InTmp = "/tmp/lengi-tsandbox.nim"
  let line = shell("printf 'let p = alloc(8)\\ndealloc p\\ndealloc p\\n' > " & InTmp &
                   " && bin/lengi --sandbox" & compiler & InTmp & "; code=$?; rm " & InTmp & "; exit $code")
  check "a line of a program in /tmp", $line.contains("3 | dealloc p"), "true"
  check "exit code", shell("bin/lengi --sandbox tests/leng/unreachable 2> /dev/null"), "101\n"

main()
echo "tsandbox: ", errors, " errors"
if errors > 0: quit 1
