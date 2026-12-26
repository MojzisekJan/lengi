## Groups the heap blocks that are lost at the end of the program, for `--leaks`. A lost list or tree is one mistake,
## not one for every node. So a block that another lost block refers to has no report of its own, it is only counted.
## The exception is a cycle: reference counting never frees it, even if the block that refers to it is freed. The cycles
## are the strongly connected components of the graph with more than one block, or with a block that refers to itself.

import std / [tables, algorithm]
import values, memory

type
  LeakGroup* = object
    blocks*: seq[AllocId]   ## one block, or a shortest way around the cycle from its first block
    markedWay*: seq[AllocId]   ## the same from the first marked block of the cycle, empty if it has none
    isCycle*: bool
    count*, bytes*: int     ## of the block or of all blocks in the cycle
    behind*, behindBytes*: int   ## the other blocks that can be reached from there and are in no group before
    threadVar*: int         ## the thread variable that had the block when its thread ended, or -1
    more*, moreBytes*: int  ## later groups whose blocks were allocated by the same calls, they are left out

  Graph = object
    ids: seq[AllocId]       ## in the order of their allocation, the index is the node
    targets: seq[seq[int]]
    sizes: seq[int]
    componentOf: seq[int]   ## by node: the number of its component, which is one of the nodes in it
    isCycle, hasOwner: seq[bool]   ## by component: whether a block in it, or one outside, refers to a block in it

proc sizeOf(m: Memory; id: AllocId): int =
  var base, size = 0'u64
  bounds m, id, base, size
  result = int(size)

proc initGraph(m: var Memory; lost: seq[AllocId]): Graph =
  result = Graph(ids: lost, targets: @[], sizes: @[], componentOf: @[], isCycle: newSeq[bool](lost.len),
                 hasOwner: newSeq[bool](lost.len))
  var byNumber: seq[int] = @[]     # the number of the block in the upper half
  for id in lost: byNumber.add (blockNumber(m, id) shl 32) or int(id)
  sort byNumber
  var nodes = initTable[int32, int]()
  for i in 0 ..< byNumber.len:
    let id = AllocId(byNumber[i] and 0xffff_ffff)
    result.ids[i] = id
    result.sizes.add sizeOf(m, id)
    result.componentOf.add -1
    nodes[int32(id)] = i
  var seen = noneSeen(m)
  for i in 0 ..< lost.len:
    var targets: seq[int] = @[]
    for target in references(m, result.ids[i], seen):
      let node = nodes.getOrDefault(int32(target), -1)
      if node >= 0: targets.add node
    result.targets.add targets

proc findComponents(g: var Graph) =
  ## The strongly connected components with Tarjan's algorithm: two blocks are in the same one if each can be reached
  ## from the other. It has a stack of its own instead of a recursion, because a list can have a million nodes.
  var order = newSeq[int](g.ids.len)      # when the search came to the node, 0 is never
  var lowLink = newSeq[int](g.ids.len)    # the smallest `order` in its component that the search has found a way to
  var nextTarget = newSeq[int](g.ids.len)
  var componentStack: seq[int] = @[]      # nodes whose component is not complete yet
  var dfsPath: seq[int] = @[]
  var found = 0
  for start in 0 ..< g.ids.len:
    if order[start] != 0: continue
    dfsPath.add start
    while dfsPath.len > 0:
      let node = dfsPath[dfsPath.len-1]
      if order[node] == 0:
        inc found
        order[node] = found
        lowLink[node] = found
        componentStack.add node
      if nextTarget[node] < g.targets[node].len:
        let target = g.targets[node][nextTarget[node]]
        inc nextTarget[node]
        if order[target] == 0: dfsPath.add target
        # A complete component has no way back to this node, otherwise the node would be in it.
        elif g.componentOf[target] < 0: lowLink[node] = min(lowLink[node], order[target])
      else:
        discard dfsPath.pop()
        if dfsPath.len > 0:
          let before = dfsPath[dfsPath.len-1]
          lowLink[before] = min(lowLink[before], lowLink[node])
        if lowLink[node] == order[node]:
          while g.componentOf[node] < 0: g.componentOf[componentStack.pop()] = node

