# lengi: --laws
# The test calls the procs with values that the program compares at different times. When this ends the program there,
# the program itself goes on.
import std / [syncio, assertions]
{.feature: "assumeSync".}
type
  Place = object
    list, at: int
  Id = distinct int
func `==`(a, b: Place): bool {.noinline.} =
  assert a.list == b.list, "places of two lists"
  result = a.at == b.at
var names: seq[string] = @[]
func `==`(a, b: Id): bool {.noinline.} =
  {.cast(noSideEffect).}: result = int(a) < names.len and int(b) < names.len and names[int(a)] == names[int(b)]
names.add "x"
echo Id(0) == Id(0)
names.shrink 0
echo Place(list: 1, at: 2) == Place(list: 1, at: 3)
echo Place(list: 2, at: 2) == Place(list: 2, at: 2)
