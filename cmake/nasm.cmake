include(ExternalProject)

set(NASM_VERSION 3.02)
if(WIN32)
    set(NASM_PLATFORM win64)
    set(NASM_SHA256 161d0bfaff53c2f9e9f3e69fd0672323ebabafd1268976a5cec11be92a19aee7)
else()
    set(NASM_PLATFORM macosx)
    set(NASM_SHA256 4c1bbb09853f5f5ffc9b7832cbc9366c4761bc79ce7ffb148b0e427e5f3fa114)
endif()
message(STATUS "imagedecoder: nasm ${NASM_VERSION} (pinned, ${NASM_PLATFORM})")

ExternalProject_Add(ep_nasm
    URL "https://www.nasm.us/pub/nasm/releasebuilds/${NASM_VERSION}/${NASM_PLATFORM}/nasm-${NASM_VERSION}-${NASM_PLATFORM}.zip"
    URL_HASH SHA256=${NASM_SHA256}
    DOWNLOAD_EXTRACT_TIMESTAMP FALSE
    CONFIGURE_COMMAND ""
    BUILD_COMMAND ""
    INSTALL_COMMAND
        ${CMAKE_COMMAND} -E make_directory ${THIRD_PARTY_LIB_PATH}/bin
    COMMAND
        ${CMAKE_COMMAND} -E copy_if_different
            <SOURCE_DIR>/${NASM_BINARY} ${Nasm_EXECUTABLE}
)
