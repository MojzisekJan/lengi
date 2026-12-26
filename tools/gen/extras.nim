## Routines for parts of the language and library that the statements do not use: contracts, `openArray` and slices,
## floats of 32 bits, converters, deques, sorting, and strings that are searched, split and parsed. Each one is a proc `runN`
## without parameters, like those of kernels.nim, and makes its data itself.
import std / strutils
import world

proc header(g: Gen): string =
  result = $g.kernels
  inc g.kernels

proc numbers(g: Gen; count: int): string =
  result = "@["
  for i in 0 ..< count:
    if i > 0: result.add ", "
    result.add $(g.rnd(2000) - 1000)
  result.add "]"

proc contracts(g: Gen; id: string) =
  ## The caller proves the clauses with an `if`, a loop or a constant.
  let (step, size) = (1 + g.rnd(4), 3 + g.rnd(9))
  g.emit "proc part" & id & "(s: seq[int]; i: int): int {.requires: i >= 0 and i < s.len" &
         (if g.chance(50): ", noinline.} =" else: ".} =")
  g.emit "  result = s[i] * " & $(1 + g.rnd(9))
  g.emit "proc clamp" & id & "(x, hi: int): int {.requires: hi >= 0, ensures: result <= hi.} ="
  g.emit "  if x < 0: result = 0"
  g.emit "  elif x > hi: result = hi"
  g.emit "  else: result = x"
  g.emit "proc run" & id & "*(): uint64 ="
  g.emit "  let s = " & g.numbers(size)
  g.emit "  result = 7'u64"
  g.emit "  var i = 0"
  g.emit "  while i < s.len:"
  g.emit "    result = mix(result, ck(part" & id & "(s, i)))"
  g.emit "    i += " & $step
  g.emit "  let at = clamp" & id & "(" & $(g.rnd(40) - 20) & ", " & $(size + 3) & ")"
  g.emit "  if at >= 0 and at < s.len: result = mix(result, ck(part" & id & "(s, at)))"
  g.emit "  result = mix(result, ck(at))"

proc openArrays(g: Gen; id: string) =
  let elem = g.spell(g.rnd(8))
  let count = 4 + g.rnd(8)
  g.emit "proc total" & id & "(x: openArray[" & elem & "]): uint64" & (if g.chance(50): " {.noinline.} =" else: " =")
  g.emit "  result = uint64(x.len)"
  g.emit "  for i in 0 ..< x.len: result = mix(result, ck(x[i]))"
  g.emit "proc bump" & id & "(x: var openArray[" & elem & "]; by: " & elem & ") ="
  g.emit "  for i in 0 ..< x.len: x[i] = x[i] " & (if g.chance(50): "+" else: "xor") & " by"
  g.emit "proc run" & id & "*(): uint64 ="
  g.emit "  var a = default(array[" & $count & ", " & elem & "])"
  g.emit "  var s = newSeq[" & elem & "](" & $(count + g.rnd(5)) & ")"
  g.emit "  for i in 0 ..< a.len: a[i] = cast[" & elem & "](i * " & $(1 + g.rnd(60)) & ")"
  g.emit "  for i in 0 ..< s.len: s[i] = cast[" & elem & "](i * " & $(1 + g.rnd(60)) & " - 9)"
  g.emit "  bump" & id & "(a, cast[" & elem & "](" & $g.rnd(100) & "))"
  g.emit "  bump" & id & "(s, a[" & $g.rnd(count) & "])"
  g.emit "  result = mix(total" & id & "(a), total" & id & "(s))"
  g.emit "  result = mix(result, total" & id & "([a[0], s[1]]))"

proc floats32(g: Gen; id: string) =
  let ops = [" + ", " - ", " * ", " / "]
  g.emit "proc run" & id & "*(): uint64 ="
  g.emit "  result = 1'u64"
  g.emit "  var x = " & $g.rnd(9) & ".1'f32"
  g.emit "  var y = 0.0"
  g.emit "  for i in 1 .. " & $(3 + g.rnd(20)) & ":"
  for i in 0 .. g.rnd(3):
    if g.chance(60): g.emit "    x = x" & ops[g.rnd(4)] & "float32(i)" & ops[g.rnd(3)] & "0.3'f32"
    else: g.emit "    y = y" & ops[g.rnd(3)] & "float(x)" & ops[g.rnd(3)] & "float(i)"
  g.emit "    if x > 1.0e6'f32 or x < -1.0e6'f32: x = 0.5'f32"
  g.emit "    if y > 1.0e9 or y < -1.0e9: y = 0.25"
  g.emit "    result = mix(result, mix(ck(float(x)), ck(y)))"
  g.emit "  result = mix(result, mix(ck(int(x)), ck($x & \" \" & $y)))"

