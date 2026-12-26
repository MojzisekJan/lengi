## Types for `--laws`, see lawcheck.nim.

import std / tables
import values, memory

type
  LawKind* = enum
    EqualProc = "==", LessProc = "<", AtMostProc = "<=", HashProc = "hash", CompareProc = "cmp"

  LawSource* = object
    ## A proc of the program that has to keep laws, from the checked source.
    kind*: LawKind
    typ*: string            ## of its parameters, as in the file
    own*: bool              ## not an instance of a generic proc of the library
    named*: bool            ## its name says that it compares. Any other one counts only when the library sorts with it

  SavedCell* = object
    ## 8 bytes. `target`: the number of the block that they point into, 0 if they are no pointer.
    bits*: uint64
    target*: int32
    init*: uint8            ## a bit for each byte

  SavedBlock* = object
    base*: uint64
    size*: int
    prov*: AllocId          ## of a constant or a global, which is not copied. Else `NoAlloc`
    key*: uint64            ## equal for the same content at the same place
    cells*: seq[SavedCell]

  SavedValue* = object
    ## A copy of a value and of all heap blocks that it leads to. Block 0 is the value itself.
    blocks*: seq[SavedBlock]
    text*: string           ## as shown in a report
    site*: Site             ## where the program compared or hashed it
    hashed*: bool

  LawPool* = object
    ## The values for procs that are tested together: `==` and `hash` of a type, or a single other proc.
    typ*: string                    ## its name in the program
    procs*: array[LawKind, int32]   ## their numbers, -1 without one
    own*: array[LawKind, bool]
    sorts*: bool                    ## the library orders values with the proc
    values*: seq[SavedValue]
    fresh*: int                     ## values since the last test
    seen*, next*, step*, taken*: int
    refused*, rounds*, tested*: int
    closed*: bool
    skipped*: string                ## why it was not tested completely

  CheckedProc* = object
    pool*: int
    kind*: LawKind
    named*: bool

  Law* = enum
    NoLaw, EqualSelf, EqualBack, EqualThird, HashStays, HashEqual, LessSelf, LessBack, LessThird, TieThird,
    AtMostSelf, AtMostThird, CompareSelf, CompareBack, CompareThird, CompareTie

  BrokenLawAt* = object
    law*: Law
    pool*: int
    values*: array[3, int]     ## their numbers in the pool
    results*: array[2, int]    ## of a comparison, for the message

  LawChecks* = object
    on*: bool
    sources*: Table[string, LawSource]    ## by symbol
    procs*: seq[CheckedProc]
    pools*: seq[LawPool]
    poolOf*: Table[string, int]    ## of `==` and `hash`, by type
    found*: BrokenLawAt

proc initLawChecks*(): LawChecks =
  LawChecks(on: false, sources: initTable[string, LawSource](), procs: @[], pools: @[],
            poolOf: initTable[string, int](), found: default(BrokenLawAt))
