## Generic objects: `G5[A, B]` with two procs, and two instances with different arguments.
import std / strutils
import world

const Procs = """
proc with$N*[A, B](x: sink G$N[A, B]; v: sink A): G$N[A, B] =
  result = x
  result.f0 = v
proc last$N*[A, B](x: G$N[A, B]): B =
  let copy = x
  result = copy.f1
"""

proc shape(k: int): string =
  ## How the generic declaration spells the type of a field.
  let shapes = ["A", "B", "seq[A]", "seq[B]", "array[3, A]"]
  result = shapes[k]

proc genericDecl*(id: int; shapes: seq[int]): string =
  result = "type G" & $id & "*[A, B] = object\n"
  for i in 0 ..< shapes.len: result.add "  f" & $i & "*: " & shape(shapes[i]) & "\n"
  result.add Procs.replace("$N", $id)

proc genericCall*(g: Gen; t: int; wanted: var int): string =
  ## A proc of a generic object that returns the type `t`, or "". `wanted` is the object that it takes.
  result = ""
  for i in 0 ..< g.types.len:
    let ty = g.types[i]
    if ty.generic >= 0 and (i == t or ty.fields[1].ty == t) and g.chance(60):
      wanted = i
      result = (if i == t: "with" else: "last") & $ty.generic
