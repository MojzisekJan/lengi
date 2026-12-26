/* The text has no room for its zero byte, which gets into the next field. */
#include <string.h>
struct user { char name[4]; int admin; };
int run(void) {
  struct user u;
  u.admin = 1;
  strcpy(u.name, "anna");
  return u.admin;
}
