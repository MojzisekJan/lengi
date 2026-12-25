# expect: uninit-use 10
# `std/json` uses a module from `src/lib` of Nimony. The report names the line of the program, not one of that module.
import std/[syncio, json]

proc nullJson(): JsonNode =
  var t = createJsonTree()
  t.root            # was never written

proc main() =
  echo getStr(nullJson(), "default")

main()