proc converters(g: Gen; id: string) =
  g.emit "type Meters" & id & " = object"
  g.emit "  value: int"
  g.emit "converter toMeters" & id & "(x: int): Meters" & id & " = Meters" & id & "(value: x * " & $(2 + g.rnd(9)) & ")"
  g.emit "proc far" & id & "(m: Meters" & id & "; s = \"" & $g.rnd(999) & "\"): string = $m.value & s"
  g.emit "proc run" & id & "*(): uint64 ="
  g.emit "  result = mix(ck(far" & id & "(" & $g.rnd(99) & ")), ck(far" & id & "(s = \"x\", m = " & $g.rnd(99) & ")))"

proc deques(g: Gen; id: string) =
  let isText = g.chance(50)
  let value = if isText: "\"a value on the heap, number \" & $i" else: "i * 3"
  g.emit "proc run" & id & "*(): uint64 ="
  g.emit "  var d = initDeque[" & (if isText: "string" else: "int") & "]()"
  g.emit "  result = 3'u64"
  g.emit "  for i in 0 ..< " & $(5 + g.rnd(30)) & ":"
  g.emit "    if i mod " & $(2 + g.rnd(3)) & " == 0: d.addFirst " & value
  g.emit "    else: d.addLast " & value
  g.emit "    if i mod " & $(3 + g.rnd(3)) & " == 0 and d.len > 0: result = mix(result, ck(d." &
         (if g.chance(50): "popFirst" else: "popLast") & "()))"
  g.emit "  for x in items(d): result = mix(result, ck(x))"

proc sorted(g: Gen; id: string) =
  let modulus = $(2 + g.rnd(9))
  g.emit "proc order" & id & "(a, b: (int, string)): int = cmp(a[0] mod " & modulus & ", b[0] mod " & modulus & ")"
  g.emit "proc run" & id & "*(): uint64 ="
  g.emit "  var s: seq[(int, string)] = @[]"
  g.emit "  let v = " & g.numbers(3 + g.rnd(25))
  g.emit "  for x in items(v): s.add (x, \"the text of \" & $x)"
  g.emit "  sort s, order" & id & (if g.chance(40): ", Descending" else: "")
  g.emit "  result = 5'u64"
  g.emit "  for x in items(s): result = mix(mix(result, ck(x[0])), ck(x[1]))"

proc strings(g: Gen; id: string) =
  let seps = [",", ";", "ab", " "]
  let sep = seps[g.rnd(4)]
  var text = ""
  for i in 0 .. 2 + g.rnd(8):
    text.add $(g.rnd(100000)) & (if g.chance(80): sep else: "ba")
  g.emit "proc run" & id & "*(): uint64 ="
  g.emit "  let s = \"" & text & "\""
  g.emit "  result = mix(ck(s.find(\"" & sep & "\")), ck(s.rfind(\"" & sep & "\")))"
  g.emit "  for part in split(s, \"" & sep & "\"):"
  g.emit "    var n = 0"
  g.emit "    let used = parseInt(part, n)"
  g.emit "    result = mix(mix(result, ck(part)), ck(n + used))"
  g.emit "  result = mix(result, ck(s.replace(\"" & sep & "\", \"" & $g.rnd(99) & "\")))"
  g.emit "  result = mix(result, ck(s.toUpperAscii & s.substr(" & $g.rnd(9) & ", " & $g.rnd(30) & ").strip))"
  g.emit "  result = mix(result, ck(repeat(\"" & sep & "\", " & $g.rnd(20) & ") & align($s.len, " & $g.rnd(12) & ")))"

proc extraRoutine*(g: Gen) =
  let id = g.header
  g.emit ""
  case g.rnd(8)
  of 0, 1: g.contracts id
  of 2: g.openArrays id
  of 3: g.floats32 id
  of 4: g.converters id
  of 5: g.deques id
  of 6: g.sorted id
  else: g.strings id
