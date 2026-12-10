  #include <stdio.h>
    #pragma once
  #define TOP 1

int g = 0;

void f() {
    #define FOO 1
int a = 1;
    #define BEGIN {
int b = 2;
    #ifdef BAR
int c = 3;
    #else
int d = 4;
    #endif
int e = 5;
    #undef FOO
int h = 6;
if (a) {
    #define NESTED 1
int n = 1;
}
foo(a,
    #ifdef BAR
b,
    #endif
c);
const char* s = R"(
  #define IN_RAW_STRING
)";
}
