## Compares sizes, alignments and offsets with GCC, and checks the static types of all expressions.
##
## tlayout OUT DIR...: every DIR holds the `*.c.nif` files of a program and the C files lengc made of them.
## OUT is a folder for scratch files. A module with rare layouts, `HandWritten`, is always checked too.

import std / [syncio, tables, cmdline, os, dirs, paths, strutils]
import "../../compiler/src/lengc/mangler"
import "../../src/modules"
import "../../src/layout"
from "../../compiler/src/lib/nifreader" import extractModuleSuffix

when defined(macosx):
  const Link = "-Wl,-undefined,dynamic_lookup -Wl,-dead_strip -Wl,-e,_printLayout"
else:
  const Link = "-no-pie -Wl,--unresolved-symbols=ignore-all"

const
  Lengc = "compiler/bin/lengc"
  HandWritten = """(.nif27)
(stmts
 (type :Empty.0. . (object .))
 (type :Color.0. . (enum (u 16) (efld :Red.0. 0) (efld :Blue.0. 300)))
 (type :Neg.0. . (enum (i 8) (efld :Minus.0. -2)))
 (type :Fn.0. . (proctype . (params (param :a.0 . (i 32))) (i 8) .))
 (type :Bits.0. . (object .
  (fld :a.0 (pragmas (bits 3)) (i 32)) (fld :b.0 (pragmas (bits 30)) (i 32)) (fld :c.0 . (i 8))
  (fld :d.0 (pragmas (bits 5)) (u 8)) (fld :e.0 (pragmas (bits 5)) (u 8))
  (fld :f.0 (pragmas (bits 1)) (i 64)) (fld :g.0 . (i 16))))
 (type :WideBits.0. . (object .
  (fld :a.0 . (i 8)) (fld :b.0 (pragmas (bits 40)) (u 64)) (fld :c.0 (pragmas (bits 20)) (u 64))
  (fld :d.0 . (i 8)) (fld :e.0 (pragmas (bits 1)) (bool)) (fld :f.0 . (i 8))))
 (type :PackedBits.0. (pragmas (packed)) (object .
  (fld :a.0 (pragmas (bits 3)) (i 32)) (fld :b.0 (pragmas (bits 30)) (i 32)) (fld :c.0 . (i 32))
  (fld :d.0 (pragmas (bits 7)) (u 8)) (fld :e.0 (pragmas (bits 7)) (u 8)) (fld :f.0 . (i 8))))
 (type :AlignedBits.0. . (object .
  (fld :a.0 (pragmas (bits 3)) (i 32)) (fld :b.0 (pragmas (align 8) (bits 5)) (i 32)) (fld :c.0 . (i 8))))
 (type :BitUnion.0. . (union (fld :a.0 . (i 8)) (fld :b.0 (pragmas (bits 9)) (u 16))
  (object . (fld :c.0 . (i 16)) (fld :d.0 . (i 8)))))
 (type :Aligned.0. . (object . (fld :a.0 . (i 8)) (fld :b.0 (pragmas (align 16)) (i 8)) (fld :c.0 . (i 8))
  (fld :d.0 (pragmas (align 2)) (i 64))))
 (type :PackedAligned.0. (pragmas (packed)) (object . (fld :a.0 . (i 8)) (fld :b.0 (pragmas (align 2)) (i 32))
  (fld :c.0 . (i 8)) (fld :d.0 . Aligned.0.) (fld :e.0 . (f 64))))
 (type :PackedNested.0. (pragmas (packed)) (object . (fld :a.0 . (i 8))
  (object . (fld :b.0 . (i 8)) (fld :c.0 . (i 32)))
  (union (fld :d.0 . (i 16)) (object . (fld :e.0 . (i 8)) (fld :f.0 . (i 64))))))
 (type :Base.0. . (object . (fld :a.0 . (i 64)) (fld :b.0 . (i 8))))
 (type :Mid.0. . (object Base.0. (fld :a.0 . (i 8)) (fld :c.0 . (i 16))))
 (type :Leaf.0. . (object Mid.0. (fld :d.0 . (bool)) (fld :e.0 . Color.0.)))
 (type :OfEmpty.0. . (object Empty.0. (fld :a.0 . (i 8)) (fld :b.0 . Empty.0.) (fld :c.0 . (i 32))))
 (type :PackedLeaf.0. (pragmas (packed)) (object Base.0. (fld :c.0 . (i 8)) (fld :d.0 . Fn.0.)))
 (type :Flex.0. . (object . (fld :n.0 . (i 8)) (fld :data.0 . (flexarray (i 32)))))
 (type :WideFlex.0. . (object . (fld :n.0 . (i 32)) (fld :b.0 . (i 8)) (fld :data.0 . (flexarray (c 8)))))
 (type :Row.0. . (array (i 16) 3))
 (type :Grid.0. . (array Row.0. 5u))
 (type :None.0. . (array (i 64) 0))
 (type :Flexes.0. . (array PackedLeaf.0. 3))
 (type :Case.0. . (object . (fld :k.0 . Color.0.)
  (union (of (ranges 0) (object . (fld :a.0 . (i 8)) (fld :g.0 . Grid.0.)))
   (of (ranges (range 1 4)) .)
   (else (object . (fld :p.0 . (ptr Case.0.)) (fld :z.0 . None.0.)
    (fld :k2.0 . (bool)) (union (of (ranges (true)) (object . (fld :f.0 . (f 32))))))))
  (fld :last.0 . (aptr (c 8)))))
 (type :Word.0. . (object . (fld :a.0 . (i -1)) (fld :b.0 . (u -1)) (fld :c.0 . (f 32))))
 (type :LongDouble.0. . (object . (fld :a.0 . (i 8)) (fld :b.0 . (f 64 (importc "long double")))))
 (proc :main.0. . (i 32) (pragmas (exportc "main")) (stmts (ret 0))))
"""

