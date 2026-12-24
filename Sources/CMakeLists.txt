swifttext_add_library(SwiftTextFont)
target_link_libraries(SwiftTextFont PUBLIC
  BinaryParsing)

swifttext_add_library(SwiftText)
target_link_libraries(SwiftText PUBLIC
  SwiftTextFont)
if(SWIFTTEXT_SHAPING)
  # The C modules under HarfBuzzSwift, FreeTypeSwift and FontConfig import the
  # libraries' own headers, so the compiler needs their include directories.
  pkg_check_modules(SWIFTTEXT_SHAPING_LIBS REQUIRED IMPORTED_TARGET
    harfbuzz freetype2 fontconfig)
  target_compile_options(SwiftText PRIVATE "SHELL:-D Shaping")
  target_link_libraries(SwiftText PUBLIC
    HarfBuzzSwift FreeTypeSwift FontConfig PkgConfig::SWIFTTEXT_SHAPING_LIBS)

  swifttext_add_library(SwiftTextCatalog)
  target_compile_options(SwiftTextCatalog PRIVATE "SHELL:-D Shaping")
  target_link_libraries(SwiftTextCatalog PUBLIC
    SwiftText SwiftTextFont FontConfig PkgConfig::SWIFTTEXT_SHAPING_LIBS)
endif()
