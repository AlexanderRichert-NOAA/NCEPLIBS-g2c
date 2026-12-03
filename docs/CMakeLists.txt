# This is the CMake file for building the docs directory of NCEPLIBS-g2c.
#
# Ed Hartnett 10/22/20

if(CMAKE_CURRENT_SOURCE_DIR STREQUAL CMAKE_SOURCE_DIR)
  cmake_minimum_required(VERSION 3.15)
  file(STRINGS "${CMAKE_CURRENT_SOURCE_DIR}/../VERSION" pVersion)
  project(g2c_docs VERSION ${pVersion} LANGUAGES CXX)
endif()

set(docs_generated_header "${CMAKE_CURRENT_BINARY_DIR}/generated/grib2.h")
configure_file("${CMAKE_CURRENT_SOURCE_DIR}/../src/grib2.h.in"
  "${docs_generated_header}" @ONLY)
set(docs_srcdir "${CMAKE_CURRENT_SOURCE_DIR}")
set(docs_builddir "${CMAKE_CURRENT_BINARY_DIR}")
if(NOT DEFINED DOXYGEN_PROJECT_NUMBER)
  set(DOXYGEN_PROJECT_NUMBER "${PROJECT_VERSION}")
endif()

find_package(Doxygen REQUIRED)

find_program(NPX_EXECUTABLE npx)
if(NOT NPX_EXECUTABLE)
  message(WARNING "npx is required to build fully searchable documentation")
endif()

# Create doxyfile.
configure_file(${CMAKE_CURRENT_SOURCE_DIR}/Doxyfile.in ${CMAKE_CURRENT_BINARY_DIR}/Doxyfile @ONLY)
file(DOWNLOAD
  https://raw.githubusercontent.com/jothepro/doxygen-awesome-css/017cfe4143befb79a7fda1f128154623f049a1bf/doxygen-awesome.css
  ${CMAKE_CURRENT_BINARY_DIR}/customdoxygen.css
  EXPECTED_HASH SHA256=ea37516ec7a7a7780719b9d9a285fe3268a8d5411523d8b93af98d77e67cd1a1
  STATUS css_dl_status
)
# If download failed, fall back to repo CSS template
if(NOT css_dl_status STREQUAL "0;\"No error\"")
  configure_file(${CMAKE_CURRENT_SOURCE_DIR}/customdoxygen.css ${CMAKE_CURRENT_BINARY_DIR}/customdoxygen.css @ONLY)
endif()
  
# Build documentation with target all.
add_custom_target(doxygen ALL
  COMMAND ${DOXYGEN_EXECUTABLE} ${CMAKE_CURRENT_BINARY_DIR}/Doxyfile
  WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}
  COMMENT "Generating Doxygen documentation"
  VERBATIM
)
if(NPX_EXECUTABLE)
  add_custom_command(TARGET doxygen POST_BUILD
    COMMAND ${NPX_EXECUTABLE} -y pagefind@1.4.0 --site ${CMAKE_CURRENT_BINARY_DIR}/html
    WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}
    COMMENT "Adding search functionality to Doxygen HTML"
    VERBATIM
  )
endif()