var
  types {.threadvar.}: int
  fields {.threadvar.}: int
  globals {.threadvar.}: int
  exprs {.threadvar.}: int
  matches {.threadvar.}: int
  failures {.threadvar.}: int

proc fail(msg: string) =
  inc failures
  if failures <= 400: echo "FAIL: ", msg

proc cName(p: Program; s: SymId; pragmas: Cursor): string =
  for k in [ImportcP, ExportcP]:
    let e = findPragma(pragmas, k)
    if not cursorIsNil(e):
      let arg = sub(e)
      return if arg.hasMore: strVal(arg, p.pool) else: p.pool.symBasename(s)
  result = mangleToC(p.pool.symString(s))

proc emitLine(c, expected: var string; text, value: string) =
  ## One line of the C program and the line it must print.
  c.add "  printf(\"%s %ld\\n\", \"" & text & "\", (long)(" & text & "));\n"
  expected.add text & " " & value & "\n"

proc emitBits(l: var Layout; name, field: string; f: FieldInfo; c, expected: var string) =
  ## C has no offsetof for bit fields: set all bits of the field in a zeroed object and look for them.
  let size = "sizeof(" & name & ")"
  c.add "  { " & name & " x; memset(&x, 0, " & size & "); x." & field & " = -1;\n" &
    "    printf(\"bits " & name & "." & field & " %d %d\\n\", firstBit(&x, " & size & "), countBits(&x, " &
    size & ")); }\n"
  expected.add "bits " & name & "." & field & " " & $(f.offset * 8 + f.bitPos) & " " & $f.bitWidth & "\n"
  inc fields

proc fieldPragmas(n: Cursor; field: SymId): Cursor =
  ## The pragmas of the first `(fld :field` in a declaration.
  result = default(Cursor)
  if n.kind != TagLit: return
  if n.substructureKind == FldU:
    var c = n
    let d = takeFieldDecl(c)
    if symId(d.name) == field: result = d.pragmas
  else:
    var x = sub(n)
    while x.hasMore and cursorIsNil(result):
      result = fieldPragmas(x, field)
      skip x

proc checkFields(l: var Layout; name: string; typ: Cursor; imported: bool; c, expected: var string) =
  var t = typ
  var path = ""
  while true:
    for f in objectFields(l, t):
      let field = path & (if imported: l.prog.pool.symBasename(f.sym)
                          else: cName(l.prog, f.sym, fieldPragmas(typeInfo(l, t).typ, f.sym)))
      if f.bitWidth == 0:
        emitLine c, expected, "offsetof(" & name & ", " & field & ")", $f.offset
        inc fields
      else:
        emitBits l, name, field, f, c, expected
    t = baseType(l, t, 1)
    if cursorIsNil(t): break
    path.add "Q."

