## `FILE` of the C library. The program gets the address of a heap block of its own, so that lengi reports the use of a
## file after `fclose` and a file that is never closed. The buffer and the position are in the C library of the host.

import std / tables
import platform, arglists, values, memory, code, cnames, messages, transfer, printf, externs, folders, macos, cstrings, times, hostinfo

{.feature: "assumeSync".}      # lengi has one thread

const
  Eof = -1

proc hostClose(fd: int32): int32 {.importc: "close", header: "<unistd.h>".}
proc hostFdopen(fd: int32; mode: pointer): unchecked pointer {.importc: "fdopen", header: "<stdio.h>".}
proc hostFopen(path, mode: pointer): unchecked pointer {.importc: "fopen", header: "<stdio.h>".}
proc hostFflush(f: nil pointer): int32 {.importc: "fflush", header: "<stdio.h>".}
proc hostFclose(f: pointer): int32 {.importc: "fclose", header: "<stdio.h>".}
proc hostFputc(c: int32; f: pointer): int32 {.importc: "fputc", header: "<stdio.h>".}
proc hostFgetc(f: pointer): int32 {.importc: "fgetc", header: "<stdio.h>".}
proc hostUngetc(c: int32; f: pointer): int32 {.importc: "ungetc", header: "<stdio.h>".}
proc hostFread(buf: pointer; size, n: uint; f: pointer): uint {.importc: "fread", header: "<stdio.h>".}
proc hostFwrite(buf: pointer; size, n: uint; f: pointer): uint {.importc: "fwrite", header: "<stdio.h>".}
proc hostFseek(f: pointer; offset: int; origin: int32): int32 {.importc: "fseek", header: "<stdio.h>".}
proc hostFtell(f: pointer): int {.importc: "ftell", header: "<stdio.h>".}
proc hostRewind(f: pointer) {.importc: "rewind", header: "<stdio.h>".}
proc hostFeof(f: pointer): int32 {.importc: "feof", header: "<stdio.h>".}
proc hostFerror(f: pointer): int32 {.importc: "ferror", header: "<stdio.h>".}
proc hostClearerr(f: pointer) {.importc: "clearerr", header: "<stdio.h>".}
proc hostSetvbuf(f: pointer; buffer: nil pointer; mode: int32; size: uint): int32 {.importc: "setvbuf", header: "<stdio.h>".}
proc hostFreopen(path, mode, f: pointer): nil pointer {.importc: "freopen", header: "<stdio.h>".}
proc hostFileno(f: pointer): int32 {.importc: "fileno", header: "<stdio.h>".}

var hostStdin {.importc: "stdin", header: "<stdio.h>".}: pointer
var hostStderr {.importc: "stderr", header: "<stdio.h>".}: pointer

proc flushFiles*() =
  ## At the end of the program, for files that it did not close. `quit` of lengi itself does not do it.
  discard hostFflush(nil)

