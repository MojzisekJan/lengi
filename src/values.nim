## Types shared by all parts of the interpreter.

import std / [strutils, files, paths, syncio]

{.feature: "assumeSync".}      # lengi has one thread

type
  AllocId* = distinct int32
    ## The allocation a pointer may access. `NoAlloc` for plain integers.

  SrcPos* = object
    file*: string
    line*, col*: int32

  Finding* = enum      ## what a run ended with
    NothingFound, ErrorFound, LeaksFound, UnsupportedFound

  ErrorKind* = enum
    NullAccess = "null-access"
    InvalidPointer = "invalid-pointer"
    UseAfterFree = "use-after-free"
    OutOfBounds = "out-of-bounds"
    Misaligned = "misaligned"
    WriteToConst = "write-to-const"
    UninitUse = "uninit-use"
    InvalidValue = "invalid-value"    ## a bool that is not 0 or 1, an enum outside of its values
    DoubleFree = "double-free"
    InvalidFree = "invalid-free"
    BadCall = "bad-call"          ## a call through a wrong proc pointer, or one that a C function does not allow
    DivByZero = "div-by-zero"
    BadShift = "bad-shift"        ## shift by a negative amount or by the bit width or more
    BadConversion = "bad-conversion"   ## a float that the integer type cannot hold
    Unreachable = "unreachable"   ## falling off a proc that must return a value
    StepLimit = "step-limit"
    TooDeep = "stack-overflow"     ## more calls inside each other than lengi can run
    Overlap = "overlap"           ## memcpy inside one block
    DataRace = "data-race"
    Deadlock = "deadlock"         ## all threads wait for each other
    LockOrder = "lock-order"      ## threads take locks in different orders, which can end in a deadlock
    LockKept = "held-lock"        ## a thread ends without releasing a lock
    UnfinishedThread = "unfinished-thread"   ## the program ends before a thread it created
    Panic = "panic"               ## a failed check of the program itself, only with `--inputs`
    Leak = "leak"
    BrokenHook = "broken-hook"    ## only with `--hooks`
    BrokenLaw = "broken-law"      ## only with `--laws`
    BrokenContract = "broken-contract"    ## only with `--contracts`
    ChangedParam = "changed-param"    ## only with `--exclusive`
    LostUpdate = "lost-update"    ## only with `--lost-updates`
    Allocates = "no-alloc"        ## a heap allocation under a proc with the pragma `noAlloc`
    Unsupported = "unsupported"

  Pointer* = object
    address*: uint64
    prov*: AllocId

  Scalar* = object
    ## An integer, float, bool, char or pointer of up to 8 bytes. The memory model gives and takes the bytes as they
    ## are, zero extended. In a register an integer is extended to 64 bits as its type says.
    bits*: uint64    ## floats as their IEEE bits
    prov*: AllocId   ## the allocation if this is, or came from, a pointer. In a register without `init` it can be
                     ## negative, and then it says which bytes are known and where the others began, see partial.nim
    init*: bool      ## false when any byte was uninitialised

  Event* = enum
    Allocated = "allocated", Freed = "freed"

  Origin* = object
    ## What happened to an allocation before the error, and where.
    event*: Event
    pos*: SrcPos
    callers*: seq[SrcPos]    ## the calls that led there, the innermost first

  FailureInfo = object
    kindOf: ErrorKind
    text: string
    about: AllocId
    detail: int32
  FailureRef = ref FailureInfo
  Failure* = nil FailureRef
    ## The result of an operation. Nil when it succeeded, so the usual case costs nothing.

template NoAlloc*: AllocId = AllocId(0)
  ## A template, because the compiler makes a variable of a constant with a distinct type.

