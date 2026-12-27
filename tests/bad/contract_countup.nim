# expect: broken-contract 6
# lengi: --contracts
import std/syncio

# The sum of the last value and the step does not fit into an int8.
for i in countup(0'i8, 120'i8, 100): echo i
