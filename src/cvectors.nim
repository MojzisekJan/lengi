## The functions of the compiler behind `emmintrin.h` and `xmmintrin.h`, in C with loops over the elements. Only a program
## that uses them gets this file. It does not go through the preprocessor, so the text is put together here.

import std / strutils

const Types = """
typedef char V16qi __attribute__((vector_size(16)));
typedef short V8hi __attribute__((vector_size(16)));
typedef int V4si __attribute__((vector_size(16)));
typedef long long V2di __attribute__((vector_size(16)));
typedef float V4sf __attribute__((vector_size(16)));
typedef double V2df __attribute__((vector_size(16)));
double rint(double);
double sqrt(double);
float sqrtf(float);
static int near(int v, int low, int high) { return v < low ? low : v > high ? high : v; }
static int to_int(double x) { return x >= -2147483648.0 && x < 2147483648.0 ? (int)x : (int)0x80000000; }
static long to_long(double x) { return x >= -0x1p63 && x < 0x1p63 ? (long)x : (long)0x8000000000000000; }
"""

const Others = """
int lengi_pmovmskb128(V16qi a) { int r = 0; for (int i = 0; i < 16; i++) r |= (a[i] < 0) << i; return r; }
int lengi_movmskps(V4sf a) { int r = 0, *p = (int *)&a; for (int i = 0; i < 4; i++) r |= (p[i] < 0) << i; return r; }
int lengi_movmskpd(V2df a) { long *p = (long *)&a; return (p[0] < 0) | (p[1] < 0) << 1; }
V2di lengi_pslldqi128(V2di a, int bits) {
  V2di r;
  unsigned char *to = (unsigned char *)&r, *from = (unsigned char *)&a;
  int n = (bits & 0xFF8) / 8;
  for (int i = 0; i < 16; i++) to[i] = i < n ? 0 : from[i - n];
  return r;
}
V2di lengi_psrldqi128(V2di a, int bits) {
  V2di r;
  unsigned char *to = (unsigned char *)&r, *from = (unsigned char *)&a;
  int n = (bits & 0xFF8) / 8;
  for (int i = 0; i < 16; i++) to[i] = i + n > 15 ? 0 : from[i + n];
  return r;
}
V4si lengi_pshufd(V4si a, int m) { V4si r; for (int i = 0; i < 4; i++) r[i] = a[m >> 2 * i & 3]; return r; }
V8hi lengi_pshuflw(V8hi a, int m) { V8hi r = a; for (int i = 0; i < 4; i++) r[i] = a[m >> 2 * i & 3]; return r; }
V8hi lengi_pshufhw(V8hi a, int m) { V8hi r = a; for (int i = 0; i < 4; i++) r[i + 4] = a[4 + (m >> 2 * i & 3)]; return r; }
V4sf lengi_shufps(V4sf a, V4sf b, int m) { V4sf r = {a[m & 3], a[m >> 2 & 3], b[m >> 4 & 3], b[m >> 6 & 3]}; return r; }
V2df lengi_shufpd(V2df a, V2df b, int m) { V2df r = {a[m & 1], b[m >> 1 & 1]}; return r; }
V8hi lengi_packssdw128(V4si a, V4si b) {
  V8hi r;
  for (int i = 0; i < 4; i++) { r[i] = near(a[i], -32768, 32767); r[i + 4] = near(b[i], -32768, 32767); }
  return r;
}
V16qi lengi_packsswb128(V8hi a, V8hi b) {
  V16qi r;
  for (int i = 0; i < 8; i++) { r[i] = near(a[i], -128, 127); r[i + 8] = near(b[i], -128, 127); }
  return r;
}
V16qi lengi_packuswb128(V8hi a, V8hi b) {
  V16qi r;
  for (int i = 0; i < 8; i++) { r[i] = near(a[i], 0, 255); r[i + 8] = near(b[i], 0, 255); }
  return r;
}
V4si lengi_pmaddwd128(V8hi a, V8hi b) {
  V4si r;
  for (int i = 0; i < 4; i++) r[i] = (unsigned)(a[2 * i] * b[2 * i]) + (unsigned)(a[2 * i + 1] * b[2 * i + 1]);
  return r;
}
V2di lengi_psadbw128(V16qi a, V16qi b) {
  V2di r = {0, 0};
  for (int i = 0; i < 16; i++) {
    int d = (unsigned char)a[i] - (unsigned char)b[i];
    r[i / 8] += d < 0 ? -d : d;
  }
  return r;
}
V2di lengi_pmuludq128(V4si a, V4si b) {
  V2di r = {(unsigned long)(unsigned)a[0] * (unsigned)b[0], (unsigned long)(unsigned)a[2] * (unsigned)b[2]};
  return r;
}
V4sf lengi_cvtdq2ps(V4si a) { V4sf r; for (int i = 0; i < 4; i++) r[i] = a[i]; return r; }
V2df lengi_cvtdq2pd(V4si a) { V2df r = {a[0], a[1]}; return r; }
V2df lengi_cvtps2pd(V4sf a) { V2df r = {a[0], a[1]}; return r; }
V4sf lengi_cvtpd2ps(V2df a) { V4sf r = {a[0], a[1], 0, 0}; return r; }
V4si lengi_cvtps2dq(V4sf a) { V4si r; for (int i = 0; i < 4; i++) r[i] = to_int(rint(a[i])); return r; }
V4si lengi_cvttps2dq(V4sf a) { V4si r; for (int i = 0; i < 4; i++) r[i] = to_int(a[i]); return r; }
V4si lengi_cvtpd2dq(V2df a) { V4si r = {to_int(rint(a[0])), to_int(rint(a[1])), 0, 0}; return r; }
V4si lengi_cvttpd2dq(V2df a) { V4si r = {to_int(a[0]), to_int(a[1]), 0, 0}; return r; }
int lengi_cvtss2si(V4sf a) { return to_int(rint(a[0])); }
int lengi_cvttss2si(V4sf a) { return to_int(a[0]); }
int lengi_cvtsd2si(V2df a) { return to_int(rint(a[0])); }
int lengi_cvttsd2si(V2df a) { return to_int(a[0]); }
long lengi_cvtss2si64(V4sf a) { return to_long(rint(a[0])); }
long lengi_cvttss2si64(V4sf a) { return to_long(a[0]); }
long lengi_cvtsd2si64(V2df a) { return to_long(rint(a[0])); }
long lengi_cvttsd2si64(V2df a) { return to_long(a[0]); }
V4sf lengi_cvtsi2ss(V4sf a, int b) { a[0] = b; return a; }
V4sf lengi_cvtsi642ss(V4sf a, long b) { a[0] = b; return a; }
V2df lengi_cvtsi2sd(V2df a, int b) { a[0] = b; return a; }
V2df lengi_cvtsi642sd(V2df a, long b) { a[0] = b; return a; }
V4sf lengi_cvtsd2ss(V4sf a, V2df b) { a[0] = b[0]; return a; }
V2df lengi_cvtss2sd(V2df a, V4sf b) { a[0] = b[0]; return a; }
V4sf lengi_movss(V4sf a, V4sf b) { a[0] = b[0]; return a; }
V2df lengi_movsd(V2df a, V2df b) { a[0] = b[0]; return a; }
V4sf lengi_movhlps(V4sf a, V4sf b) { a[0] = b[2]; a[1] = b[3]; return a; }
V4sf lengi_movlhps(V4sf a, V4sf b) { a[2] = b[0]; a[3] = b[1]; return a; }
V2di lengi_movq128(V2di a) { a[1] = 0; return a; }
V4sf lengi_loadhps(V4sf a, void *p) { float *f = p; a[2] = f[0]; a[3] = f[1]; return a; }
V4sf lengi_loadlps(V4sf a, void *p) { float *f = p; a[0] = f[0]; a[1] = f[1]; return a; }
void lengi_storehps(void *p, V4sf a) { float *f = p; f[0] = a[2]; f[1] = a[3]; }
void lengi_storelps(void *p, V4sf a) { float *f = p; f[0] = a[0]; f[1] = a[1]; }
V2df lengi_loadhpd(V2df a, void *p) { a[1] = *(double *)p; return a; }
V2df lengi_loadlpd(V2df a, void *p) { a[0] = *(double *)p; return a; }
void lengi_movntdq(void *p, V2di a) { *(V2di *)p = a; }
void lengi_movntps(void *p, V4sf a) { *(V4sf *)p = a; }
void lengi_movntpd(void *p, V2df a) { *(V2df *)p = a; }
void lengi_movnti(void *p, int a) { *(int *)p = a; }
void lengi_movnti64(void *p, long a) { *(long *)p = a; }
void lengi_maskmovdqu(V16qi a, V16qi mask, void *p) { for (int i = 0; i < 16; i++) if (mask[i] < 0) ((char *)p)[i] = a[i]; }
int lengi_vec_ext_v16qi(V16qi a, int i) { return (unsigned char)a[i & 15]; }
int lengi_vec_ext_v8hi(V8hi a, int i) { return (unsigned short)a[i & 7]; }
int lengi_vec_ext_v4si(V4si a, int i) { return a[i & 3]; }
long lengi_vec_ext_v2di(V2di a, int i) { return a[i & 1]; }
V8hi lengi_vec_set_v8hi(V8hi a, int v, int i) { a[i & 7] = v; return a; }
"""

