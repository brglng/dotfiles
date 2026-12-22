# Comment with (parens and an unclosed paren(
cmake_minimum_required(VERSION 3.20)
project(demo LANGUAGES CXX)

target_link_libraries(a PUBLIC
  b
  c
)

target_link_libraries(a
  PUBLIC
    b
  PRIVATE
    c
)

target_link_libraries(a
  PUBLIC b
         c
  PRIVATE d
)

set(srcs
    main.cpp
    util.cpp # trailing (comment
    "quoted ( paren"
)

add_library(mylib STATIC
  lib.cpp
)

set_source_files_properties(lib.cpp PROPERTIES
  COMPILE_FLAGS "-Wall"
)

set_tests_properties(mytest PROPERTIES
  TIMEOUT 30
)

my_func(obj PUBLIC
        value
)

set(
  x
  y
)

foo(a b
    c
    d)

install(TARGETS x
        DESTINATION bin
        COMPONENT runtime
)

list(APPEND x
     y
     z)

add_custom_command(OUTPUT out.txt
                   COMMAND
                     gen --flag
                   DEPENDS in.txt
)

target_compile_definitions(a PRIVATE
  FOO=1
  $<$<CONFIG:Debug>:DEBUG=1>
  bar(x y
      z)
  qux
)

function(my_func arg1
         arg2)
  message(STATUS "in (func")
endfunction()

if((A AND B) OR
   (C AND
    D))
  message(STATUS "nested (paren) in if"
          "next")
else()
  target_sources(a PRIVATE
    x.cpp
  )
  set(y 1)
endif()

foreach(dir IN LISTS dirs)
  if(EXISTS ${dir})
    # Nested block body.
    add_subdirectory(${dir})
  elseif(dir STREQUAL "x")
    message(STATUS "skip")
  else()
    while(n LESS 3)
      math(EXPR n "${n} + 1")
    endwhile()
  endif()
endforeach()

MACRO(my_macro)
  BLOCK(SCOPE_FOR VARIABLES)
    set(v 1)
  ENDBLOCK()
ENDMACRO()
set(after_blocks 1)
