#!/bin/bash
# 不需要 GPU / 飞牛：launch.sh 选模型目录（本应用的 / 授权目录里另一个 Strata 的共享文件夹）。
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"; trap 'chmod -R u+w "${T}" 2>/dev/null; rm -rf "${T}"' EXIT
mkdir -p "$T/app/bin" "$T/var" "$T/vol1/@appshare/Strata-gfx906/models" "$T/vol1/@appshare/Strata/models" "$T/other" "$T/vol1/1000/Model"
chmod 555 "$T/other"
cp "${HERE}/../fnos/app/bin/launch.sh" "$T/app/bin/"
printf 'STRATA_FPK_VARIANT=cuda\nSTRATA_FPK_GPU_VENDOR=amd\nSTRATA_FPK_ENGINE_BACKEND=cuda\nSTRATA_FPK_OTHER_APP=strata-gfx906\nSTRATA_FPK_OTHER_SHARE=Strata-gfx906\n' > "$T/app/bin/variant.env"
printf 'STRATA_FPK_PORT=47831\nSTRATA_FPK_MODELS=shared\n' > "$T/var/settings.env"
run() { TRIM_APPDEST="$T/app" TRIM_PKGVAR="$T/var" TRIM_DATA_SHARE_PATHS="$T/vol1/@appshare/Strata" TRIM_DATA_ACCESSIBLE_PATHS="$1" \
        bash "$T/app/bin/launch.sh" exec sh -c 'echo "$STRATA_MODELS_DIR"' 2>/dev/null | tail -1; }
OWN="$T/vol1/@appshare/Strata/models"; OTHER="$T/vol1/@appshare/Strata-gfx906/models"; fails=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1 (got $2)"; fails=$((fails+1)); fi; }
check "authorized user folder -> its Strata subfolder"    "$(run "$T/vol1/1000/Model")" "$T/vol1/1000/Model/Strata"
check "unwritable first, usable second -> the second"     "$(run "$T/other:$T/vol1/1000/Model/")" "$T/vol1/1000/Model/Strata"
check "authorized other Strata share -> its models"       "$(run "$T/vol1/@appshare/Strata-gfx906")" "$OTHER"
check "the other share's models dir itself -> it"         "$(run "$T/vol1/@appshare/Strata-gfx906/models/")" "$OTHER"
check "nothing authorized -> own"                         "$(run "")" "$OWN"
check "only an unwritable folder -> own"                  "$(run "$T/other")" "$OWN"
sed -i 's/STRATA_FPK_MODELS=shared/STRATA_FPK_MODELS=other/' "$T/var/settings.env"
check "old setting value 'other' works the same"          "$(run "$T/vol1/1000/Model")" "$T/vol1/1000/Model/Strata"
sed -i 's/STRATA_FPK_MODELS=other/STRATA_FPK_MODELS=own/' "$T/var/settings.env"
check "own selected -> own even when authorized"          "$(run "$T/vol1/1000/Model")" "$OWN"
# gfx906 版：另一个应用的共享文件夹也叫 Strata，不能和用户自己的 Model/Strata 混淆
sed -i 's/STRATA_FPK_MODELS=own/STRATA_FPK_MODELS=shared/' "$T/var/settings.env"
printf 'STRATA_FPK_VARIANT=gfx906\nSTRATA_FPK_GPU_VENDOR=amd\nSTRATA_FPK_ENGINE_BACKEND=hip\nSTRATA_FPK_OTHER_APP=strata\nSTRATA_FPK_OTHER_SHARE=Strata\n' > "$T/app/bin/variant.env"
run906() { TRIM_APPDEST="$T/app" TRIM_PKGVAR="$T/var" TRIM_DATA_SHARE_PATHS="$T/vol1/@appshare/Strata-gfx906" TRIM_DATA_ACCESSIBLE_PATHS="$1" \
        bash "$T/app/bin/launch.sh" exec sh -c 'echo "$STRATA_MODELS_DIR"' 2>/dev/null | tail -1; }
mkdir -p "$T/vol1/1000/Model/Strata"
check "gfx906: the library folder Model/Strata itself -> it"       "$(run906 "$T/vol1/1000/Model/Strata")" "$T/vol1/1000/Model/Strata"
check "gfx906: Model/Strata and Model both authorized -> Model/Strata" "$(run906 "$T/vol1/1000/Model/Strata:$T/vol1/1000/Model")" "$T/vol1/1000/Model/Strata"
check "gfx906: no stray Model/Strata/models made"                   "$([ -e "$T/vol1/1000/Model/Strata/models" ] && echo made || echo none)" none
check "gfx906: the CUDA app's share -> its models"                  "$(run906 "$T/vol1/@appshare/Strata")" "$T/vol1/@appshare/Strata/models"

echo; [ "$fails" = 0 ] && echo "all passed" || echo "$fails failed"; exit "$fails"
