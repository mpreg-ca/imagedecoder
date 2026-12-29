# The JPEG XL decoder: jxl-rs, through the C ABI in jxlrs/. jxl-rs and its
# crates are pinned in jxlrs/Cargo.toml and jxlrs/Cargo.lock; both, and the
# wrapper's sources, are part of the pin hash (tools/dep-pins.cmake), so the
# prebuilt tarballs carry it and only a source build needs Rust. A change to
# how it builds here wants IMAGEDECODER_DEPS_REVISION bumped.
include(ExternalProject)

# rustup's default location, for a build started from an IDE whose PATH
# leaves it out.
find_program(CARGO_EXECUTABLE cargo
    HINTS "$ENV{CARGO_HOME}/bin" "$ENV{HOME}/.cargo/bin" "$ENV{USERPROFILE}/.cargo/bin")
if(NOT CARGO_EXECUTABLE)
    message(FATAL_ERROR
        "JPEG XL (jxl-rs) needs Rust 1.89 or newer: cargo is not on PATH "
        "(https://rustup.rs), or set CARGO_EXECUTABLE")
endif()

# The threaded WebAssembly module shares its memory, so every object in it
# needs atomics, and stable Rust's prebuilt standard library for
# wasm32-unknown-emscripten has none: it is rebuilt with this nightly.
set(IMAGEDECODER_RUST_NIGHTLY "nightly-2026-12-22" CACHE STRING
    "rustup toolchain for the threaded WebAssembly build of jxl-rs")

# For a cross build CMake can't map to a Rust target itself (a Linux
# toolchain file for another CPU, say); rustup target add it first.
set(IMAGEDECODER_RUST_TARGET "" CACHE STRING
    "Rust target triple for jxl-rs; empty picks one for the platform")

set(JXLRS_TOOLCHAIN "")
set(JXLRS_TARGET "")
set(JXLRS_RUSTFLAGS "")
set(JXLRS_BUILD_STD "")
set(JXLRS_ENV "")
if(IMAGEDECODER_RUST_TARGET)
    set(JXLRS_TARGET ${IMAGEDECODER_RUST_TARGET})
elseif(ANDROID)
    if(ANDROID_ABI STREQUAL "arm64-v8a")
        set(JXLRS_TARGET aarch64-linux-android)
    elseif(ANDROID_ABI STREQUAL "armeabi-v7a")
        set(JXLRS_TARGET armv7-linux-androideabi)
    elseif(ANDROID_ABI STREQUAL "x86")
        set(JXLRS_TARGET i686-linux-android)
    elseif(ANDROID_ABI STREQUAL "x86_64")
        set(JXLRS_TARGET x86_64-linux-android)
    else()
        message(FATAL_ERROR "jxl-rs: unsupported Android ABI ${ANDROID_ABI}")
    endif()
elseif(EMSCRIPTEN)
    set(JXLRS_TARGET wasm32-unknown-emscripten)
    # Matching the C/C++ objects (EP_CMAKE_ARGS): WASM SIMD, and with threads,
    # shared memory.
    # Standard EH too: rustc defaults to legacy, and V8 (Node 26, Chrome)
    # rejects a module mixing the two.
    set(_wasm_eh "-C llvm-args=-wasm-use-legacy-eh=false")
    if(IMAGEDECODER_WASM_THREADS)
        set(JXLRS_TOOLCHAIN "+${IMAGEDECODER_RUST_NIGHTLY}")
        set(JXLRS_RUSTFLAGS "-C target-feature=+atomics,+bulk-memory,+simd128 ${_wasm_eh}")
        set(JXLRS_BUILD_STD -Z build-std=std,panic_unwind)
    else()
        set(JXLRS_RUSTFLAGS "-C target-feature=+simd128 ${_wasm_eh}")
    endif()
elseif(APPLE)
    # One architecture at a time, as for the C dependencies.
    list(LENGTH CMAKE_OSX_ARCHITECTURES _n_arch)
    if(_n_arch GREATER 1)
        message(FATAL_ERROR "jxl-rs: one CMAKE_OSX_ARCHITECTURES at a time, "
                            "not ${CMAKE_OSX_ARCHITECTURES}")
    endif()
    if(CMAKE_OSX_ARCHITECTURES STREQUAL "arm64")
        set(JXLRS_TARGET aarch64-apple-darwin)
    elseif(CMAKE_OSX_ARCHITECTURES STREQUAL "x86_64")
        set(JXLRS_TARGET x86_64-apple-darwin)
    endif()
