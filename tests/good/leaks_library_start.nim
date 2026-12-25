# lengi: --leaks
## The start of std/ioring loses a block when the kernel has no io_uring. The program cannot free it.
import std / [syncio, socket]

echo "hello"
