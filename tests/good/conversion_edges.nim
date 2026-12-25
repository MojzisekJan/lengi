# The smallest and largest floats that each integer type can hold. The fraction is cut off before the range counts.
import std/syncio

proc i8(x: float): int8 {.noinline.} = int8(x)
proc u8(x: float): uint8 {.noinline.} = uint8(x)
proc i16(x: float): int16 {.noinline.} = int16(x)
proc u16(x: float): uint16 {.noinline.} = uint16(x)
proc i32(x: float): int32 {.noinline.} = int32(x)
proc u32(x: float): uint32 {.noinline.} = uint32(x)
proc i64(x: float): int64 {.noinline.} = int64(x)
proc u64(x: float): uint64 {.noinline.} = uint64(x)
proc single(x: float32): int32 {.noinline.} = int32(x)

echo i8(-128.9), " ", i8(127.9), " ", u8(-0.9), " ", u8(255.9)
echo i16(-32768.9), " ", i16(32767.9), " ", u16(-0.9), " ", u16(65535.9)
echo i32(-2147483648.9), " ", i32(2147483647.9), " ", u32(-0.9), " ", u32(4294967295.9)
echo i64(-9223372036854775808.0), " ", i64(9223372036854774784.0)
echo u64(-0.9), " ", u64(9223372036854775808.0), " ", u64(18446744073709549568.0)
echo single(-2147483648.0'f32), " ", single(2147483520.0'f32)
