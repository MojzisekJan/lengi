# expect: step-limit 5
# lengi: --max-steps:1000
import std/syncio
var x = 1
while x != 0: x = x xor 2
echo x
