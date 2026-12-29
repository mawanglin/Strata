#!/bin/bash
# 构建 Strata 的飞牛 fnOS 原生 fpk（x86_64）。两个变体：
#
#   packaging/fnos/build.sh                                   # NVIDIA CUDA 版 -> dist/strata_<版本>_amd64.fpk
#   VARIANT=gfx906 ENGINE_COMPONENT=<引擎组件目录> packaging/fnos/build.sh
#                                                             # AMD gfx906 版 -> dist/strata-gfx906_<版本>_amd64.fpk
#
# gfx906 的引擎上游没有现成包，用 packaging/fnos/gfx906/build-engine-docker.sh 编出来，ENGINE_COMPONENT 指向它的
# out/components/engine/<版本>-linux-x86_64-hip-gfx906/。
#
# 需要：Node 24.12+（构建界面用）、python3、curl、tar、fnpack（在 PATH 或 ~/.local/bin，或用 FNPACK=… 指定）、网络。
# Terminal 包和默认 CUDA 13 引擎包来自上游 release，Node 运行时来自 nodejs.org，逐个核对 SHA-256。
# 也可提供从源码编译的主引擎和 Qwen4 组件。界面从本仓库的 release 标签源码构建。
# CUDA 版包里没有的只有 NVIDIA 驱动的用户态库 libcuda（必须和宿主机内核模块同版本，运行时从宿主机链接）；
# gfx906 版连 ROCm 运行库和 rocBLAS 内核都在引擎组件里，只需要内核的 amdgpu 驱动。
#
# 环境变量：
#   UPSTREAM_TAG   上游 release 标签（默认 v0.2.45）
#   HOST_REF       构建网页界面的 Git ref（自定义 UPSTREAM_TAG 时默认使用该标签）
#   CONTROL_ASSET / ENGINE_ASSET / NODE_VERSION  见下面的默认值，换版本时连同校验值一起改
#   BUILD_NUMBER   版本号里的本地小版本（默认 1）
#   VARIANT        cuda（默认）| gfx906
#   CUDA_ENGINE_COMPONENT / CUDA_QWEN4_COMPONENT  可指定本地编译的 CUDA 13 主引擎 / Qwen4 组件目录
#   ENGINE_COMPONENT  gfx906 必填：编好的引擎组件目录
#   QWEN4_COMPONENT   gfx906 的 Qwen4 GGUF 引擎组件目录（q4_lite）
#   WORK_DIR       工作目录（默认 packaging/fnos/build/<变体>/）；下载缓存在 packaging/fnos/build/cache/（CACHE_DIR）

set -euo pipefail

UPSTREAM_REPO="${UPSTREAM_REPO:-Niko1221/Strata}"
HOST_REF="${HOST_REF:-${UPSTREAM_TAG:-233fe3b3d56092434d36943ce7128b102cda3534}}"
UPSTREAM_TAG="${UPSTREAM_TAG:-v0.2.45}"
CONTROL_ASSET="${CONTROL_ASSET:-strata-control-0.1.97-linux-x86_64.tar.gz}"
ENGINE_TAG="${ENGINE_TAG:-v0.2.45}"
ENGINE_ASSET="${ENGINE_ASSET:-strata-engine-0.1.97-linux-x86_64-cuda-cuda13.tar.gz}"
QWEN4_ASSET="${QWEN4_ASSET:-strata-q4-lite-0.1.97-linux-x86_64-cuda-cuda13.tar.gz}"
DSV41_ASSET="${DSV41_ASSET:-strata-dsv41-0.1.97-linux-x86_64-cuda-cuda13.tar.gz}"
GLIMMER_ASSET="${GLIMMER_ASSET:-strata-glimmer-0.1.97-linux-x86_64-cuda-cuda13.tar.gz}"
HY4_TAG="${HY4_TAG:-v0.2.45}"
HY4_ASSET="${HY4_ASSET:-strata-hy4-0.1.97-linux-x86_64-cuda-cuda13.tar.gz}"
NEMOCHONK_TAG="${NEMOCHONK_TAG:-v0.2.45}"
NEMOCHONK_ASSET="${NEMOCHONK_ASSET:-strata-nemochonk-0.1.97-linux-x86_64-cuda-cuda13.tar.gz}"
SHAPE_TAG="${SHAPE_TAG:-v0.2.33}"
INKLING_ASSET="${INKLING_ASSET:-strata-inkling-0.1.83-linux-x86_64-cuda-cuda13.tar.gz}"
LING32_ASSET="${LING32_ASSET:-strata-ling32-0.1.83-linux-x86_64-cuda-cuda13.tar.gz}"
NODE_VERSION="${NODE_VERSION:-24.12.0}"
# nodejs.org 的 SHASUMS256.txt 里 v24.12.0 linux-x64 的值（和 apps/desktop/scripts/fetch-node.sh 记录的一致）。
NODE_SHA256="${NODE_SHA256:-6159227e0af7d7c3c6bb2fa900452b04a6cb8841a702a79acc613209d70b04d0}"

