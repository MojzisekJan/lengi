## Objects with `case`. One branch may hold a second `case`: the fields of its branch `i` have the number `n + i`.
import world, decls

proc cases(g: Gen; t, first: int; selector, pad: string; checks: bool): string =
  ## The branches with the numbers from `first`, as a declaration or as a `case` that adds up the fields.
  let ty = g.types[t]
  let n = g.types[ty.el].n
  result = pad & "case " & (if checks: "x." & selector else: selector & "*: " & g.spell(ty.el)) & "\n"
  for i in 0 ..< n:
    result.add pad & "of " & g.value(ty.el, i) & ":\n"
    result.add (if checks: g.ckFields(t, first + i, pad & "  ") else: g.fieldDecls(t, first + i, pad & "  "))
    if first == 0 and ty.inner == i: result.add g.cases(t, n, "kind2", pad & "  ", checks)

proc caseDecl*(g: Gen; t: int): string =
  let name = g.spell(t)
  result = "type " & name & "* = object\n" & g.fieldDecls(t, -1, "  ") & g.cases(t, 0, "kind", "  ", false)
  result.add "proc ck*(x: " & name & "): uint64 =\n  result = ck(x.kind)\n" & g.ckFields(t, -1, "  ") &
             g.cases(t, 0, "kind", "  ", true)
