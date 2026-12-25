## Parts that the declarations of several kinds of types share.
import std / strutils
import world

proc value*(g: Gen; enumTy, i: int): string = g.spell(enumTy).toLowerAscii & "v" & $i

proc ckFields*(g: Gen; t: int; branch: int; pad: string): string =
  result = ""
  let ty = g.types[t]
  for i in 0 ..< ty.fields.len:
    if ty.fields[i].branch == branch:
      let access = if ty.kind == TupT: "x[" & $i & "]" else: "x." & ty.fields[i].name
      result.add pad & "result = mix(result, ck(" & access & "))\n"

proc fieldDecls*(g: Gen; t: int; branch: int; pad: string): string =
  result = ""
  let ty = g.types[t]
  for i in 0 ..< ty.fields.len:
    if ty.fields[i].branch == branch:
      result.add pad & ty.fields[i].name & "*: " & g.spell(ty.fields[i].ty) & "\n"
