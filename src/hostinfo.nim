## What a program asks the system about: addresses and names in the network, its limits, used resources, the file
## system and the name of the machine.

import std / [strutils, syncio, paths, files, envvars]
import platform, values, memory, code, cnames, symbols, transfer, externs, arithmetic, spawn

const
  InfoSize = 48          ## of a `struct addrinfo`
  SizeInInfo = 16        ## the place of `ai_addrlen`
  NextInInfo = 40        ## and of `ai_next`
  UsageSize = 144        ## of a `struct rusage`
  NoMemory = when defined(macosx): 6 else: -10       ## `EAI_MEMORY`
  UnameSize = when defined(macosx): 1280 else: 390   ## of a `struct utsname`

proc hostToText(family: int32; address, text: pointer; n: uint32): unchecked pointer {.
  importc: "inet_ntop", header: "<arpa/inet.h>".}
proc hostToAddress(family: int32; text, address: pointer): int32 {.importc: "inet_pton", header: "<arpa/inet.h>".}
proc hostInetAddr(text: pointer): uint32 {.importc: "inet_addr", header: "<arpa/inet.h>".}
proc hostLookUp(name, service: nil pointer; hints: nil pointer; found: pointer): int32 {.
  importc: "getaddrinfo", header: "<netdb.h>".}
proc hostForget(found: pointer) {.importc: "freeaddrinfo", header: "<netdb.h>".}
proc hostLookUpError(code: int32): unchecked cstring {.importc: "gai_strerror", header: "<netdb.h>".}
proc hostNameToIndex(name: pointer): uint32 {.importc: "if_nametoindex", header: "<net/if.h>".}
proc hostIndexToName(index: uint32; name: pointer): unchecked pointer {.
  importc: "if_indextoname", header: "<net/if.h>".}
proc hostGetLimit(what: int32; limits: pointer): int32 {.importc: "getrlimit", header: "<sys/resource.h>".}
proc hostSetLimit(what: int32; limits: pointer): int32 {.importc: "setrlimit", header: "<sys/resource.h>".}
proc hostUsage(who: int32; usage: pointer): int32 {.importc: "getrusage", header: "<sys/resource.h>".}
proc hostFileSystem(path, info: pointer): int32 {.importc: "statvfs", header: "<sys/statvfs.h>".}
proc hostFileSystemOf(fd: int32; info: pointer): int32 {.importc: "fstatvfs", header: "<sys/statvfs.h>".}
proc hostUname(info: pointer): int32 {.importc: "uname", header: "<sys/utsname.h>".}
proc hostName(name: pointer; n: uint): int32 {.importc: "gethostname", header: "<unistd.h>".}

proc hostOpenLibrary(name: nil pointer; flags: int32): unchecked pointer {.importc: "dlopen", header: "<dlfcn.h>".}
proc hostFindSymbol(library: nil pointer; name: pointer): nil pointer {.importc: "dlsym", header: "<dlfcn.h>".}

proc textSize(s: Buffer): int =
  ## With the zero.
  result = 1
  while s[result - 1] != 0'u8: inc result

