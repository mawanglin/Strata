#!/bin/bash
# 不需要 GPU / 飞牛：cmd/common 的 apply_wizard_settings —— 安装向导写入设置；设置向导里“保持不变 / 留空”的项沿用当前值
# （曾经在设置里加授权目录时，把已开启的 API Key 删掉了）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "${T}"' EXIT
mkdir -p "$T/app/bin" "$T/app/node/bin" "$T/var"
cp "${HERE}/../fnos/app/bin/set-password.mjs" "$T/app/bin/"
ln -s "$(command -v node)" "$T/app/node/bin/node"
fails=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails+1)); fi; }
run() {   # run apply_wizard_settings with the wizard_* variables given as arguments; prints nothing, returns its status
    ( export TRIM_APPDEST="$T/app" TRIM_PKGVAR="$T/var"; for kv in "$@"; do export "$kv"; done
      . "${HERE}/../fnos/cmd/common"; apply_wizard_settings ) >/dev/null 2>&1
}
S="$T/var/settings.env"; K="$T/var/home/.api-key.json"
get() { sed -n "s/^$1=//p" "$S" | tr -d "'"; }

run wizard_port=47831 wizard_username=admin wizard_password=secret-123 wizard_source=custom wizard_endpoint=https://mirror.example/hf \
    wizard_models=shared wizard_https=on
check "install: settings written"                 '[ "$(get STRATA_FPK_PORT)" = 47831 ] && [ "$(get STRATA_FPK_MODELS)" = shared ] && [ "$(get STRATA_FPK_HTTPS)" = on ] && [ "$(get STRATA_FPK_HF_ENDPOINT)" = https://mirror.example/hf ]'
before="$(cat "$S")"
run wizard_port= wizard_username= wizard_source=keep wizard_models=keep wizard_https=keep
check "settings, everything kept: nothing changes" '[ "$(cat "$S")" = "${before}" ]'
run wizard_port=48000 wizard_source=keep wizard_models=keep wizard_https=keep
check "only the port changed"                     '[ "$(get STRATA_FPK_PORT)" = 48000 ] && [ "$(get STRATA_FPK_MODELS)" = shared ] && [ "$(get STRATA_FPK_HF_ENDPOINT)" = https://mirror.example/hf ]'
run wizard_source=modelscope
check "source changed, the rest kept"             '[ "$(get STRATA_FPK_SOURCE)" = modelscope ] && [ -z "$(get STRATA_FPK_HF_ENDPOINT)" ] && [ "$(get STRATA_FPK_PORT)" = 48000 ]'
before="$(cat "$S")"
check "old wizard API fields are ignored (no error, nothing changes)" 'run wizard_api=true wizard_api_key=sk-other_0123456789abcdef && [ "$(cat "$S")" = "${before}" ] && [ ! -e "$K" ]'
check "username change without a password: refused" '! run wizard_username=root'
run wizard_username=root wizard_password=another-123
check "username change with a password: ok"       '[ "$(get STRATA_FPK_USER)" = root ] && grep -q "\"user\": \"root\"" "$T/var/home/.auth.json"'
check "a bad port is refused"                     '! run wizard_port=80'
# 在飞牛网页里重装 / 升级（同一个应用再装一次）：飞牛走安装向导和 install_callback，不是 upgrade_callback；
# 安装向导的“模型存放位置”“HTTPS”默认“保持上次的设置”，不再把它们改回默认值（2026-11-27 两次升级都把授权目录改回了本应用的共享文件夹）
run wizard_models=shared wizard_https=on
run wizard_port=48000 wizard_username=root wizard_password=reinstall-1 wizard_source=hf-mirror wizard_models=keep wizard_https=keep
check "reinstall from the fnOS page: model folder and HTTPS kept" '[ "$(get STRATA_FPK_MODELS)" = shared ] && [ "$(get STRATA_FPK_HTTPS)" = on ]'
rm -f "$S" "$T/var/home/.auth.json"
run wizard_port=47831 wizard_username=admin wizard_password=first-123 wizard_source=hf-mirror wizard_models=keep wizard_https=keep
check "first install with keep: the defaults (own, off)"         '[ "$(get STRATA_FPK_MODELS)" = own ] && [ "$(get STRATA_FPK_HTTPS)" = off ]'
# 飞牛“更新安装”：不显示向导，把第一次安装的答案（这里是 own / off / 旧密码）原样再交给 install_callback：现有设置和密码都不动
run wizard_models=shared wizard_https=on wizard_password=changed-later
before="$(cat "$S")"; before_auth="$(cat "$T/var/home/.auth.json")"
inst() { ( export TRIM_APPDEST="$T/app" TRIM_PKGVAR="$T/var"; for kv in "$@"; do export "$kv"; done
      . "${HERE}/../fnos/cmd/common"; apply_install_settings ) >/dev/null 2>&1; }
inst wizard_port=47831 wizard_username=admin wizard_password=first-123 wizard_source=hf-mirror wizard_models=own wizard_https=off
check "update install (replayed first answers): settings unchanged" '[ "$(cat "$S")" = "${before}" ]'
check "update install: the password changed later is kept"         '[ "$(cat "$T/var/home/.auth.json")" = "${before_auth}" ]'
rm -f "$S" "$T/var/home/.auth.json"
inst wizard_port=47831 wizard_username=admin wizard_password=first-123 wizard_source=hf-mirror wizard_models=shared wizard_https=on
check "first install through install_callback: the wizard is applied" '[ "$(get STRATA_FPK_MODELS)" = shared ] && [ "$(get STRATA_FPK_HTTPS)" = on ] && [ -s "$T/var/home/.auth.json" ]'
grep -q "^apply_install_settings$" "${HERE}/../fnos/cmd/install_callback"; ic=$?
check "install_callback uses apply_install_settings"               '[ "${ic}" = 0 ]'
keepdef="$(python3 - "${HERE}/../fnos/wizard/install" <<'PY'
import json, sys
def walk(x):
    if isinstance(x, dict):
        if x.get("field") in ("wizard_models", "wizard_https"): yield x
        for v in x.values(): yield from walk(v)
    elif isinstance(x, list):
        for v in x: yield from walk(v)
f = list(walk(json.load(open(sys.argv[1]))))
print("yes" if len(f) == 2 and all(x["initValue"] == "keep" and any(o["value"] == "keep" for o in x["options"]) for x in f) else "no")
PY
)"
check "install wizard: model folder and HTTPS default to keep"   '[ "${keepdef}" = yes ]'

echo; [ "$fails" = 0 ] && echo "all passed" || echo "$fails failed"; exit "$fails"
