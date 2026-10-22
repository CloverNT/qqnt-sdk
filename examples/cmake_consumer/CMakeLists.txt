cmake_minimum_required(VERSION 3.19)
project(qqnt_sdk_example CXX)

set(QQNT_SDK_REPO    "CloverNT/qqnt-sdk")
set(QQNT_SDK_VERSION "latest")

include(${CMAKE_CURRENT_LIST_DIR}/../../cmake/qqnt_sdk.cmake)

add_executable(qqnt_example main.cpp)
target_link_libraries(qqnt_example PRIVATE QQNT::QQNT)

