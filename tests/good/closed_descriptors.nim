# lengi uses a number from 1000 on. The program must not notice.
import std/syncio

proc cDup2(a, b: cint): cint {.importc: "dup2", header: "<unistd.h>".}
proc cClose(fd: cint): cint {.importc: "close", header: "<unistd.h>".}
proc cFcntl(fd, command: cint): cint {.importc: "fcntl", varargs, header: "<fcntl.h>".}
proc cWrite(fd: cint; data: cstring; n: int): int {.importc: "write", header: "<unistd.h>".}

proc countOpen(): int =
  result = 0
  for fd in 200 .. 1020:
    if cFcntl(cint(fd), 1) >= 0: inc result

echo countOpen(), " ", cClose(1000), " ", cWrite(1000, "lost\n", 5)
echo cDup2(1, 1000), " ", countOpen()
flushFile stdout
echo cWrite(1000, "hello\n", 6)
echo cClose(1000), " ", cClose(1000), " ", countOpen()
