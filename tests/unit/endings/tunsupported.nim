# The report of lengi must not be mixed up with an exit code of the program.
import std/syncio
proc a64l(s: cstring): clong {.importc, header: "<stdlib.h>".}
var s = "zz"
echo a64l(s.toCString)
