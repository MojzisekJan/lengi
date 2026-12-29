# lengi: known use-after-free, and the program moves the cursor of the terminal before
import std / syncio
proc f() =
  let p = cast[ptr int](alloc0(8))
  dealloc p
  p[] = 1
stderr.write "\e[?25l\e[2K"
f()
