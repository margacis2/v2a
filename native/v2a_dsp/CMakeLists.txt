cmake_minimum_required(VERSION 3.18.1)
project(v2a_dsp LANGUAGES C CXX)

set(CMAKE_C_STANDARD 99)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(RNNOISE_SOURCES
    rnnoise/celt_lpc.c
    rnnoise/denoise.c
    rnnoise/kiss_fft.c
    rnnoise/nnet.c
    rnnoise/nnet_default.c
    rnnoise/parse_lpcnet_weights.c
    rnnoise/pitch.c
    rnnoise/rnn.c
    rnnoise/rnnoise_init_stub.c
    rnnoise/rnnoise_tables.c
)

add_library(v2a_dsp SHARED
    v2a_dsp.cpp
    ${RNNOISE_SOURCES}
)

target_include_directories(v2a_dsp PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}
    ${CMAKE_CURRENT_SOURCE_DIR}/rnnoise
)

target_compile_definitions(v2a_dsp PRIVATE
    USE_WEIGHTS_FILE=1
    RNNOISE_BUILD=1
)

if(ANDROID)
    target_compile_options(v2a_dsp PRIVATE -O3)
    target_link_options(v2a_dsp PRIVATE -Wl,-z,max-page-size=16384 -Wl,--build-id=sha1)
    find_library(log-lib log)
    target_link_libraries(v2a_dsp PRIVATE ${log-lib} m)
else()
    target_link_libraries(v2a_dsp PRIVATE m)
endif()
