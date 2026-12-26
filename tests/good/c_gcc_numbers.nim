# system: linux
# Constants that only GCC knows, and values that have another type with Clang.
{.compile: "c/c_gcc_numbers.c".}
proc run() {.importc: "c_gcc_numbers".}
run()
