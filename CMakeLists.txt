##
##  CMakeLists.txt
##  DBus
##
##  Builds DBus and its service clients (BlueZ, NetworkManager, UPower and
##  the rest) as shared Swift libraries for a system image (Buildroot and
##  the like), where Swift modules live in the compiler's resource directory
##  and programs link them like the system's own libraries. Socket and
##  swift-system are the installed ones, found where the compiler finds its
##  own modules, or in search paths given in CMAKE_Swift_FLAGS.
##
##  With DBUS_BUILD_C_ABI, it also builds `libdbus-swift.so.0`: the subset
##  of the libdbus-1 C ABI declared in `Sources/CDBusABI/include/dbus/dbus.h`,
##  implemented in Swift over the DBus library.
##
##  SwiftPM drives development and the test suites.
##
##  The Ninja generator is required: CMake does not support the Swift
##  language with Makefiles.
##
##  Usage:
##      cmake -B build -G Ninja -DCMAKE_BUILD_TYPE=Release
##      cmake --build build
##      cmake --install build --prefix /usr/local
##
##  and, with -DDBUS_BUILD_C_ABI=ON:
##      cmake --build build --target check-exports
##      cmake --build build --target check-abi
##

cmake_minimum_required(VERSION 3.26)

if(NOT CMAKE_GENERATOR MATCHES "Ninja")
    message(FATAL_ERROR
        "The Ninja generator is required for Swift targets; "
        "re-run with -G Ninja.")
endif()

if(POLICY CMP0157)
    # Swift's new build model: modules are emitted on their own, in parallel.
    cmake_policy(SET CMP0157 NEW)
endif()

project(DBus
    VERSION 0.1.0
    DESCRIPTION "D-Bus in Swift, and the libdbus-1 C ABI over it"
    LANGUAGES C Swift)

if(CMAKE_Swift_COMPILER_VERSION VERSION_LESS 6.4)
    message(FATAL_ERROR "Swift 6.4 or newer is required.")
endif()

# ---------------------------------------------------------------------
# Options
# ---------------------------------------------------------------------

option(BUILD_SHARED_LIBS "Build shared libraries" ON)
option(DBUS_BUILD_C_ABI
    "Build libdbus-swift, the libdbus-1 C ABI over the DBus library" OFF)
option(DBUS_ABI_INSTALL_HEADERS
    "With DBUS_BUILD_C_ABI, install dbus.h under <prefix>/include/dbus-swift/dbus" ON)

# The service clients, each a library of its own so consumers choose their
# domains, as Package.swift has them.
set(DBUS_SERVICES
    BlueZ NetworkManager UPower Login1 ScreenSaver Avahi SecretService
    DesktopNotifications StatusNotifier FreedesktopPortal MPRIS Polkit UDisks2)

set(CMAKE_Swift_LANGUAGE_VERSION 6)
set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "" FORCE)
endif()

include(GNUInstallDirs)

set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/lib)
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/lib)
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/bin)
set(CMAKE_Swift_MODULE_DIRECTORY ${CMAKE_BINARY_DIR}/swift)

# ---------------------------------------------------------------------
# Where the Swift libraries install
# ---------------------------------------------------------------------

# The Swift resource directory's name for the system: `linux`.
if(NOT SWIFT_SYSTEM_NAME)
    string(TOLOWER "${CMAKE_SYSTEM_NAME}" SWIFT_SYSTEM_NAME)
endif()

# The directory of the resource directory that holds modules for the
# target's architecture. When cross compiling, set this (or
# CMAKE_SYSTEM_PROCESSOR) to the target's.
if(NOT SWIFT_SYSTEM_ARCH)
    set(SWIFT_SYSTEM_ARCH "${CMAKE_SYSTEM_PROCESSOR}")
endif()

set(DBUS_INSTALL_LIBDIR "lib/swift/${SWIFT_SYSTEM_NAME}" CACHE STRING
    "Where the Swift libraries install, under the prefix")
set(DBUS_INSTALL_SWIFTMODULEDIR "${DBUS_INSTALL_LIBDIR}/${SWIFT_SYSTEM_ARCH}" CACHE STRING
    "Where Swift modules install, under the prefix")

