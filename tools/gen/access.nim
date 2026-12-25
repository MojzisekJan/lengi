## Procs that return a field by `lent` or by `var`, and calls of them instead of a plain access.
import world

const Fields = 2              ## that many fields of each object get the two procs

proc accessDecl*(g: Gen; t: int): string =
  result = ""
  if not g.has("access"): return
  let ty = g.types[t]
  for i in 0 ..< min(Fields, ty.fields.len):
    let f = ty.fields[i]
    let tail = " " & g.spell(f.ty) & " = x." & f.name & "\n"
    result.add "proc see" & $t & f.name & "*(x: " & ty.name & "): lent" & tail
    result.add "proc edit" & $t & f.name & "*(x: var " & ty.name & "): var" & tail

proc accessible*(g: Gen; t, field: int): bool = g.has("access") and g.kind(t) == ObjT and field < Fields

proc seen*(g: Gen; l: Loc): string =
  ## The location as a value, now and then through the proc that returns `lent`. Not together with a `sink` argument,
  ## because the result borrows the object.
  if l.field.len > 0 and g.chance(20): "see" & l.field & "(" & l.base & ")" else: l.text

proc edited*(g: Gen; l: Loc): string =
  ## The location as the target of a change, now and then through the proc that returns `var`.
  if l.field.len > 0 and g.chance(30): "edit" & l.field & "(" & l.base & ")" else: l.text
