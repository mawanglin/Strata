#!/bin/bash
# 在 Ubuntu 22.04 容器里编译 gfx906（MI50 / MI60 / Radeon VII）的 Strata 引擎并打成引擎组件。由 build-engine-docker.sh 调用。
#
# glibc 2.35 的环境编出来的程序能跑在之后所有发行版上（飞牛是 Debian 12，glibc 2.36），和上游官方 HIP 包的做法一样。
# ROCm 来自 AMD TheRock 的 gfx906 wheel（带 gfx906 的 rocBLAS 内核；AMD 正式版 ROCm 已经不带 gfx906 了）。
# 引擎和 ROCm 运行库、rocBLAS 内核数据一起打包，RUNPATH 都是 $ORIGIN，运行时不需要宿主机装 ROCm，只要内核的 amdgpu 驱动。
#
# 目录（容器里）：/work/src 引擎源码（上游 release 引擎的提交；0.2.16 起的目录：engine/、terminal/、tools/packaging/），
# /work/out 输出，/work/pip-cache 下载缓存（复用）。
# Python 环境放在容器自己的文件系统（/opt/venv）：rocm-sdk 展开 devel 内容时要建硬链接，链接目标跨出 /work 这个
# 绑定挂载时会报 "Invalid cross-device link"（在飞牛的 ZFS 卷上实际遇到过）。
# 环境：ROCM_VERSION、ROCM_INDEX、PKGVER（引擎版本）、COMMIT（源码提交，写进 build id）、JOBS、
#       PIP_MIRROR（可选，如 https://mirrors.cloud.tencent.com/pypi/simple：PyPI 在国内常超时；只用于构建工具，ROCm 仍从 AMD 的索引装）
#       APT_MIRROR（可选，如 http://mirrors.ustc.edu.cn：Ubuntu 官方源在国内很慢；基础镜像没有 CA 证书，要用 http）
#       INKLING=0、HY4=0 分别跳过对应的模型专用引擎和源码补丁

set -euo pipefail
ROCM_VERSION="${ROCM_VERSION:-7.14.0a20260612}"
ROCM_INDEX="${ROCM_INDEX:-https://rocm.nightlies.amd.com/v2/gfx906/}"
PKGVER="${PKGVER:?PKGVER=<engine version, e.g. 0.1.69>}"
COMMIT="${COMMIT:?COMMIT=<source commit>}"
JOBS="${JOBS:-$(nproc)}"
SRC=/work/src
OUT=/work/out
VENV=/opt/venv
export PIP_CACHE_DIR=/work/pip-cache
ARCH=gfx906
log() { echo "==> $(date +%T) $*"; }

log "system packages"
export DEBIAN_FRONTEND=noninteractive
if [ -n "${APT_MIRROR:-}" ]; then
    sed -i -e "s|http://archive.ubuntu.com|${APT_MIRROR%/}|g" -e "s|http://security.ubuntu.com|${APT_MIRROR%/}|g" /etc/apt/sources.list
fi
apt-get update -qq
apt-get install -y -qq --no-install-recommends python3 build-essential git patchelf unzip ca-certificates curl file binutils >/dev/null

# Python 3.12：TheRock 的 rocm-sdk 工具在 22.04 的 Python 3.10 和早期 3.11 上都会报
# "MetadataPathFinder.invalidate_caches() missing 1 required positional argument"。用 Strata 自己固定的独立版 CPython
# （python-build-standalone，和 tools/packaging/package_terminal.py 的版本、校验值一致），放在 /work 里复用。
PBS_FILE="cpython-3.12.15+20261009-x86_64-unknown-linux-gnu-install_only.tar.gz"
PBS_SHA256="5864001bf969db329fadc2b654c4878c6027d170c6bd77e28f88666260bcaf63"
log "Python 3.12 (standalone)"
if [ ! -x /work/python312/bin/python3 ]; then
    if ! echo "${PBS_SHA256}  /work/${PBS_FILE}" | sha256sum -c --status 2>/dev/null; then
        curl -fL --retry 5 --connect-timeout 30 -o "/work/${PBS_FILE}" \
            "https://github.com/astral-sh/python-build-standalone/releases/download/20261009/${PBS_FILE/+/%2B}"
        echo "${PBS_SHA256}  /work/${PBS_FILE}" | sha256sum -c --status || { echo "CPython download does not match its pin" >&2; exit 1; }
    fi
    rm -rf /work/python312.partial && mkdir -p /work/python312.partial
    tar -xzf "/work/${PBS_FILE}" -C /work/python312.partial --strip-components=1
    mv /work/python312.partial /work/python312