elseif(MSVC)
    # As the compiler targets, which a generator platform sets apart from the
    # host rustup defaults to.
    if(MSVC_CXX_ARCHITECTURE_ID STREQUAL "ARM64")
        set(JXLRS_TARGET aarch64-pc-windows-msvc)
    elseif(MSVC_CXX_ARCHITECTURE_ID STREQUAL "X86")
        set(JXLRS_TARGET i686-pc-windows-msvc)
    else()
        set(JXLRS_TARGET x86_64-pc-windows-msvc)
    endif()
elseif(MINGW)
    # rustup's default on Windows is the MSVC ABI, which MinGW can't link.
    if(CMAKE_SIZEOF_VOID_P EQUAL 8)
        set(JXLRS_TARGET x86_64-pc-windows-gnu)
    else()
        set(JXLRS_TARGET i686-pc-windows-gnu)
    endif()
elseif(CMAKE_CROSSCOMPILING)
    message(FATAL_ERROR
        "jxl-rs: cross-compiling for ${CMAKE_SYSTEM_NAME} "
        "${CMAKE_SYSTEM_PROCESSOR}; set IMAGEDECODER_RUST_TARGET to its "
        "Rust target triple")
endif()
# rustc reads the floor from the environment, as clang does.
if(APPLE)
    if(CMAKE_OSX_DEPLOYMENT_TARGET)
        list(APPEND JXLRS_ENV
             "MACOSX_DEPLOYMENT_TARGET=${CMAKE_OSX_DEPLOYMENT_TARGET}")
    elseif(DEFINED ENV{MACOSX_DEPLOYMENT_TARGET})
        list(APPEND JXLRS_ENV
             "MACOSX_DEPLOYMENT_TARGET=$ENV{MACOSX_DEPLOYMENT_TARGET}")
    endif()
endif()

