## The functions of `math.h`. The library of the host computes them, so the results are those of the compiled program.

import std / syncio
import values, code, cnames

{.passL: "-lm".}

proc cSin(x: float64): float64 {.importc: "sin", header: "<math.h>".}
proc cCos(x: float64): float64 {.importc: "cos", header: "<math.h>".}
proc cTan(x: float64): float64 {.importc: "tan", header: "<math.h>".}
proc cAsin(x: float64): float64 {.importc: "asin", header: "<math.h>".}
proc cAcos(x: float64): float64 {.importc: "acos", header: "<math.h>".}
proc cAtan(x: float64): float64 {.importc: "atan", header: "<math.h>".}
proc cSinh(x: float64): float64 {.importc: "sinh", header: "<math.h>".}
proc cCosh(x: float64): float64 {.importc: "cosh", header: "<math.h>".}
proc cTanh(x: float64): float64 {.importc: "tanh", header: "<math.h>".}
proc cExp(x: float64): float64 {.importc: "exp", header: "<math.h>".}
proc cExp2(x: float64): float64 {.importc: "exp2", header: "<math.h>".}
proc cExpm1(x: float64): float64 {.importc: "expm1", header: "<math.h>".}
proc cLog(x: float64): float64 {.importc: "log", header: "<math.h>".}
proc cLog2(x: float64): float64 {.importc: "log2", header: "<math.h>".}
proc cLog10(x: float64): float64 {.importc: "log10", header: "<math.h>".}
proc cLog1p(x: float64): float64 {.importc: "log1p", header: "<math.h>".}
proc cSqrt*(x: float64): float64 {.importc: "sqrt", header: "<math.h>".}
proc cCbrt(x: float64): float64 {.importc: "cbrt", header: "<math.h>".}
proc cFloor*(x: float64): float64 {.importc: "floor", header: "<math.h>".}
proc cCeil*(x: float64): float64 {.importc: "ceil", header: "<math.h>".}
proc cTrunc*(x: float64): float64 {.importc: "trunc", header: "<math.h>".}
proc cRound*(x: float64): float64 {.importc: "round", header: "<math.h>".}
proc cFabs(x: float64): float64 {.importc: "fabs", header: "<math.h>".}
proc cErf(x: float64): float64 {.importc: "erf", header: "<math.h>".}
proc cErfc(x: float64): float64 {.importc: "erfc", header: "<math.h>".}
proc cTgamma(x: float64): float64 {.importc: "tgamma", header: "<math.h>".}
proc cLgamma(x: float64): float64 {.importc: "lgamma", header: "<math.h>".}
proc cAsinh(x: float64): float64 {.importc: "asinh", header: "<math.h>".}
proc cAcosh(x: float64): float64 {.importc: "acosh", header: "<math.h>".}
proc cAtanh(x: float64): float64 {.importc: "atanh", header: "<math.h>".}
proc cAtan2(x, y: float64): float64 {.importc: "atan2", header: "<math.h>".}
proc cPow(x, y: float64): float64 {.importc: "pow", header: "<math.h>".}
proc cFmod(x, y: float64): float64 {.importc: "fmod", header: "<math.h>".}
proc cHypot(x, y: float64): float64 {.importc: "hypot", header: "<math.h>".}
proc cCopysign(x, y: float64): float64 {.importc: "copysign", header: "<math.h>".}
proc cSinf(x: float32): float32 {.importc: "sinf", header: "<math.h>".}
proc cCosf(x: float32): float32 {.importc: "cosf", header: "<math.h>".}
proc cTanf(x: float32): float32 {.importc: "tanf", header: "<math.h>".}
proc cExpf(x: float32): float32 {.importc: "expf", header: "<math.h>".}
proc cLogf(x: float32): float32 {.importc: "logf", header: "<math.h>".}
proc cLog2f(x: float32): float32 {.importc: "log2f", header: "<math.h>".}
proc cLog10f(x: float32): float32 {.importc: "log10f", header: "<math.h>".}
proc cPowf(x, y: float32): float32 {.importc: "powf", header: "<math.h>".}
proc cFmodf(x, y: float32): float32 {.importc: "fmodf", header: "<math.h>".}
proc cAtan2f(x, y: float32): float32 {.importc: "atan2f", header: "<math.h>".}
proc cRint(x: float64): float64 {.importc: "rint", header: "<math.h>".}
proc cNearbyint(x: float64): float64 {.importc: "nearbyint", header: "<math.h>".}
proc cNextafter(x, y: float64): float64 {.importc: "nextafter", header: "<math.h>".}
proc cRemainder(x, y: float64): float64 {.importc: "remainder", header: "<math.h>".}
proc cFma(x, y, z: float64): float64 {.importc: "fma", header: "<math.h>".}
proc cAsinf(x: float32): float32 {.importc: "asinf", header: "<math.h>".}
proc cAcosf(x: float32): float32 {.importc: "acosf", header: "<math.h>".}
proc cAtanf(x: float32): float32 {.importc: "atanf", header: "<math.h>".}
proc cSinhf(x: float32): float32 {.importc: "sinhf", header: "<math.h>".}
proc cCoshf(x: float32): float32 {.importc: "coshf", header: "<math.h>".}
proc cTanhf(x: float32): float32 {.importc: "tanhf", header: "<math.h>".}
proc cExp2f(x: float32): float32 {.importc: "exp2f", header: "<math.h>".}
proc cExpm1f(x: float32): float32 {.importc: "expm1f", header: "<math.h>".}
proc cLog1pf(x: float32): float32 {.importc: "log1pf", header: "<math.h>".}
proc cCbrtf(x: float32): float32 {.importc: "cbrtf", header: "<math.h>".}
proc cAsinhf(x: float32): float32 {.importc: "asinhf", header: "<math.h>".}
proc cAcoshf(x: float32): float32 {.importc: "acoshf", header: "<math.h>".}
proc cAtanhf(x: float32): float32 {.importc: "atanhf", header: "<math.h>".}
proc cErff(x: float32): float32 {.importc: "erff", header: "<math.h>".}
proc cErfcf(x: float32): float32 {.importc: "erfcf", header: "<math.h>".}
proc cTgammaf(x: float32): float32 {.importc: "tgammaf", header: "<math.h>".}
proc cLgammaf(x: float32): float32 {.importc: "lgammaf", header: "<math.h>".}
proc cRintf(x: float32): float32 {.importc: "rintf", header: "<math.h>".}
proc cNearbyintf(x: float32): float32 {.importc: "nearbyintf", header: "<math.h>".}
proc cHypotf(x, y: float32): float32 {.importc: "hypotf", header: "<math.h>".}
proc cNextafterf(x, y: float32): float32 {.importc: "nextafterf", header: "<math.h>".}
proc cRemainderf(x, y: float32): float32 {.importc: "remainderf", header: "<math.h>".}
proc cFmaf(x, y, z: float32): float32 {.importc: "fmaf", header: "<math.h>".}