proc each(name, typ: string; count: int; value: string): string =
  typ & " lengi_" & name & "(" & typ & " a, " & typ & " b) { " & typ & " r; for (int i = 0; i < " & $count & "; i++) r[i] = " &
    value & "; return r; }\n"

proc shifts(letter, typ, unsign: string; bits: int): string =
  ## By a number, and by the lower half of a vector.
  result = ""
  let count = 128 div bits
  for kind in ["psll", "psrl", "psra"]:
    if kind == "psra" and bits == 64: continue
    let value = case kind
                of "psll": "n > " & $(bits - 1) & " ? 0 : (" & unsign & ")a[i] << n"
                of "psrl": "n > " & $(bits - 1) & " ? 0 : (" & unsign & ")a[i] >> n"
                else: "a[i] >> (n > " & $(bits - 1) & " ? " & $(bits - 1) & " : n)"
    let body = typ & " r; for (int i = 0; i < " & $count & "; i++) r[i] = " & value & "; return r; }\n"
    result.add typ & " lengi_" & kind & letter & "i128(" & typ & " a, int by) { unsigned n = by; " & body
    result.add typ & " lengi_" & kind & letter & "128(" & typ & " a, " & typ & " b) { unsigned long n = *(unsigned long *)&b; " & body

proc unpacks(name, typ: string; count: int): string =
  result = ""
  for half in 0 .. 1:
    result.add each(name.replace("?", if half == 0: "l" else: "h"), typ, count,
                    "i & 1 ? b[i / 2 + " & $(half * count div 2) & "] : a[i / 2 + " & $(half * count div 2) & "]")

