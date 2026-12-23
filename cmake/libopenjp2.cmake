include(ExternalProject)

ExternalProject_Add(ep_libopenjp2
    GIT_REPOSITORY https://github.com/uclouvain/openjpeg
    GIT_TAG 8314119b067c0fc77834731168daaebd379fdb12
    CMAKE_ARGS
        ${EP_CMAKE_ARGS}
        -DBUILD_SHARED_LIBS=OFF
        -DBUILD_CODEC=OFF
        -DCMAKE_BUILD_TYPE=RelWithDebInfo
)
