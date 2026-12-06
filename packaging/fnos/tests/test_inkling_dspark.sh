#!/bin/bash
# 不需要 GPU：把 patches/control/0007 打到缓存里的 Control 包上，检查 Inkling 的草稿参数。
# gfx906（STRATA_INK_DRAFTER=dspark）：默认（auto）和 on 都是 --draft dspark，off 仍是 --draft off；没设这个变量时和上游一样（没有 DFlash 2 文件就 --draft off）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
TGZ="$(ls "${HERE}"/../build/cache/strata-control-*-linux-x86_64.tar.gz 2>/dev/null | sort -V | tail -1)"
[ -n "${TGZ}" ] || { echo "SKIP no Control package in build/cache"; exit 0; }
T="$(mktemp -d)"; trap 'rm -rf "${T}"' EXIT
tar -xzf "${TGZ}" -C "${T}" serve strata_control
patch -s -d "${T}" -p1 < "${HERE}/../patches/control/0007-gfx906-inkling-dspark.patch" || { echo "FAIL the patch does not apply"; exit 1; }
fails=0
check() {  # check NAME ENV DRAFTING EXPECTED
    got="$(cd "${T}" && env -u STRATA_INK_DRAFTER $2 python3 -I -c "
import sys; sys.path.insert(0, '.')
from serve import inkling_kind as k
cfg = {'backend': 'hip', 'args': ['--native', '/nonexistent/Inkling-2-Mini-SQ-15.strata']}
d = '$3'
if d: cfg['drafting'] = False if d == 'false' else d
print(' '.join(k.drafter_args(cfg)))" 2>&1 | tail -1)"
    if [ "${got}" = "$4" ]; then echo "ok   $1"; else echo "FAIL $1: got '${got}', want '$4'"; fails=$((fails+1)); fi
}
check "gfx906 auto: DSpark"        STRATA_INK_DRAFTER=dspark auto  "--draft dspark"
check "gfx906 nothing set: DSpark" STRATA_INK_DRAFTER=dspark ""    "--draft dspark"
check "gfx906 on: DSpark"          STRATA_INK_DRAFTER=dspark on    "--draft dspark"
check "gfx906 off: off"            STRATA_INK_DRAFTER=dspark off   "--draft off"
check "gfx906 false: off"          STRATA_INK_DRAFTER=dspark false "--draft off"
check "no variable, no DFlash 2 file: off (upstream)" "" auto "--draft off"
L="${HERE}/../fnos/app/bin/launch.sh"
grep -q 'STRATA_FPK_VARIANT}" = gfx906 ]; then export STRATA_INK_DRAFTER=' "${L}" && echo "ok   launch.sh sets it for gfx906" || { echo "FAIL launch.sh does not set STRATA_INK_DRAFTER"; fails=$((fails+1)); }
[ "${fails}" = 0 ] && echo "all passed" || { echo "${fails} failed"; exit 1; }
