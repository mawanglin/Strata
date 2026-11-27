# fnOS 包：单独编 Hy4-Flash 的引擎 strata-hy4 给 gfx906（MI50 / MI60）。
# 上游的 strata-hy4 在主工程里（engine/CMakeLists.txt 的 STRATA_BUILD_HY4），但主工程的 HIP 配置（cmake/hip_backend.cmake）只认
# wave32 的 RDNA 显卡，gfx906 进不去；gfx906 的主引擎走的是 STRATA_HIP_GFX906（CUDA 源码经兼容层），那会把 Hy4 当 CUDA 编。
# 所以这里照上游 strata-hy4 目标的写法（源文件、包含目录、强制包含的 HIP 兼容头、链接库）单独配置，只编这一个程序。
# 源码改动见 ../patches/0004-hy4-gfx906.patch（gfx9 走 RDNA2 的无 WMMA 内核；shuffle 默认宽度固定 32）。
# 用法：cmake -S packaging/fnos/gfx906/hy4 -B <build> -DSTRATA_ENGINE_ROOT=<源码>/engine -DCMAKE_HIP_ARCHITECTURES=gfx906 ...
cmake_minimum_required(VERSION 3.24)
project(strata_hy4_gfx906 LANGUAGES C CXX HIP)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_HIP_STANDARD 20)
set(STRATA_ENGINE_ROOT "" CACHE PATH "the engine/ folder of the Strata source")
if(NOT EXISTS "${STRATA_ENGINE_ROOT}/src/hy4flash/run/hy4_main.hip.cpp")
  message(FATAL_ERROR "STRATA_ENGINE_ROOT must point at engine/ (got '${STRATA_ENGINE_ROOT}')")
endif()
set(E "${STRATA_ENGINE_ROOT}")
find_package(hip REQUIRED)
find_package(Threads REQUIRED)

# 解压 .strata 清单用的 zstd 解码器（引擎自带）
set(_z "${E}/third_party/zstd-dec")
add_library(strata_zstd_dec STATIC
  ${_z}/common/debug.c ${_z}/common/entropy_common.c ${_z}/common/error_private.c ${_z}/common/fse_decompress.c
  ${_z}/common/xxhash.c ${_z}/common/zstd_common.c ${_z}/decompress/huf_decompress.c ${_z}/decompress/zstd_ddict.c
  ${_z}/decompress/zstd_decompress.c ${_z}/decompress/zstd_decompress_block.c)
target_include_directories(strata_zstd_dec PUBLIC ${_z} ${_z}/common ${_z}/decompress)
target_compile_definitions(strata_zstd_dec PRIVATE ZSTD_DISABLE_ASM=1)

# strata_quant：和 engine/src/inkling2/CMakeLists.txt 单独构建时一样（x86 按运行时 CPU 选 AVX2 / AVX-512 档）
set(_q "${E}/src/quant")
add_library(strata_quant STATIC
  ${_q}/types.cpp ${_q}/isa.cpp ${_q}/dispatch.cpp ${_q}/selfcheck.cpp ${_q}/act_ref.cpp ${_q}/dot_generic.cpp ${_q}/dequant.cpp
  ${_q}/x86/dot_avx2.cpp ${_q}/x86/act_avx2.cpp ${_q}/x86/dot_avx.cpp ${_q}/x86/act_avx.cpp ${_q}/x86/dot_avx512.cpp ${_q}/x86/act_avx512.cpp
  ${_q}/sk_dispatch.cpp ${_q}/sk_codecs_base.cpp ${_q}/x86/sk_codecs_avx2.cpp ${_q}/x86/sk_codecs_avx512.cpp)