proc floats(typ, elem, whole, one, all: string; count: int): string =
  ## `one` and `all` are the endings of the names, `ss` and `ps`.
  result = ""
  for (name, value) in items([("add", "a[0] + b[0]"), ("sub", "a[0] - b[0]"), ("mul", "a[0] * b[0]"), ("div", "a[0] / b[0]"),
                              ("min", "a[0] < b[0] ? a[0] : b[0]"), ("max", "a[0] > b[0] ? a[0] : b[0]")]):
    result.add typ & " lengi_" & name & one & "(" & typ & " a, " & typ & " b) { a[0] = " & value & "; return a; }\n"
  result.add each("min" & all, typ, count, "a[i] < b[i] ? a[i] : b[i]")
  result.add each("max" & all, typ, count, "a[i] > b[i] ? a[i] : b[i]")
  let root = if elem == "float": "sqrtf" else: "sqrt"
  result.add typ & " lengi_sqrt" & one & "(" & typ & " a) { a[0] = " & root & "(a[0]); return a; }\n"
  result.add typ & " lengi_sqrt" & all & "(" & typ & " a) { for (int i = 0; i < " & $count & "; i++) a[i] = " & root &
    "(a[i]); return a; }\n"
  for (name, value) in items([("and", "x[i] & y[i]"), ("or", "x[i] | y[i]"), ("xor", "x[i] ^ y[i]"), ("andn", "~x[i] & y[i]")]):
    result.add typ & " lengi_" & name & all & "(" & typ & " a, " & typ & " b) { " & whole & " *x = (" & whole & " *)&a, *y = (" &
      whole & " *)&b; for (int i = 0; i < " & $count & "; i++) x[i] = " & value & "; return a; }\n"
  for (name, value) in items([("eq", "a[i] == b[i]"), ("lt", "a[i] < b[i]"), ("le", "a[i] <= b[i]"), ("gt", "a[i] > b[i]"),
                              ("ge", "a[i] >= b[i]"), ("neq", "a[i] != b[i]"), ("nlt", "!(a[i] < b[i])"), ("nle", "!(a[i] <= b[i])"),
                              ("ngt", "!(a[i] > b[i])"), ("nge", "!(a[i] >= b[i])"), ("ord", "a[i] == a[i] && b[i] == b[i]"),
                              ("unord", "a[i] != a[i] || b[i] != b[i]")]):
    for (ending, n) in items([(one, 1), (all, count)]):
      result.add typ & " lengi_cmp" & name & ending & "(" & typ & " a, " & typ & " b) { " & typ & " r = a; for (int i = 0; i < " &
        $n & "; i++) ((" & whole & " *)&r)[i] = " & value & " ? -1 : 0; return r; }\n"
  let middle = if elem == "float": "" else: "sd"
  for (name, value) in items([("eq", "a[0] == b[0]"), ("lt", "a[0] < b[0]"), ("le", "a[0] <= b[0]"), ("gt", "a[0] > b[0]"),
                              ("ge", "a[0] >= b[0]"), ("neq", "a[0] != b[0]")]):
    for start in ["comi", "ucomi"]:
      result.add "int lengi_" & start & middle & name & "(" & typ & " a, " & typ & " b) { return " & value & "; }\n"