fi

log "Python venv + build tools"
[ -x "${VENV}/bin/python" ] || /work/python312/bin/python3 -m venv "${VENV}"
mkdir -p "${PIP_CACHE_DIR}" && chown "$(id -u):$(id -g)" "${PIP_CACHE_DIR}"   # pip 不用不属于自己的缓存目录
PY="${VENV}/bin/python"
PIPOPTS=(-q --disable-pip-version-check --timeout 120 --retries 10)
"${PY}" -m pip install "${PIPOPTS[@]}" ${PIP_MIRROR:+--index-url "${PIP_MIRROR}"} -r "${SRC}/terminal/requirements-build.txt"
export PATH="${VENV}/bin:${PATH}"

log "ROCm ${ROCM_VERSION} (TheRock, gfx906)"
STAMP="${VENV}/.rocm-${ROCM_VERSION}"
if [ ! -f "${STAMP}" ]; then
    "${PY}" -m pip install "${PIPOPTS[@]}" --index-url "${ROCM_INDEX}" "rocm[libraries,devel]==${ROCM_VERSION}"
    touch "${STAMP}"
fi
HP="$("${VENV}/bin/rocm-sdk" path --root)"
SP="$("${PY}" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')"
LIBW="${SP}/_rocm_sdk_libraries_gfx906"
CORE="${SP}/_rocm_sdk_core"
[ -x "${HP}/llvm/bin/clang++" ] || { echo "no clang++ in ${HP}" >&2; exit 1; }
[ -d "${LIBW}/lib/rocblas/library" ] || { echo "no rocBLAS kernel data in ${LIBW}" >&2; exit 1; }
ls "${LIBW}/lib/rocblas/library/" | grep -q "${ARCH}" || ls "${LIBW}/lib/rocblas/library/${ARCH}" >/dev/null || { echo "rocBLAS has no ${ARCH} kernels" >&2; exit 1; }
echo "    HP=${HP}"; echo "    LIBW=${LIBW}"; echo "    CORE=${CORE}"

