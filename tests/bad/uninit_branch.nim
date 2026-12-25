# expect: uninit-use 11
import std/syncio

type Options = object
  verbose: bool
  level: int

proc main =
  let o = cast[ptr Options](alloc(sizeof(Options)))
  o.level = 3
  if o.verbose:
    echo "verbose"
  echo o.level
  dealloc(o)

main()
