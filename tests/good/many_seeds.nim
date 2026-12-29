# lengi: --many-seeds:3
# exit: 7
# Every run gets the whole input, and the exit code 7 of the first one is not hidden.
import std/syncio
proc read(fd: cint; p: pointer; n: csize_t): int {.importc, header: "<unistd.h>".}
var c = ' '
if read(0, addr c, csize_t(1)) == 1:
  echo c
  programResult = 7
else: echo "end"
