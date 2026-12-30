# lengi: --all-orders
# The threads of the pool still look for work when the program ends, and they stop there.
import std / [syncio, threadpool]

initPool(1)
echo "main"
