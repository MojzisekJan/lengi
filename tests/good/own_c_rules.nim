# Rules of C that are easy to get wrong: braces with designators, labels, bit fields, layouts, types of expressions.
{.compile: "c/own_c_rules.c".}
proc run() {.importc: "own_c_rules".}
run()
