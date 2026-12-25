## `ref` objects: a list by `next`, and up to two levels of derived types with methods.
import world, decls

proc derivedName*(g: Gen; t, level: int): string =
  ## Level 0 is the type itself.
  (if level == 0: "" elif level == 1: "D" else: "E") & g.spell(t)

proc derivedDecl(g: Gen; t, level: int): string =
  let name = g.derivedName(t, level)
  let base = g.derivedName(t, level - 1)
  let field = if level == 1: "extra" else: "more"
  result = "type " & name & "* = ref object of " & base & "\n  " & field & "*: " & g.spell(g.types[t].el) & "\n"
  if level == 2 and g.chance(30): return          # inherits the method
  result.add "method ckOne*(x: " & name & "): uint64 =\n  result = mix(12'u64, ck(x." & field & "))\n"
  if g.chance(40): result.add "  result = mix(result, procCall(ckOne(" & base & "(x))))\n"
  else: result.add g.ckFields(t, -1, "  ")

proc refDecl*(g: Gen; t: int): string =
  let ty = g.types[t]
  let open = ty.n > 0
  result = "type " & ty.name & "* = ref object" & (if open: " of RootObj\n" else: "\n") &
           g.fieldDecls(t, -1, "  ") & "  next*: nil " & ty.name & "\n"
  result.add (if open: "method" else: "proc") & " ckOne*(x: " & ty.name & "): uint64" &
             (if open: " {.base.}" else: "") & " =\n  result = 11'u64\n" & g.ckFields(t, -1, "  ")
  for level in 1 .. ty.n: result.add g.derivedDecl(t, level)
  result.add "proc ck*(x: " & ty.name & "): uint64 =\n  result = ckOne(x)\n  var n: nil " & ty.name & " = x.next\n"
  result.add "  for i in 0 ..< 5:\n    if n != nil:\n      result = mix(result, ckOne(n))\n      n = n.next\n"
