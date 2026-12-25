import std/syncio
proc getcwd(p: nil pointer; n: csize_t): nil pointer {.importc, header: "<unistd.h>".}
proc free(p: nil pointer) {.importc, header: "<stdlib.h>".}
let p = getcwd(nil, csize_t(128))
echo p != nil
free(p)