# 本包对引擎源码的补丁（build-engine-docker.sh 放到 /work/patches）。
for p in /work/patches/*.patch; do
    [ -e "$p" ] || continue
    case "$(basename "$p")" in
        *-inkling-*) [ "${INKLING:-1}" = 1 ] || continue ;;
        *-hy4-*) [ "${HY4:-1}" = 1 ] || continue ;;
    esac
    log "patch $(basename "$p")"
    ( cd "${SRC}" && patch -p1 --forward --no-backup-if-mismatch < "$p" ) || { echo "patch does not apply: $p" >&2; exit 1; }
done

export HIP_PLATFORM=amd HIP_COMPILER=clang HIP_RUNTIME=rocclr ROCM_PATH="${HP}" HIP_PATH="${HP}"
SYSDEPS=""; [ -d "${HP}/lib/rocm_sysdeps" ] && SYSDEPS=";${HP}/lib/rocm_sysdeps"
HIPDEFS=(-DCMAKE_HIP_COMPILER="${HP}/llvm/bin/clang++" -DCMAKE_HIP_COMPILER_ROCM_ROOT="${HP}" "-DCMAKE_PREFIX_PATH=${HP};${LIBW}${SYSDEPS}"
         "-DCMAKE_HIP_FLAGS=--rocm-path=${HP} --rocm-device-lib-path=${HP}/lib/llvm/amdgcn/bitcode")
mkdir -p "${OUT}"
cd "${SRC}"

. tools/packaging/shape_build.sh
shape_setup "${SRC}"
GEOMETRY=()
SHAPE_PACKAGE=()
if [ -n "${SHAPE:-}" ]; then
    GEOMETRY+=("${shape_cmake}")
    SHAPE_PACKAGE+=(--shape "${SHAPE}")
fi

log "engine (STRATA_HIP_GFX906, ${ARCH})"
# Inkling-2-Mini 的引擎（strata-inkling）是单独的组件，不在主引擎包里；它的 CMake 在 STRATA_ENABLE_CUDA 开着时（gfx906 构建会打开它）
# 直接找 nvcc，所以关掉。
cmake -G Ninja -S engine -B "${OUT}/b" -DCMAKE_BUILD_TYPE=Release -DSTRATA_HIP_GFX906=ON -DCMAKE_HIP_ARCHITECTURES="${ARCH}" \
    -DSTRATA_BUILD_TESTS=OFF -DSTRATA_PORTABLE=ON -DSTRATA_BUILD_INKLING=OFF -DSTRATA_BUILD_INKLING2=OFF \
    -DCMAKE_C_COMPILER="${HP}/llvm/bin/clang" -DCMAKE_CXX_COMPILER="${HP}/llvm/bin/clang++" "${HIPDEFS[@]}" "${GEOMETRY[@]}" \
    "-DCMAKE_EXE_LINKER_FLAGS=-Wl,-rpath,'\$ORIGIN' -Wl,--enable-new-dtags" > "${OUT}/cfg.log" 2>&1 \
    || { tail -40 "${OUT}/cfg.log"; exit 1; }
# -k 0：一个文件出错也继续编其余的，一次就能看到所有出错的地方
nice -n 10 cmake --build "${OUT}/b" --target strata -j "${JOBS}" -- -k 0 > "${OUT}/build.log" 2>&1 \
    || { grep -a "^FAILED" "${OUT}/build.log"; grep -a " error: " "${OUT}/build.log" | sort | uniq | head -40; exit 1; }
[ -x "${OUT}/b/strata" ] || { echo "no strata binary" >&2; exit 1; }

log "CPU picture reader (portable)"
cmake -G Ninja -S terminal/tools/vision -B "${OUT}/bv" -DCMAKE_BUILD_TYPE=Release -DSTRATA_VISION_CUDA=OFF -DSTRATA_PORTABLE=ON \
    > "${OUT}/cfg-vision.log" 2>&1 || { tail -40 "${OUT}/cfg-vision.log"; exit 1; }
nice -n 10 cmake --build "${OUT}/bv" --target strata-vision -j "${JOBS}" > "${OUT}/build-vision.log" 2>&1 || { tail -40 "${OUT}/build-vision.log"; exit 1; }

# GPU 读图器：ggml-hip（引擎自带的 strata-ggml），编给 gfx906（上游 tools/packaging/build_hip_linux.sh 的做法）。显存 24 GB 起 Strata 默认用 GPU 读图，
# MI50 / MI60 都在这个范围；读图器起不来时 Strata 自己退回 CPU 读图器。
log "GPU picture reader (ggml-hip, ${ARCH})"
cmake -G Ninja -S terminal/tools/vision -B "${OUT}/bh" -DCMAKE_BUILD_TYPE=Release -DSTRATA_VISION_HIP=ON \
    "-DSTRATA_VISION_HIP_ARCHS=${ARCH}" -DSTRATA_PORTABLE=ON "${HIPDEFS[@]}" > "${OUT}/cfg-vision-hip.log" 2>&1 \
    || { tail -40 "${OUT}/cfg-vision-hip.log"; exit 1; }
nice -n 10 cmake --build "${OUT}/bh" --target strata-vision -j "${JOBS}" > "${OUT}/build-vision-hip.log" 2>&1 \
    || { grep -a " error: " "${OUT}/build-vision-hip.log" | head -20; tail -20 "${OUT}/build-vision-hip.log"; exit 1; }
[ -x "${OUT}/bh/bin/strata-vision-hip" ] || { echo "no strata-vision-hip" >&2; exit 1; }

log "stage: binaries, ROCm libraries, rocBLAS ${ARCH} kernel data"
STAGE="${OUT}/stage"; rm -rf "${STAGE}"; mkdir -p "${STAGE}"
cat > "${STAGE}/BUILD.json" <<EOJ
{"version": "${PKGVER}", "source": "fnos-gfx906 ${COMMIT}", "variant": "gfx906", "archs": ["${ARCH}"], "portable": true, "vision": "gpu", "vision_cpu": "strata-vision", "vision_gpu": "strata-vision-hip", "vision_archs": ["${ARCH}"], "rocm": "${ROCM_VERSION} (TheRock gfx906)"}
EOJ
DATA=(--data "${LIBW}/lib/rocblas/library=rocblas/library" --data-arch "${ARCH}")
: > "${OUT}/collect.log"
for bin in "${OUT}/b/strata" "${OUT}/bh/bin/strata-vision-hip"; do     # 引擎和 GPU 读图器各自要的库（CPU 读图器只用系统库）
    "${PY}" tools/packaging/collect_libs.py --binary "${bin}" --search "${LIBW}/lib" --search "${HP}/lib" --search "${CORE}/lib" --search "${HP}/lib/llvm/lib" \
        ${SYSDEPS:+--search "${HP}/lib/rocm_sysdeps/lib"} --also 'libamd_comgr.so*' --also 'libhiprtc*.so*' --out "${STAGE}" \
        "${DATA[@]}" >> "${OUT}/collect.log" 2>&1 || { tail -40 "${OUT}/collect.log"; exit 1; }
    DATA=()                                                              # 内核数据只收一次
done
cp "${OUT}/b/strata" "${OUT}/bv/bin/strata-vision" "${OUT}/bh/bin/strata-vision-hip" "${STAGE}/"
for f in "${STAGE}"/*.so "${STAGE}"/*.so.*; do [ -f "$f" ] && [ ! -L "$f" ] && patchelf --set-rpath '$ORIGIN' "$f"; done
echo "    glibc needed (max): $(for f in "${STAGE}"/strata "${STAGE}"/*.so*; do objdump -T "$f" 2>/dev/null; done | grep -o 'GLIBC_[0-9.]*' | sort -uV | tail -1)"
echo "    GLIBCXX needed (max): $(for f in "${STAGE}"/strata "${STAGE}"/*.so*; do objdump -T "$f" 2>/dev/null; done | grep -o 'GLIBCXX_[0-9.]*' | sort -uV | tail -1)"
du -sh "${STAGE}" | sed 's/^/    stage: /'
# BUILD.json 的 hipblaslt_version（package_engine.py 要求 AMD 包都有）；gfx906 没有调优表，引擎走普通 hipBLAS
"${PY}" tools/packaging/stage_tuning.py --stage "${STAGE}" --archs "${ARCH}" --rocm "${HP}" > "${OUT}/stage_tuning.log" 2>&1 \
    || { tail -20 "${OUT}/stage_tuning.log"; exit 1; }
tail -n 1 "${OUT}/stage_tuning.log" | sed 's/^/    tuning: /'

log "package"
COMPONENT_OUT="${OUT}/components/engine"
if [ -n "${SHAPE:-}" ]; then
    LD_LIBRARY_PATH="${STAGE}${LD_LIBRARY_PATH:+:${LD_LIBRARY_PATH}}" shape_check "${STAGE}/strata"
    COMPONENT_OUT="${OUT}/components/shapes/${SHAPE}/engine"
fi
rm -rf "${OUT}/components"; mkdir -p "${COMPONENT_OUT}"
"${PY}" tools/packaging/package_engine.py --src "${STAGE}" --backend hip --version "${PKGVER}" --out "${COMPONENT_OUT}" --arch "${ARCH}" "${SHAPE_PACKAGE[@]}" \
    --variant gfx906 --platform linux-x86_64 --build-id "${COMMIT:0:12}+rocm${ROCM_VERSION}" --tree \
    --notes "AMD gfx906 (MI50 / MI60 / Radeon VII) build for the fnOS package: engine, CPU and GPU picture readers, ROCm ${ROCM_VERSION} from TheRock" \
    > "${OUT}/package.log" 2>&1 || { tail -40 "${OUT}/package.log"; exit 1; }
for d in "${COMPONENT_OUT}"/*/; do
    "${PY}" tools/packaging/package_engine.py --verify "$d"
    "${PY}" tools/packaging/binary_deps.py "$d" | tail -5
