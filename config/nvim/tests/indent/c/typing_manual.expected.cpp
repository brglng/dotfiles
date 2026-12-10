#if FOO
  #define INDENTED_BY_SPACE(x) (x)
#endif

void f() {
    #define EXTRA_INDENT 1
  int anchor1;
  #define AFTER_INDENT(x)
  if (1) {
#define N(x) \
  bar(x); \
  baz(x)
    int nested_after = 2;
  }
}
