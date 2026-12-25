struct config { int level; long size; };
extern struct config shared_config, shared_nim;
extern _Thread_local struct config shared_thread;
extern unsigned char shared_small[];

long shared_total(void) {
  shared_config.size++;
  shared_nim.level += 10;
  return shared_config.level + shared_nim.size * 100 + shared_thread.size * 1000 + shared_small[3] * 10000L;
}
