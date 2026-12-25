# expect: use-after-free 15
import std/syncio

type Registry = object
  current: unchecked ptr int

proc register(r: var Registry; n: int) {.noinline.} =
  var local = n * 2
  r.current = addr local
  r.current[] = local + 1

proc main =
  var registry = Registry(current: nil)
  register(registry, 20)
  registry.current[] = 7
  echo "written"

main()
