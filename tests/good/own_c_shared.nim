# Variables that two C files and the Nim code share: each has its own type for them.
import std / syncio
{.compile: "c/own_c_shared_a.c".}
{.compile: "c/own_c_shared_b.c".}

type Config = object
  level: cint
  size: clong

var
  config {.importc: "shared_config".}: Config
  small {.importc: "shared_small".}: array[4, int8]
  mine {.exportc: "shared_nim".} = Config(level: 1, size: 2)
proc total(): clong {.importc: "shared_total".}

config.level = config.level + 1
echo config.level, " ", config.size, " ", small[3]
echo total(), " ", mine.level, " ", config.size