# Adds one of the Swift libraries, named for its module, from the Swift
# sources in Sources/<name>.
function(dbus_add_library name)
    file(GLOB_RECURSE sources CONFIGURE_DEPENDS
        "${CMAKE_CURRENT_SOURCE_DIR}/Sources/${name}/*.swift")
    add_library(${name} ${sources})
    set_target_properties(${name} PROPERTIES
        INTERFACE_INCLUDE_DIRECTORIES ${CMAKE_Swift_MODULE_DIRECTORY})
    install(TARGETS ${name}
        ARCHIVE DESTINATION ${DBUS_INSTALL_LIBDIR}
        LIBRARY DESTINATION ${DBUS_INSTALL_LIBDIR}
        RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
    install(FILES
            ${CMAKE_Swift_MODULE_DIRECTORY}/${name}.swiftmodule
            ${CMAKE_Swift_MODULE_DIRECTORY}/${name}.swiftdoc
        DESTINATION ${DBUS_INSTALL_SWIFTMODULEDIR}
        OPTIONAL)
endfunction()

# ---------------------------------------------------------------------
# DBus and the service clients
# ---------------------------------------------------------------------

dbus_add_library(DBus)
target_link_libraries(DBus PUBLIC Socket System)

foreach(service IN LISTS DBUS_SERVICES)
    dbus_add_library(${service})
    target_link_libraries(${service} PUBLIC DBus)
endforeach()

# ---------------------------------------------------------------------
# libdbus-swift, the C ABI
# ---------------------------------------------------------------------

if(DBUS_BUILD_C_ABI)
    # The soname is this library's own, not libdbus-1's. It implements a
    # subset of that ABI but is not a drop-in replacement for the whole of
    # it, so it must not claim libdbus-1's soname: a program linked against
    # the real thing would otherwise load this and fail at the first symbol
    # outside the subset.
    set(DBUS_SWIFT_SOVERSION 0)
    set(DBUS_SWIFT_VERSION 0.1.0)

    add_library(CDBusABI STATIC
        Sources/CDBusABI/varargs.c)
    target_include_directories(CDBusABI PUBLIC
        "${CMAKE_CURRENT_SOURCE_DIR}/Sources/CDBusABI/include")

    file(GLOB DBUS_ABI_SOURCES CONFIGURE_DEPENDS
        "${CMAKE_CURRENT_SOURCE_DIR}/Sources/DBusABI/*.swift")
    add_library(DBusABI STATIC ${DBUS_ABI_SOURCES})
    set_target_properties(DBusABI PROPERTIES Swift_MODULE_NAME DBusABI)
    target_link_libraries(DBusABI PUBLIC DBus CDBusABI)

    # The C ABI's objects, whole, exporting exactly what the version script
    # lists; the DBus library and what it uses stay shared.
    set(DBUS_SWIFT_VERSION_SCRIPT
        "${CMAKE_CURRENT_SOURCE_DIR}/cmake/libdbus-swift.map")
    add_library(dbus-swift SHARED cmake/empty.swift)
    set_target_properties(dbus-swift PROPERTIES
        OUTPUT_NAME dbus-swift
        SOVERSION ${DBUS_SWIFT_SOVERSION}
        VERSION ${DBUS_SWIFT_VERSION}
        LINKER_LANGUAGE Swift
        Swift_MODULE_NAME dbus_swift
        LINK_DEPENDS "$<TARGET_FILE:DBusABI>;$<TARGET_FILE:CDBusABI>;${DBUS_SWIFT_VERSION_SCRIPT}")
    target_link_options(dbus-swift PRIVATE
        "LINKER:--whole-archive"
        "LINKER:$<TARGET_FILE:DBusABI>"
        "LINKER:$<TARGET_FILE:CDBusABI>"
        "LINKER:--no-whole-archive"
        "LINKER:--version-script=${DBUS_SWIFT_VERSION_SCRIPT}")
    add_dependencies(dbus-swift DBusABI CDBusABI)
    target_link_libraries(dbus-swift PRIVATE DBus)

    configure_file(
        "${CMAKE_CURRENT_SOURCE_DIR}/cmake/dbus-swift.pc.in"
        "${CMAKE_CURRENT_BINARY_DIR}/dbus-swift.pc"
        @ONLY)
    install(TARGETS dbus-swift
        LIBRARY DESTINATION "${CMAKE_INSTALL_LIBDIR}")
    install(FILES "${CMAKE_CURRENT_BINARY_DIR}/dbus-swift.pc"
        DESTINATION "${CMAKE_INSTALL_LIBDIR}/pkgconfig")

    if(DBUS_ABI_INSTALL_HEADERS)
        install(FILES
            "${CMAKE_CURRENT_SOURCE_DIR}/Sources/CDBusABI/include/dbus/dbus.h"
            DESTINATION "${CMAKE_INSTALL_INCLUDEDIR}/dbus-swift/dbus")
    endif()

    add_custom_target(check-exports
        COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/Scripts/check-exports.sh"
                "$<TARGET_FILE:dbus-swift>"
                "${CMAKE_CURRENT_SOURCE_DIR}/cmake/symbols.txt"
        DEPENDS dbus-swift
        COMMENT "Checking exported symbols against cmake/symbols.txt"
        VERBATIM)

    add_executable(dbus-abi-smoke Tests/CABI/smoke.c)
    target_include_directories(dbus-abi-smoke PRIVATE
        "${CMAKE_CURRENT_SOURCE_DIR}/Sources/CDBusABI/include")
    target_link_libraries(dbus-abi-smoke PRIVATE dbus-swift)
    add_custom_target(check-abi
        COMMAND dbus-abi-smoke
        DEPENDS dbus-abi-smoke
        COMMENT "Running the C ABI smoke test"
        VERBATIM)
endif()
