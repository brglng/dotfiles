target_link_libraries(a
      b
      c # reindent
)

target_link_libraries(a
    PUBLIC
        b
        c # reindent
    PRIVATE # reindent
      d # reindent
)

foo(a b
     c
     d # reindent
)
