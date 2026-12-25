## Small loops over two pointers into the same buffer, for the optimizer: overlapping copies and fills, values that must
## be loaded again after a store, sums, conversions between widths, loops that stop early.
import std / strutils
import world

const
  Rounds = 24               ## the longest loop
  Margin = 8                ## how far an index or a start may be from the plain one
  Length = Rounds + 2 * Margin

type Kernel = object
  elem: int                 ## the type of the elements, an integer or float
  reals: bool
  index: string             ## the variable of the innermost loop, or ""
  limit: string             ## and what it stays below

proc index(g: Gen; k: Kernel): string =
  if k.index.len == 0: return $g.rnd(Margin)
  case g.rnd(6)
  of 0, 1, 2: k.index
  of 3: k.index & " + " & $(1 + g.rnd(Margin - 1))
  of 4: k.limit & " - 1 - " & k.index
  else: "(" & k.index & " * " & $(2 + g.rnd(3)) & ") mod " & $(2 + g.rnd(Rounds - 2))

proc constant(g: Gen; k: Kernel): string =
  if k.reals: $g.rnd(9) & ".5" else: g.spell(k.elem) & "(" & $g.rnd(120) & ")"

proc term(g: Gen; k: Kernel; depth: int): string

proc step(g: Gen; k: Kernel; depth: int): string =
  ## One operation. `through` a narrower type cuts bits off.
  let (a, b) = (g.term(k, depth - 1), g.term(k, depth - 1))
  if k.reals:
    let ops = [" + ", " - ", " * "]
    return "(" & a & ops[g.rnd(3)] & b & ")"
  let through = g.spell(g.rnd(8))
  let name = g.spell(k.elem)
  case g.rnd(10)
  of 0, 1, 2:
    let ops = [" + ", " - ", " * ", " xor ", " and ", " or "]
    result = "(" & a & ops[g.rnd(6)] & b & ")"
  of 3: result = "(" & a & (if g.chance(50): " shl " else: " shr ") & $g.rnd(g.types[k.elem].bits) & ")"
  of 4: result = "(" & a & (if g.chance(50): " div (" else: " mod (") & b & " or " & name & "(1)))"
  of 5: result = (if g.chance(50): "min(" else: "max(") & a & ", " & b & ")"
  of 6: result = "cast[" & name & "](cast[" & through & "](" & a & "))"
  of 7: result = "(if " & a & " < " & b & ": " & g.term(k, depth - 1) & " else: " & a & ")"
  else: result = "(" & a & " + " & b & ")"

proc term(g: Gen; k: Kernel; depth: int): string =
  if depth > 0 and g.chance(65): return g.step(k, depth)
  case g.rnd(7)
  of 0, 1: result = "p[" & g.index(k) & "]"
  of 2, 3: result = "q[" & g.index(k) & "]"
  of 4: result = "x"
  of 5: result = "y"
  else: result = g.constant(k)

proc change(g: Gen; k: Kernel) =
  let targets = ["p[" & g.index(k) & "]", "q[" & g.index(k) & "]", "x", "y"]
  let target = targets[g.rnd(4)]
  let ops = [" = ", " = ", " += ", " -= "]
  g.emit target & ops[g.rnd(4)] & g.term(k, g.rnd(3))

proc loop(g: Gen; k: Kernel; name, limit: string; depth: int)

proc statement(g: Gen; k: Kernel; depth: int) =
  case g.rnd(10)
  of 0 .. 5: g.change k
  of 6, 7:
    g.emit "if " & g.term(k, 1) & (if g.chance(50): " < " else: " == ") & g.term(k, 1) & ":"
    inc g.indent
    if k.index.len > 0 and g.chance(30): g.emit (if g.chance(50): "break" else: "continue")
    else: g.change k
    dec g.indent
  else:
    if depth == 0: g.loop k, "j", $(2 + g.rnd(4)), 1 else: g.change k

proc loop(g: Gen; k: Kernel; name, limit: string; depth: int) =
  let heads = [" in 0 ..< $1:", " in countdown($1 - 1, 0):", " in countup(0, $1 - 1, 2):"]
  g.emit "for " & name & heads[g.rnd(3)].replace("$1", limit)
  var inner = k
  inner.index = name
  inner.limit = limit
  inc g.indent
  for i in 0 .. g.rnd(3): g.statement inner, depth
  dec g.indent

proc kernel(g: Gen; name: string; k: Kernel) =
  let elem = g.spell(k.elem)
  let pragmas = [" {.noinline.}", " {.inline.}", ""]
  g.emit "\nproc " & name & "*(p, q: ptr UncheckedArray[" & elem & "]; n: int; a: " & elem & "): uint64" &
         pragmas[g.rnd(3)] & " ="
  inc g.indent
  g.emit "var x = a"
  g.emit "var y = q[0]"
  for i in 0 .. g.rnd(2):
    if g.chance(40): g.change k
    g.loop k, "i", "n", 0
  g.emit "result = mix(ck(x), ck(y))"
  dec g.indent

proc kernelRoutine*(g: Gen) =
  ## The loop and a proc that calls it for some places in a buffer. The caller notes the result of `runN()`.
  let elem = g.rnd(9)
  let k = Kernel(elem: elem, reals: g.kind(elem) == FloatT, index: "", limit: "")
  let id = $g.kernels
  g.kernel "loop" & id, k
  let name = g.spell(elem)
  let pointers = "cast[ptr UncheckedArray[" & name & "]](addr b["
  g.emit "proc run" & id & "*(): uint64 ="
  inc g.indent
  g.emit "result = 0'u64"
  g.emit "var b {.noinit.}: array[" & $Length & ", " & name & "]"
  g.emit "for i in 0 ..< " & $Length & ": b[i] = " &
         (if k.reals: "float(i) * 1.5" else: "cast[" & name & "](i * " & $(3 + g.rnd(90)) & ")")
  for i in 0 .. 2:
    let args = pointers & $g.rnd(Margin) & "]), " & pointers & $g.rnd(Margin) & "]), " & $(1 + g.rnd(Rounds)) & ", "
    g.emit "result = mix(result, loop" & id & "(" & args & g.constant(k) & "))"
  g.emit "for i in 0 ..< " & $Length & ": result = mix(result, ck(b[i]))"
  dec g.indent
  inc g.kernels
