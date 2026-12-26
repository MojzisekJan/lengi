# expect: broken-law 6
# lengi: --laws
import std / syncio
type Point = object
  x, y: float
func `==`(a, b: Point): bool {.noinline.} = abs(a.x - b.x) < 0.1 and abs(a.y - b.y) < 0.1
proc main() =
  let s = @[Point(x: 0.0, y: 0.0), Point(x: 0.07, y: 0.0), Point(x: 0.14, y: 0.0)]
  echo s[0] == s[1], s[1] == s[2]
main()
