
# Cross-compilation toolchain: AMD64 build host -> ARM64 Linux target.

set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR aarch64)

set(CMAKE_C_COMPILER aarch64-linux-gnu-gcc)
set(CMAKE_CXX_COMPILER aarch64-linux-gnu-g++)
set(CMAKE_ASM_COMPILER aarch64-linux-gnu-gcc)
set(CMAKE_LINKER aarch64-linux-gnu-ld)

set(CMAKE_SYSROOT "/opt/aarch64-sysroot")
set(CMAKE_FIND_ROOT_PATH "${CMAKE_SYSROOT}")

# Programs run on the AMD64 build host.
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)

# Libraries, headers and packages belong to the ARM64 target.
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

# Do not set CMAKE_TRY_COMPILE_TARGET_TYPE to STATIC_LIBRARY.
# CMake must be able to perform real executable link tests.
