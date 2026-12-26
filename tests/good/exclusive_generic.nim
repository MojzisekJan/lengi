# lengi: --exclusive
import std / syncio

# Generic procs with `var` parameters, whose type variables have places in the index of the file of the compiler.

type
  Pair[A, B] = object
    a: A
    b: B

proc set*[A, B](p: var Pair[A, B]; a: A; b: B) =
  p.a = a
  p.b = b

proc largest*[A, B, C, D](x: A; y: B; z: C; last: D): int = 81

proc swap*[T: int | int32 | int16; S](x: var T; y: T; z: S): T =
  result = x
  x = y

func first*[T](x: seq[T]; default: T): T =
  if x.len > 0: x[0] else: default

proc main() =
  var p = Pair[int, string](a: 0, b: "")
  set p, 3, "three"
  echo p.a, " ", p.b
  echo largest(1, "a", 'c', 2.0)
  var n = 4
  echo swap(n, 5, 'a'), " ", n
  echo first(@[7, 8], 0)

main()
