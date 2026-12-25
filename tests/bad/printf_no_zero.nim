# expect: out-of-bounds 9
proc printf(format: cstring): cint {.importc: "printf", varargs, header: "<stdio.h>".}

var name: array[4, char]
for i in 0..3: name[i] = 'a'
# the precision limits what is read
discard printf("%.4s\n", cast[cstring](addr name[0]))
# without it a zero is needed
discard printf("%s\n", cast[cstring](addr name[0]))