proc unaryMath(f: CFn; x: float64): float64 =
  case f
  of FnSin: result = cSin(x)
  of FnCos: result = cCos(x)
  of FnTan: result = cTan(x)
  of FnAsin: result = cAsin(x)
  of FnAcos: result = cAcos(x)
  of FnAtan: result = cAtan(x)
  of FnSinh: result = cSinh(x)
  of FnCosh: result = cCosh(x)
  of FnTanh: result = cTanh(x)
  of FnExp: result = cExp(x)
  of FnExp2: result = cExp2(x)
  of FnExpm1: result = cExpm1(x)
  of FnLog: result = cLog(x)
  of FnLog2: result = cLog2(x)
  of FnLog10: result = cLog10(x)
  of FnLog1p: result = cLog1p(x)
  of FnSqrt: result = cSqrt(x)
  of FnCbrt: result = cCbrt(x)
  of FnFloor: result = cFloor(x)
  of FnCeil: result = cCeil(x)
  of FnTrunc: result = cTrunc(x)
  of FnRound: result = cRound(x)
  of FnFabs: result = cFabs(x)
  of FnErf: result = cErf(x)
  of FnErfc: result = cErfc(x)
  of FnTgamma: result = cTgamma(x)
  of FnLgamma: result = cLgamma(x)
  of FnAsinh: result = cAsinh(x)
  of FnAcosh: result = cAcosh(x)
  of FnAtanh: result = cAtanh(x)
  of FnRint: result = cRint(x)
  of FnNearbyint: result = cNearbyint(x)
  else: quit "lengi: unaryMath does not know " & $f

