# posix_spawn with descriptors, a folder, an environment, sets of signals and a program that does not exist.
import std/syncio
{.compile: "c/c_spawn.c".}
proc runSpawns(): cint {.importc: "run_spawns".}
quit int(runSpawns())
