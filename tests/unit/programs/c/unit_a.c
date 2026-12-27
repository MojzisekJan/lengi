/* The struct is never used here by its fields, only as the result. */
typedef struct Text Text;
extern Text shared;
Text *make(int n) { return n > 0 ? &shared : 0; }
