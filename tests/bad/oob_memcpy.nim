# expect: out-of-bounds 9
import std/syncio

proc memcpy(dest, src: unchecked pointer; n: csize_t): pointer {.importc, header: "<string.h>".}

proc main =
  let src = alloc0(64)
  let dest = alloc0(48)
  discard memcpy(dest, src, csize_t(64))
  echo "copied"
  dealloc(src)
  dealloc(dest)

main()
