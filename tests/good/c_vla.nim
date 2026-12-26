# Arrays of variable length in a C file.
{.compile: "c/c_vla.c".}
proc run() {.importc: "c_vla".}
run()
