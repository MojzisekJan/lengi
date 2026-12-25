struct config { int level; long size; };
struct config shared_config = { 3, 40 };
_Thread_local struct config shared_thread = { 5, 6 };
unsigned char shared_small[4] = { 1, 2, 3, 255 };