template AnyAlloc*: AllocId = AllocId(0x7fffffff'i32)
  ## Of a number computed from addresses of several allocations. An access looks for the allocation at its address.

func `==`*(a, b: AllocId): bool {.borrow.}
func `$`*(a: AllocId): string {.borrow.}

proc outOfMemory*(size = 0) {.nimcall, noreturn.} =
  ## The end of lengi itself, not of a program whose `malloc` returned nil.
  try: stderr.write "lengi: out of memory\n"
  except: discard
  quit 2

proc noPos*(): SrcPos = SrcPos(file: "", line: 0'i32, col: 0'i32)

var libraryFolder = ""       ## the last one that was looked up
var otherFolder = ""
var nimFolder* = ""          ## the library of Nim 2, for a program in this language
var reportFolder* = ""       ## where lengi was started, with a slash at the end

proc isLibraryFolder(file: string; size: int): bool =
  ## Not every folder `lib/std` belongs to Nimony. A file that cannot be found counts as one of the library, because
  ## the compiler may be on another computer.
  if libraryFolder.len == size and file.startsWith(libraryFolder): return true
  if otherFolder.len == size and file.startsWith(otherFolder): return false
  let folder = file.substr(0, size - 1)
  result = fileExists(path(folder & "system.nim")) or not fileExists(path(file))
  if result: libraryFolder = folder
  else: otherFolder = folder

const Generated = "generated_not_to_break_here"     ## the file that Nim 2 names for code without a line of its own

proc isMadeByNim*(file: string): bool =
  ## A C file of the compiler of Nim 2.
  nimFolder.len > 0 and file.endsWith(".nim.c")

const LibraryName* = "the C library of lengi"       ## the file of its own functions in C

proc libraryPart*(file: string): int =
  ## Where `std/...` starts in the path of a file of the standard library, -1 for any other file. A few modules of
  ## `std` use one from `src/lib` of Nimony, which counts too: `lib/nifcore.nim`.
  const Tools = "/src/lib/"
  if file == LibraryName: return 0
  if nimFolder.len > 0:
    if file.startsWith(nimFolder): return nimFolder.len
    if file == Generated: return 0
    if isMadeByNim(file): return file.rfind('/') + 1
    if file.endsWith("generated_not_to_break_here"): return 0      # for the C code at the end of a module
  let at = file.find("/lib/std/")
  if at >= 0: return if isLibraryFolder(file, at + "/lib/std/".len): at + "/lib/".len else: -1
  let tool = file.find(Tools)
  result = -1
  if tool >= 0 and fileExists(path(file.substr(0, tool) & "lib/std/system.nim")): result = tool + "/src/".len

proc ownFile*(file: string): string =
  ## Without the folder where lengi was started. Nimony names the files of its programs like this, GCC and Nim 2 write
  ## whole paths.
  if reportFolder.len > 0 and file.startsWith(reportFolder) and libraryPart(file) < 0: file.substr(reportFolder.len)
  else: file

proc plural*(n: int; what: string): string =
  ## "1 byte", "2 bytes"
  result = $n & " " & what
  if n != 1: result.add "s"

proc nilPointer*(): Pointer {.inline.} = Pointer(address: 0'u64, prov: NoAlloc)
proc `+`*(p: Pointer; n: int): Pointer {.inline.} = Pointer(address: p.address + cast[uint64](n), prov: p.prov)

proc toPointer*(s: Scalar): Pointer {.inline.} = Pointer(address: s.bits, prov: s.prov)
proc toScalar*(p: Pointer): Scalar {.inline.} = Scalar(bits: p.address, prov: p.prov, init: true)
proc number*(x: int): Scalar {.inline.} = Scalar(bits: cast[uint64](x), prov: NoAlloc, init: true)
proc unset*(): Scalar {.inline.} = Scalar(bits: 0'u64, prov: NoAlloc, init: false)

func merged*(a, b: AllocId): AllocId {.noinline.} =
  ## Of a number computed from two others.
  if b == NoAlloc or a == b: a
  elif a == NoAlloc: b
  else: AnyAlloc

const FirstAddr* = 0x10000'u64      ## no allocation begins before it

func difference*(a, b: AllocId; x, y: uint64): AllocId {.noinline.} =
  ## Of `x - y`. The distance of two addresses in one allocation is a plain number. A `y` that is too small for an address
  ## is only computed from one, like the padding in `p - (p and 15)`, and the result is a place in the allocation.
  if a == b and a != AnyAlloc and (y >= FirstAddr or x < FirstAddr): NoAlloc else: merged(a, b)

proc ok*(): Failure {.inline.} = nil

proc failure*(kind: ErrorKind; msg: string; id = NoAlloc; detail = 0'i32): Failure {.noinline.} =
  ## `id`: the allocation it is about, or `NoAlloc`. `detail`: for `UninitUse` the `Site` where the bytes without a
  ## value began, or 0. For `InvalidValue` the offset of the value.
  FailureRef(kindOf: kind, text: msg, about: id, detail: detail)

proc failed*(f: Failure): bool {.inline.} = f != nil

proc kind*(f: Failure): ErrorKind =
  if f != nil: f.kindOf else: NullAccess

proc msg*(f: Failure): string =
  if f != nil: f.text else: ""

proc detail*(f: Failure): int32 =
  if f != nil: f.detail else: 0'i32

proc alloc*(f: Failure): AllocId =
  if f != nil: f.about else: NoAlloc
