# The report still finds the source, and the table of the costs does not go to the stderr of the program.
import std/syncio
proc chdir(path: cstring): cint {.importc, header: "<unistd.h>".}
proc fopen(path, mode: cstring): pointer {.importc, header: "<stdio.h>".}
proc fileno(f: pointer): cint {.importc, header: "<stdio.h>".}
proc dup2(old, copy: cint): cint {.importc, header: "<unistd.h>".}
discard chdir("nimcache")
discard dup2(fileno(fopen("own-stderr.txt", "w")), 2)
var s = @[1, 2, 3]
let first = addr s[0]
s.add 4
echo first[]
