# What the C functions for memory and strings return, not only what they do.
import std/syncio

type Bytes = ptr UncheckedArray[char]

proc strcmp(a, b: cstring): cint {.importc, header: "<string.h>".}
proc memcmp(a, b: pointer; n: csize_t): cint {.importc, header: "<string.h>".}
proc memset(dest: pointer; value: cint; n: csize_t): pointer {.importc, header: "<string.h>".}
proc memcpy(dest, src: pointer; n: csize_t): pointer {.importc, header: "<string.h>".}
proc memmove(dest, src: pointer; n: csize_t): pointer {.importc, header: "<string.h>".}
proc memchr(p: pointer; c: cint; n: csize_t): nil pointer {.importc, header: "<string.h>".}
proc malloc(n: csize_t): nil pointer {.importc, header: "<stdlib.h>".}
proc calloc(n, size: csize_t): nil pointer {.importc, header: "<stdlib.h>".}
proc realloc(p: nil pointer; n: csize_t): nil pointer {.importc, header: "<stdlib.h>".}
proc free(p: nil pointer) {.importc, header: "<stdlib.h>".}

proc sign(x: cint): int = (if x < 0: -1 elif x > 0: 1 else: 0)

proc main =
  var a: array[8, char] = ['a', 'b', 'c', '\0', 'x', 'y', 'z', '\0']
  var b: array[8, char] = ['a', 'b', 'c', '\0', 'p', 'q', 'r', '\0']
  let p = cast[pointer](addr a[0])
  let q = cast[pointer](addr b[0])
  echo memcpy(p, q, csize_t(0)) == p, " ", memcpy(p, q, csize_t(3)) == p
  echo memcpy(p, p, csize_t(8)) == p
  echo memmove(p, q, csize_t(3)) == p, " ", memset(p, cint(ord('a')), csize_t(1)) == p
  echo sign(strcmp(cast[cstring](p), cast[cstring](q)))
  echo sign(strcmp(cast[cstring](p), cast[cstring](addr b[4]))), sign(strcmp(cast[cstring](addr b[4]), cast[cstring](p)))
  # a shorter string that is the start of the other one
  b[2] = '\0'
  echo sign(strcmp(cast[cstring](q), cast[cstring](p))), sign(strcmp(cast[cstring](p), cast[cstring](q)))
  echo sign(memcmp(addr a[4], addr b[4], csize_t(4))), sign(memcmp(addr b[4], addr a[4], csize_t(4)))
  echo memcmp(addr a[4], addr b[4], csize_t(0)), " ", memcmp(p, q, csize_t(2))
  # only the low byte of the value counts
  discard memset(p, cint(0x141), csize_t(2))
  echo a[0], a[1], a[2]
  echo memchr(p, cint(ord('c')), csize_t(8)) == cast[pointer](addr a[2]), " ", memchr(p, cint(ord('c')), csize_t(2)) == nil
  echo memchr(p, cint(0x100 + ord('z')), csize_t(8)) == cast[pointer](addr a[6])

  let zeros = cast[Bytes](calloc(csize_t(3), csize_t(5)))
  var sum = 0
  for i in 0 ..< 15: sum += ord(zeros[i])
  echo sum
  var grown = cast[Bytes](realloc(nil, csize_t(4)))
  for i in 0 ..< 4: grown[i] = char(ord('0') + i)
  grown = cast[Bytes](realloc(cast[pointer](grown), csize_t(100)))
  grown[99] = '!'
  echo grown[0], grown[3], grown[99]
  grown = cast[Bytes](realloc(cast[pointer](grown), csize_t(2)))
  echo grown[0], grown[1]
  free(cast[pointer](grown))
  free(cast[pointer](zeros))
  free(nil)

main()
