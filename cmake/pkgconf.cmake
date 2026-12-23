include(ExternalProject)

set(PKGCONF_VERSION 3.0.11)
if(CMAKE_SYSTEM_PROCESSOR MATCHES "ARM64|arm64|aarch64")
    set(PKGCONF_ARCH arm64)
    set(PKGCONF_SHA256
        dfcad622e15fe712ddc39110117a5dc7ba8e3a681c326e2ae04a484766054c45)
else()
    set(PKGCONF_ARCH x64)
    set(PKGCONF_SHA256
        ea99c87ab4a3dd8799d47ef196f66ca57d274ec4f49b25d2f48b7c9d9df0eb96)
endif()
message(STATUS "imagedecoder: pkgconf ${PKGCONF_VERSION} (pinned, ${PKGCONF_ARCH})")

# Only .msi assets are published; the install script unpacks it.
ExternalProject_Add(ep_pkgconf
    URL "https://github.com/pkgconf/pkgconf/releases/download/pkgconf-${PKGCONF_VERSION}/pkgconf-${PKGCONF_ARCH}-${PKGCONF_VERSION}.msi"
    URL_HASH SHA256=${PKGCONF_SHA256}
    DOWNLOAD_NO_EXTRACT TRUE
    CONFIGURE_COMMAND ""
    BUILD_COMMAND ""
    INSTALL_COMMAND
        ${CMAKE_COMMAND}
            "-DMSI=<DOWNLOADED_FILE>"
            "-DBINDIR=${THIRD_PARTY_LIB_PATH}/bin"
            -P "${PROJECT_SOURCE_DIR}/cmake/pkgconf-install.cmake"
)