proc smallMath(f: CFn; x, y, z: float32): float32 =
  case f
  of FnSinf: result = cSinf(x)
  of FnCosf: result = cCosf(x)
  of FnTanf: result = cTanf(x)
  of FnExpf: result = cExpf(x)
  of FnLogf: result = cLogf(x)
  of FnLog2f: result = cLog2f(x)
  of FnLog10f: result = cLog10f(x)
  of FnPowf: result = cPowf(x, y)
  of FnFmodf: result = cFmodf(x, y)
  of FnAtan2f: result = cAtan2f(x, y)
  of FnSqrtf: result = float32(cSqrt(float64(x)))   # exact, the double has enough bits
  of FnFloorf: result = float32(cFloor(float64(x)))
  of FnCeilf: result = float32(cCeil(float64(x)))
  of FnTruncf: result = float32(cTrunc(float64(x)))
  of FnRoundf: result = float32(cRound(float64(x)))
  of FnFabsf: result = float32(cFabs(float64(x)))
  of FnAsinf: result = cAsinf(x)
  of FnAcosf: result = cAcosf(x)
  of FnAtanf: result = cAtanf(x)
  of FnSinhf: result = cSinhf(x)
  of FnCoshf: result = cCoshf(x)
  of FnTanhf: result = cTanhf(x)
  of FnExp2f: result = cExp2f(x)
  of FnExpm1f: result = cExpm1f(x)
  of FnLog1pf: result = cLog1pf(x)
  of FnCbrtf: result = cCbrtf(x)
  of FnAsinhf: result = cAsinhf(x)
  of FnAcoshf: result = cAcoshf(x)
  of FnAtanhf: result = cAtanhf(x)
  of FnErff: result = cErff(x)
  of FnErfcf: result = cErfcf(x)
  of FnTgammaf: result = cTgammaf(x)
  of FnLgammaf: result = cLgammaf(x)
  of FnRintf: result = cRintf(x)
  of FnNearbyintf: result = cNearbyintf(x)
  of FnHypotf: result = cHypotf(x, y)
  of FnNextafterf: result = cNextafterf(x, y)
  of FnRemainderf: result = cRemainderf(x, y)
  of FnFmaf: result = cFmaf(x, y, z)
  else: quit "lengi: smallMath does not know " & $f

proc asF64*(s: Scalar): float64 {.inline.} = cast[float64](s.bits)
proc asF32*(s: Scalar): float32 {.inline.} = cast[float32](uint32(s.bits and 0xffffffff'u64))
proc ofF64*(x: float64): Scalar {.inline.} = Scalar(bits: cast[uint64](x), prov: NoAlloc, init: true)
proc ofF32*(x: float32): Scalar {.inline.} = Scalar(bits: uint64(cast[uint32](x)), prov: NoAlloc, init: true)

proc mathCall*(f: CFn; a: Regs; n: int): Scalar =
  if f >= FnSinf:
    return ofF32(smallMath(f, asF32(a[0]), (if n > 1: asF32(a[1]) else: 0'f32), (if n > 2: asF32(a[2]) else: 0'f32)))
  let x = asF64(a[0])
  case f
  of FnAtan2: result = ofF64(cAtan2(x, asF64(a[1])))
  of FnPow: result = ofF64(cPow(x, asF64(a[1])))
  of FnFmod: result = ofF64(cFmod(x, asF64(a[1])))
  of FnHypot: result = ofF64(cHypot(x, asF64(a[1])))
  of FnCopysign: result = ofF64(cCopysign(x, asF64(a[1])))
  of FnNextafter: result = ofF64(cNextafter(x, asF64(a[1])))
  of FnRemainder: result = ofF64(cRemainder(x, asF64(a[1])))
  of FnFma: result = ofF64(cFma(x, asF64(a[1]), asF64(a[2])))
  else: result = ofF64(unaryMath(f, x))