proc addressToText(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  const Longest = 64
  let family = int32Of(a[0])
  var address = buffer(16)
  result = ok()
  if family in [Inet4, Inet6]: result = fetch(m, toPointer(a[1]), (if family == Inet4: 4 else: 16), address)
  if result.failed: return
  var text = buffer(Longest)
  let room = min(uint32(a[3].bits and 0xffffffff'u64), uint32(Longest))
  let p = hostToText(family, data(address), data(text), room)
  keepErrno m, h
  if p == nil: return
  dest = a[2]
  result = put(m, toPointer(a[2]), text, textSize(text))

proc textToAddress(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  var text: Buffer = @[]
  var address = buffer(16)
  result = fetchCString(m, toPointer(a[1]), text)
  if result.failed: return
  let family = int32Of(a[0])
  dest = number(int(hostToAddress(family, data(text), data(address))))
  keepErrno m, h
  if dest.bits == 1'u64: result = put(m, toPointer(a[2]), address, (if family == Inet4: 4 else: 16))

proc copyInfo(m: Machine; h: var Host; info: ptr UncheckedArray[uint8]; dest: var Scalar): Failure =
  ## One entry of the list in a block with its address and name. The pointer to the next one stays nil.
  let size = int(cast[ptr uint32](addr info[SizeInInfo])[])
  let name = cast[ptr unchecked cstring](addr info[NameInInfo])[]
  let address = cast[ptr UncheckedArray[uint8]](cast[ptr pointer](addr info[AddressInInfo])[])
  var s = buffer(InfoSize + size)
  for i in 0 ..< SizeInInfo + 4: s[i] = info[i]
  for i in 0 ..< size: s[InfoSize + i] = address[i]
  var n = InfoSize + size
  if name != nil:
    let text = $cast[cstring](name)
    discard s.pop()
    for c in text: s.add uint8(c)
    s.add 0'u8
  result = blockFor(m, h, s.len, false, dest)
  if result.failed or dest.bits == 0'u64: return
  let p = toPointer(dest)
  result = put(m, p, s, s.len)
  if not result.failed: result = storeScalar(m.mem, p + AddressInInfo, 8, 8, toScalar(p + InfoSize))
  if not result.failed and name != nil: result = storeScalar(m.mem, p + NameInInfo, 8, 8, toScalar(p + n))

proc copyList(m: Machine; h: var Host; first: pointer; place: Pointer; isFull: var bool): Failure =
  var info = first
  var at = place
  result = ok()
  while info != nil:
    let bytes = cast[ptr UncheckedArray[uint8]](info)
    var entry = number(0)
    result = copyInfo(m, h, bytes, entry)
    if not result.failed: result = storeScalar(m.mem, at, 8, 8, entry)
    if result.failed: return
    if entry.bits == 0'u64:
      isFull = true
      return
    at = toPointer(entry) + NextInInfo
    info = cast[ptr pointer](addr bytes[NextInInfo])[]

proc forget(m: Machine; h: Host; list: Scalar): Failure

proc lookUp(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  var texts: array[2, Buffer] = [@[], @[]]
  var given: array[3, nil pointer] = [nil, nil, nil]
  var hints: Buffer = @[]
  result = ok()
  for i in 0 .. 1:
    if a[i].bits != 0'u64:
      result = fetchCString(m, toPointer(a[i]), texts[i])
      given[i] = data(texts[i])
    if result.failed: return
  if a[2].bits != 0'u64:
    result = fetch(m, toPointer(a[2]), 16, hints)
    while hints.len <= InfoSize: hints.add 0'u8
    given[2] = data(hints)
  if result.failed: return
  var found = cast[pointer](0)
  dest = number(int(hostLookUp(given[0], given[1], given[2], cast[pointer](addr found))))
  keepErrno m, h
  if dest.bits != 0'u64: return
  var isFull = false
  result = copyList(m, h, found, toPointer(a[3]), isFull)
  touch m, toPointer(a[3]), 8, true
  hostForget found
  if isFull and not result.failed:
    dest = number(NoMemory)
    var list = number(0)
    result = loadScalar(m.mem, toPointer(a[3]), 8, 8, list)
    if not result.failed: result = forget(m, h, list)

proc forget(m: Machine; h: Host; list: Scalar): Failure =
  var p = list
  result = ok()
  while p.bits != 0'u64:
    let entry = toPointer(p)
    result = loadScalar(m.mem, entry + NextInInfo, 8, 8, p)
    if not result.failed and not p.init:
      result = failure(UninitUse, "freeaddrinfo reads an uninitialised pointer", entry.prov)
    if not result.failed: result = heapFree(m, entry, h.site)
    if result.failed: return

proc indexToName(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  const Longest = 16
  var name = buffer(Longest)
  let p = hostIndexToName(uint32(a[0].bits and 0xffffffff'u64), data(name))
  keepErrno m, h
  if p == nil: return ok()
  dest = a[1]
  result = put(m, toPointer(a[1]), name, textSize(name))

proc limitCall(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  const CoreLimit = 4'i32
  let what = int32Of(a[0])
  var limits = buffer(16)
  if f == FnGetrlimit:
    dest = number(int(hostGetLimit(what, data(limits))))
    result = if dest.bits == 0'u64: put(m, toPointer(a[1]), limits, 16) else: ok()
  else:
    if what notin [CoreLimit, FileLimit]:   # the others would stop lengi itself
      return failure(Unsupported, "setrlimit of the resource " & $what)
    result = fetch(m, toPointer(a[1]), 16, limits)
    if not result.failed: dest = number(int(hostSetLimit(what, data(limits))))
  keepErrno m, h

proc usage(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  ## The time of the program is the simulated one, all else are the numbers of lengi.
  let who = int32Of(a[0])
  let p = toPointer(a[1])
  var s = buffer(UsageSize)
  dest = number(int(hostUsage(who, data(s))))
  keepErrno m, h
  result = ok()
  if dest.bits != 0'u64: return
  if who >= 0'i32:
    let time = (if who == 0'i32: h.processorTime else: h.threadTime) div 1000'i64
    let parts = [time div 1_000_000'i64, time mod 1_000_000'i64, 0'i64, 0'i64]
    for i in 0 ..< 32: s[i] = uint8((parts[i div 8] shr (8 * (i mod 8))) and 0xff'i64)
  result = put(m, p, s, UsageSize)

proc fileSystem(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  var path: Buffer = @[]
  var info = buffer(FileSystemSize)
  result = if f == FnStatvfs: fetchCString(m, toPointer(a[0]), path) else: ok()
  if result.failed: return
  dest = number(int(if f == FnStatvfs: hostFileSystem(data(path), data(info))
                    else: hostFileSystemOf(int32Of(a[0]), data(info))))
  keepErrno m, h
  if dest.bits == 0'u64: result = put(m, toPointer(a[1]), info, FileSystemSize)

proc machineName(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  const Longest = 256'u64
  let room = min(a[1].bits, Longest)
  var name = buffer(int(room))
  dest = number(int(hostName(data(name), uint(room))))
  keepErrno m, h
  result = if dest.bits == 0'u64: put(m, toPointer(a[0]), name, min(int(room), textSize(name))) else: ok()

proc systemNames(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  var info = buffer(UnameSize)
  dest = number(int(hostUname(data(info))))
  keepErrno m, h
  result = if dest.bits == 0'u64: put(m, toPointer(a[0]), info, UnameSize) else: ok()

const CLibraries = ["libc.so.6", "libm.so.6", "libpthread.so.0", "librt.so.1", "libdl.so.2", "libSystem.dylib",
                    "/usr/lib/libSystem.dylib", "/usr/lib/libSystem.B.dylib"]

proc textOf(s: Buffer): string =
  result = ""
  for i in 0 ..< textSize(s) - 1: result.add char(s[i])

when defined(macosx):
  proc canOpen(name: cstring): bool {.importc: "dlopen_preflight", header: "<dlfcn.h>".}

  proc hasLibrary(name: string): bool =
    var name = name
    result = canOpen(name.toCString)
else:
  proc hasLibrary(name: string): bool =
    ## Whether `dlopen` would find it. A library that is loaded runs code of its own, so lengi only looks for the file.
    if name.contains("/"): return fileExists(path(name))
    var folders = @["/lib", "/usr/lib", "/lib64", "/usr/lib64"]
    let others = getEnv("LD_LIBRARY_PATH", "")
    if others.len > 0:
      for folder in others.replace(";", ":").split(':'): folders.add (if folder.len > 0: folder else: ".")
    for folder in folders:
      if fileExists(path(folder & "/" & name)): return true
    let cache = try: readFile("/etc/ld.so.cache") except: ""     # the paths end with a zero
    result = cache.contains("/" & name & "\0")

proc libraryError(m: Machine; h: var Host; dest: var Scalar): Failure =
  ## `dlerror`: the last error, once.
  const Room = 1024
  result = ok()
  if h.libraryError.len == 0: return
  var bytes = buffer(Room)
  for i in 0 ..< min(h.libraryError.len, Room - 1): bytes[i] = uint8(ord(h.libraryError[i]))
  h.libraryError = ""
  let p = ownPlace(m, h, "dlerror", Room)
  dest = toScalar(p)
  result = put(m, p, bytes, Room)

proc openLibrary(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  ## `dlopen` of a library that the system does not have gives nil. Of the others only the C library can be used, because
  ## lengi has its functions. The code of any other one cannot run here.
  if a[0].bits == 0'u64: return failure(Unsupported, "dlopen of the program itself")
  var name: Buffer = @[]
  result = fetchCString(m, toPointer(a[0]), name)
  if result.failed: return
  let text = textOf(name)
  h.libraryError = ""
  if text in CLibraries:
    dest = toScalar(ownPlace(m, h, "C library", 8))
    return
  if text.len == 0: result = failure(Unsupported, "dlopen of the program itself")
  elif hasLibrary(text): result = failure(Unsupported, "a call of dlopen for " & text)
  else: h.libraryError = text & ": cannot open shared object file: No such file or directory"

proc isLibrary(m: Machine; h: var Host; library: Scalar; f: CFn): Failure =
  if library.bits == ownPlace(m, h, "C library", 8).address: ok()
  else: failure(BadCall, $f & " of a pointer that is not from dlopen", library.prov)

proc findFunction(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
  ## `dlsym`
  result = isLibrary(m, h, a[0], FnDlsym)
  if result.failed: return
  var name: Buffer = @[]
  result = fetchCString(m, toPointer(a[1]), name)
  if result.failed: return
  h.libraryError = ""
  dest = toScalar(addressByName(m, textOf(name)))
  if dest.bits != 0'u64: return
  if hostFindSymbol(hostOpenLibrary(nil, 1'i32), data(name)) != nil:       # RTLD_LAZY, nil is lengi itself
    result = failure(Unsupported, "dlsym for the C function " & textOf(name))
  else: h.libraryError = "undefined symbol: " & textOf(name)

when not defined(macosx):
  proc hostIconvOpen(to, source: pointer): pointer {.importc: "iconv_open", header: "<iconv.h>".}
  proc hostIconv(c, source, sourceLeft, dest, destLeft: nil pointer): uint {.importc: "iconv", header: "<iconv.h>".}
  proc hostIconvClose(c: pointer): int32 {.importc: "iconv_close", header: "<iconv.h>".}

  const ConverterSize = 16

  proc openConverter(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
    var to: Buffer = @[]
    var source: Buffer = @[]
    result = fetchCString(m, toPointer(a[0]), to)
    if not result.failed: result = fetchCString(m, toPointer(a[1]), source)
    if result.failed: return
    let c = hostIconvOpen(data(to), data(source))
    if cast[int](c) == -1:
      keepErrno m, h
      dest = number(-1)
      return
    result = blockFor(m, h, ConverterSize, true, dest)
    if result.failed or dest.bits == 0'u64:
      discard hostIconvClose(c)
      dest = number(-1)
    else: h.files[int32(dest.prov)] = Handle(kind: OpenConverter, at: c)

  proc convertText(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
    ## `iconv`. It moves both pointers and counts down both sizes.
    var c: nil pointer = nil
    result = openHandle(m, h, FnIconv, toPointer(a[0]), ConverterSize, OpenConverter, c)
    if result.failed: return
    var words = [unset(), unset(), unset(), unset()]     # source, its size, destination, its size
    for i in 0 .. 3:
      if a[1 + (i and 2)].bits == 0'u64: words[i] = number(0)
      else:
        result = loadScalar(m.mem, toPointer(a[i + 1]), 8, 8, words[i])
        if result.failed: return
        if not words[i].init: return failure(UninitUse, "iconv uses an uninitialised value")
    var source: Buffer = @[]
    var sourceLeft = 0'u
    if words[0].bits != 0'u64:
      sourceLeft = uint(words[1].bits)
      result = fetch(m, toPointer(words[0]), int(sourceLeft), source)
      if result.failed: return
    let room = min(uint(words[3].bits), 32'u * sourceLeft + 256'u)    # more than any conversion makes of the source
    var text = buffer(int(room) + 1)
    var destLeft = room
    var sourceAt: nil pointer = nil
    if words[0].bits != 0'u64: sourceAt = data(source)
    var destAt: nil pointer = nil
    if words[2].bits != 0'u64: destAt = data(text)
    let before = sourceLeft
    var toSource: nil pointer = nil
    if sourceAt != nil: toSource = cast[pointer](addr sourceAt)
    var toDest: nil pointer = nil
    if destAt != nil: toDest = cast[pointer](addr destAt)
    let r = hostIconv(c, toSource, addr sourceLeft, toDest, addr destLeft)
    dest = Scalar(bits: uint64(r), prov: NoAlloc, init: true)
    if dest.bits == high(uint64): keepErrno m, h
    let made = int(room - destLeft)
    if made > 0: result = put(m, toPointer(words[2]), text, made)
    if not result.failed and words[0].bits != 0'u64:
      result = storeScalar(m.mem, toPointer(a[1]), 8, 8, toScalar(toPointer(words[0]) + int(before - sourceLeft)))
      if not result.failed: result = storeScalar(m.mem, toPointer(a[2]), 8, 8, number(int(sourceLeft)))
    if not result.failed and words[2].bits != 0'u64:
      result = storeScalar(m.mem, toPointer(a[3]), 8, 8, toScalar(toPointer(words[2]) + made))
      if not result.failed: result = storeScalar(m.mem, toPointer(a[4]), 8, 8, number(int(words[3].bits) - made))

  proc closeConverter(m: Machine; h: var Host; a: Regs; dest: var Scalar): Failure =
    var c: nil pointer = nil
    result = openHandle(m, h, FnIconvClose, toPointer(a[0]), ConverterSize, OpenConverter, c)
    if result.failed or c == nil: return
    h.files.del int32(a[0].prov)
    dest = number(int(hostIconvClose(c)))
    result = heapFree(m, toPointer(a[0]), h.site)

proc infoCall*(m: Machine; h: var Host; f: CFn; a: Regs; dest: var Scalar): Failure =
  result = ok()
  var text: Buffer = @[]
  case f
  of FnHtons, FnNtohs: dest = Scalar(bits: swapBytes(a[0].bits and 0xffff'u64, 2), prov: NoAlloc, init: true)
  of FnHtonl, FnNtohl: dest = Scalar(bits: swapBytes(a[0].bits and 0xffffffff'u64, 4), prov: NoAlloc, init: true)
  of FnSigEmptySet .. FnSigIsMember:
    var isBad = false
    result = signalSetCall(m, f, a, dest, isBad)
    if isBad: setErrno m, h, EINVAL
  of FnInetNtop: result = addressToText(m, h, a, dest)
  of FnInetPton: result = textToAddress(m, h, a, dest)
  of FnInetAddr:
    result = fetchCString(m, toPointer(a[0]), text)
    if not result.failed: dest = number(int(hostInetAddr(data(text))))
  of FnGetaddrinfo: result = lookUp(m, h, a, dest)
  of FnFreeaddrinfo: result = forget(m, h, a[0])
  of FnGaiStrerror: result = ownText(m, h, f, int32Of(a[0]), hostLookUpError(int32Of(a[0])), dest)
  of FnIfNametoindex:
    result = fetchCString(m, toPointer(a[0]), text)
    if not result.failed: dest = number(int(hostNameToIndex(data(text))))
    keepErrno m, h
  of FnIfIndextoname: result = indexToName(m, h, a, dest)
  of FnGetrlimit, FnSetrlimit: result = limitCall(m, h, f, a, dest)
  of FnGetrusage: result = usage(m, h, a, dest)
  of FnStatvfs, FnFstatvfs: result = fileSystem(m, h, f, a, dest)
  of FnGethostname: result = machineName(m, h, a, dest)
  of FnUname: result = systemNames(m, h, a, dest)
  of FnDlopen: result = openLibrary(m, h, a, dest)
  of FnDlsym: result = findFunction(m, h, a, dest)
  of FnDlclose: result = isLibrary(m, h, a[0], f)
  of FnDlerror: result = libraryError(m, h, dest)
  of FnIconvOpen, FnIconv, FnIconvClose:
    when defined(macosx): result = misplaced(f)
    else:
      result = if f == FnIconvOpen: openConverter(m, h, a, dest)
               elif f == FnIconv: convertText(m, h, a, dest)
               else: closeConverter(m, h, a, dest)
  else: result = misplaced(f)
