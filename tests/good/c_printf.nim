# printf and its relatives. The C library keeps the output until the end.
import std/syncio

proc printf(format: cstring): cint {.importc: "printf", varargs, header: "<stdio.h>".}
proc snprintf(buf: pointer; n: csize_t; format: cstring): cint {.importc: "snprintf", varargs, header: "<stdio.h>".}
proc puts(s: cstring): cint {.importc: "puts", header: "<stdio.h>".}
proc putchar(c: cint): cint {.importc: "putchar", header: "<stdio.h>".}

discard printf("%d %i %u|%5d|%-5d|%05d|%+d\n", cint(-3), cint(4), cuint(5), cint(6), cint(7), cint(8), cint(9))
discard printf("%ld %lu %lld %zu\n", clong(-1), culong(18446744073709551615'u64), -5'i64, csize_t(12))
discard printf("%hhd %hd %hu\n", cint(300), cint(70000), cint(-1))
discard printf("%x %X %#x %o %c %%\n", cuint(255), cuint(255), cuint(16), cuint(8), cint(65))
discard printf("%f %.2f %10.3f %e %g %g\n", 1.5, 2.345, 3.14159, 12345.678, 0.0001, 1e20)
discard printf("%s|%8s|%-8s|%.2s|%*d|%.*f\n", cstring"text", cstring"right", cstring"left", cstring"cut", cint(6),
               cint(42), cint(1), 2.25)
discard puts("a line")
discard putchar(cint(ord('x')))
discard putchar(10)

var buf: array[8, char]
echo snprintf(addr buf[0], csize_t(8), "%d-%s", cint(123), cstring"abcdefgh")
var i = 0
while buf[i] != '\0':
  stdout.write buf[i]
  inc i
echo ""
echo snprintf(addr buf[0], csize_t(0), "%d", cint(5))

# far wider than the buffer that most numbers need
echo snprintf(addr buf[0], csize_t(0), "%2000d", cint(5)), " ", snprintf(addr buf[0], csize_t(0), "%.1500f", 0.1), " ",
  snprintf(addr buf[0], csize_t(0), "%-*c|", cint(1200), cint(65)), " ",
  snprintf(addr buf[0], csize_t(0), "%0*d", cint(3000), cint(-5)), " ",
  snprintf(addr buf[0], csize_t(0), "%f", 1e300)
discard printf("[%+-6d] [%-06d] [% 5d] [%-*d] [%*s] [%-7.3s]\n", cint(5), cint(7), cint(9), cint(-6), cint(4), cint(-6),
               cstring"ab", cstring"abcdef")

type Printer = proc (format: cstring): cint {.varargs.}
var show: Printer = cast[Printer](printf)
discard show("%d %s\n", cint(7), cstring"through a pointer")