proc openFile(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  ## `fopen` and `fdopen`.
  var path: Buffer = @[]
  var mode: Buffer = @[]
  result = if f == FnFopen: fetchCString(m, toPointer(a[0]), path) else: ok()
  if not result.failed: result = fetchCString(m, toPointer(a[1]), mode)
  if result.failed: return
  let file = if f == FnFopen: hostFopen(data(path), data(mode)) else: hostFdopen(visible(int32Of(a[0])), data(mode))
  keepErrno m, h
  if file == nil: return
  if f == FnFopen and opensMemory(hostFileno(file)):
    discard hostFclose(file)
    return memoryFailure(f)
  result = blockFor(m, h, FileSize, false, dest)
  if result.failed or dest.bits == 0'u64: discard hostFclose(file)
  else: h.files[int32(dest.prov)] = Handle(kind: OpenFile, at: file)

proc fileArg(f: CFn): int =
  ## Where the function takes its `FILE`.
  case f
  of FnFputs, FnFputc, FnUngetc: 1
  of FnFgets, FnFreopen: 2
  of FnFread, FnFwrite: 3
  else: 0

proc closeFile(m: Machine; h: var Host; p: Pointer; file: pointer; dest: var Scalar): Failure =
  h.files.del int32(p.prov)
  dest = number(int(hostFclose(file)))
  result = heapFree(m, p, h.site)

proc closeStream(m: Machine; h: var Host; p: Pointer; dest: var Scalar): Failure =
  ## `fclose` of stdin, stdout or stderr. Only the descriptor of the host is closed, lengi may still use its own `FILE`.
  var isWritten = true
  var fd = 0'i32
  if p.prov == m.streams[1].prov:
    fd = 1'i32
    isWritten = flushPrinted(h)
  elif p.prov == m.streams[2].prov:
    fd = 2'i32
    isWritten = hostFflush(hostStderr) == 0'i32
  let isClosed = hostClose(fd) == 0'i32
  dest = number(if isWritten and isClosed: 0 else: Eof)
  keepErrno m, h
  result = release(m.mem, p, Global, h.site)

proc writeText(s: Buffer; file: pointer): Scalar =
  if s.len == 0: return number(0)
  let n = uint(s.len)
  result = number(if hostFwrite(cast[pointer](addr s[0]), 1'u, n, file) == n: s.len else: Eof)
  if file == hostStderr: noteOutput 2'i32, s[s.len - 1]

proc readLine(m: Machine; a: Regs; file: pointer; dest: var Scalar): Failure =
  ## As `fgets`: at most one line, with its end and a zero.
  let room = int(int32Of(a[1]))
  var s: Buffer = @[]
  while s.len < room - 1 and (s.len == 0 or s[s.len - 1] != uint8('\n')):
    let c = hostFgetc(file)
    if c < 0'i32: break
    s.add uint8(c)
  result = ok()
  if s.len == 0 and room != 1: return
  s.add 0'u8
  dest = a[0]
  result = put(m, toPointer(a[0]), s, s.len)

proc moveBlocks(m: Machine; f: CFn; a: Regs; file: pointer; dest: var Scalar): Failure =
  ## `fread` and `fwrite` with `a[2]` blocks of `a[1]` bytes.
  let size = uint(a[1].bits)
  let total = cast[int](a[1].bits * a[2].bits)
  var s: Buffer = @[]
  result = ok()
  if total <= 0: return
  if f == FnFwrite:
    result = fetch(m, toPointer(a[0]), total, s)
    if not result.failed: dest = number(int(hostFwrite(data(s), size, uint(a[2].bits), file)))
  else:
    let room = roomAt(m, toPointer(a[0]), total)
    s = buffer(room)
    let got = int(hostFread(data(s), 1'u, uint(room), file))
    dest = number(got div int(size))
    result = put(m, toPointer(a[0]), s, got)

proc callC*(m: Machine; h: var Host; id: int32; a: Regs; n: int; dest: var Scalar): Failure

proc openAgain(m: Machine; h: var Host; a: Regs; p: Pointer; file: pointer; dest: var Scalar): Failure =
  ## `freopen`. The C library keeps the `FILE`, but closes it when the file cannot be opened.
  if a[0].bits == 0'u64: return failure(Unsupported, "freopen without a path")
  var path: Buffer = @[]
  var mode: Buffer = @[]
  result = fetchCString(m, toPointer(a[0]), path)
  if not result.failed: result = fetchCString(m, toPointer(a[1]), mode)
  if result.failed: return
  let opened = hostFreopen(data(path), data(mode), file)
  keepErrno m, h
  if opened != nil:
    if opensMemory(hostFileno(file)): return memoryFailure(FnFreopen)
    dest = a[2]
  elif h.files.hasKey(int32(p.prov)):
    h.files.del int32(p.prov)
    result = heapFree(m, p, h.site)

proc printedCall(m: Machine; h: var Host; f: CFn; a: Regs; n: int; dest: var Scalar): Failure =
  ## A call for `stdout`. Its text goes the way of `printf`.
  result = ok()
  if f == FnFputc:
    putByte m, h, a[0], dest
    return
  var s: Buffer = @[]
  case f
  of FnFputs: result = fetchText(m, toPointer(a[0]), high(int), s)
  of FnFprintf: result = format(m, toPointer(a[1]), a, 2, n, s)
  of FnFwrite:
    let total = max(cast[int](a[1].bits * a[2].bits), 0)
    result = fetch(m, toPointer(a[0]), total, s)
    s.shrink total          # `fetch` of nothing gives one byte
  of FnFflush: return callExtern(m, h, f, a, n, dest)
  of FnFileno: dest = number(1)
  of FnFerror: dest = number(ord(h.printError))
  of FnFeof: dest = number(0)
  of FnClearerr: h.printError = false
  of FnSetvbuf:
    let mode = int32Of(a[2])
    if mode >= 0'i32 and mode <= Unbuffered: h.buffering = mode
    else: dest = number(-1)
    if mode == Unbuffered: flushPrinted h
    return
  else: return failure(Unsupported, $f & " of stdout")
  if result.failed: return
  case f
  of FnFputs, FnFprintf: dest = number(s.len)
  of FnFwrite: dest = if a[1].bits == 0'u64: number(0) else: a[2]
  else: discard
  if not putText(m, h, s): dest = number(if f == FnFwrite: 0 else: Eof)

proc callStdio(m: Machine; h: var Host; f: CFn; a: Regs; n: int; dest: var Scalar): Failure =
  if f == FnFopen or f == FnFdopen: return openFile(m, h, f, a, dest)
  if f == FnFflush and a[0].bits == 0'u64:   # all files, and what `printf` wrote
    discard hostFflush(nil)
    return callExtern(m, h, f, a, n, dest)
  let p = settled(m.mem, toPointer(a[fileArg(f)]))
  var file: nil pointer = nil
  result = ok()
  if p.prov != NoAlloc and (p.prov == m.streams[0].prov or p.prov == m.streams[1].prov or p.prov == m.streams[2].prov):
    result = checkRead(m.mem, p, FileSize)       # an error after `fclose`
    if result.failed: return
    if f == FnFclose: return closeStream(m, h, p, dest)
  if p.prov != NoAlloc and p.prov == m.streams[1].prov: return printedCall(m, h, f, a, n, dest)
  if p.prov != NoAlloc and p.prov == m.streams[0].prov: file = hostStdin
  elif p.prov != NoAlloc and p.prov == m.streams[2].prov: file = hostStderr
  else: result = openHandle(m, h, f, p, FileSize, OpenFile, file)
  if result.failed or file == nil: return
  case f
  of FnFclose: result = closeFile(m, h, p, file, dest)
  of FnFflush: dest = number(int(hostFflush(file)))
  of FnFputs, FnFprintf:
    var s: Buffer = @[]
    result = if f == FnFputs: fetchText(m, toPointer(a[0]), high(int), s) else: format(m, toPointer(a[1]), a, 2, n, s)
    if not result.failed: dest = writeText(s, file)
  of FnFputc:
    dest = number(int(hostFputc(int32Of(a[0]), file)))
    if file == hostStderr: noteOutput 2'i32, uint8(a[0].bits and 0xff'u64)
  of FnFgets: result = readLine(m, a, file, dest)
  of FnFgetc: dest = number(int(hostFgetc(file)))
  of FnUngetc: dest = number(int(hostUngetc(int32Of(a[0]), file)))
  of FnFread, FnFwrite: result = moveBlocks(m, f, a, file, dest)
  of FnFseek: dest = number(int(hostFseek(file, cast[int](a[1].bits), int32Of(a[2]))))
  of FnFtell: dest = number(hostFtell(file))
  of FnRewind: hostRewind file
  of FnFeof: dest = number(int(hostFeof(file)))
  of FnFerror: dest = number(int(hostFerror(file)))
  of FnClearerr: hostClearerr file
  of FnSetvbuf: dest = number(int(hostSetvbuf(file, nil, int32Of(a[2]), 0'u)))
  of FnFreopen: result = openAgain(m, h, a, p, file, dest)
  of FnFileno: dest = number(int(hostFileno(file)))
  else: result = misplaced(f)
  keepErrno m, h

proc callWithList(m: Machine; h: var Host; f: CFn; a: Regs; n: int; dest: var Scalar): Failure =
  ## `vprintf` and its variants: the last argument is a `va_list`, the call gets what is in it. The arguments of a C
  ## function are in a block of their own, see `takeVariable` in eval.nim. The list has the address of the next one.
  var at = unset()
  result = loadScalar(m.mem, toPointer(a[n - 1]), 8, 8, at)
  if result.failed: return
  if not at.init: return failure(UninitUse, "a va_list before va_start")
  var all: seq[Scalar] = @[]
  for i in 0 ..< n - 1: all.add a[i]
  let first = settled(m.mem, toPointer(at))
  if first.prov == NoAlloc: return failure(InvalidPointer, "a va_list without arguments")
  var base, bytes = 0'u64
  bounds m.mem, first.prov, base, bytes
  for i in 0 ..< int((base + bytes - first.address) div 8'u64):
    var v = unset()
    result = loadScalar(m.mem, first + 8 * i, 8, 8, v)
    if result.failed: return
    all.add v
  passesList m.args, m.mem, first, n - 1
  let plainId = externId(($f).substr(1))
  result = callC(m, h, plainId, cast[Regs](addr all[0]), all.len, dest)

proc callC*(m: Machine; h: var Host; id: int32; a: Regs; n: int; dest: var Scalar): Failure =
  ## Any C function that does not wait. `dest` gets the result as C returns it, the caller extends it to its type.
  let f = CFn(id)
  clearErrno()
  dest = number(0)
  result = checkArgs(f, a, n)
  if result.failed: return
  if isListCall(id): result = callWithList(m, h, f, a, n, dest)
  elif isStdioCall(id): result = callStdio(m, h, f, a, n, dest)
  elif isFolderCall(id): result = folderCall(m, h, f, a, dest)
  elif isMacCall(id): result = macCall(m, h, f, a, dest)
  elif isStringCall(id): result = stringCall(m, h, f, a, dest)
  elif isTimeCall(id): result = timeCall(m, h, f, a, dest)
  elif isInfoCall(id): result = infoCall(m, h, f, a, dest)
  else: result = callExtern(m, h, f, a, n, dest)
