# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (C) 2026 Jelius Basumatary <personal@jelius.dev>

cmake_minimum_required(VERSION 3.29)
project(Zaimu VERSION 2.1.1 LANGUAGES Swift C)

set(TARGET_NAME "Zaimu")
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)
set(CMAKE_C_STANDARD 23)
set(CMAKE_C_STANDARD_REQUIRED ON)

set(INCLUDE_DIR "${CMAKE_CURRENT_BINARY_DIR}/include")

set(SQLITE_SRC_DIR "${CMAKE_CURRENT_SOURCE_DIR}/lib/sqlite")
set(SQLITE_BUILD_DIR "${CMAKE_CURRENT_BINARY_DIR}/sqlite")
set(SQLITE_SOURCE "${SQLITE_BUILD_DIR}/sqlite3.c")
set(SQLITE_GEN_HEADER "${SQLITE_BUILD_DIR}/sqlite3.h")
set(SQLITE_HEADER "${INCLUDE_DIR}/sqlite3.h")

find_package(OpenSSL REQUIRED)
find_package(Threads REQUIRED)
find_program(RUSTC_EXECUTABLE rustc REQUIRED)
find_program(MAKE_EXECUTABLE make REQUIRED)
find_program(TCLSH_EXECUTABLE tclsh REQUIRED)

if(NOT EXISTS "${SQLITE_SRC_DIR}/configure")
    message(FATAL_ERROR "lib/sqlite/configure not found. Run: git submodule update --init lib/sqlite")
endif()
file(MAKE_DIRECTORY "${SQLITE_BUILD_DIR}")

if(CMAKE_BUILD_TYPE MATCHES "^(Release|RelWithDebInfo)$")
    set(ZAIMU_IS_DEBUG 0)
else()
    set(ZAIMU_IS_DEBUG 1)
endif()

configure_file(
    "${CMAKE_CURRENT_SOURCE_DIR}/app.h.in"
    "${CMAKE_CURRENT_BINARY_DIR}/include/app.h"
    @ONLY
)
file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/runtime")

# C Utilities library
add_subdirectory(lib/cutil EXCLUDE_FROM_ALL)
set(CUTIL_INCLUDE_DIR "${CMAKE_CURRENT_BINARY_DIR}/lib/cutil/include")

