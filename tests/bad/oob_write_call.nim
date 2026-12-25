# expect: out-of-bounds 5
# The size is computed wrong and becomes negative.
proc cWrite(fd: cint; p: pointer; n: int): int {.importc: "write", header: "<unistd.h>".}
var text = ['a', 'b', 'c']
discard cWrite(1.cint, addr text, text.len - 5)