# Checked here rather than left to cargo, whose error comes well into the
# build.
execute_process(
    COMMAND ${CARGO_EXECUTABLE} ${JXLRS_TOOLCHAIN} --version
    RESULT_VARIABLE _cargo_rc OUTPUT_VARIABLE _cargo_version
    OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
if(NOT _cargo_rc EQUAL 0)
    if(JXLRS_TOOLCHAIN)
        message(FATAL_ERROR
            "The threaded WebAssembly build of jxl-rs needs rustup's "
            "${IMAGEDECODER_RUST_NIGHTLY} toolchain:\n"
            "  rustup toolchain install ${IMAGEDECODER_RUST_NIGHTLY} "
            "--profile minimal --component rust-src\n"
            "or configure with -DIMAGEDECODER_WASM_THREADS=OFF.")
    endif()
    message(FATAL_ERROR "${CARGO_EXECUTABLE} --version failed")
endif()
string(REGEX MATCH "[0-9]+\\.[0-9]+\\.[0-9]+" _cargo_semver "${_cargo_version}")
if(_cargo_semver VERSION_LESS 1.89)
    message(FATAL_ERROR "jxl-rs needs Rust 1.89 or newer, not "
                        "${_cargo_version}: rustup update")
endif()
# For tools/make-prebuilt.sh's MANIFEST.txt.
file(WRITE "${CMAKE_BINARY_DIR}/jxlrs-toolchain.txt" "${_cargo_version}\n")

# The target's standard library, or with build-std its sources.
get_filename_component(_cargo_dir "${CARGO_EXECUTABLE}" DIRECTORY)
find_program(RUSTC_EXECUTABLE rustc HINTS "${_cargo_dir}")
execute_process(
    COMMAND ${RUSTC_EXECUTABLE} ${JXLRS_TOOLCHAIN} --print sysroot
    OUTPUT_VARIABLE _sysroot OUTPUT_STRIP_TRAILING_WHITESPACE
    RESULT_VARIABLE _rustc_rc ERROR_QUIET)
if(_rustc_rc EQUAL 0)
    if(JXLRS_BUILD_STD)
        if(NOT IS_DIRECTORY "${_sysroot}/lib/rustlib/src/rust/library")
            message(FATAL_ERROR
                "The threaded WebAssembly build of jxl-rs rebuilds the "
                "standard library, from rust-src:\n"
                "  rustup component add rust-src "
                "--toolchain ${IMAGEDECODER_RUST_NIGHTLY}")
        endif()
    elseif(JXLRS_TARGET AND
           NOT IS_DIRECTORY "${_sysroot}/lib/rustlib/${JXLRS_TARGET}")
        message(FATAL_ERROR
            "Rust has no standard library for ${JXLRS_TARGET}:\n"
            "  rustup target add ${JXLRS_TARGET}")
    endif()
endif()

if(JXLRS_TARGET)
    set(_out "<BINARY_DIR>/${JXLRS_TARGET}/release")
    set(_target_arg --target ${JXLRS_TARGET})
else()
    set(_out "<BINARY_DIR>/release")
    set(_target_arg "")
endif()

# What the Rust standard library calls into (cargo rustc -- --print
# native-static-libs), for imagedecoder.pc's static consumers; link-libs.cmake
# carries the same lists. MSVC has no -l, and meson passes full names through.
# Left out: what every C++ link brings anyway (libSystem, libc, the unwinder).
# rt and util are empty on glibc 2.34 and up, but not on manylinux_2_28's.
if(MSVC)
    set(JXLRS_LIB_FILE imagedecoder_jxlrs.lib)
    set(JXLRS_LIBS_PRIVATE
        "kernel32.lib ntdll.lib userenv.lib ws2_32.lib dbghelp.lib")
elseif(WIN32)
    set(JXLRS_LIB_FILE libimagedecoder_jxlrs.a)
    set(JXLRS_LIBS_PRIVATE "-lkernel32 -lntdll -luserenv -lws2_32 -ldbghelp")
elseif(ANDROID)
    set(JXLRS_LIB_FILE libimagedecoder_jxlrs.a)
    set(JXLRS_LIBS_PRIVATE "-llog -ldl -lm")
elseif(APPLE OR EMSCRIPTEN)
    set(JXLRS_LIB_FILE libimagedecoder_jxlrs.a)
    set(JXLRS_LIBS_PRIVATE "")
else()
    set(JXLRS_LIB_FILE libimagedecoder_jxlrs.a)
    set(JXLRS_LIBS_PRIVATE "-lpthread -ldl -lm -lrt -lutil")
endif()

set(_jxlrs_pc "${CMAKE_BINARY_DIR}/imagedecoder_jxlrs.pc")
file(WRITE "${_jxlrs_pc}" "prefix=${THIRD_PARTY_LIB_PATH}
libdir=\${prefix}/lib
includedir=\${prefix}/include

Name: imagedecoder_jxlrs
Description: jxl-rs JPEG XL decoder, C ABI
Version: 0.1.0
Libs: -L\${libdir} -limagedecoder_jxlrs
Libs.private: ${JXLRS_LIBS_PRIVATE}
Cflags: -I\${includedir}
")

# RUSTFLAGS always set, even empty, so one in the environment can't change
# what is built.
ExternalProject_Add(ep_jxlrs
    SOURCE_DIR ${PROJECT_SOURCE_DIR}/jxlrs
    CONFIGURE_COMMAND ""
    # cargo decides what is stale itself.
    BUILD_ALWAYS 1
    BUILD_COMMAND ${CMAKE_COMMAND} -E env
        CARGO_TARGET_DIR=<BINARY_DIR>
        "RUSTFLAGS=${JXLRS_RUSTFLAGS}"
        ${JXLRS_ENV}
        ${CARGO_EXECUTABLE} ${JXLRS_TOOLCHAIN} build --release --locked
        --manifest-path <SOURCE_DIR>/Cargo.toml
        ${_target_arg} ${JXLRS_BUILD_STD}
    BUILD_BYPRODUCTS ${THIRD_PARTY_LIB_PATH}/lib/${JXLRS_LIB_FILE}
    INSTALL_COMMAND
        ${CMAKE_COMMAND} -E copy ${_out}/${JXLRS_LIB_FILE}
            ${THIRD_PARTY_LIB_PATH}/lib/${JXLRS_LIB_FILE}
        COMMAND ${CMAKE_COMMAND} -E copy <SOURCE_DIR>/include/jxlrs.h
            ${THIRD_PARTY_LIB_PATH}/include/jxlrs.h
        COMMAND ${CMAKE_COMMAND} -E copy ${_jxlrs_pc}
            ${THIRD_PARTY_LIB_PATH}/lib/pkgconfig/imagedecoder_jxlrs.pc
)
