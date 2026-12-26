import std/syncio
type Settings = object
  name: array[4, char]
  level: int32
var s = Settings(name: ['a', 'b', 'c', 'd'], level: 1)
let p = cast[ptr UncheckedArray[char]](addr s.name[0])
p[4] = 'e'
echo s.level
