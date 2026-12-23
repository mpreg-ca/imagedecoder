# Order is dependent-before-dependency, required for a static link.
file(GLOB IMAGEDECODER_VERSIONED_INCLUDES
     "${IMAGEDECODER_PREFIX}/include/openjpeg-*"
     "${IMAGEDECODER_PREFIX}/include/libpng*")

set(IMAGEDECODER_INCLUDE_DIRS
    ${IMAGEDECODER_PREFIX}/include/imagedecoder
    ${IMAGEDECODER_PREFIX}/include
    ${IMAGEDECODER_VERSIONED_INCLUDES}
)

# What the Rust standard library in imagedecoder_jxlrs calls into (cargo
# rustc -- --print native-static-libs), less what every C++ link brings; the
# same lists as cmake/jxlrs.cmake's.
if(WIN32)
    set(IMAGEDECODER_RUST_SYSTEM_LIBS kernel32 ntdll userenv ws2_32 dbghelp)
elseif(ANDROID)
    set(IMAGEDECODER_RUST_SYSTEM_LIBS log dl m)
elseif(APPLE OR EMSCRIPTEN)
    set(IMAGEDECODER_RUST_SYSTEM_LIBS "")
else()
    set(IMAGEDECODER_RUST_SYSTEM_LIBS pthread dl m rt util)
endif()

set(IMAGEDECODER_LINK_LIBS
    imagedecoder_jxlrs

    heif
    avif
    dav1d
    de265

    openjp2

    uhdr

    webpdemux
    webpdecoder

    gif
    tiff
    png18
    jpeg
    lcms2
    z

    ${IMAGEDECODER_RUST_SYSTEM_LIBS}
)
