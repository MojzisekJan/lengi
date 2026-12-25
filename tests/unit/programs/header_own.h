#include <stdint.h>

typedef struct {
  char tag;
  union {
    int64_t number;
    double fraction;
  };
  uint8_t rest[5];
  unsigned short last;
} Record;

struct Pair {
  short low;
  long high;
};

enum { FIRST = -3, SECOND };
#define LIMIT (1u << 31)
#define NAME_SIZE sizeof(Record)
