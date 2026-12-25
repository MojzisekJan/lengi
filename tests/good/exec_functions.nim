# The functions of exec, each in a child process.
import std/syncio
import std/posix/posix

proc cExecv(path: cstring; argv: pointer): cint {.importc: "execv", header: "<unistd.h>".}
proc cExecvp(file: cstring; argv: pointer): cint {.importc: "execvp", header: "<unistd.h>".}
proc cExecl(path, arg: cstring): cint {.importc: "execl", varargs, header: "<unistd.h>".}
proc cExeclp(file, arg: cstring): cint {.importc: "execlp", varargs, header: "<unistd.h>".}
when defined(linux):
  proc cExecvpe(file: cstring; argv, env: pointer): cint {.importc: "execvpe", header: "<unistd.h>".}
proc setenv(name, value: cstring; overwrite: cint): cint {.importc, header: "<stdlib.h>".}

let Nil = cast[cstring](0)

proc start(which: int) =
  var argv = [cstring"sh", cstring"-c", cstring"echo argv $LENGI_TEST", Nil]
  let args = cast[pointer](addr argv)
  case which
  of 0: discard cExecv("/bin/sh", args)
  of 1: discard cExecvp("sh", args)
  of 2: discard cExecl("/bin/sh", "sh", cstring"-c", cstring"echo execl $LENGI_TEST", Nil)
  of 3: discard cExeclp("sh", "sh", cstring"-c", cstring"echo execlp $LENGI_TEST; exit 7", Nil)
  of 4: discard cExecvp("no-such-program", args)
  of 5:
    when defined(linux):
      var env = [cstring"LENGI_TEST=other", Nil]
      discard cExecvpe("sh", args, cast[pointer](addr env))
  else: discard cExecv("sh/no", args)

discard setenv("LENGI_TEST", "set", 1)
for which in 0 .. 6:
  let pid = fork()
  if pid == Pid(0):
    start which
    exitnow(127)
  var status = cint(0)
  discard waitpid(pid, status, 0)
  echo which, " ", status shr 8
  flushFile stdout
