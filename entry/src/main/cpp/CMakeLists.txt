cmake_minimum_required(VERSION 3.5.0)
project(molly_jsvm)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})

include_directories(
    ${NATIVERENDER_ROOT_PATH}
)

add_library(molly_jsvm SHARED
    jsvm_plugin_engine.cpp
    napi_init.cpp
)

target_compile_options(molly_jsvm PRIVATE
    -Wall
    -Wextra
)

target_link_libraries(molly_jsvm PUBLIC
    libace_napi.z.so
    libjsvm.so
    libhilog_ndk.z.so
)