done
log "done: $(ls -d "${COMPONENT_OUT}"/*/)"

# Inkling-2-Mini 的引擎（strata-inkling）：上游只发 NVIDIA 的包。它自带一个给 AMD RDNA 写的 HIP 后端（engine/src/inkling2/hip），
# 归约都按 32 线程一组（__shfl_xor(v, m, 32)），没有 WMMA 的卡走普通路径，hipBLASLt 运行时才加载、没有就不用，所以按 gfx906 编它。
# 主工程的 HIP 只认 wave32 的 RDNA（cmake/hip_backend.cmake），所以单独配置 inkling2 的 CMake（它支持单独构建）。
# 打成单独的组件 strata-inkling（out/components/shapes/inkling2/engine/<版本>-linux-x86_64-hip-gfx906/）。INKLING=0 跳过。
# patches/0002-inkling-rocblas.patch 让它在 gfx906 上用 rocBLAS 做矩阵乘（hipBLASLt 没有 gfx906 的内核），所以 rocBLAS 和它的 gfx906 内核
# 数据（dlopen，不在 DT_NEEDED 里）也放进这个组件。
if [ "${INKLING:-1}" = 1 ]; then
    log "Inkling-2-Mini engine (strata-inkling, its HIP backend for ${ARCH})"
    cmake -G Ninja -S engine/src/inkling2 -B "${OUT}/bi" -DCMAKE_BUILD_TYPE=Release -DSTRATA_ENABLE_HIP=ON -DSTRATA_ENABLE_CUDA=OFF \
        -DSTRATA_HIP_ARCHS="${ARCH}" -DSTRATA_ROCM_PATH="${HP}" -DSTRATA_ROCM_BITCODE_PATH="${HP}/lib/llvm/amdgcn/bitcode" \
        -DCMAKE_HIP_COMPILER="${HP}/llvm/bin/clang++" -DCMAKE_HIP_COMPILER_ROCM_ROOT="${HP}" "-DCMAKE_PREFIX_PATH=${HP};${LIBW}${SYSDEPS}" \
        -DSTRATA_BUILD_TESTS=OFF -DSTRATA_PORTABLE=ON \
        -DCMAKE_C_COMPILER="${HP}/llvm/bin/clang" -DCMAKE_CXX_COMPILER="${HP}/llvm/bin/clang++" \
        "-DCMAKE_EXE_LINKER_FLAGS=-Wl,-rpath,'\$ORIGIN' -Wl,--enable-new-dtags -L${HP}/lib" > "${OUT}/cfg-inkling.log" 2>&1 \
        || { tail -40 "${OUT}/cfg-inkling.log"; exit 1; }
    nice -n 10 cmake --build "${OUT}/bi" --target strata-inkling -j "${JOBS}" -- -k 0 > "${OUT}/build-inkling.log" 2>&1 \
        || { grep -a "^FAILED" "${OUT}/build-inkling.log"; grep -a " error: " "${OUT}/build-inkling.log" | sort | uniq | head -60; exit 1; }
    [ -x "${OUT}/bi/strata-inkling" ] || { echo "no strata-inkling binary" >&2; exit 1; }
    ISTAGE="${OUT}/istage"; rm -rf "${ISTAGE}"; mkdir -p "${ISTAGE}"
    cat > "${ISTAGE}/BUILD.json" <<EOJ
{"version": "${PKGVER}", "shape": "inkling2", "source": "fnos-gfx906 ${COMMIT}", "variant": "gfx906", "archs": ["${ARCH}"], "portable": true, "rocm": "${ROCM_VERSION} (TheRock gfx906)"}
EOJ
    "${PY}" tools/packaging/collect_libs.py --binary "${OUT}/bi/strata-inkling" --search "${LIBW}/lib" --search "${HP}/lib" --search "${CORE}/lib" --search "${HP}/lib/llvm/lib" \
        ${SYSDEPS:+--search "${HP}/lib/rocm_sysdeps/lib"} --also 'libamd_comgr.so*' --also 'libhiprtc*.so*' \
        --also 'librocblas.so*' --data "${LIBW}/lib/rocblas/library=rocblas/library" --data-arch "${ARCH}" \
        --out "${ISTAGE}" >> "${OUT}/collect-inkling.log" 2>&1 \
        || { tail -40 "${OUT}/collect-inkling.log"; exit 1; }
    cp "${OUT}/bi/strata-inkling" "${ISTAGE}/"
    for f in "${ISTAGE}"/*.so "${ISTAGE}"/*.so.*; do [ -f "$f" ] && [ ! -L "$f" ] && patchelf --set-rpath '$ORIGIN' "$f"; done
    patchelf --set-rpath '$ORIGIN' "${ISTAGE}/strata-inkling"   # 0.1.75 起链接 OpenMP，CMake 会把 SDK 的 llvm/lib 写进 RUNPATH；只留 $ORIGIN
    IOUT="${OUT}/components/shapes/inkling2/engine"; mkdir -p "${IOUT}"
    "${PY}" tools/packaging/package_engine.py --src "${ISTAGE}" --backend hip --version "${PKGVER}" --out "${IOUT}" --arch "${ARCH}" \
        --variant gfx906 --platform linux-x86_64 --shape inkling2 --entrypoint strata-inkling --build-id "${COMMIT:0:12}+rocm${ROCM_VERSION}" --tree \
        --notes "Inkling-2-Mini engine for AMD gfx906 (MI50 / MI60 / Radeon VII), fnOS package: upstream's HIP backend built for gfx906, ROCm ${ROCM_VERSION} from TheRock" \
        > "${OUT}/package-inkling.log" 2>&1 || { tail -40 "${OUT}/package-inkling.log"; exit 1; }
    for d in "${IOUT}"/*/; do
        "${PY}" tools/packaging/package_engine.py --verify "$d"
        "${PY}" tools/packaging/binary_deps.py "$d" | tail -5
    done
    log "done: $(ls -d "${IOUT}"/*/)"
