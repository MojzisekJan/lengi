# expect: broken-law 7
# lengi: --laws
import std / [syncio, heapqueue]
type Task = object
  priority: int
  name: string
func `<`(a, b: Task): bool {.noinline.} = a.priority <= b.priority
proc main() =
  var q = initHeapQueue[Task]()
  for (priority, name) in [(2, "b"), (1, "a"), (2, "c")]: q.push Task(priority: priority, name: name)
  while q.len > 0: echo q.pop.name
main()
