# expect: bad-call 6
# The format reads an integer, the call passes a double.
import std/syncio
proc printf(format: cstring): cint {.importc: "printf", varargs, header: "<stdio.h>".}

discard printf("%s %d\n", cstring"half", 0.5)