VARIANT="${VARIANT:-cuda}"
case "${VARIANT}" in
    cuda)
        APPNAME=strata; DISPLAY_NAME="Strata"; SHARE=Strata; DEFAULT_PORT=47831
        OTHER_APP=strata-gfx906; OTHER_SHARE=Strata-gfx906; OTHER_DISPLAY="Strata (gfx906)"
        GPU_VENDOR=nvidia; ENGINE_BACKEND=cuda; ENGINE_NOTE="CUDA 13，RTX 20/30/40/50"
        DESC_BASE="原生运行的 Strata（不依赖 Docker）：本地大模型推理引擎和网页界面，使用 NVIDIA CUDA。Node、Python、引擎和 CUDA 运行库都在包里，只需要宿主机装好 NVIDIA 驱动。" ;;
    gfx906)
        APPNAME=strata-gfx906; DISPLAY_NAME="Strata (gfx906)"; SHARE=Strata-gfx906; DEFAULT_PORT=47832
        OTHER_APP=strata; OTHER_SHARE=Strata; OTHER_DISPLAY="Strata"
        GPU_VENDOR=amd; ENGINE_BACKEND=hip; ENGINE_NOTE="AMD gfx906：MI50 / MI60 / Radeon VII，ROCm 运行库在包里"
        ENGINE_COMPONENT="$(cd "${ENGINE_COMPONENT:?VARIANT=gfx906 needs ENGINE_COMPONENT=<engine component folder>}" && pwd)"
        DESC_BASE="原生运行的 Strata（不依赖 Docker）：本地大模型推理引擎和网页界面，使用 AMD gfx906 显卡（MI50 / MI60 / Radeon VII）。Node、Python、引擎、ROCm 运行库和 rocBLAS 内核都在包里，只需要内核自带的 amdgpu 驱动。" ;;
    *) echo "VARIANT must be cuda or gfx906" >&2; exit 2 ;;
esac

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "${HERE}/../.." && pwd)"
WORK_DIR="${WORK_DIR:-${HERE}/build/${VARIANT}}"
CACHE="${CACHE_DIR:-${HERE}/build/cache}"
DIST_DIR="${DIST_DIR:-${REPO}/dist}"
PKG="${WORK_DIR}/pkg"
FNPACK="${FNPACK:-$(command -v fnpack || echo "${HOME}/.local/bin/fnpack")}"
RELEASE_BASE="https://github.com/${UPSTREAM_REPO}/releases/download"

log() { echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

[ -x "${FNPACK}" ] || die "fnpack not found (put it in PATH or set FNPACK=)"
command -v node >/dev/null || die "node is required"
node -e 'const [a,b]=process.versions.node.split(".").map(Number); process.exit(a>24||(a===24&&b>=12)?0:1)' || die "Node 24.12+ is required to build the UI"

mkdir -p "${CACHE}" "${DIST_DIR}"
rm -rf "${PKG}" "${WORK_DIR}/stage"
mkdir -p "${PKG}" "${WORK_DIR}/stage"

fetch() {  # fetch URL DEST SHA256
    local url="$1" dest="$2" sha="$3" staged
    if [ -f "${dest}" ] && echo "${sha}  ${dest}" | sha256sum -c --status; then return 0; fi
    log "downloading $(basename "${dest}")"
    staged="$(mktemp "${dest}.part.XXXXXX")"
    if ! curl -fL --retry 3 --connect-timeout 20 -o "${staged}" "${url}"; then
        rm -f "${staged}"
        die "download failed: $(basename "${dest}")"
    fi
    echo "${sha}  ${staged}" | sha256sum -c --status || { rm -f "${staged}"; die "SHA-256 mismatch: $(basename "${dest}")"; }
    mv "${staged}" "${dest}"
}

# ---- 上游 release 的校验值 -----------------------------------------------------
fetch_release_asset() {
    local tag="$1" asset="$2" sums="${CACHE}/SHA256SUMS-$1.txt" sha
    if [ ! -s "${sums}" ] || ! awk -v f="$asset" '$2==f {found=1} END {exit !found}' "${sums}"; then
        log "checksums of the ${tag} release"
        local staged
        staged="$(mktemp "${CACHE}/SHA256SUMS-${tag}.XXXXXX")"
        curl -fsSL --retry 3 -o "${staged}" "${RELEASE_BASE}/${tag}/SHA256SUMS.txt"
        mv "${staged}" "${sums}"
    fi
    sha="$(awk -v f="$asset" '$2==f {print $1}' "${sums}")"
    [ -n "${sha}" ] || die "${asset} is not listed in SHA256SUMS.txt of ${tag}"
    fetch "${RELEASE_BASE}/${tag}/${asset}" "${CACHE}/${asset}" "${sha}"
}
fetch_release_asset "${UPSTREAM_TAG}" "${CONTROL_ASSET}"
if [ "${VARIANT}" = cuda ]; then
    [ -n "${CUDA_ENGINE_COMPONENT:-}" ] || fetch_release_asset "${ENGINE_TAG}" "${ENGINE_ASSET}"
    fetch_release_asset "${SHAPE_TAG}" "${INKLING_ASSET}"
    fetch_release_asset "${SHAPE_TAG}" "${LING32_ASSET}"
    [ -n "${CUDA_QWEN4_COMPONENT:-}" ] || fetch_release_asset "${ENGINE_TAG}" "${QWEN4_ASSET}"
    fetch_release_asset "${HY4_TAG}" "${HY4_ASSET}"
    fetch_release_asset "${NEMOCHONK_TAG}" "${NEMOCHONK_ASSET}"
    fetch_release_asset "${ENGINE_TAG}" "${DSV41_ASSET}"
    fetch_release_asset "${ENGINE_TAG}" "${GLIMMER_ASSET}"
fi
NODE_TGZ="node-v${NODE_VERSION}-linux-x64.tar.gz"
fetch "https://nodejs.org/dist/v${NODE_VERSION}/${NODE_TGZ}" "${CACHE}/${NODE_TGZ}" "${NODE_SHA256}"

APP="${PKG}/app"
mkdir -p "${APP}"

# ---- Node ------------------------------------------------------------------------
log "Node ${NODE_VERSION}"
mkdir -p "${APP}/node"
tar -xzf "${CACHE}/${NODE_TGZ}" -C "${APP}/node" --strip-components=1 --exclude='*/include' --exclude='*/share' --exclude='*/lib/node_modules' --exclude='*/CHANGELOG.md' --exclude='*/README.md'

# npm / npx / corepack 的入口是指向 lib/node_modules 的符号链接，上面已经裁掉了，运行时也用不到。
rm -f "${APP}/node/bin/npm" "${APP}/node/bin/npx" "${APP}/node/bin/corepack"

# ---- Control（自带 Python 和依赖）-------------------------------------------------
log "Control (Python + strata_control)"
mkdir -p "${APP}/control"
tar -xzf "${CACHE}/${CONTROL_ASSET}" -C "${APP}/control"   # 这个包没有顶层目录
[ -x "${APP}/control/python/bin/python3" ] && [ -f "${APP}/control/strata.py" ] || die "unexpected layout of ${CONTROL_ASSET}"
PY="${APP}/control/python/bin/python3"

# 本包对 Control 的补丁（patches/control）：打在上游 release 的 Terminal 包上，打不上就失败。
for p in "${HERE}"/patches/control/*.patch; do
    [ -e "${p}" ] || continue
    ( cd "${APP}/control" && patch -p1 --no-backup-if-mismatch < "${p}" ) || die "control patch does not apply: $(basename "${p}")"
done

# 预先编译 .pyc（运行时设了 PYTHONDONTWRITEBYTECODE，且安装目录对应用用户只读）。
"${PY}" -I -m compileall -q "${APP}/control/strata_control" "${APP}/control/serve" "${APP}/control/strata_cli" "${APP}/control/strata.py" >/dev/null 2>&1 || true


# ---- 引擎 ------------------------------------------------------------------------
# 宿主按 <引擎目录>/<包文件夹>/engine-component.json 找；文件夹名和 package_engine.py 的一致。
stage_cuda_component() {
    local component="$1" asset="$2" stage="$3" id="$4" manifest
    mkdir -p "${stage}"
    if [ -z "${component}" ]; then
        log "${asset} (upstream release)"
        tar -xzf "${CACHE}/${asset}" -C "${stage}"
        return
    fi
    log "${id} (${component})"
    manifest="${component}/engine-component.json"
    [ -f "${manifest}" ] &&
        grep -q "\"id\": *\"${id}\"" "${manifest}" &&
        grep -q '"backend": *"cuda"' "${manifest}" &&
        grep -q '"platform": *"linux-x86_64"' "${manifest}" &&
        grep -q '"variant": *"cuda13"' "${manifest}" ||
        die "${component} is not a Linux x86_64 CUDA 13 ${id} component"
    cp -a "${component}/." "${stage}/"
    "${PY}" -I "${REPO}/tools/packaging/package_engine.py" --verify "${stage}" >/dev/null ||
        die "the CUDA component ${component} fails its own hash check"
}
if [ "${VARIANT}" = cuda ]; then
    ENGINE_TMP="${WORK_DIR}/stage/engine"
    stage_cuda_component "${CUDA_ENGINE_COMPONENT:-}" "${ENGINE_ASSET}" "${ENGINE_TMP}" strata-engine
    ENGINE_VERSION="$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "${ENGINE_TMP}/engine-component.json" | head -1)"
    [ -n "${ENGINE_VERSION}" ] || die "the CUDA engine has no component version"
    ENGINE_DIR="${APP}/engine-bundle/${ENGINE_VERSION}-linux-x86_64-cuda-cuda13"
    mkdir -p "$(dirname "${ENGINE_DIR}")"
    mv "${ENGINE_TMP}" "${ENGINE_DIR}"
else
    log "gfx906 engine (${ENGINE_COMPONENT})"
    [ -f "${ENGINE_COMPONENT}/engine-component.json" ] || die "no engine-component.json in ${ENGINE_COMPONENT}"
    grep -q '"backend": *"hip"' "${ENGINE_COMPONENT}/engine-component.json" && grep -q '"gfx906"' "${ENGINE_COMPONENT}/engine-component.json" \
        || die "${ENGINE_COMPONENT} is not a HIP gfx906 engine component"
    ENGINE_VERSION="$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "${ENGINE_COMPONENT}/engine-component.json" | head -1)"
    ENGINE_DIR="${APP}/engine-bundle/$(basename "${ENGINE_COMPONENT}")"
    mkdir -p "$(dirname "${ENGINE_DIR}")"
    cp -a "${ENGINE_COMPONENT}" "${ENGINE_DIR}"
    "${PY}" -I "${REPO}/tools/packaging/package_engine.py" --verify "${ENGINE_DIR}" >/dev/null || die "the gfx906 engine component fails its own hash check"
fi
[ -f "${ENGINE_DIR}/strata" ] || die "engine package has no strata binary"

# ---- 模型形状的引擎（Inkling-2-Mini、Hy4-Flash）------------------------------------------------
# 放在 shape-bundle/<形状>/<包文件夹>/，launch.sh 启动时装到 <components>/shapes/<形状>/engine/<包文件夹>/（Control 在那里找）。
# 文件夹名和 Control 的 updater.folder_name 一样：<版本>-<平台>-<后端>[-<变体>]。
SHAPES="${APP}/shape-bundle"
bundle_cuda_shape() {
    local shape="$1" asset="$2" component="${3:-}" stage="${WORK_DIR}/stage/$1" version
    mkdir -p "${SHAPES}/${shape}"
    stage_cuda_component "${component}" "${asset}" "${stage}" "strata-${shape//_/-}"
    version="$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "${stage}/engine-component.json" | head -1)"
    [ -n "${version}" ] || die "${asset} has no component version"
    mv "${stage}" "${SHAPES}/${shape}/${version}-linux-x86_64-cuda-cuda13"
}
if [ "${VARIANT}" = cuda ]; then
    bundle_cuda_shape inkling2 "${INKLING_ASSET}"
    bundle_cuda_shape ling32 "${LING32_ASSET}"
    bundle_cuda_shape q4_lite "${QWEN4_ASSET}" "${CUDA_QWEN4_COMPONENT:-}"
    bundle_cuda_shape hy4 "${HY4_ASSET}"
    bundle_cuda_shape nemochonk "${NEMOCHONK_ASSET}"
    bundle_cuda_shape dsv41 "${DSV41_ASSET}"
    bundle_cuda_shape glimmer "${GLIMMER_ASSET}"
elif [ -n "${INKLING_COMPONENT:-}" ]; then
    INKLING_COMPONENT="$(cd "${INKLING_COMPONENT}" && pwd)"
    log "Inkling-2-Mini engine (${INKLING_COMPONENT})"
    grep -q '"id": *"strata-inkling"' "${INKLING_COMPONENT}/engine-component.json" && grep -q '"gfx906"' "${INKLING_COMPONENT}/engine-component.json" \
        || die "${INKLING_COMPONENT} is not a gfx906 strata-inkling component"
    mkdir -p "${SHAPES}/inkling2"
    cp -a "${INKLING_COMPONENT}" "${SHAPES}/inkling2/$(basename "${INKLING_COMPONENT}")"
else
    log "NOTE: no INKLING_COMPONENT: this package carries no Inkling-2-Mini engine"
fi
# gfx906 版用本地编译的 Hy4-Flash 引擎，HY4_COMPONENT 指向组件目录。
if [ "${VARIANT}" = gfx906 ] && [ -n "${HY4_COMPONENT:-}" ]; then
    HY4_COMPONENT="$(cd "${HY4_COMPONENT}" && pwd)"
    log "Hy4-Flash engine (${HY4_COMPONENT})"
    grep -q '"id": *"strata-hy4"' "${HY4_COMPONENT}/engine-component.json" && grep -q '"gfx906"' "${HY4_COMPONENT}/engine-component.json" \
        || die "${HY4_COMPONENT} is not a gfx906 strata-hy4 component"
    mkdir -p "${SHAPES}/hy4"
    cp -a "${HY4_COMPONENT}" "${SHAPES}/hy4/$(basename "${HY4_COMPONENT}")"
elif [ "${VARIANT}" = gfx906 ]; then
    log "NOTE: no HY4_COMPONENT: this package carries no Hy4-Flash engine"
fi
if [ "${VARIANT}" = gfx906 ] && [ -n "${QWEN4_COMPONENT:-}" ]; then
    QWEN4_COMPONENT="$(cd "${QWEN4_COMPONENT}" && pwd)"
    log "Qwen4 GGUF engine (${QWEN4_COMPONENT})"
    QWEN4_MANIFEST="${QWEN4_COMPONENT}/engine-component.json"
    grep -q '"id": *"strata-q4-lite"' "${QWEN4_MANIFEST}" &&
        grep -q '"backend": *"hip"' "${QWEN4_MANIFEST}" &&
        grep -q '"gfx906"' "${QWEN4_MANIFEST}" ||
        die "${QWEN4_COMPONENT} is not a HIP gfx906 strata-q4-lite component"
    [ "$("${QWEN4_COMPONENT}/strata" --geometry)" = q4_lite ] || die "the Qwen4 component has the wrong geometry"
    mkdir -p "${SHAPES}/q4_lite"
    cp -a "${QWEN4_COMPONENT}" "${SHAPES}/q4_lite/$(basename "${QWEN4_COMPONENT}")"
fi
for d in "${SHAPES}"/*/*/; do
    [ -d "${d}" ] || continue
    "${PY}" -I "${REPO}/tools/packaging/package_engine.py" --verify "${d%/}" >/dev/null || die "the bundled shape engine ${d} fails its own hash check"
done

# ---- 宿主（Node）和界面 -------------------------------------------------------------
log "App Host + UI from ${HOST_REF}"
HOSTSRC="${WORK_DIR}/stage/hostsrc"
mkdir -p "${HOSTSRC}"
( cd "${REPO}" && git archive "${HOST_REF}" app/host ) | tar -x -C "${HOSTSRC}"
# 本包的补丁（packaging/fnos/patches）：对上游源码打上才构建；打不上就失败，换上游版本时要重新做补丁。
for p in "${HERE}"/patches/*.patch; do
    [ -e "${p}" ] || continue
    ( cd "${HOSTSRC}/app/host" && patch -p1 --no-backup-if-mismatch < "${p}" ) || die "patch does not apply: $(basename "${p}")"
done
( cd "${HOSTSRC}/app/host" && npm ci --no-audit --no-fund --loglevel=error && npm run build --silent )
mkdir -p "${APP}/host"
cp -r "${HOSTSRC}/app/host/server" "${HOSTSRC}/app/host/dist" "${HOSTSRC}/app/host/public" "${HOSTSRC}/app/host/package.json" "${APP}/host/"
find "${APP}/host/dist" -name '*.map' -delete   # source map 对运行没用，体积不小

# 飞牛安装时以 root 遍历应用目录并读 ACL：悬空的、绝对路径的、指到应用目录外面的符号链接会让安装失败
# （"set app dir permissions failed … acl_get_file failed"，错误码 10234）。
bad="$(find "${APP}" -xtype l; find "${APP}" -type l -lname '/*'; \
    find "${APP}" -type l | while read -r l; do case "$(readlink -m "$l")" in "${APP}"/*) ;; *) echo "$l";; esac; done)"
[ -z "${bad}" ] || die "symlinks fnOS cannot install (dangling, absolute or pointing outside the app):
${bad}"

# ---- 骨架 --------------------------------------------------------------------------
log "assembling the fnpack project"
cp -a "${HERE}/fnos/." "${PKG}/"
# cp -a 会把 app/ 里的骨架文件合并进已有的 app/，不会覆盖上面放进去的东西
mkdir -p "${PKG}/app/ui/images"
ICON_SRC="${HOSTSRC}/app/host/public/icon-512.png"
# 两个变体的图标不一样：中间那条横杠换成厂商的标志色，下方写厂商名（tools/make_icon.py），飞牛桌面上一眼能分清。
"${PY}" -I "${HERE}/tools/make_icon.py" "${ICON_SRC}" "${VARIANT}" "${PKG}/ICON.PNG" "${PKG}/ICON_256.PNG" \
    "64:${PKG}/app/ui/images/icon_64.png" "256:${PKG}/app/ui/images/icon_256.png"
chmod +x "${PKG}"/cmd/* "${PKG}"/app/bin/launch.sh "${PKG}"/app/bin/strata
# 这个包是哪个变体：launch.sh 读它决定显卡厂商、引擎后端，以及要不要链接宿主机的 NVIDIA 驱动库。
QWEN4_GGUF=0
if [ "${VARIANT}" = gfx906 ] && [ -n "${QWEN4_COMPONENT:-}" ]; then
    QWEN4_GGUF=1
fi
cat > "${PKG}/app/bin/variant.env" <<VENV
STRATA_FPK_VARIANT=${VARIANT}
STRATA_FPK_GPU_VENDOR=${GPU_VENDOR}
STRATA_FPK_ENGINE_BACKEND=${ENGINE_BACKEND}
STRATA_FPK_OTHER_APP=${OTHER_APP}
STRATA_FPK_OTHER_SHARE=${OTHER_SHARE}
STRATA_FPK_APPNAME=${APPNAME}
STRATA_FPK_SHARE=${SHARE}
STRATA_FPK_QWEN4_GGUF=${QWEN4_GGUF}
VENV

NODE_FULL="$("${APP}/node/bin/node" --version)"
APP_VERSION="$(sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p' "${APP}/host/package.json" | head -1)"
DESC="${DESC_BASE}Strata ${APP_VERSION}，引擎 ${ENGINE_VERSION}（${ENGINE_NOTE}），Node ${NODE_FULL}。"
sed_escape() { printf '%s' "$1" | sed -e 's/[&|\\]/\\&/g'; }
for f in manifest app/ui/config config/privilege config/resource wizard/install wizard/config wizard/uninstall; do
    sed -i \
        -e "s|@APPNAME@|$(sed_escape "${APPNAME}")|g" \
        -e "s|@DISPLAY_NAME@|$(sed_escape "${DISPLAY_NAME}")|g" \
        -e "s|@SHARE@|$(sed_escape "${SHARE}")|g" \
        -e "s|@PORT@|$(sed_escape "${DEFAULT_PORT}")|g" \
        -e "s|@DESC@|$(sed_escape "${DESC}")|g" \
        -e "s|@OTHER_SHARE@|$(sed_escape "${OTHER_SHARE}")|g" \
        -e "s|@OTHER_DISPLAY@|$(sed_escape "${OTHER_DISPLAY}")|g" \
        "${PKG}/${f}"
done
# fnos/manifest 里是上游版本；构建加上本地小版本，每次重建都是一次升级。
BASE_VERSION="$(sed -n 's/^version *= *//p' "${PKG}/manifest")"
[ "${BASE_VERSION}" = "${APP_VERSION}" ] || log "NOTE: manifest base version ${BASE_VERSION} differs from the host's ${APP_VERSION}"
# 写成 <上游版本>-<小版本>（飞牛自己的写法，如 2.0.0-14）。飞牛应用中心按 "." 切开、每段转整数、转不了算 0，
# 最后一段里的 "-" 再切一次；以前的 0.2.29-cob.1 会被读成 0.2.0.1，比 0.2.28-cob.2（0.2.0.2）还旧，装不上。
VERSION="${BASE_VERSION}-${BUILD_NUMBER:-1}"
sed -i "s/^version .*/version               = ${VERSION}/" "${PKG}/manifest"
if grep -rq "@[A-Z_]*@" "${PKG}/manifest" "${PKG}/app/ui" "${PKG}/config" "${PKG}/wizard"; then
    die "unreplaced placeholder left in the package"
fi

# ---- fnpack ---------------------------------------------------------------------------
# fnpack 校验骨架并生成外层 FPK 文件，但其 app.tgz 会重复写入硬链接的内容。
# 让 fnpack 处理元数据，再以 tar 写入完整的应用和 fnpack 放在 app.tgz 内的 config/。
log "fnpack metadata"
FNPACK_STAGE="${WORK_DIR}/stage/fnpack"
mkdir -p "${FNPACK_STAGE}/app"
cp -a "${PKG}"/{cmd,config,wizard,manifest,ICON.PNG,ICON_256.PNG} "${FNPACK_STAGE}/"
cp -a "${APP}/ui" "${FNPACK_STAGE}/app/"
(cd "${FNPACK_STAGE}" && "${FNPACK}" build)
FPK="${FNPACK_STAGE}/${APPNAME}.fpk"
[ -s "${FPK}" ] || die "fnpack did not create ${APPNAME}.fpk"
OUT="${DIST_DIR}/${APPNAME}_${VERSION}_amd64.fpk"

FPK_ROOT="${WORK_DIR}/stage/fpk-root"
mkdir -p "${FPK_ROOT}"
tar -xzf "${FPK}" -C "${FPK_ROOT}"
"${PY}" -I "${HERE}/tools/dedupe-libs.py" "${APP}"
log "packing app.tgz with hard links"
entries=("${APP}"/*)
tar -czf "${FPK_ROOT}/app.tgz" -C "${APP}" "${entries[@]##*/}" -C "${PKG}" config
checksum="$(md5sum "${FPK_ROOT}/app.tgz")"
sed -i "s/^checksum *=.*/checksum              = ${checksum%% *}/" "${FPK_ROOT}/manifest"
grep -q "^checksum *= *${checksum%% *}$" "${FPK_ROOT}/manifest" || die "fnpack manifest has no checksum field"
# fnpack 省略包根目录里的防火墙服务文件（config/resource 的 port-config），在这里加回。
cat > "${FPK_ROOT}/${APPNAME}.sc" <<SC
[${APPNAME}]
title="${DISPLAY_NAME}"
desc="${DISPLAY_NAME} web port"
port_forward="no"
dst.ports="${DEFAULT_PORT}/tcp"
SC
(cd "${FPK_ROOT}" && tar -czf "${OUT}" $(ls -A))   # 成员名和 fnpack 的一致
rm -rf "${FPK_ROOT}" "${FNPACK_STAGE}"
log "done: ${OUT} ($(stat -c %s "${OUT}" | numfmt --to=iec))"
