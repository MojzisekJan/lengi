# Packed and aligned structs and enums of a C file.
{.compile: "c/c_layout.c".}
proc run() {.importc: "c_layout".}
run()
