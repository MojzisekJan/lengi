# expect: bad-call 10 own_c_spawn_destroyed.c
{.compile: "c/own_c_spawn_destroyed.c".}
proc spawnTwice(): cint {.importc: "spawn_twice".}
discard spawnTwice()
