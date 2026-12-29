# The C library writes the text when `main` returns.
type CFile = nil pointer
proc fopen(path, mode: cstring): CFile {.importc, header: "<stdio.h>".}
proc fputs(s: cstring; f: CFile): cint {.importc, header: "<stdio.h>".}
let file = fopen(cstring"/dev/stdout", cstring"w")
discard fputs(cstring("kept in a buffer\n"), file)