proc checkType(l: var Layout; decl: Cursor; c, expected: var string) =
  let d = asTypeDecl(decl)
  if d.body.typeKind notin {ObjectT, UnionT, EnumT, ProctypeT, LengType.ArrayT} and
      not (d.body.typeKind in {IT, UT, FT, CT} and hasPragma(d.pragmas, ImportcP)): return
  let name = cName(l.prog, symId(d.name, l.prog.pool), d.pragmas)
  let t = typeInfo(l, d.name)
  if t.class == UnknownT:
    echo "unknown layout: ", name
    return
  emitLine c, expected, "sizeof(" & name & ")", $t.size
  emitLine c, expected, "_Alignof(" & name & ")", $t.align
  inc types
  checkFields l, name, d.name, hasPragma(d.pragmas, ImportcP), c, expected

proc checkGlobal(l: var Layout; decl: Cursor; c, expected: var string) =
  ## The size of a variable, with the elements of a flexarray at its end.
  var n = decl
  let d = takeVarDecl(n)
  if hasPragma(d.pragmas, ImportcP): return
  let name = cName(l.prog, symId(d.name, l.prog.pool), d.pragmas)
  let typ = varType(l, decl, initTable[SymId, Cursor]())
  emitLine c, expected, "__builtin_object_size(&" & name & ", 0)", $storageSize(l, typ, d.value)
  inc globals

proc describe(l: Layout; e: Cursor): string =
  let pos = posOf(l.prog, e)
  result = pos.file & "(" & $pos.line & "): " & toString(e, includeLineInfo = false)
  if result.len > 200: result = substr(result, 0, 199)

proc expect(l: var Layout; typ, value: Cursor; env: LocalTypes; converts = false) =
  ## `value` is stored to a place of type `typ`: both must have the same kind and size. An argument or a
  ## result may be another integer type, C converts it.
  if value.kind in {IntLit, UIntLit, DotToken} or value.exprKind in {NilC, SizeofC}: return
  let t = typeOf(l, value, env)
  if cursorIsNil(t):
    fail "no type: " & describe(l, value)
    return
  let a = typeInfo(l, typ)
  let b = typeInfo(l, t)
  if a.class == UnknownT and typ.typeKind == VarargsT: return
  inc matches
  if converts and a.class in {IntT, UIntT} and b.class in {IntT, UIntT}: return
  if a.class != b.class or a.size != b.size:
    fail "expected " & toString(typ, includeLineInfo = false) & " but got " &
      toString(t, includeLineInfo = false) & " in " & describe(l, value)

proc checkCall(l: var Layout; call: Cursor; env: LocalTypes) =
  var n = sub(call)
  var callee = typeOf(l, n, env)
  if cursorIsNil(callee): return
  if callee.stmtKind != ProcS: callee = resolve(l, callee)
  let params = takeProcType(callee).params
  skip n
  if params.kind == DotToken: return
  var q = sub(params)
  while q.hasMore and n.hasMore:
    let d = takeParamDecl(q)
    if d.typ.typeKind == VarargsT: return
    expect l, d.typ, n, env, converts = true
    skip n

proc checkExpr(l: var Layout; e: Cursor; env: LocalTypes) =
  let t = typeOf(l, e, env)
  inc exprs
  if cursorIsNil(t): fail "no type: " & describe(l, e)
  elif typeInfo(l, t).class == UnknownT and typeInfo(l, t).typ.kind != Symbol:
    fail "unknown layout: " & describe(l, e)