fi

# Tencent Hy4-Flash 的引擎（strata-hy4）：上游也只发 NVIDIA 的包。它本身是 HIP 写的（engine/src/hy4flash/run），没有 WMMA 的 RDNA2
# 有一套 sdot4 / fdot2 内核；patches/0004-hy4-gfx906.patch 让 gfx9 也走这套，并把 shuffle 的默认宽度固定为 32（代码按 wave32 写）。
# 主工程的 HIP 只认 wave32 的 RDNA，所以用 /work/hy4/CMakeLists.txt（照上游 strata-hy4 目标写的）单独编。
# 打成组件 strata-hy4（out/components/shapes/hy4/engine/<版本>-linux-x86_64-hip-gfx906/）。HY4=0 跳过。
if [ "${HY4:-1}" = 1 ]; then
    log "Hy4-Flash engine (strata-hy4, HIP for ${ARCH})"
    rm -rf "${OUT}/bhy4"
    cmake -G Ninja -S /work/hy4 -B "${OUT}/bhy4" -DCMAKE_BUILD_TYPE=Release -DSTRATA_ENGINE_ROOT="${SRC}/engine" \
        -DCMAKE_HIP_ARCHITECTURES="${ARCH}" "${HIPDEFS[@]}" \
        -DCMAKE_C_COMPILER="${HP}/llvm/bin/clang" -DCMAKE_CXX_COMPILER="${HP}/llvm/bin/clang++" \
        "-DCMAKE_EXE_LINKER_FLAGS=-Wl,-rpath,'\$ORIGIN' -Wl,--enable-new-dtags -L${HP}/lib" > "${OUT}/cfg-hy4.log" 2>&1 \
        || { tail -40 "${OUT}/cfg-hy4.log"; exit 1; }
    nice -n 10 cmake --build "${OUT}/bhy4" --target strata-hy4 -j "${JOBS}" -- -k 0 > "${OUT}/build-hy4.log" 2>&1 \
        || { grep -a "^FAILED" "${OUT}/build-hy4.log"; grep -a " error: " "${OUT}/build-hy4.log" | sort | uniq | head -60; exit 1; }
    [ -x "${OUT}/bhy4/strata-hy4" ] || { echo "no strata-hy4 binary" >&2; exit 1; }
    HSTAGE="${OUT}/hstage"; rm -rf "${HSTAGE}"; mkdir -p "${HSTAGE}"
    cat > "${HSTAGE}/BUILD.json" <<EOJ
{"version": "${PKGVER}", "shape": "hy4", "source": "fnos-gfx906 ${COMMIT}", "variant": "gfx906", "archs": ["${ARCH}"], "portable": true, "rocm": "${ROCM_VERSION} (TheRock gfx906)"}
EOJ
    "${PY}" tools/packaging/collect_libs.py --binary "${OUT}/bhy4/strata-hy4" --search "${LIBW}/lib" --search "${HP}/lib" --search "${CORE}/lib" --search "${HP}/lib/llvm/lib" \
        ${SYSDEPS:+--search "${HP}/lib/rocm_sysdeps/lib"} --also 'libamd_comgr.so*' --also 'libhiprtc*.so*' \
        --out "${HSTAGE}" >> "${OUT}/collect-hy4.log" 2>&1 \
        || { tail -40 "${OUT}/collect-hy4.log"; exit 1; }
    cp "${OUT}/bhy4/strata-hy4" "${HSTAGE}/"
    for f in "${HSTAGE}"/*.so "${HSTAGE}"/*.so.*; do [ -f "$f" ] && [ ! -L "$f" ] && patchelf --set-rpath '$ORIGIN' "$f"; done
    patchelf --set-rpath '$ORIGIN' "${HSTAGE}/strata-hy4"   # 0.1.75 起链接 OpenMP，CMake 会把 SDK 的 llvm/lib 写进 RUNPATH；只留 $ORIGIN
    HOUT="${OUT}/components/shapes/hy4/engine"; mkdir -p "${HOUT}"
    "${PY}" tools/packaging/package_engine.py --src "${HSTAGE}" --backend hip --version "${PKGVER}" --out "${HOUT}" --arch "${ARCH}" \
        --variant gfx906 --platform linux-x86_64 --shape hy4 --entrypoint strata-hy4 --build-id "${COMMIT:0:12}+rocm${ROCM_VERSION}" --tree \
        --notes "Tencent Hy4-Flash engine for AMD gfx906 (MI50 / MI60 / Radeon VII), fnOS package: upstream's HIP engine on its RDNA2 (no-WMMA) kernels, ROCm ${ROCM_VERSION} from TheRock" \
        > "${OUT}/package-hy4.log" 2>&1 || { tail -40 "${OUT}/package-hy4.log"; exit 1; }
    for d in "${HOUT}"/*/; do
        "${PY}" tools/packaging/package_engine.py --verify "$d"
        "${PY}" tools/packaging/binary_deps.py "$d" | tail -5
    done
    log "done: $(ls -d "${HOUT}"/*/)"
fi
