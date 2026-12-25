# Calls of the C library around files, users and signals.
import std / [syncio, assertions]

proc abs(x: cint): cint {.importc: "abs", header: "<stdlib.h>".}
let fpNormal {.importc: "FP_NORMAL", header: "<math.h>".}: cint
let fpSubnormal {.importc: "FP_SUBNORMAL", header: "<math.h>".}: cint
let fpZero {.importc: "FP_ZERO", header: "<math.h>".}: cint
let fpInfinite {.importc: "FP_INFINITE", header: "<math.h>".}: cint
let fpNan {.importc: "FP_NAN", header: "<math.h>".}: cint
proc fpclassify[T: SomeFloat](x: T): cint {.importc: "fpclassify", header: "<math.h>".}
proc getuid(): cuint {.importc: "getuid", header: "<unistd.h>".}
proc geteuid(): cuint {.importc: "geteuid", header: "<unistd.h>".}
proc signal(sig: cint; action: nil pointer): nil pointer {.importc: "signal", header: "<signal.h>".}
proc raiseSignal(sig: cint): cint {.importc: "raise", header: "<signal.h>".}
proc symlink(target, path: cstring): cint {.importc: "symlink", header: "<unistd.h>".}
proc readlink(path: cstring; buf: ptr char; n: csize_t): clong {.importc: "readlink", header: "<unistd.h>".}
proc mkstemp(path: ptr char): cint {.importc: "mkstemp", header: "<stdlib.h>".}
proc chmod(path: ptr char; mode: cuint): cint {.importc: "chmod", header: "<sys/stat.h>".}
proc dup(fd: cint): cint {.importc: "dup", header: "<unistd.h>".}
proc close(fd: cint): cint {.importc: "close", header: "<unistd.h>".}
proc ioctl(fd: cint; request: culong; arg: pointer): cint {.importc: "ioctl", header: "<sys/ioctl.h>".}
proc unlinkFile(path: ptr char): cint {.importc: "unlink", header: "<unistd.h>".}
proc miOption(option: cint): bool {.importc: "mi_option_is_enabled", cdecl.}
proc unlink(path: cstring): cint {.importc: "unlink", header: "<unistd.h>".}

const Path = cstring"posix_calls.tmp"
const WindowSize = when defined(macosx): culong(0x40087468) else: culong(0x5413)

proc main() =
  assert abs(cint(-7)) == cint(7)
  assert fpclassify(1.0) == fpNormal
  assert fpclassify(1.0'f32) == fpNormal
  assert fpclassify(1.0e-310) == fpSubnormal
  assert fpclassify(1.0e-40'f32) == fpSubnormal
  assert fpclassify(0.0) == fpZero
  assert fpclassify(Inf) == fpInfinite
  assert fpclassify(NaN) == fpNan
  assert getuid() == geteuid()

  discard signal(cint(15), cast[pointer](1))
  assert raiseSignal(cint(15)) == cint(0)
  assert cast[int](signal(cint(15), nil)) == 1

  assert symlink(cstring"target", Path) == cint(0)
  var buf = default(array[16, char])
  assert readlink(Path, addr buf[0], csize_t(16)) == clong(6)
  assert buf[0] == 't' and buf[5] == 't'
  assert unlink(Path) == cint(0)

  var name = ['.', '/', 'p', 'X', 'X', 'X', 'X', 'X', 'X', '\0']
  let fd = mkstemp(addr name[0])
  var kept = 0                     # one X can also be a chosen character
  for i in 3 .. 8: kept += ord(name[i] == 'X')
  assert fd >= cint(0) and name[2] == 'p' and kept < 6
  let copy = dup(fd)
  assert copy > fd and close(copy) == cint(0)
  var size = default(array[4, uint16])
  assert ioctl(fd, WindowSize, addr size) == cint(-1)   # no terminal
  assert chmod(addr name[0], cuint(0o600)) == cint(0)
  assert close(fd) == cint(0) and unlinkFile(addr name[0]) == cint(0)
  assert not miOption(cint(0))   # mimalloc writes no messages

main()
echo "ok"
