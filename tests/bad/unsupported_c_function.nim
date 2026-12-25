# expect: unsupported 5
import std/syncio
proc a64l(s: cstring): clong {.importc, header: "<stdlib.h>".}
var s = "zz"
echo a64l(s.toCString)
