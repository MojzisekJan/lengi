# Where a C file knows a name, a tag or an enum constant.
{.compile: "c/c_scopes.c".}
proc run() {.importc: "c_scopes".}
run()
