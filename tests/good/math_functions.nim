# Every function of the math library that lengi knows, in both sizes.
import std/syncio

{.passL: "-lm".}

proc sin(x: float64): float64 {.importc, header: "<math.h>".}
proc cos(x: float64): float64 {.importc, header: "<math.h>".}
proc tan(x: float64): float64 {.importc, header: "<math.h>".}
proc asin(x: float64): float64 {.importc, header: "<math.h>".}
proc acos(x: float64): float64 {.importc, header: "<math.h>".}
proc atan(x: float64): float64 {.importc, header: "<math.h>".}
proc sinh(x: float64): float64 {.importc, header: "<math.h>".}
proc cosh(x: float64): float64 {.importc, header: "<math.h>".}
proc tanh(x: float64): float64 {.importc, header: "<math.h>".}
proc exp(x: float64): float64 {.importc, header: "<math.h>".}
proc exp2(x: float64): float64 {.importc, header: "<math.h>".}
proc expm1(x: float64): float64 {.importc, header: "<math.h>".}
proc log(x: float64): float64 {.importc, header: "<math.h>".}
proc log2(x: float64): float64 {.importc, header: "<math.h>".}
proc log10(x: float64): float64 {.importc, header: "<math.h>".}
proc log1p(x: float64): float64 {.importc, header: "<math.h>".}
proc sqrt(x: float64): float64 {.importc, header: "<math.h>".}
proc cbrt(x: float64): float64 {.importc, header: "<math.h>".}
proc floor(x: float64): float64 {.importc, header: "<math.h>".}
proc ceil(x: float64): float64 {.importc, header: "<math.h>".}
proc trunc(x: float64): float64 {.importc, header: "<math.h>".}
proc round(x: float64): float64 {.importc, header: "<math.h>".}
proc fabs(x: float64): float64 {.importc, header: "<math.h>".}
proc erf(x: float64): float64 {.importc, header: "<math.h>".}
proc erfc(x: float64): float64 {.importc, header: "<math.h>".}
proc tgamma(x: float64): float64 {.importc, header: "<math.h>".}
proc lgamma(x: float64): float64 {.importc, header: "<math.h>".}
proc asinh(x: float64): float64 {.importc, header: "<math.h>".}
proc atanh(x: float64): float64 {.importc, header: "<math.h>".}
proc acosh(x: float64): float64 {.importc, header: "<math.h>".}
proc atan2(x, y: float64): float64 {.importc, header: "<math.h>".}
proc pow(x, y: float64): float64 {.importc, header: "<math.h>".}
proc fmod(x, y: float64): float64 {.importc, header: "<math.h>".}
proc hypot(x, y: float64): float64 {.importc, header: "<math.h>".}
proc copysign(x, y: float64): float64 {.importc, header: "<math.h>".}
proc sinf(x: float32): float32 {.importc, header: "<math.h>".}
proc cosf(x: float32): float32 {.importc, header: "<math.h>".}
proc tanf(x: float32): float32 {.importc, header: "<math.h>".}
proc expf(x: float32): float32 {.importc, header: "<math.h>".}
proc logf(x: float32): float32 {.importc, header: "<math.h>".}
proc sqrtf(x: float32): float32 {.importc, header: "<math.h>".}
proc floorf(x: float32): float32 {.importc, header: "<math.h>".}
proc ceilf(x: float32): float32 {.importc, header: "<math.h>".}
proc truncf(x: float32): float32 {.importc, header: "<math.h>".}
proc roundf(x: float32): float32 {.importc, header: "<math.h>".}
proc fabsf(x: float32): float32 {.importc, header: "<math.h>".}
proc log2f(x: float32): float32 {.importc, header: "<math.h>".}
proc log10f(x: float32): float32 {.importc, header: "<math.h>".}
proc powf(x, y: float32): float32 {.importc, header: "<math.h>".}
proc fmodf(x, y: float32): float32 {.importc, header: "<math.h>".}
proc atan2f(x, y: float32): float32 {.importc, header: "<math.h>".}

proc main(x, y: float64; a, b: float32) =
  echo "sin ", sin(x)
  echo "cos ", cos(x)
  echo "tan ", tan(x)
  echo "asin ", asin(x)
  echo "acos ", acos(x)
  echo "atan ", atan(x)
  echo "sinh ", sinh(x)
  echo "cosh ", cosh(x)
  echo "tanh ", tanh(x)
  echo "exp ", exp(x)
  echo "exp2 ", exp2(x)
  echo "expm1 ", expm1(x)
  echo "log ", log(x)
  echo "log2 ", log2(x)
  echo "log10 ", log10(x)
  echo "log1p ", log1p(x)
  echo "sqrt ", sqrt(x)
  echo "cbrt ", cbrt(x)
  echo "floor ", floor(x)
  echo "ceil ", ceil(x)
  echo "trunc ", trunc(x)
  echo "round ", round(x)
  echo "fabs ", fabs(x)
  echo "erf ", erf(x)
  echo "erfc ", erfc(x)
  echo "tgamma ", tgamma(x)
  echo "lgamma ", lgamma(x)
  echo "asinh ", asinh(x)
  echo "atanh ", atanh(x)
  echo "acosh ", acosh(y)
  echo "atan2 ", atan2(y, x), " ", atan2(-y, x)
  echo "pow ", pow(y, x), " ", pow(-y, x)
  echo "fmod ", fmod(y, x), " ", fmod(-y, x)
  echo "hypot ", hypot(y, x), " ", hypot(-y, x)
  echo "copysign ", copysign(y, x), " ", copysign(-y, x)
  echo "copysign ", copysign(y, -x)
  echo "floor ", floor(-y), " ", floorf(-b)
  echo "ceil ", ceil(-y), " ", ceilf(-b)
  echo "trunc ", trunc(-y), " ", truncf(-b)
  echo "round ", round(-y), " ", roundf(-b)
  echo "fabs ", fabs(-y), " ", fabsf(-b)
  echo "sinf ", sinf(a)
  echo "cosf ", cosf(a)
  echo "tanf ", tanf(a)
  echo "expf ", expf(a)
  echo "logf ", logf(a)
  echo "sqrtf ", sqrtf(a)
  echo "floorf ", floorf(a)
  echo "ceilf ", ceilf(a)
  echo "truncf ", truncf(a)
  echo "roundf ", roundf(a)
  echo "fabsf ", fabsf(a)
  echo "log2f ", log2f(a)
  echo "log10f ", log10f(a)
  echo "powf ", powf(b, a)
  echo "fmodf ", fmodf(b, a)
  echo "atan2f ", atan2f(b, a)

main(0.625, 2.5, 0.625'f32, 2.5'f32)
