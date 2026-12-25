# expect: bad-call 4
proc printf(format: cstring): cint {.importc: "printf", varargs, header: "<stdio.h>".}

discard printf("%d of %d\n", cint(1))
