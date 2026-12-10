void f() {
#define FOO 1
  int a = 1;
#ifdef BAR
  int b = 2;
#endif
  int c = 3;
  foo(a,
#ifdef BAR
      b,
#endif
      c);
}