proc walk(l: var Layout; node: Cursor; env: var LocalTypes; ret: Cursor) =
  if node.kind != TagLit or node.typeKind != NoType or node.substructureKind == PragmasU: return
  case node.stmtKind
  of VarS, GvarS, TvarS, ConstS:
    var n = node
    let d = takeVarDecl(n)
    walk l, d.value, env, ret
    env[symId(d.name, l.prog.pool)] = varType(l, node, env)
    if d.typ.kind != DotToken: expect l, d.typ, d.value, env
    return
  of MflagS, VflagS: env[symId(sub(node), l.prog.pool)] = typeOf(l, parseFromBuffer("(true)", "t",
                                            8, l.prog.pool, l.prog.tags).readonlyCursorAt(0), env)
  of AsgnS:
    let dest = sub(node)
    var src = dest
    skip src
    let t = typeOf(l, dest, env)
    if cursorIsNil(t): fail "no type: " & describe(l, dest)
    else: expect l, t, src, env
  of RetS: expect l, ret, sub(node), env, converts = true
  else: discard
  if node.exprKind != NoExpr: checkExpr l, node, env
  if node.exprKind == CallC: checkCall l, node, env
  var n = sub(node)
  if node.exprKind == OconstrC:
    let obj = n
    skip n
    while n.hasMore:
      if n.substructureKind == KvU:
        var kv = sub(n)
        let name = symId(kv, l.prog.pool)
        skip kv
        var depth = kv
        skip depth
        var f = default(FieldInfo)
        if findField(l, obj, name, (if depth.hasMore: int(intVal(depth)) else: 0), f):
          if typeInfo(l, f.typ).class != FlexT: expect l, f.typ, kv, env
        else: fail "no field: " & describe(l, node)
        walk l, kv, env, ret
      else: walk l, n, env, ret
      skip n
  while n.hasMore:
    walk l, n, env, ret
    skip n

proc checkProc(l: var Layout; decl: Cursor) =
  var n = decl
  let d = takeProcDecl(n)
  var env = initTable[SymId, Cursor]()
  if d.params.kind == TagLit:
    var q = sub(d.params)
    while q.hasMore:
      let a = takeParamDecl(q)
      env[symId(a.name, l.prog.pool)] = a.typ
  walk l, d.body, env, d.returnType

const Helpers = """
#include <stdio.h>
#include <stddef.h>
#include <string.h>
#include <unistd.h>
static int firstBit(void *p, int n) {
  for (int i = 0; i < n * 8; i++) if (((unsigned char*)p)[i / 8] >> (i % 8) & 1) return i;
  return -1;
}
static int countBits(void *p, int n) {
  int r = 0;
  for (int i = 0; i < n * 8; i++) r += ((unsigned char*)p)[i / 8] >> (i % 8) & 1;
  return r;
}
__attribute__((constructor(101))) void printLayout(void) {
"""

proc compareModule(l: var Layout; dir, dest, module, body, expected: string) {.raises.} =
  let base = dest & "/" & module
  writeFile(base & ".check.c", "#include \"" & dir & "/" & module & ".c\"\n" & Helpers & body &
    "  fflush(stdout); _exit(0);\n}\n")
  writeFile(base & ".expected", expected)
  if execShellCmd("gcc -I. -w " & Link & " -o " & base & ".check " & base &
      ".check.c") != 0:
    fail "gcc rejects " & base & ".check.c"
    return
  if execShellCmd("ulimit -t 10; " & base & ".check > " & base & ".actual") != 0: fail base & ".check failed"
  if execShellCmd("diff " & base & ".expected " & base & ".actual") != 0: fail "layout differs: " & base

proc checkProgram(dir, dest: string) {.raises.} =
  var p = newProgram()
  let e = loadProgram(p, dir)
  if e.len > 0:
    fail e
    return
  createDir(path(dest))
  var l = initLayout(p)
  var files: seq[string] = @[]
  discard moduleFiles(dir, files)
  for f in files:
    let m = extractModuleSuffix(f)
    var body, expected = ""
    var module = parseFromFile(f, sharedPool = p.pool, sharedTags = p.tags)
    var n = sub(beginRead(module))
    while n.hasMore:
      if n.stmtKind == TypeS: checkType l, n, body, expected
      elif n.stmtKind == ProcS: checkProc l, n
      elif n.stmtKind in {GvarS, TvarS, ConstS}: checkGlobal l, n, body, expected
      skip n
    if body.len > 0: compareModule l, dir, dest, m, body, expected

proc main {.raises.} =
  let dest = paramStr(1)
  let hand = dest & "/hand"
  createDir(path(hand))
  writeFile(hand & "/hand.c.nif", HandWritten)
  if execShellCmd(Lengc & " c --compileOnly --isMain --nimcache:" & hand & " " & hand & "/hand.c.nif") != 0:
    fail "lengc rejects the hand written module"
  checkProgram hand, hand
  for i in 2 .. paramCount(): checkProgram paramStr(i), dest & "/" & $i
  echo types, " types, ", fields, " fields, ", globals, " globals, ", exprs, " expressions, ",
    matches, " stores, ", failures, " failures"

try: main()
except: quit "tlayout: cannot write to the scratch folder"
if failures > 0: quit 1
