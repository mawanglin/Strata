#!/bin/bash
# 不需要 GPU / 飞牛：检查 patches/0004-engine-port-base.patch（两个 Strata 的引擎端口各用一段；设置里填了模型服务端口时以它为准）。
# （DFlash2 按 HF_ENDPOINT 换下载源上游新版本已经自己做了（#5083），本包不再打补丁，也不在这里测。）
# 用法： packaging/fnos/tests/test_port_base.sh   （需要 git、patch、node 24；在本仓库里运行）
set -eu
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "${HERE}/../../.." && pwd)"
TAG="${UPSTREAM_TAG:-v0.2.22}"
T="$(mktemp -d)"; trap 'rm -rf "${T}"' EXIT
git -C "${REPO}" archive "${TAG}" app/host/server | tar -x -C "${T}"
for p in "${HERE}"/../patches/*.patch; do (cd "${T}/app/host" && patch -p1 -s < "${p}"); done
fails=0
ok() { if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

# freePort 从 native-control.mjs 里原样取出来跑（它在 createNativeControl 的闭包里）。
cat > "${T}/port.mjs" <<JS
import {readFileSync} from 'node:fs';
import {createServer} from 'node:net';
const src=readFileSync('${T}/app/host/server/native-control.mjs','utf8');
const m=src.match(/ const ENGINE_PORT_BASE=[^\n]*\n async function freePort\(requested\)\{[\s\S]*?\n \}\n/);
if(!m){console.log('no freePort');process.exit(2);}
const instances=new Map(),configured=process.env.T_CONFIGURED?Number(process.env.T_CONFIGURED):null;
const modelPort=()=>({port:configured});
const freePort=new Function('createServer','instances','modelPort','return (async()=>{'+m[0]+' return freePort;})()');
console.log(await (await freePort(createServer,instances,modelPort))(undefined));
const d=src.match(/defaultPort:Number\(process\.env\.STRATA_FPK_ENGINE_PORT_BASE\)\|\|18500/);
if(!d){console.log('no defaultPort');process.exit(3);}
JS
p=$(node "${T}/port.mjs"); ok "unset: the first engine port is 18500 (upstream) [${p}]" $([ "${p}" = 18500 ] && echo 0 || echo 1)
p=$(STRATA_FPK_ENGINE_PORT_BASE=18600 node "${T}/port.mjs"); ok "STRATA_FPK_ENGINE_PORT_BASE=18600: 18600 [${p}]" $([ "${p}" = 18600 ] && echo 0 || echo 1)
p=$(STRATA_FPK_ENGINE_PORT_BASE=18600 T_CONFIGURED=18700 node "${T}/port.mjs"); ok "a model server port set in Settings wins: 18700 [${p}]" $([ "${p}" = 18700 ] && echo 0 || echo 1)
for v in cuda gfx906; do
    want=18500; [ "${v}" = gfx906 ] && want=18600
    got=$(STRATA_FPK_VARIANT=${v} bash -c "$(grep -m1 'STRATA_FPK_ENGINE_PORT_BASE=18600' "${HERE}/../fnos/app/bin/launch.sh"); echo \${STRATA_FPK_ENGINE_PORT_BASE}")
    ok "launch.sh, ${v}: ${want} [${got}]" $([ "${got}" = "${want}" ] && echo 0 || echo 1)
done

[ "${fails}" = 0 ] && echo "all passed" || { echo "${fails} failed"; exit 1; }
