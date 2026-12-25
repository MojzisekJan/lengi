import std/syncio
type Settings = object
  verbose: bool
  level: int
proc load(): ptr Settings =
  result = cast[ptr Settings](alloc0(sizeof(Settings)))
proc greet() =
  # lengi: intended leak, the settings are needed until the end
  let settings = load()
  if settings.level == 0: echo "hello"
greet()