proc vectorLibrary*(): string =
  const
    A = "(unsigned char)a[i]"
    B = "(unsigned char)b[i]"
    X = "(unsigned short)a[i]"
    Y = "(unsigned short)b[i]"
  result = Types & Others
  for (name, typ, count, value) in items([
      ("paddsb128", "V16qi", 16, "near(a[i] + b[i], -128, 127)"), ("psubsb128", "V16qi", 16, "near(a[i] - b[i], -128, 127)"),
      ("paddsw128", "V8hi", 8, "near(a[i] + b[i], -32768, 32767)"), ("psubsw128", "V8hi", 8, "near(a[i] - b[i], -32768, 32767)"),
      ("paddusb128", "V16qi", 16, "near(" & A & " + " & B & ", 0, 255)"),
      ("psubusb128", "V16qi", 16, "near(" & A & " - " & B & ", 0, 255)"),
      ("paddusw128", "V8hi", 8, "near(" & X & " + " & Y & ", 0, 65535)"),
      ("psubusw128", "V8hi", 8, "near(" & X & " - " & Y & ", 0, 65535)"),
      ("pavgb128", "V16qi", 16, "(" & A & " + " & B & " + 1) >> 1"), ("pavgw128", "V8hi", 8, "(" & X & " + " & Y & " + 1) >> 1"),
      ("pmaxsw128", "V8hi", 8, "a[i] > b[i] ? a[i] : b[i]"), ("pminsw128", "V8hi", 8, "a[i] < b[i] ? a[i] : b[i]"),
      ("pmaxub128", "V16qi", 16, A & " > " & B & " ? a[i] : b[i]"), ("pminub128", "V16qi", 16, A & " < " & B & " ? a[i] : b[i]"),
      ("pmulhw128", "V8hi", 8, "a[i] * b[i] >> 16"), ("pmulhuw128", "V8hi", 8, "(unsigned)" & X & " * " & Y & " >> 16"),
      ("pandn128", "V2di", 2, "~a[i] & b[i]")]):
    result.add each(name, typ, count, value)
  result.add shifts("w", "V8hi", "unsigned short", 16)
  result.add shifts("d", "V4si", "unsigned", 32)
  result.add shifts("q", "V2di", "unsigned long", 64)
  for (name, typ, count) in items([("punpck?bw128", "V16qi", 16), ("punpck?wd128", "V8hi", 8), ("punpck?dq128", "V4si", 4),
                                   ("punpck?qdq128", "V2di", 2), ("unpck?ps", "V4sf", 4), ("unpck?pd", "V2df", 2)]):
    result.add unpacks(name, typ, count)
  result.add floats("V4sf", "float", "int", "ss", "ps", 4)
  result.add floats("V2df", "double", "long", "sd", "pd", 2)

proc vectorResult*(name: string): string =
  ## The type of the result: one of `Types`, `int`, `long`, `void`, or "" for that of the first argument. The name
  ## has no prefix.
  case name
  of "packssdw128": "V8hi"
  of "packsswb128", "packuswb128": "V16qi"
  of "pmaddwd128", "cvtps2dq", "cvttps2dq", "cvtpd2dq", "cvttpd2dq": "V4si"
  of "psadbw128", "pmuludq128": "V2di"
  of "cvtdq2ps", "cvtpd2ps": "V4sf"
  of "cvtdq2pd", "cvtps2pd": "V2df"
  of "vec_ext_v2di": "long"
  else:
    if name.endsWith("si64") and name.startsWith("cvt"): "long"
    elif name.endsWith("2si") and name.startsWith("cvt"): "int"
    elif name.startsWith("comi") or name.startsWith("ucomi") or name.startsWith("vec_ext_") or name.contains("movmsk"): "int"
    elif name.startsWith("movnt") or name.startsWith("store") or name == "maskmovdqu": "void"
    else: ""

proc hasVectorCall*(name: string): bool =
  ## Without the prefix. Reads the text, so it is asked once for each name.
  vectorLibrary().contains(" lengi_" & name & "(")
