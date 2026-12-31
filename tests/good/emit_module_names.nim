# C code outside of the procs names procs and imported names of Nim.
import std/syncio

var bufferSize {.importc: "BUFSIZ", header: "<stdio.h>".}: cint
var counter {.importc: "emitted_counter", nodecl.}: cint
proc step(by: cint): cint {.importc: "emitted_step", nodecl.}

proc triple(x: cint): cint {.exportc: "nim_triple".} = x * 3
proc nine(): cint {.importc: "emitted_nine", nodecl.}

proc twice(x: int): int {.noinline.} = x * 2
proc half(x: int): int {.noinline.} = x div 2

# attributes for the C compiler, the procs stay what they are
{.emit: ["extern __typeof__(", twice, ") ", twice, " __attribute__((cold, __noinline__));"].}
{.emit: ["extern __typeof__(", half, ") ", half, " __attribute__((unused)) __attribute__((hot));"].}

# an imported or exported name is its C name
{.emit: ["int ", triple, "(int); int emitted_nine(void) { return ", triple, "(3); }"].}
{.emit: ["int emitted_counter = ", bufferSize, " > 0 ? 3 : 0;\n",
         "int ", step, "(int by) { emitted_counter += by; return emitted_counter; }"].}

echo twice(21), " ", half(84)
echo counter
echo step(4), " ", step(5)
echo counter
echo nine()