target_include_directories(strata_quant PUBLIC ${E}/include PRIVATE ${_q})
target_compile_definitions(strata_quant PRIVATE STRATA_QUANT_X86_TIERS=1 STRATA_SK_X86_TIERS=1)
set_source_files_properties(${_q}/dot_generic.cpp ${_q}/act_ref.cpp PROPERTIES COMPILE_OPTIONS "-ffp-contract=off")
set_source_files_properties(${_q}/sk_codecs_base.cpp PROPERTIES COMPILE_OPTIONS "-ffp-contract=off;-mno-avx;-mno-avx2;-mno-fma;-mno-f16c")
set_source_files_properties(${_q}/x86/sk_codecs_avx2.cpp PROPERTIES COMPILE_OPTIONS "-mavx2;-mfma;-mf16c;-ffp-contract=off")
set_source_files_properties(${_q}/x86/sk_codecs_avx512.cpp PROPERTIES COMPILE_OPTIONS "-mavx512f;-mavx512bw;-mavx512vl;-mavx512dq;-mavx512vnni;-mavx2;-mfma;-mf16c;-ffp-contract=off")
set_source_files_properties(${_q}/x86/dot_avx2.cpp ${_q}/x86/act_avx2.cpp PROPERTIES COMPILE_OPTIONS "-mavx2;-mfma;-mf16c;-ffp-contract=fast")
set_source_files_properties(${_q}/x86/dot_avx.cpp ${_q}/x86/act_avx.cpp PROPERTIES COMPILE_OPTIONS "-mavx;-mno-avx2;-mno-fma;-mno-f16c;-ffp-contract=fast")
set_source_files_properties(${_q}/x86/dot_avx512.cpp ${_q}/x86/act_avx512.cpp PROPERTIES COMPILE_OPTIONS "-mavx512f;-mavx512bw;-mavx512vl;-mavx512dq;-mavx512vnni;-mavx2;-mfma;-mf16c;-ffp-contract=fast")

# strata-hy4：源文件和上游 STRATA_BUILD_HY4 一样
set(_r "${E}/src/hy4flash/run")
set(_gpu ${_r}/hy4_main.hip.cpp ${_r}/mla_attn.hip.cpp)
set_source_files_properties(${_gpu} PROPERTIES LANGUAGE HIP)
add_executable(strata-hy4 ${_gpu} ${_r}/hy4_engram.cpp ${_r}/hy4_cpu_experts.cpp ${_r}/hy4_cpu_k512.cpp ${E}/src/artifact/strata_reader.cpp)
target_include_directories(strata-hy4 PRIVATE ${E}/include/strata/hip_compat ${E}/include ${_r})
target_compile_definitions(strata-hy4 PRIVATE STRATA_USE_HIP=1 "STRATA_HIP_ARCHS=\"${CMAKE_HIP_ARCHITECTURES}\"")
set(_force "${E}/include/strata/hip_compat/cuda_runtime.h")
target_compile_options(strata-hy4 PRIVATE "$<$<COMPILE_LANGUAGE:CXX,HIP>:SHELL:-include ${_force}>")
set_source_files_properties(${_r}/hy4_cpu_experts.cpp PROPERTIES COMPILE_OPTIONS "-mavx2;-mfma;-mf16c")
target_link_libraries(strata-hy4 PRIVATE strata_quant strata_zstd_dec hip::host Threads::Threads)

# 上游的 GPU 对 CPU 比对测试（-DHY4_TESTS=ON）：矩阵乘各格式（sk_test）、专家层（sk_moe_test）、MLA 注意力（mla_test）、索引选择（idx_select_test）
option(HY4_TESTS "build the upstream Hy4 GPU-vs-CPU parity tests" OFF)
if(HY4_TESTS)
  foreach(_t sk_test sk_moe_test mla_test idx_select_test)
    set(_src ${_r}/${_t}.hip.cpp)
    if(_t STREQUAL "mla_test")
      list(APPEND _src ${_r}/mla_attn.hip.cpp)
    endif()
    set_source_files_properties(${_src} PROPERTIES LANGUAGE HIP)
    add_executable(${_t} ${_src} ${E}/src/artifact/strata_reader.cpp)
    target_include_directories(${_t} PRIVATE ${E}/include/strata/hip_compat ${E}/include ${_r})
    target_compile_definitions(${_t} PRIVATE STRATA_USE_HIP=1)
    target_compile_options(${_t} PRIVATE "$<$<COMPILE_LANGUAGE:CXX,HIP>:SHELL:-include ${_force}>")
    target_link_libraries(${_t} PRIVATE strata_quant strata_zstd_dec hip::host Threads::Threads)
  endforeach()
endif()