# Miniz to assist with encrypted .xlsx parsing
set(BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(BUILD_FUZZERS OFF CACHE BOOL "" FORCE)
set(INSTALL_PROJECT OFF CACHE BOOL "" FORCE)
add_subdirectory(lib/miniz EXCLUDE_FROM_ALL)
set(MINIZ_HEADERS
    "${CMAKE_CURRENT_SOURCE_DIR}/lib/miniz/miniz.h"
    "${CMAKE_CURRENT_SOURCE_DIR}/lib/miniz/miniz_common.h"
    "${CMAKE_CURRENT_SOURCE_DIR}/lib/miniz/miniz_tdef.h"
    "${CMAKE_CURRENT_SOURCE_DIR}/lib/miniz/miniz_tinfl.h"
    "${CMAKE_CURRENT_SOURCE_DIR}/lib/miniz/miniz_zip.h"
    "${CMAKE_CURRENT_BINARY_DIR}/lib/miniz/miniz_export.h"
)
add_custom_command(
    OUTPUT "${INCLUDE_DIR}/miniz.h"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${INCLUDE_DIR}"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different ${MINIZ_HEADERS} "${INCLUDE_DIR}"
    DEPENDS ${MINIZ_HEADERS}
    COMMENT "Copying miniz headers to ${INCLUDE_DIR}"
    VERBATIM
)
add_custom_target(miniz_header DEPENDS "${INCLUDE_DIR}/miniz.h")
add_dependencies(miniz miniz_header)

configure_file(
    "${CMAKE_CURRENT_SOURCE_DIR}/module.modulemap.in"
    "${CMAKE_CURRENT_BINARY_DIR}/module.modulemap"
    @ONLY
)

# Web Asset & Rust Bundler (delegated to lib/web/Makefile)
set(WEB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/lib/web")
set(WEB_GEN_DIR "${CMAKE_CURRENT_BINARY_DIR}/web_gen")
set(BUNDLER_LIB "${CMAKE_CURRENT_BINARY_DIR}/${CMAKE_STATIC_LIBRARY_PREFIX}web_bundler${CMAKE_STATIC_LIBRARY_SUFFIX}")

add_custom_target(web_bundler_build
    BYPRODUCTS "${BUNDLER_LIB}"
    COMMAND "${MAKE_EXECUTABLE}" -C "${WEB_DIR}" bundler
        "RUSTC=${RUSTC_EXECUTABLE}"
        "OUT_DIR=${WEB_GEN_DIR}"
        "BUNDLER_LIB=${BUNDLER_LIB}"
    COMMENT "Checking web assets and Rust bundler"
    VERBATIM
)

add_library(web_bundler STATIC IMPORTED GLOBAL)
set_target_properties(web_bundler PROPERTIES
    IMPORTED_LOCATION "${BUNDLER_LIB}"
    INTERFACE_INCLUDE_DIRECTORIES "${WEB_DIR}"
)
add_dependencies(web_bundler web_bundler_build)

add_custom_command(
    OUTPUT "${SQLITE_BUILD_DIR}/Makefile"
    COMMAND sh "${SQLITE_SRC_DIR}/configure" --disable-shared
    WORKING_DIRECTORY "${SQLITE_BUILD_DIR}"
    DEPENDS "${SQLITE_SRC_DIR}/configure"
    COMMENT "Configuring SQLite"
    VERBATIM
)
add_custom_command(
    OUTPUT "${SQLITE_SOURCE}" "${SQLITE_GEN_HEADER}"
    COMMAND "${MAKE_EXECUTABLE}" sqlite3.c sqlite3.h
    WORKING_DIRECTORY "${SQLITE_BUILD_DIR}"
    DEPENDS "${SQLITE_BUILD_DIR}/Makefile"
    COMMENT "Generating SQLite amalgamation"
    VERBATIM
)
add_custom_command(
    OUTPUT "${SQLITE_HEADER}"
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${INCLUDE_DIR}"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${SQLITE_GEN_HEADER}" "${SQLITE_HEADER}"
    DEPENDS "${SQLITE_GEN_HEADER}"
    COMMENT "Copying sqlite3.h to ${INCLUDE_DIR}"
    VERBATIM
)
add_custom_target(sqlite_amalgamation DEPENDS "${SQLITE_SOURCE}" "${SQLITE_HEADER}")
add_library(sqlite3 STATIC "${SQLITE_SOURCE}")
add_dependencies(sqlite3 sqlite_amalgamation)

# Main Executable
file(GLOB_RECURSE JasonSources CONFIGURE_DEPENDS "lib/Jason/*.swift")
add_executable(${TARGET_NAME}
    src/main.swift
    src/ingest/ingest.swift
    src/ingest/email.swift
    src/server.c
    src/socket/uds.c
    src/socket/multiplexer.swift
    src/router.swift
    src/routes.swift
    src/parser/path_param.c
    src/parser/email/card.c
    src/parser/email/mime.c
    src/parser/email/upi.c
    src/parser/statement/sbi_statement.c
    src/parser/common.c
    src/parser/statement/xlsx_sheet.c
    src/parser/parser.c
    src/parser/wildcard_path.swift
    src/shim.swift
    src/logger.swift
    src/handler/handler.swift
    src/handler/assets.swift
    src/handler/web/web.swift
    src/handler/zaimu/get_months.swift
    src/handler/health.swift
    src/handler/zaimu/get_dashboard.swift
    src/handler/zaimu/get_transaction.swift
    src/handler/zaimu/patch_transaction.swift
    src/handler/zaimu/post_transaction.swift
    src/handler/zaimu/get_planning.swift
    src/handler/zaimu/put_planning.swift
    src/handler/zaimu/post_planning.swift
    src/handler/zaimu/delete_planning.swift
    src/handler/zaimu/get_funds.swift
    src/handler/zaimu/post_funds.swift
    src/handler/zaimu/put_funds.swift
    src/handler/zaimu/delete_funds.swift
    src/handler/zaimu/zaimu.swift
    src/handler/zaimu/recurring.swift
    src/handler/zaimu/recurring_schedular.swift
    src/util/json.swift
    src/util/helpers.swift
    src/util/checksum.c
    src/util/util.swift
    src/util/mime.swift
    src/database/init.swift
    src/database/migration.swift
    ${JasonSources}
)

target_include_directories(${TARGET_NAME} SYSTEM PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/lib/fio"
)

target_include_directories(${TARGET_NAME} BEFORE PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/src"
    "${CMAKE_CURRENT_BINARY_DIR}/include"
)

file(REAL_PATH "${CMAKE_Swift_COMPILER}" SWIFT_REAL_COMPILER)
get_filename_component(SWIFT_BIN_DIR "${SWIFT_REAL_COMPILER}" DIRECTORY)
get_filename_component(SWIFT_PREFIX_DIR "${SWIFT_BIN_DIR}" DIRECTORY)

find_library(SWIFT_UNICODE_TABLES
    NAMES swiftUnicodeDataTables
    PATHS
        "${SWIFT_PREFIX_DIR}/lib/swift/embedded/${CMAKE_SYSTEM_PROCESSOR}-unknown-linux-gnu"
        "${SWIFT_PREFIX_DIR}/lib/swift/embedded/${CMAKE_SYSTEM_PROCESSOR}"
        "/usr/lib/swift/embedded/${CMAKE_SYSTEM_PROCESSOR}-unknown-linux-gnu"
        "/usr/lib/swift/embedded/${CMAKE_SYSTEM_PROCESSOR}"
    REQUIRED
)

# FIXME refer to line number 186, delete this block
find_library(SWIFT_REGEX_PARSER
    NAMES libswift_RegexParser.a
    PATHS
        "${SWIFT_PREFIX_DIR}/lib/swift_static/linux"
        "/usr/lib/swift_static/linux"
    NO_DEFAULT_PATH
    REQUIRED
)

# FIXME: Enable embedded mode when `Parameter packs (variadic generics)` is marked
#        "Yes" in `https://docs.swift.org/latest/documentation/embeddedswift/status/`

# Single source of truth for flags shared between swiftc and SourceKit-LSP
set(SWIFT_SHARED_FLAGS
    # "-enable-experimental-feature" "Embedded"     # FIXME refer to line number 186, uncomment this line
    "-index-store-path" "${CMAKE_CURRENT_BINARY_DIR}/.index"
    "-import-objc-header" "${CMAKE_CURRENT_BINARY_DIR}/include/app.h"
    "-Xcc" "-D_GNU_SOURCE"
    "-Xcc" "-I${CMAKE_CURRENT_SOURCE_DIR}/src"
    "-Xcc" "-I${CUTIL_INCLUDE_DIR}"
    "-Xcc" "-fmodule-map-file=${CMAKE_CURRENT_BINARY_DIR}/module.modulemap"
)
string(JOIN " " SWIFT_SHARED_FLAGS_SHELL ${SWIFT_SHARED_FLAGS})

target_compile_definitions(sqlite3 PRIVATE
    SQLITE_THREADSAFE=1
    SQLITE_DQS=0
    SQLITE_DEFAULT_FOREIGN_KEYS=1
    SQLITE_DEFAULT_WAL_SYNCHRONOUS=1
    SQLITE_OMIT_DEPRECATED
    SQLITE_OMIT_LOAD_EXTENSION
)
target_link_libraries(sqlite3 PRIVATE Threads::Threads ${CMAKE_DL_LIBS} m)

target_compile_options(${TARGET_NAME} PRIVATE
    "$<$<COMPILE_LANGUAGE:Swift>:-parse-as-library>"
    # "$<$<COMPILE_LANGUAGE:Swift>:-wmo>"                                   # FIXME refer to line number 186, uncomment this line
    "$<$<AND:$<COMPILE_LANGUAGE:Swift>,$<CONFIG:Release>>:-gnone;-wmo>"     # FIXME refer to line number 186, delete this line
    "$<$<AND:$<COMPILE_LANGUAGE:Swift>,$<NOT:$<CONFIG:Release>>>:-g>"       # Debug or RelWithDebInfo build
    "$<$<AND:$<COMPILE_LANGUAGE:Swift>,$<NOT:$<CONFIG:Debug>>>:-O>"         # Release or RelWithDebInfo build
    # "$<$<AND:$<COMPILE_LANGUAGE:Swift>,$<CONFIG:Release>>:-gnone>"        # Release build # FIXME refer to line number 186, uncomment this line
    "$<$<COMPILE_LANGUAGE:Swift>:SHELL:${SWIFT_SHARED_FLAGS_SHELL}>"
)

target_link_options(${TARGET_NAME} PRIVATE
    # "SHELL:-enable-experimental-feature Embedded"     # FIXME refer to line number 186, uncomment this line
    -static-stdlib                                      # FIXME refer to line number 186, delete this line
    -use-ld=lld
    "SHELL:$<$<CONFIG:Release>:-Xlinker --gc-sections>"
    "SHELL:$<$<CONFIG:Release>:-Xlinker -s>"
)

target_link_libraries(${TARGET_NAME} PRIVATE
    cutil
    miniz
    sqlite3
    OpenSSL::SSL
    OpenSSL::Crypto
    web_bundler
    Threads::Threads
    ${CMAKE_DL_LIBS}
    ${SWIFT_REGEX_PARSER}                               # FIXME refer to line number 186, delete this line
    # ${SWIFT_UNICODE_TABLES}                           # FIXME refer to line number 186, uncomment this line
    m
)

# LSP Integration (SourceKit-LSP & clangd)
set(SWIFT_SOURCES "$<FILTER:$<TARGET_PROPERTY:${TARGET_NAME},SOURCES>,INCLUDE,\\.swift$>")
set(SWIFT_SOURCES_JOINED "$<JOIN:${SWIFT_SOURCES},\n>")

set(LSP_FLAGS_LIST
    "-working-directory"
    "${CMAKE_CURRENT_SOURCE_DIR}"
    "-module-name"
    "${TARGET_NAME}"
    ${SWIFT_SHARED_FLAGS}
)
string(JOIN "\n" LSP_FLAGS_CONTENT ${LSP_FLAGS_LIST})

file(GENERATE
    OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/compile_flags.txt"
    CONTENT "${LSP_FLAGS_CONTENT}\n${SWIFT_SOURCES_JOINED}\n"
)

# clangd fails if it parses swiftc entries in compile_commands.json
find_program(JQ_BIN jq)
if(JQ_BIN)
    add_custom_target(SanitizeLSP ALL
        COMMAND "${JQ_BIN}" "map(select(.file | endswith(\".swift\") | not))" compile_commands.json > cc_clean.json
        COMMAND "${CMAKE_COMMAND}" -E rename cc_clean.json compile_commands.json
        WORKING_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}"
        COMMENT "Scrubbing Swift entries from compile_commands.json for clangd"
        VERBATIM
    )
    add_dependencies(${TARGET_NAME} SanitizeLSP)
else()
    message(WARNING "jq is required to sanitize compile_commands.json for clangd.")
endif()
