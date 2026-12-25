## Tries to change the files in the folder of its first argument, and to connect to the port of the second one.
import std / [syncio, os, strutils]

type Address = object
  family, port: uint16   ## the port has the high byte first
  ip: uint32
  rest: uint64

proc cOpen(path: cstring; flags, mode: cint): cint {.importc: "open", header: "<fcntl.h>".}
proc unlink(path: cstring): cint {.importc, header: "<unistd.h>".}
proc rename(a, b: cstring): cint {.importc, header: "<stdio.h>".}
proc mkdir(path: cstring; mode: cuint): cint {.importc, header: "<sys/stat.h>".}
proc rmdir(path: cstring): cint {.importc, header: "<unistd.h>".}
proc chmod(path: cstring; mode: cuint): cint {.importc, header: "<sys/stat.h>".}
proc symlink(target, path: cstring): cint {.importc, header: "<unistd.h>".}
proc link(a, b: cstring): cint {.importc, header: "<unistd.h>".}
proc fork(): cint {.importc, header: "<unistd.h>".}
proc waitpid(pid: cint; status: ptr cint; options: cint): cint {.importc, header: "<sys/wait.h>".}
proc exitNow(code: cint) {.importc: "_exit", header: "<unistd.h>".}
proc socket(family, kind, protocol: cint): cint {.importc, header: "<sys/socket.h>".}
proc connect(fd: cint; address: pointer; size: cuint): cint {.importc, header: "<sys/socket.h>".}

const
  WriteCreate = 0x41'i32
  WriteTruncate = 0x201'i32

proc at(name: string): string = paramStr(1) & "/" & name

proc show(what: string; done: bool) = echo what, ": ", (if done: "done" else: "refused")

proc main() =
  var a = at("a")
  var b = at("b")
  var c = at("c")
  var d = at("d")
  var sub = at("sub")
  var empty = at("empty")
  show "create", cOpen(toCString(c), WriteCreate, 0o600'i32) >= 0
  show "truncate", cOpen(toCString(a), WriteTruncate, 0'i32) >= 0
  show "chmod", chmod(toCString(a), 0o700'u32) == 0
  show "link", link(toCString(a), toCString(d)) == 0
  show "rename", rename(toCString(a), toCString(b)) == 0
  show "mkdir", mkdir(toCString(sub), 0o700'u32) == 0
  show "rmdir", rmdir(toCString(empty)) == 0
  var name = at("link")
  show "symlink", symlink(toCString(a), toCString(name)) == 0
  var gone = at("gone")
  show "unlink", unlink(toCString(gone)) == 0
  # a link in /tmp must not lead to a file that can be written
  var way = "/tmp/lengi-probe-" & paramStr(2)
  var target = at("e")
  discard symlink(toCString(target), toCString(way))
  show "through a link", cOpen(toCString(way), WriteCreate, 0o600'i32) >= 0
  discard unlink(toCString(way))
  flushFile stdout
  var f = at("f")
  let pid = fork()
  if pid == 0: exitNow(if cOpen(toCString(f), WriteCreate, 0o600'i32) >= 0: 0'i32 else: 1'i32)
  var status = 0'i32
  discard waitpid(pid, addr status, 0'i32)
  show "in a child", status == 0
  show "in another program", execShellCmd("touch " & quoteShell(at("g")) & " 2> /dev/null") == 0
  let port = try: parseInt(paramStr(2)) except: 0
  let swapped = uint16((port and 255) * 256 + port div 256)
  var address = Address(family: 2'u16, port: swapped, ip: 0x0100007f'u32, rest: 0'u64)
  show "connect", connect(socket(2'i32, 1'i32, 0'i32), addr address, 16'u32) == 0
  try:
    writeFile "/tmp/lengi-probe", "x"
    show "temporary file", readFile("/tmp/lengi-probe") == "x"
  except: show "temporary file", false
  var temporary = "/tmp/lengi-probe"
  discard unlink(toCString(temporary))

main()
