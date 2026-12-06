#!/bin/bash
# 不需要 GPU / 飞牛：检查 launch.sh 里和引擎组件有关的两段：
#  ① 升级 fpk 时包里的引擎组件和已装的同名组件清单不同：删掉已装的那份（宿主再按新包装）；相同、别的版本、终端命令（exec）都不动
#  ② 0.2.13 的包留下的东西：悬空的 llama.cpp 链接、本包放的 DeepSeek 引擎（engine-dsv41/）删掉；别的不动
#  ③ 随包带的模型形状引擎（shape-bundle/inkling2/<包>/）装到 components/shapes/inkling2/engine/<包>/，装好后删掉随包的那份；已装的同一份不重装
# 用法： packaging/fnos/tests/test_launch_engine.sh
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
L="${HERE}/../fnos/app/bin/launch.sh"
T="$(mktemp -d)"; trap 'rm -rf "${T}"' EXIT
fails=0
ok() { if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }
UPG="$(sed -n '/^if \[ "\${1:-}" != exec \] && \[ -d "\${STRATA_ENGINE_BUNDLE_DIR}" \]/,/^fi$/p' "${L}")"
OLD="$(awk '/^L="\$\{STRATA_INSTALL_DIR\}\/third_party\/llama.cpp"/{f=1} f{print} f&&/^fi$/{exit}' "${L}")"
[ -n "${UPG}" ] && [ -n "${OLD}" ] || { echo "FAIL the launch.sh blocks were not found"; exit 1; }

setup() {
    rm -rf "${T}/b" "${T}/c"; mkdir -p "${T}/b/0.1.59-x-hip-gfx906" "${T}/c/engine/0.1.59-x-hip-gfx906" "${T}/c/engine/0.1.58-x-hip-gfx906"
    echo new > "${T}/b/0.1.59-x-hip-gfx906/engine-component.json"
    echo "$1" > "${T}/c/engine/0.1.59-x-hip-gfx906/engine-component.json"
    echo old > "${T}/c/engine/0.1.58-x-hip-gfx906/engine-component.json"
}
run_upg() { STRATA_ENGINE_BUNDLE_DIR="${T}/b" STRATA_COMPONENTS_DIR="${T}/c" bash -c "log(){ :; }; set -- $1; ${UPG}"; }

setup old-build; run_upg ""
ok "different manifest: the installed copy is removed" $([ ! -e "${T}/c/engine/0.1.59-x-hip-gfx906" ] && echo 0 || echo 1)
ok "another version is kept" $([ -e "${T}/c/engine/0.1.58-x-hip-gfx906" ] && echo 0 || echo 1)
setup new; run_upg ""
ok "same manifest: kept" $([ -e "${T}/c/engine/0.1.59-x-hip-gfx906" ] && echo 0 || echo 1)
setup old-build; run_upg "exec"
ok "terminal command (exec): nothing removed" $([ -e "${T}/c/engine/0.1.59-x-hip-gfx906" ] && echo 0 || echo 1)

old() { STRATA_INSTALL_DIR="${T}/i" bash -c "log(){ :; }; ${OLD}"; }
rm -rf "${T}/i"; mkdir -p "${T}/i/third_party" "${T}/i/engine-dsv41/0.1.59" "${T}/i/keep"
ln -s "${T}/gone/seed/third_party/llama.cpp" "${T}/i/third_party/llama.cpp"; old
ok "old llama.cpp link (dangling): removed" $([ ! -L "${T}/i/third_party/llama.cpp" ] && echo 0 || echo 1)
ok "old DeepSeek engine folder: removed" $([ ! -e "${T}/i/engine-dsv41" ] && echo 0 || echo 1)
ok "other folders: kept" $([ -d "${T}/i/keep" ] && echo 0 || echo 1)
mkdir -p "${T}/real"; ln -s "${T}/real" "${T}/i/third_party/llama.cpp"; old
ok "a llama.cpp link that still points somewhere: kept" $([ -L "${T}/i/third_party/llama.cpp" ] && echo 0 || echo 1)

SHP="$(awk '/^if \[ "\$\{1:-\}" != exec \] && \[ -d "\$\{APPDEST\}\/shape-bundle" \]; then/{f=1} f{print} f&&/^fi$/{exit}' "${L}")"
[ -n "${SHP}" ] || { echo "FAIL the shape-bundle block was not found"; exit 1; }
DED="$(awk '/^dedupe_installed_shape\(\) \{/{f=1} f{print} f&&/^\}$/{exit}' "${L}")"
[ -n "${DED}" ] || { echo "FAIL the dedupe_installed_shape function was not found"; exit 1; }
# 假的 Control Python：记下要去重的文件夹，代替 dedupe-engine.py
fake_python() { mkdir -p "${T}/app/control/python/bin"; printf '#!/bin/sh\necho "$2" >> "%s/dedupe.log"\n' "${T}" > "${T}/app/control/python/bin/python3"; chmod +x "${T}/app/control/python/bin/python3"; }
shp() { APPDEST="${T}/app" STRATA_COMPONENTS_DIR="${T}/c" STRATA_FPK_DEDUPE_ENGINE=/x bash -c "log(){ :; }; ${DED}
set -- $1; ${SHP}"; }
P=0.1.69-linux-x86_64-hip-gfx906
rm -rf "${T}/app" "${T}/c" "${T}/dedupe.log"; mkdir -p "${T}/app/shape-bundle/inkling2/${P}"; fake_python; echo m1 > "${T}/app/shape-bundle/inkling2/${P}/engine-component.json"; echo x > "${T}/app/shape-bundle/inkling2/${P}/strata-inkling"
shp ""
ok "shape engine installed in components/shapes/inkling2/engine" $([ -f "${T}/c/shapes/inkling2/engine/${P}/strata-inkling" ] && echo 0 || echo 1)
ok "the installed shape engine is deduplicated once" $([ -f "${T}/c/shapes/inkling2/engine/${P}/.fpk-libs-deduped" ] && [ "$(wc -l < "${T}/dedupe.log")" = 1 ] && echo 0 || echo 1)
ok "the bundled copy is removed after install" $([ ! -e "${T}/app/shape-bundle/inkling2/${P}" ] && echo 0 || echo 1)
mkdir -p "${T}/app/shape-bundle/inkling2/${P}"; echo m2 > "${T}/app/shape-bundle/inkling2/${P}/engine-component.json"; echo y > "${T}/app/shape-bundle/inkling2/${P}/strata-inkling"
shp "exec"
ok "terminal command (exec): nothing installed" $([ "$(cat "${T}/c/shapes/inkling2/engine/${P}/strata-inkling")" = x ] && echo 0 || echo 1)
shp ""
ok "a different bundled manifest replaces the installed copy" $([ "$(cat "${T}/c/shapes/inkling2/engine/${P}/strata-inkling")" = y ] && echo 0 || echo 1)

[ "${fails}" = 0 ] && echo "all passed" || { echo "${fails} failed"; exit 1; }