proc classify(g: var Graph) =
  for node in 0 ..< g.ids.len:
    for target in g.targets[node]:
      let component = g.componentOf[target]
      if component == g.componentOf[node]: g.isCycle[component] = true
      else: g.hasOwner[component] = true

proc wayAround(g: Graph; start: int): seq[int] =
  ## A shortest way from the node back to itself, empty if it is in no cycle.
  var before = initTable[int, int]()
  var todo = @[start]
  var i = 0
  result = @[]
  while i < todo.len:
    let node = todo[i]
    inc i
    for target in g.targets[node]:
      if target == start:
        var at = node
        var backwards: seq[int] = @[]
        while at != start:
          backwards.add at
          at = before.getOrDefault(at, start)
        result.add start
        for k in countdown(backwards.len - 1, 0): result.add backwards[k]
        return
      if g.componentOf[target] == g.componentOf[start] and not before.hasKey(target):
        before[target] = node
        todo.add target

proc collect(g: Graph; start: int; counted: var seq[bool]; dest: var LeakGroup) =
  ## Counts everything that the node can reach, up to the next cycles.
  let component = g.componentOf[start]
  var todo = @[start]
  counted[start] = true
  while todo.len > 0:
    let node = todo.pop()
    if g.componentOf[node] == component:
      inc dest.count
      dest.bytes += g.sizes[node]
    else:
      inc dest.behind
      dest.behindBytes += g.sizes[node]
    for target in g.targets[node]:
      let isOtherCycle = g.isCycle[g.componentOf[target]] and g.componentOf[target] != component
      if not counted[target] and not isOtherCycle:
        counted[target] = true
        todo.add target

proc origin(m: Memory; g: LeakGroup): string =
  ## Equal for groups whose reports would only differ in numbers.
  result = $g.isCycle & " " & $g.count & " " & $g.threadVar
  for id in g.blocks: result.add " " & $int32(allocationSite(m, id))

proc firstMarked(g: Graph; marked: seq[AllocId]): Table[int, int] =
  ## By component: its first node that is marked.
  result = initTable[int, int]()
  var isMarked = initTable[int32, bool]()
  for id in marked: isMarked[int32(id)] = true
  for node in 0 ..< g.ids.len:
    if isMarked.hasKey(int32(g.ids[node])) and not result.hasKey(g.componentOf[node]):
      result[g.componentOf[node]] = node

proc groupLeaks*(m: var Memory; lost: seq[AllocId]; threadVars: Table[int, int];
                 marked: seq[AllocId] = @[]): seq[LeakGroup] =
  ## In the order of the first allocation. Each block is counted in one group. `threadVars` has the variables that ended
  ## with their thread, by the number of the block. `marked` are lost blocks that a report of a cycle should start from.
  var g = initGraph(m, lost)
  findComponents g
  classify g
  let markedIn = firstMarked(g, marked)
  var counted = newSeq[bool](lost.len)
  var firstOf = initTable[string, int]()
  result = @[]
  for node in 0 ..< lost.len:
    let component = g.componentOf[node]
    if counted[node] or g.hasOwner[component] and not g.isCycle[component]: continue
    var group = LeakGroup(blocks: @[], markedWay: @[], isCycle: g.isCycle[component], count: 0, bytes: 0, behind: 0,
                          behindBytes: 0, threadVar: threadVars.getOrDefault(blockNumber(m, g.ids[node]), -1),
                          more: 0, moreBytes: 0)
    if group.isCycle:
      for step in wayAround(g, node): group.blocks.add g.ids[step]
      let start = markedIn.getOrDefault(component, -1)
      if start >= 0:
        for step in wayAround(g, start): group.markedWay.add g.ids[step]
    else: group.blocks.add g.ids[node]
    collect g, node, counted, group
    let key = origin(m, group)
    let first = firstOf.getOrDefault(key, -1)
    if first < 0:
      firstOf[key] = result.len
      result.add group
    else:
      inc result[first].more
      result[first].moreBytes += group.bytes + group.behindBytes
