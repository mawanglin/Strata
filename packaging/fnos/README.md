# Strata for fnOS（原生 fpk，无需 Docker）

在飞牛 fnOS 上原生运行的 [Strata](https://github.com/Niko1221/Strata)：本地大模型推理引擎 + 完整的网页界面（聊天、模型管理、监控）。本目录是 fork 里的打包工程，作者 Cob。

两个变体，可以装在同一台 NAS 上：

| 变体 | 应用名 | 显卡 | 默认端口 | 共享文件夹 | 引擎来源 |
|---|---|---|---|---|---|
| CUDA | `strata` | NVIDIA RTX 20 / 30 / 40 / 50 | 47831 | `Strata` | CUDA 13，见下文的构建步骤 |
| gfx906 | `strata-gfx906` | AMD Instinct MI50 / MI60、Radeon VII | 47832 | `Strata-gfx906` | 自己编译（上游没有现成包），见 [gfx906 变体](#gfx906-变体amd-mi50--mi60--radeon-vii) |

下面先讲 CUDA 版；两者共用同一套脚本、界面、认证代理和向导，只有引擎和显卡相关的部分不同。

两个应用的**图标不一样**（`tools/make_icon.py`，构建时生成）：Strata 图标中间那条横杠换成厂商的标志色，下方写厂商名，NVIDIA 版是绿色 “NVIDIA”，gfx906 版是红色 “AMD”，飞牛桌面上一眼能分清。

## 包里有什么、没有什么

| | 来源 | 在不在包里 |
|---|---|---|
| 网页界面和宿主（Node 服务） | 上游 `v0.2.34`（`eb6613fa6`）的 `app/host`，构建时用 `npm ci && vite build` 重新构建 | 在 |
| Node 24.12.0 | nodejs.org 官方包（核对 SHA-256） | 在 |
| Python 3.12 + 全部依赖（numpy、jinja2、Pillow …）+ 模型处理工具（自带 `strata-gguf-py`） | 上游 Terminal 包 `strata-control-0.1.84`（核对 SHA-256） | 在 |
| 推理引擎 + GPU 运行库 + 图片读取器 | CUDA 版用上游 `v0.2.34` CUDA 13 组件（`0.1.84`），也可用最新源码自己编。gfx906 版默认用上游 `v0.2.34`（`eb6613fa6` / `0.1.84`）源码自己编 | 在 |
| DeepSeek V4.1 | **不再支持**：上游从 0.2.14 起去掉了它（`docs/DEEPSEEK41.md`：0.2.13 是最后一个能跑它的版本）。0.2.13-cob.* 的包能跑，见下面的历史记录 | 不在 |
| 模型专用引擎 | CUDA 版用上游发布的官方组件：Qwen4 `0.1.84`（`v0.2.34`），Ling-3.2-Air、Inkling-2-Mini 和 Tencent Hy4-Flash `0.1.83`（`v0.2.33`，均为各自已发布的最新版）。gfx906 版的 Inkling-2-Mini、Hy4-Flash 和 Qwen4 GGUF 引擎和主引擎一起，用同提交源码加本包的补丁编译 | 在 |
| 网页端口的认证反向代理 | `app/bin/proxy.mjs`（Node 标准库，无第三方依赖） | 在 |
| **NVIDIA 驱动的内核模块** | 飞牛应用中心的 `Nvidia-Driver-580` | **不在**：内核模块不可能放进应用包 |
| **`libcuda.so.1`、`libnvidia-ml.so.1`** | 同上 | **不在**：它们必须和内核模块**同一个版本**，打进包里一旦驱动升级就会对不上。运行时只把这几个库做成符号链接放进应用自己的一个目录（`var/hostlibs`），再加进 `LD_LIBRARY_PATH`，不会把宿主机别的库带进来 |

不往系统里装任何东西：不装 Docker 容器、不装 apt 包、不改系统目录；应用不用沙箱，直接以应用用户 `strata` 运行，设备文件 `/dev/nvidia*` 本来就对所有用户开放。

## 要求

- 飞牛 fnOS（x86_64，glibc ≥ 2.34；飞牛基于 Debian 12，是 2.36），已安装并启用应用中心里的 **NVIDIA 驱动**，驱动版本 ≥ **580.65**（引擎要求）。
- NVIDIA RTX 20 / 30 / 40 / 50 系列（引擎带 sm_75 / 86 / 89 / 120 的机器码）。
- CPU 支持 AVX2（引擎按可移植方式编译，要求 AVX2）。
- 内存和显存按模型来，见上游的 [模型选择指南](../../docs/MODELS.md)。
- AMD MI50 / MI60 / Radeon VII 用 gfx906 变体；其他 AMD 显卡两个包都不支持。

## 访问方式

点飞牛桌面上的 Strata 图标，或访问 `http://NAS-IP:端口`（默认 **47831**）。**Strata 自己没有登录功能**，所以网页端口前面放了一个带 Basic Auth 的反向代理，安装向导里必须设置用户名和密码（密码以 scrypt 哈希保存，明文不落盘）。

### 给 Claude Code、Codex 等程序用（API Key）

**只有一个 Key，就是 Strata 自己的**：打开 Strata 网页 → 左侧 **“API 服务”** → **“API 密钥”** → **“创建 API 密钥”**（可以“再生成一个”）→ **“使用此密钥”**。本地共享、Cloudflare 隧道、`strata connect` 用的也是它。设好后程序可以不登录网页、直接用 Key 调用 `/v1` 接口：

| 协议 | 地址 | Key 放在 |
|---|---|---|
| OpenAI 兼容 | `http://NAS-IP:端口/v1` | `Authorization: Bearer <Key>` |
| Anthropic 兼容（Claude Code） | `http://NAS-IP:端口` | `x-api-key: <Key>`（或 Bearer） |

```bash
# Claude Code
ANTHROPIC_BASE_URL=http://NAS-IP:47831 ANTHROPIC_API_KEY=<Key> ANTHROPIC_MODEL=<模型 id，见 /v1/models> claude
```

- Key 只对 `/v1/...` 有效；带 Key 访问网页和 `/api` 会被拒（401），网页仍然只能用户名密码登录。错 Key 返回 401 的 JSON 错误（不会弹浏览器登录框）。
- 认证由本包的代理做：它拿 Strata 的 Key（`home/strata/data/state.json` 的 `serving.apiKey`）来校验，通过后用同一个 Key 转发给宿主；**Strata 里没设 Key 时，带 Key 的请求一律拒绝**（401，提示去 Strata 里创建），`/v1` 不会因为没设 Key 而敞开。在 Strata 里换 Key 不用重启，旧 Key 立刻失效。
- 为什么不在飞牛设置里另设一个：早期版本那样做过，结果有两个设置的地方——飞牛设置页显示默认值、一保存就把 Key 删了；两边各设一个时还会对不上。统一成 Strata 自己的 Key 后这两类问题都没有了。从旧版本升级时，飞牛设置里那个 Key（只存了哈希，取不回原文）不再使用，启动时删除并在日志里说明：**在 Strata 里创建一个 Key，把程序里的 Key 换成它**。
- Claude Code 不认识 Strata 的模型名，会提示 “assumes a context window of 1m tokens”，实际窗口是模型加载时的上下文（如 128K），长会话前按它提示的文档设一下窗口。
- 明文 HTTP，同样只在可信局域网里用。

为什么不走飞牛网关（`/app/strata/`）：这个界面的前端在代码里到处用绝对路径（`/api/…`、`/icons/…`、`/fonts/…`），放到网关的子路径下需要改写大量响应，很脆；直连端口加认证简单可靠。代价是 FN Connect 不能直接用，以及这是**明文 HTTP**，请只在可信的局域网里用，需要外网访问时放在你自己的 VPN / 反向代理（带 HTTPS）后面。

## 模型下载源

Strata 首次使用要下载几十 GB 的模型。向导里可选：

| 选项 | 效果 |
|---|---|
| Hugging Face 镜像站 hf-mirror.com（默认） | 设置 `HF_ENDPOINT=https://hf-mirror.com`；文件与官方一致，上游固定版本的 SHA-256 校验仍然生效 |
| ModelScope（魔搭） | 设置 `STRATA_SOURCE=modelscope`；注意它提供的是仓库的**当前**文件，不是 Strata 固定的版本（上游文档的说明） |
| Hugging Face 官方站 | 不设置 |
| 自定义镜像站 | `HF_ENDPOINT=<你填的地址>` |

之后可以在飞牛应用设置里改，保存后应用自动重启。

## 模型目录：授权目录，两个应用共用

模型可以放在本应用的共享文件夹（默认），也可以放在**授权给本应用的文件夹**里：

1. 在飞牛应用中心里本应用的“设置 → 授权目录”添加一个文件夹（比如自己的 `Model`），设置里“模型目录”选“授权目录里的文件夹”，重启应用。
2. 模型放进它下面的 **`Strata` 子文件夹**（`/vol1/1000/Model/Strata`），不和你放在 `Model` 里的别的东西混在一起。
3. **NVIDIA 版和 gfx906 版授权同一个文件夹，就共用一个模型库**：一边下载过的模型，另一边“下载”时只校验、不重复下载（两边都能跑的是 Qwen3.8-Flash-Next 系列）。
4. 也可以直接授权模型库本身（名字叫 `Strata` 的文件夹，如 `/vol1/1000/Model/Strata`），这时直接用它。0.2.22-cob.2 起才对：之前 gfx906 版会把它当成 CUDA 版的共享文件夹（也叫 `Strata`），去用它下面的 `models/`，读不到模型（2026-11-27 碰到）。
5. 设置里的“模型目录”要选“授权目录里的文件夹”。只加授权目录、模型目录还是“本应用的共享文件夹”时，应用仍用自己的共享文件夹。

为什么要授权：飞牛的共享文件夹由它自己的 **Trim-ACL**（`/usr/trim/bin/trimacl`）管，每个应用只能访问自己的共享文件夹和被授权的文件夹；应用（包括 `cmd/` 生命周期脚本）以应用用户运行，改不了别的目录的权限（试过 POSIX ACL：写得进去但不起作用，已撤销）。“授权目录”就是飞牛给文件夹加上应用用户的 Trim-ACL（实测 `Model` 上多了 uid 899、900 两条允许规则，继承到子目录和文件）。

实测（2026-11-15）：两个应用都授权 `/vol1/1000/Model`，日志显示 `models: in an authorized folder ...: /vol1/1000/Model/Strata`；CUDA 版“安装”只在 gfx906 版下载过的 Coder IQ1_M：**36 秒，没有下载**，在 RTX 3060 上 128K 上下文加载、推理正确（约 32 tok/s）。已经装过的模型不会搬家（gfx906 版的 Coder 仍用它原来那份），只有新装的进共享库。

**往授权文件夹里手动放 / 复制模型时注意**：飞牛按 Trim-ACL 判断权限，用 `cp` 以 root 复制进去的文件不会继承授权，两个应用都读不了。复制后要补上规则（以 root）：
`find /vol1/1000/Model/Strata -mindepth 1 -exec /usr/trim/bin/trimacl -m a:u:<应用uid>:rwxpdDaAeEc:sfd {} \;`（两个应用的 uid 各一次，`id -u strata`、`id -u strata-gfx906`）。在 ZFS 上 `cp` 是块克隆，几十 GB 瞬间复制完，不多占空间。

## 终端命令

包里带着 Strata 的命令行，用和应用完全相同的环境运行（SSH 到飞牛后）：

```bash
sudo /var/apps/strata/target/bin/strata status        # gfx906 版把 strata 换成 strata-gfx906
sudo /var/apps/strata/target/bin/strata monitor       # 实时看速度、显存、请求（q 退出；--once 只看一次）
sudo /var/apps/strata/target/bin/strata --help
```

`status` / `monitor` 没给 `--url` 时自动接上网页里正在运行的模型（宿主分配的端口和密钥，密钥经环境变量传，不出现在进程参数里）；没加载模型时会提示。实测能看到模型、显卡占用、请求记录。`strata runtime …` 管的是命令行自己起的服务，和应用里的实例格式不同（`runtime status` 会报 “unsupported shape”），不要用它管应用里的模型。

## HTTPS

设置里“HTTPS”开启后，**同一个端口同时收 HTTP 和 HTTPS**（看连接的第一个字节是不是 TLS 握手），地址改成 `https://NAS-IP:端口`：

- 证书：默认自动生成**自签名证书**（ECDSA P-256，10 年，`bin/tls-cert.mjs` 只用 Node 自带的 crypto 生成，不用系统的 openssl），覆盖 NAS 的主机名、`localhost` 和所有 IP；本机的名字或 IP 变了会重新生成。想用正式证书（比如飞牛里申请的域名证书），导出成 `cert.pem` + `key.pem` 放进共享文件夹的 `tls/` 目录，重启应用即可（私钥和证书对不上时不用它，日志说明，只开 HTTP）。
- 网页从 http 打开会 308 跳到 https；**`/v1` 接口两种都收**，已经配好 `http://` 的程序不受影响。自签名证书下程序要走 https，得信任这张证书（`/var/apps/<应用>/var/home/tls/cert.pem`）。
- 实测：证书被 openssl 和 Node 正确解析，SAN 含全部 IP；把它当 CA 时按 IP 严格校验通过；页面和资源经 HTTPS 正常；HTTP 网页 308 跳转；HTTP / HTTPS 的 `/v1` 都是 200；WebSocket 和流式响应经 HTTPS 正常。默认关闭。

## 数据在哪里

| | 位置 |
|---|---|
| **共享文件夹 `Strata`**（卸载不会删除） | `models/`（模型）、`workspace/`（聊天默认的工作目录） |
| 应用数据 | `/var/apps/strata/var/`（实际在 `/vol1/@appdata/strata/`）：`home/strata/`（聊天记录、设置）、`components/`（引擎的运行拷贝）、`home/.auth.json`（访问密码哈希）、`strata.log`（日志） |

已有的模型放进共享文件夹的 `models/` 即可；用命令行复制的话把属主改成 `strata`。

## 实测结果（2026-11-15，0.2.13-cob.*，飞牛 fnOS 内核 6.18，i7-12700，125 GB 内存，RTX 3060 12 GB，驱动 580.142）

0.2.22 的复测见下面“[升级到上游 0.2.22](#升级到上游-02222026-11-27)”。

- `appcenter-cli install-fpk` 真实安装成功（向导参数用环境变量文件传入），应用用户 `strata`（在 video、render 组），共享文件夹 `Strata` 自动创建；启动约 1 秒就监听端口，宿主 2 秒内可用。
- 认证代理：不带密码 / 密码错误返回 401，正确返回界面；`/api/hardware`、`/api/engines`、`/v1/models` 都能通过代理访问。
- 硬件识别：机器里同时有 RTX 3060 和 MI50（32 GB）。上游宿主按显存最大选加速器，会选中 MI50（引擎没有它的代码）。`patches/0001-gpu-vendor.patch` 加了开关 `STRATA_FPK_GPU_VENDOR=nvidia|amd`（`launch.sh` 按变体设置），只保留本变体厂商的卡后识别为 `NVIDIA GeForce RTX 3060 / cuda`。
- 驱动库：引擎成功使用宿主机的 `libcuda.so.1`（`var/hostlibs` 里的符号链接）；服务的锁定内存限制是飞牛的默认值（8 MiB），引擎照常工作。
- 模型：通过宿主 API 下载 **Qwen3.6-35B-A3B UD-Q4_K_XL（22.9 GB，目录里最小的模型）**，走 hf-mirror.com，约 3.5 分钟（含校验）下完；加载成功后用 `/v1/chat/completions` 推理：**约 34–36 tokens/s**（32K 上下文、MTP；这个模型会先“思考”，所以短回答的 `content` 可能为空，内容在 `reasoning_content` 里）。
- 停止：`appcenter-cli stop` 约 6 秒，宿主、代理、Python 服务、引擎进程全部退出，显存从 11369 MiB 回到 0，端口关闭；再 `start` 正常。
- **API Key**：OpenAI（Bearer）和 Anthropic（`x-api-key`）两种协议的非流式、流式（SSE 事件完整）都通；错 Key / 用 Key 访问网页路径都是 401。**Claude Code 2.1 真实连接**（gfx906 版的 Coder 模型）：一句话任务 63 秒完成，建出的 `sum.py` 运行正确。
- **图片**：Qwen3.6 带图片重新准备后（补下 `mmproj-F16.gguf`），通过 API 发一张测试图（红圆、蓝方块、数字 742），回答 “A red circle and a blue square are positioned above the number 742.”，25 秒；12 GB 显存下 Strata 用的是 CPU 读图器。
- **DeepSeek 引擎**（0.2.13 版；0.2.22 起不再支持）：启动时引擎包被放进 `install/engine-dsv41/`；用 Strata 自己的安装函数检查：上游签名有效、每个文件哈希一致，装好后试启动输出 `strata-dsv41 0.1.59 build 712fec6b4`。

## 已知问题和注意事项

- **两个应用打开后都显示 NVIDIA 的卡**（2026-11-19 发现，cob.14 / cob.13 修好）：有两个原因。
  - **开机时端口冲突、留下孤儿进程**：两个变体的宿主都优先用内部端口 18791，飞牛开机时两个应用几乎同时启动，后起的宿主报 “Port 18791 is already in use” 起不来。`launch.sh` 有 `set -eu`，宿主出错退出时 `wait` 的非零返回值让整个脚本直接退出（本该有的自动重启也就没发生），已经启动的反向代理没人停，一直占着网页端口；再启动时新代理听不上，旧代理还在把请求转给 18791，也就是 **另一个应用的宿主**，于是 gfx906 版的网页打开的是 CUDA 版（11-18 的日志）。停止应用时也一样：`cleanup` 里 `wait` 宿主的退出码让脚本中途退出，代理留了下来（11-19 部署时又碰到一次）。现在：两个变体用不同的首选宿主端口（CUDA 18791，gfx906 18891）；宿主退出按设计自动重启；`launch.sh` 不管怎么退出都停掉代理和宿主（`trap … EXIT`），`cleanup` 里的 `wait` / `kill` 失败不再中断；网页端口听不上时直接启动失败（日志 `the web port … could not be opened`）；`cmd/main` 判定启动失败时把 launch.sh 的整组进程一起停掉。`tests/test_launch_lifecycle.sh` 覆盖这些情况。
  - **Control 列出机器里所有的卡**：上游的 Control 报告所有显卡，另标 `engine_vendor`，模型计划只算引擎那一家的卡；但网页里“本机”之类的卡片按这个列表显示，两个应用都把 RTX 3060 排在第一。`patches/control/0003-gpu-vendor.patch` 让 Control 和宿主一样按 `STRATA_FPK_GPU_VENDOR` 只留本变体的卡：CUDA 版只有 RTX 3060，gfx906 版只有 MI50（NAS 上核对过两边的 `/api/native` 和 `/api/hardware`）。
- **小显存卡的上下文：自动降档**（`patches/0003-q36-context-fallback.patch`，`STRATA_FPK_CONTEXT_FALLBACK=1`）。Qwen3.6 引擎把整个上下文（fp32 的 K/V）放在显存里，没有放到内存的选项（大内存用来放专家：64K 时 256 个专家全在内存里），所以上游“所有卡默认 128K”在 12 GB 卡上起不来。补丁让它在引擎日志说显存不够时把上下文减半重试（最低 16K），成功的值写回模型配置，下次直接从这里起；用户在模型设置里自己选过的上下文不改；只是“同时 2 个请求”放不下（单个放得下）时交给上游的“一次一个请求”处理，不降上下文。
  RTX 3060 12 GB 实测：128K ❌，96K ❌（放完上下文只剩 216 MiB，专家缓冲区要 1256 MiB），**64K ✅（约 29.7 tok/s）**，32K ✅（约 36 tok/s）。连续三次加载：第 1 次 128K → 自动 64K 并记住，第 2、3 次直接 64K。
- **卸载必须在飞牛网页里做**（`appcenter-cli uninstall` 会拒绝）；`appcenter-cli install-fpk` 对已安装的同名应用会直接跳过，**升级也要在网页里做**。
- **在飞牛网页里“更新安装”会重放第一次安装的向导答案**（2026-11-27 实测三次）：不显示向导，应用数据（模型配置、聊天记录）都保留，但飞牛把第一次安装时填的答案（端口、用户名、密码、模型存放位置、HTTPS）原样再交给 `install_callback`（日志里有只有向导才写的 `access password set`），`upgrade_callback` 不改设置。cob.4 及以前，这份答案会覆盖现有设置：每次更新都把“授权目录”改回“本应用的共享文件夹”（模型库看不到），在“设置”里改过的密码也会回到首次安装的。cob.4 把安装向导这两项默认改成“保持上次的设置”，没用（答案是重放的，不是向导的默认值）。**cob.5 起**：已经有设置文件和密码文件时，`install_callback` 什么设置都不改（日志：`update / reinstall: the current settings and password are kept`），更新以后要改设置用应用的“设置”页；第一次安装照常按向导写。`tests/test_settings.sh` 覆盖。
- **设置向导显示的不是当前值**：飞牛的设置页只显示向导里写的默认值。所以设置里每一项默认都是“保持不变”或留空，只改动过的项（`tests/test_settings.sh`）。之前没有这一条时，在设置里加授权目录顺手保存，就把已开启的 API Key 删掉了。
- **安装失败 `10234 … acl_get_file failed`**：飞牛安装时以 root 遍历应用目录，悬空 / 绝对 / 指到应用目录外的符号链接会让它失败。`build.sh` 在打包前检查这三类链接，有就直接报错。
- 第一次 `appcenter-cli start` 返回过一次 `Failed to launch app. error code 10500`，但应用中心日志里这次启动是 `success`，应用也确实起来了，之后的 start / stop 都正常；原因没查清。
- **不在线更新程序**：引擎、Control 都随 fpk 走（`launch.sh` 设 `STRATA_FPK_NO_UPDATES=1`，`patches/0002-no-online-updates.patch`）。设置里没有“更新引擎 / 更新 Strata”，“检查更新”返回“请安装更新的 fpk”，更新操作会被拒绝。**模型、读图文件、DFlash2 草稿模型照常下载**（它们是数据，不是程序）。从本地文件安装引擎（离线、手动）仍然可以。实测：关掉后装模型、加载、推理都正常。
- 宿主第一次启动会把 `engine-bundle` 里的引擎复制到应用数据的 `components/`，之后会删掉安装目录里的那份（日志有说明），所以占用的是应用数据里的 1.2 GB。
- **升级时引擎版本号没变、内容变了**（比如 gfx906 组件加进了 `strata-dsv41`）：上游宿主看到同版本已装就保留旧的。`launch.sh` 在启动时比较包里和已装的同名组件的清单（`engine-component.json`），不一样就删掉已装的那份，宿主再按新包装（日志：`bundled engine ... differs from the installed copy`）。别的版本、用户自己装的引擎不动；终端命令 `bin/strata` 不触发。cob.11 → cob.12 实测：旧组件被换掉，`strata-dsv41` 到位。
- **图片要在模型准备时开启**：模型当初没开图片就装了的话，之后加载时开图片不会自动补文件（服务端会报 “started without the vision encoder”）。在界面里带图片重新准备一次这个模型即可，只补下读图文件（约 1 GB），不会重下模型本体。
- **Qwen3.8-Flash-Next IQ3_XXS**（2026-11-15，RTX 3060 12 GB）：gfx906 版下载进共享模型库后，NVIDIA 版“安装”只用 31 秒（不下载）；128K 上下文加载 236 秒（专家在内存里，显存只放一部分），同时 2 个请求。和 MI50 上同样的四项测试：

  | 测试 | RTX 3060 | MI50（对照，见 gfx906 一节） |
  |---|---|---|
  | 写 `is_prime` | 8.1 秒，正确，约 35 tok/s | 28.8 秒（加载后第一个请求），约 45 tok/s |
  | 鸡兔同笼 | 4.5 秒，鸡 23、兔 12，正确 | 5.3 秒，正确 |
  | 长文（上限 2000 token） | 50 秒写满 2000 token 的正文，平均约 **40 tok/s** | 上限 800 时全用在“思考”上 |
  | 4237 token 的长提示词 | 6.1 秒，读入约 **837 tok/s** | 16.7 秒，约 436 tok/s |

  3060 的生成速度和 MI50 差不多（都在 35–45 tok/s），读长提示词快一倍左右。
- **DeepSeek V4.1 能跑，但在机械硬盘池上很慢**（0.2.13 版；0.2.22 起上游不再支持 DeepSeek）。2026-11-15 实测：ISTA-DAS-Coder（190.7 GB，最小的一套），hf-mirror.com 下载加两轮校验 44 分钟，放在共享模型库（8 块 12 TB 机械硬盘的 RAIDZ3，2 块 1 TB NVMe 做 L2ARC 读缓存）；RTX 3060 上 60 秒加载完；写 `is_prime` 两次都正确，第一次 121 秒 / 245 token（约 **2.3 tok/s**），第二次 66 秒 / 204 token（约 **3.2 tok/s**）。上游在 RTX 3060 + NVMe SSD 上是 9–11 tok/s：差在专家要从机械硬盘读。加载期间 NAS 内存用到 97 / 125 GB（可用只剩 27 GB），会挤到别的服务；想认真用 DeepSeek，把模型放到单独的 NVMe 上，用完记得卸载。
- 防火墙服务文件（`.sc`）里写的是默认端口 47831；向导里改了端口又开着防火墙的话，要自己放行。
- **没有实测**：向导在飞牛网页里的渲染、飞牛桌面图标（`"port": "${wizard_port}"` 的写法照搬了 1Panel / MoonTVPlus）、Cloudflare 隧道（见下面“补测”）。
- 直连端口是明文 HTTP，只在可信局域网里用。

## 补测：客户端和其他功能（2026-11-16，同一台 NAS）

| 功能 | 结果 |
|---|---|
| **Codex 0.167.0** | ✅ 配置 `wire_api = "responses"`、`base_url = "http://<NAS>:47832/v1"`、模型 `coder-iq1_m`（gfx906 版）。任务“建 `sum.py` 打印 17+25 并运行”：40 秒，文件建好，运行输出 42。Codex 提示找不到这个模型的元数据（只是提示，不影响）。 |
| **OpenCode 1.19.5** | ✅ 用 `@ai-sdk/openai-compatible` 接 `/v1`。同样的任务 63 秒完成，输出 42；“Say hi.” 50 秒。第一次运行 600 秒没有任何输出就超时了，很可能是 OpenCode 第一次下载 SDK（没确认）。 |
| **Claude Code 2.1** | ✅ 见上面“实测结果”。 |
| **两个应用同时加载模型** | ❌→已修：两边同时点“加载”时，两个宿主都从 18500 开始找空闲的引擎端口、探到同一个，后起的引擎报 `OSError: [Errno 98] Address already in use`。`patches/0004-engine-port-base.patch` 让两个应用各用一段（CUDA 18500 起，gfx906 18600 起，`launch.sh` 设 `STRATA_FPK_ENGINE_PORT_BASE`）。修好后（cob.12 / cob.11）两边同一时刻点加载：CUDA 的 IQ3_XXS 61 秒、gfx906 的 Coder IQ1_M 109 秒都加载成功，端口 18500 / 18600；同时提问都答对（3.8 秒 / 2.9 秒）。两个都加载着时 NAS 内存可用只剩 6–14 GB（共 125 GB），**两个大模型同时加载要先看内存**，用完卸载。 |
| **局域网共享**（网页“API 服务 → 局域网共享”） | ✅ CUDA 版：打开后监听宿主端口 + 1（这次是 18792），局域网不带 Key 401、带 Key 200，网页路径 404；关闭后端口关掉。gfx906 版的共享端口跟着它自己的宿主端口走。它绕过本包的认证代理，只认 Strata 的 API Key。 |
| **自动调优**（网页里用户自己跑） | Coder IQ1_M：调完了，但没有生成可用的预设；它的基准：生成 27.9 tok/s、读入 37 tok/s（24 token 输入 / 200 输出，贪心，不思考）。DeepSeek 2.00bpw：两次都失败，“The operation was aborted due to timeout”（机械硬盘池太慢，见上面 DeepSeek 一条）。 |
| **DFlash2 草稿模型**（Qwen3.8-Flash-Next） | ❌→已修：选 DFlash2 加载时退回 MTP，说明是 “There is no internet connection, so the DFlash2 drafter can't be downloaded now.”。原因：12 GB 的 3060 用不上调优版（上游只给“专家全在显存里”的卡），走的是原版 drafter，而它的下载地址写死了 `huggingface.co`，不认 `HF_ENDPOINT`；NAS 连不上 huggingface.co（5 秒无响应），hf-mirror.com 可以。`patches/control/0002-dflash2-hf-endpoint.patch` 让它按 `HF_ENDPOINT`（向导里的模型下载源）下载。修好后（cob.12）：从 hf-mirror.com 下载 1.2 GB 约 24 秒，打包 12 秒，连同加载共 121 秒。**RTX 3060 上 DFlash2 比 MTP 快**（上游把这张卡标为 “slower”，实测相反）：写 `is_prime` 4.2–6.4 秒（MTP 8.1 秒），引擎解码 58–67 tok/s；鸡兔同笼 3.6 秒（MTP 4.5 秒）；长文 1865 token 40 秒，平均约 46 tok/s（MTP 约 40 tok/s）。代价是只能一次一个请求（MTP 可以同时 2 个）。 |
| **gfx906 上的 DFlash2**（2026-11-16，MI50，IQ3_XXS） | ✅ 能用，但**不比 MTP 快**：加载 85 秒（drafter 直接用共享模型库 `dflash2/` 里 CUDA 版下过的那份，没有重新下载，占 591 MiB 显存）；同样四个提示，DFlash2 / MTP：写 `is_prime` 44 / 45 tok/s，再问一次 51 / 52，鸡兔同笼 48 / 42（都答对），长文 37.5（2000 token）/ 44.3（1123 token）。DFlash2 只能一次一个请求，MTP 可以同时 2 个，**MI50 上保持默认的 MTP 就好**。 |
| **聊天页的 MCP 工具** | ✅ 不需要 harness：模型设置里的“MCP 服务器”由引擎旁的 Python 服务（`serve/server.py`）启动和调用，聊天页打开工具开关（请求带 `"strata_mcp": true`）就能用。用一个自写的最小 stdio MCP 服务器（两个工具：`secret_word`、`add`）接到 CUDA 版的 IQ3_XXS 上：问“今天的密语是什么，用工具查”，模型调用 `fpktest__secret_word`，照实回答 `MAPLE-7731`，3.8 秒；“用 add 算 98765432 + 12345679”，带参数调用，回答 `111111111`，3.5 秒。MCP 服务器的日志确认两次调用都执行了。MCP 程序以应用用户运行，要放在应用读得到的地方。 |
| **编程助手（agent 模式）、联网搜索、浏览器工具** | ⚪ 用不了：网页提示 “The coding assistant isn't installed…”。这个组件（harness）不在上游的更新源里（只有 app、control、drafters、dsv41、engine），上游文档说它的仓库还没发布。不是本包的问题。聊天页的 MCP 工具不受影响（上一行）。 |
| **终端里完整的 `strata` 命令**（CUDA 版，`sudo /var/apps/strata/target/bin/strata …`） | ✅ `--version`、`doctor`、`components engines`、`models list`、`drafting plan`、`launch --plan` 都正常（认出 5 个已装模型、两个引擎，不需要下载）。`launch --family qwen --model iq3_xxs --vision off --access local --port 18580 --yes --no-tui`：76 秒起好服务，没有下载；之后 `launch --status`、`status`、`monitor --once`、`logs` 都看得到它，`connect opencode / claude-code / codex --check` 三个都 PASS（一个提示 + 一次工具调用），`bench run --suite serving-smoke` 通过（46–49 tok/s），`launch --stop` 停掉、显存清零。**注意：终端和应用共用同一份模型配置**：用 `strata launch` 换了选项（比如 `--vision off`）启动，会把应用里这个模型的设置一起改掉（这次读图设置和 `--vram-reserve-mib 1536` 被去掉了，已用自动备份的 `.bak` 恢复）。终端启动尽量和网页里的设置一致，或者先停用网页里的这个模型、用完核对一下。 |
| **Cloudflare 隧道、Tailscale** | ⚪ 故意没测：Cloudflare 会把服务公开到互联网，还要在运行时下载 `cloudflared`；这台 NAS 用不上这两个。要用的话自己在网页里开，并且一定要设 API Key。 |
| MI60 / Radeon VII、飞牛网页里的升级和卸载 | ⚪ 没有硬件 / 只能在网页里点，没测。 |

## 补测：RTX 3060 上的 IQ3_S，和清理模型（2026-11-19，同一台 NAS）

**IQ3_S 在 CUDA 版上能用，速度和 IQ3_XXS 差不多。** IQ3_S 是 gfx906 版下载进共享模型库的，CUDA 版“安装”没有下载，十几秒装好；128K 上下文、不读图，加载 111 秒；默认 MTP，引擎把它定为一次一个请求。同类题目（提示词和 11-15 测 IQ3_XXS 时不完全相同，不是严格对比）：

| 测试 | IQ3_S（2026-11-19） | IQ3_XXS（2026-11-15，同一张卡） |
|---|---|---|
| 写 `is_prime` | 7.8 秒，正确，约 38 tok/s；再问一次 4.7 秒，约 42 tok/s | 8.1 秒，正确，约 35 tok/s |
| 鸡兔同笼 | 4.2 秒，鸡 23、兔 12，正确 | 4.5 秒，正确 |
| 长文（不思考） | 1070 token，约 38 tok/s | 2000 token，约 40 tok/s |
| 长提示词 | 7974 token 读入 8.9 秒，约 900 tok/s | 4237 token，约 837 tok/s |

上游在 RTX 5070 上测的是 IQ3_XXS 比 IQ3_S 快约 15%（62 对 53 tok/s），在 3060 上没看到这个差距，可能是 3060 本来就卡在从内存读专家上。质量上 IQ3_S 更接近完整模型（上游 `docs/QUANTS.md`，以 Q8_0 为准：同一个最可能的词 87.7% 对 84.5%，KL 0.144 对 0.202，困惑度 4.097 对 4.119，Q8_0 是 4.052），多 7.8 GB。**不同时用两个应用的话，留 IQ3_S 就够了**；两个应用同时开模型、内存紧时，IQ3_XXS 更省。

**清理模型的经验**：

- **用网页里的“删除模型”，不要直接删目录。** 直接 `rm` 模型文件夹，应用里这个模型的运行配置（`install/strata-<模型>.json`）还在，应用仍当它装着，加载时才报缺文件。“删除模型”会一起删掉配置，并保留别的已装模型还在用的文件（共用的 MTP 草稿层、PLE 分片）。
- **Qwen3.8 各个量化的第二个分片（`…-00002-of-00002.gguf`，28.8 GB）是同一个文件**：共享库里 IQ3_S、IQ3_XXS、Coder IQ1_M 的这个分片是硬链接（同一个 inode）。删掉一个量化只少一个链接，这 28.8 GB 要等最后一个量化删掉才腾出来；`du` 分目录算会重复计入。
- **授权目录之前装的模型还在应用自己的共享文件夹里**（`/vol1/@appshare/Strata/models`、`/vol1/@appshare/Strata-gfx906/models`），不在共享库里，和共享库里的同名模型是两份。这次就在 gfx906 版的共享文件夹里找到一份完整的 Coder IQ1_M（55 GB），在 CUDA 版的共享文件夹里找到一份 Qwen3.6（23 GB）。删的时候两个应用都要各删一次。
- 清理后共享库 479 GB → 266 GB：DeepSeek 只留 ISTA-DAS-Coder（加两套共用的 `deepseek-v4.1-flash-shared`，112 GB，里面有 Engram 表，不能删），Qwen3.8 只留 IQ3_S（加读图、MTP、DFlash2 文件）。
- **内存**：CUDA 版只开 DeepSeek Coder 时 NAS 内存就用到 112 / 125 GB，只开 IQ3_S 时约 86 GB。换模型前先卸载另一个。

## 升级到上游 0.2.22（2026-11-27）

本包从上游 0.2.13（引擎 0.1.59）升到 **0.2.22（引擎、Control 0.1.69）**，版本号 `0.2.22-cob.1`。

- **DeepSeek V4.1 去掉了**：上游从 0.2.14 起不再支持（`docs/DEEPSEEK41.md`），0.2.22 的 release 里也没有 DeepSeek 引擎包。CUDA 版不再带 `strata-dsv41`，gfx906 版不再编本包移植的那份。已经下载的 DeepSeek 模型文件不动：在应用里打开时 Strata 会说出它的文件夹和大小，要不要删由自己决定。升级后第一次启动，`launch.sh` 删掉 0.2.13 的包放进 `install/engine-dsv41/` 的引擎（约 1 GB）和指向旧包的 llama.cpp 链接。
- **上游新增的模型族**：Tencent Hy4-Flash（`strata-hy4`）、Inkling-2-Mini（`strata-inkling`）用的是单独的引擎组件，本包没带，也没测。
- **补丁**：上游已经做了的 4 个去掉，其余按新代码重做（见 gfx906 一节的补丁表）。在完整的 v0.2.22 源码上跑上游宿主的测试（`npm test`），打补丁前后都是 2387 项、0 失败（146 项跳过）；本包自己的 8 组测试全部通过。
- **打包**：宿主源码从 `app/host` 取（上游 0.2.16 改了目录），不再取 llama.cpp（Control 自带 `strata-gguf-py`）。
- **gfx906 引擎**：在 NAS 上用 `gfx906/build-engine-docker.sh` 编，pip 和 Python 缓存都在的情况下从启动容器到打好组件约 5 分钟（引擎本身约 2 分钟）。第一次编时碰到两处要改：Inkling-2 的 CMake 找 nvcc（构建时关掉 Inkling），兼容层少三个 P2P 映射（`gfx906/patches/0001-hip-compat-p2p-attributes.patch`）。在 NAS 上直接运行：`strata --version` 输出 `strata 0.1.69`，`--families` 是 `qwen4exp`。
- 产物：`dist/strata_0.2.22-cob.1_amd64.fpk`（710 MB，0.2.13 时是 1.3 GB，少了 DeepSeek 引擎）、`dist/strata-gfx906_0.2.22-cob.1_amd64.fpk`（302 MB）。
- **网页里点什么都报 “Reload the Strata page and try again.”**（cob.2 及以前，cob.3 修好）：0.2.22 的宿主（上游 #7130）每次启动生成一个令牌，只放进“本站打开”的网页里（浏览器标的 `Sec-Fetch-Site` 是 `none` / `same-origin`），页面的改动请求都要带它。从飞牛桌面点图标打开时，网页和飞牛桌面是同一个 IP 的不同端口，浏览器标成 `same-site`（http 跳 https 时是 `cross-site`），宿主就不给令牌，页面上每个操作都被拒（403）。在 NAS 上直接请求宿主核对过：`none` / `same-origin` 时页面里有令牌，`same-site` / `cross-site` 时没有。认证代理现在把顶层打开网页（`navigate` + `document`）的 `same-site` / `cross-site` 改成 `none` 再转给宿主（这一步已经过了代理的用户名密码）；被别的网页用 iframe 嵌入的不改，宿主的 `frame-ancestors 'self'` 照样挡住；`/api`、`/v1` 不改。`tests/test_proxy.sh` 加了 6 项。cob.2 上的临时办法：在浏览器地址栏直接输入网址打开，不从飞牛桌面点。装上 cob.3 后在 NAS 上核对：用装好的代理另起一个实例（临时账号），模拟从飞牛桌面打开（`same-site`），网页里拿到 64 位的令牌，带它的 `POST /api` 返回 200；不带令牌是 403 “Reload the Strata page and try again.”。
- **gfx906 上的实测（2026-11-27，cob.2，MI50，Qwen3.8 IQ3_S，128K，不读图）**：安装不下载（校验 55 GB 约 13 分钟，第二个分片和 IQ3_XXS 共用），加载约 6 分钟，引擎端口 18600。新版 Control 默认给它配 DFlash2；两种草稿模型的同一组题（同 11-19 CUDA 版 IQ3_S 的题）：

  | 测试 | DFlash2（默认） | MTP |
  |---|---|---|
  | 写 `is_prime` | 正确，20.9 tok/s；再问一次 36.5 | 正确，28.6；再问一次 31.9 |
  | 鸡兔同笼 | 正确，24.6 | 正确，32.5 |
  | 长文（约 1000 token，不思考） | 12.3 tok/s | 16.3 tok/s |
  | 7974 token 长提示词 | 读入 31 秒（约 260 tok/s） | 22 秒（约 370 tok/s） |

  **MI50 上请用 MTP**（和 11-16 的结论一样）。比 0.2.13 时 IQ3_XXS + MTP 的 45–47 tok/s 慢，但模型不同（IQ3_S 大 8 GB，MI50 放不下的专家更多），没有同模型同一天的对比，说不清是不是新版变慢。
- **NAS 上的清理（2026-11-27）**：DeepSeek 在 0.2.22 里不能用了，共享模型库里的 DeepSeek（ISTA-DAS-Coder 68 GB、两套共用的 `deepseek-v4.1-flash-shared` 112 GB、pack）删掉，库从约 313 GB 降到 133 GB（剩 Qwen3.8 IQ3_S、IQ3_XXS，读图、MTP、DFlash2 文件）。两个应用自己共享文件夹里的旧文件也清掉了：gfx906 的 `models/`（7.3 GB 读图模块和 MTP 草稿，44 个文件逐个比过和共享库里的完全相同）、CUDA 的 `models/`（860 MB，已删的 Qwen3.6 剩下的读图模块和分词器）。
- **Inkling-2-Mini（cob.6 起）**：它用单独的引擎组件 `strata-inkling`，上游让 Strata 第一次选这个模型时从更新源下载，而且只发 NVIDIA 的包；本包不在线更新程序，在应用里装 Inkling 就报 “The update feed has no engine for Inkling-2-Mini for this computer”。现在随包带着：CUDA 版带上游的 `strata-inkling-0.1.69-linux-x86_64-cuda-cuda13`（包从 743 MB 变成 1.18 GB），gfx906 版带本包编的（见 gfx906 一节，包从 316 MB 变成 414 MB，cob.7 加上 rocBLAS 后 450 MB）。`build.sh` 放在 `shape-bundle/inkling2/<包>/`，`launch.sh` 启动时装到 `<components>/shapes/inkling2/engine/<包>/`（Control 在那里找），装好后删掉随包的那份。`patches/control/0004-shape-engine-installed.patch`：更新源里没有这台机器能用的包时，已经装好的引擎照常用（上游这时直接报错，即使本地装了一份）。
- **gfx906 上的 Inkling-2-Mini（本包移植，上游没有）**：上游的 Inkling 引擎带一个给 RDNA 写的 HIP 后端（`engine/src/inkling2/hip`），所有归约都按 32 线程一组（`__shfl_xor(v, m, 32)`，在 wave64 上也成立），没有 WMMA 的卡走普通路径，hipBLASLt 运行时才加载、没有就不用。主工程的 HIP 只认 RDNA，所以 `gfx906/build-engine.sh` 单独配置 `engine/src/inkling2` 的 CMake（`STRATA_ENABLE_HIP=ON`、`STRATA_HIP_ARCHS=gfx906`），没有改一行源码，第一次就编过。MI50 上实测（2026-11-27，SQ-15，14.3 GB，整个模型在显存里）：`--selfcheck`（SF4 GEMV 对 CPU 结果）通过；`--bench` 512 token 提示词 + 128 token 生成：**生成 46.1 tok/s**，读提示词 84 tok/s（没有 WMMA、没有 hipBLASLt，读提示词慢）。
- **gfx906 上 Inkling 读提示词用 rocBLAS（cob.7 起，`gfx906/patches/0002-inkling-rocblas.patch`）**：WMMA 是 RDNA3 起才有的指令，MI50 没有；hipBLASLt 没有 gfx906 的内核。但 rocBLAS 有调好的 gfx906 GEMM（主引擎读提示词就用它）。rocprofv3 看读 2048 token 提示词的时间：专家层两个分组内核占 82%（`k_moe_grouped_w13_situ` 57%、`k_moe_grouped_w2` 26%），BF16 稠密层 11%。Inkling 本来有“专家解包成 FP16 再交给 BLAS 做大矩阵乘”的路径，只接 hipBLASLt；补丁给它的 BLAS 封装加了 rocBLAS 后端（`rocblas_gemm_ex`，FP16/BF16 进、FP32 出，和 hipBLASLt 同样的行列映射），非 RDNA 的 AMD 卡自动用，`STRATA_INK_ROCBLAS=0` 关掉；rocBLAS 拒绝的形状记下来，以后直接走原内核。rocBLAS 和它的 gfx906 内核数据放进 Inkling 组件。默认：一批 64 行起专家层走 rocBLAS、64 行起稠密层走 rocBLAS（草稿验证这类小批量照旧走原内核）。MI50 实测（SQ-15，640 token 的中英文真实文本，和 CPU 后端算的 logits 比）：原内核 KLD 0.0044、top-1 97.3%、PPL 6.14；rocBLAS KLD 0.0042、top-1 96.9%、PPL 6.15，同一水平。速度（`--bench`）：2048 token 提示词读入 **80.7 → 313 tok/s（约 3.9 倍）**，256 token 85 → 245 tok/s；专家层门槛 16 / 64 / 256 一样快，1024 不生效（一批最多 512 行）。生成阶段的内核不受影响（32 token 提示词都走原内核时 32.4 对 32.5 tok/s）；长提示词后生成速度有几个百分点的上下，是读提示词的数值细微不同让后面生成的内容和草稿命中率不同。
- **gfx906 上 Inkling 生成提速（cob.8 起，`gfx906/patches/0003-inkling-moe-decode-gfx906.patch`）**：rocprofv3 看生成阶段（16 token 提示词、生成 512），GPU 一直在忙，时间主要在专家层两个内核：`k_moe_direct_w13_situ` 27%、`k_moe_direct_w2_par` 16%；用硬件计数器量读显存的字节数，它们只跑到 214 / 167 GB/s，而 MI50 实测能读约 800 GB/s。原因是这两个内核把所有量化格式写在一个内核里，用 83 个 VGPR，MI50 每个 SIMD 只能同时跑 3 个 wave，读显存的请求不够多。补丁加了 4 个按格式编译的内核（S3_K/S4_K/S5_K/S6_K 各一份、超块循环全展开，约 40 个 VGPR；SF4 每个 wave 算 4 行 / 2 行），每行的计算和累加顺序与原内核完全相同，所以结果逐位一致。SQ-15 同一层里的专家混用 SF4、S3_K、S4_K、S5_K，引擎按层里出现的每种格式各发一次内核，线程组只算自己格式的专家；层里有别的格式就照旧用原内核。gfx906 上默认开，`STRATA_INK_MOE_TUNED=0` 关掉，启动日志有 “tuned decode MoE kernels on for 24 of 24 layers”。MI50 实测：单个内核（合成数据，一次 8 个专家）w13 快 1.5–2.4 倍、w2 快 1.5–2.7 倍；SQ-15 640 token 真实文本逐个 token 送入（`--dump-ref`，`INK_DUMP_CHUNK=1` 和 `3`）开关前后的 logits 文件逐字节相同，KLD 和 CPU 比 0.004198 不变；`--bench` 生成速度（各测两次，结果一样）：16 token 提示词 **35.0 → 40.9 tok/s（+17%）**，256 token 提示词 **47.8 → 57.2 tok/s（+20%）**，读提示词速度不变。
- **Inkling / Hy4 下载走 HF 镜像（cob.9 起，Hy4 cob.10 起，`patches/control/0005-inkling-hf-endpoint.patch`）**：Inkling 的下载地址写在 Control 的 `data/inkling-sources.json` 里，固定是 `huggingface.co`，不像别的模型那样读 `HF_ENDPOINT`。NAS 连不上 huggingface.co（2026-11-27 在应用里装 SQ-20 报 `cannot reach huggingface.co ([SSL: UNEXPECTED_EOF_WHILE_READING] ...)`；在 NAS 上 `curl` huggingface.co 也连不上），而 `hf-mirror.com` 上同一路径的 SQ-20、Vision 和 Unsloth GGUF 都在，大小和固定值一致。Hy4-Flash 的 `data/hy4-sources.json` 也一样（cob.10 一并改）。补丁让这些 huggingface.co 地址在设置了 `HF_ENDPOINT`（向导里的镜像，默认 `https://hf-mirror.com`）时换成镜像，仓库、固定版本和文件路径不变，所以大小和 SHA-256 照常校验。
- **gfx906 上跑 Tencent Hy4-Flash（cob.10 起，`gfx906/patches/0004-hy4-gfx906.patch`、`gfx906/hy4/CMakeLists.txt`）**：Hy4 也用单独的引擎组件 `strata-hy4`，上游 0.2.22 的发布里没有它的包（NVIDIA 的也没有，所以 **CUDA 版目前同样装不了 Hy4**），应用里装就报 “The update feed has no engine for Tencent Hy4-Flash for this computer”。它的引擎本身是 HIP 写的（`engine/src/hy4flash/run`），给没有 WMMA 的 RDNA2 准备了一套 sdot4 / fdot2 内核，gfx906 也有这两条指令。补丁只改 `hy4_gpu.h` 两处：架构名是 gfx9 时也走 RDNA2 这套内核（矩阵乘、专家层、MLA 注意力都按它分派；视觉部分本来就按架构名选 fdot2）；gfx9 是 wave64，HIP 的 `__shfl*` 默认宽度是 64，而代码按 32 写（如 `__shfl(wp, win_lane)` 在上半个 wave 会读到下半个），所以把默认宽度固定为 32。主工程的 HIP 配置只认 wave32 的 RDNA，`gfx906/hy4/CMakeLists.txt` 照上游 `strata-hy4` 目标单独配置；`build-engine.sh` 编好后打成组件 `strata-hy4 0.1.69-linux-x86_64-hip-gfx906`（`HY4=0` 跳过），`build.sh` 用 `HY4_COMPONENT` 带进 gfx906 包（包从 429 MB 变成 524 MB）。MI50 实测（2026-11-27）：上游自带的 GPU 对 CPU 比对测试全部通过——`idx_select_test` 96 例无差异；`sk_test` 随机数据和真实 SQ-64 张量共 200 项通过（矩阵乘误差 1e-7 量级）；`sk_moe_test` 真实 SQ-64 专家和合成数据 19 项通过（相对误差 ~2e-4，和上游其它卡同一水平）；`mla_test` 随机和真实第 2、5 层共 26 项 PASS。整机：SQ-64 + Engram + Vision 从 hf-mirror 下载、SHA-256 和固定值一致；`strata-hy4` 贪心续写 “…The capital of Italy is” 得到 “ Rome. The capital of Brazil is Brasilia. … Australia is Canberra. … Canada is Ottawa. … Germany is Berlin …”；生成 **10.5 tok/s**（不开草稿模型），专家 23 GB 在显存、31 GB 在内存由 CPU 算、7 GB 留在磁盘按需读——NAS 上别的服务占着内存，引擎只拿到 29 GB 放专家，CPU 那部分是瓶颈（每步等 86 ms）。
- **Hy4 要不要接 rocBLAS（2026-11-28 测，暂不做）**：Hy4 的 AMD 引擎不调用任何 BLAS 库（hipBLAS / rocBLAS / hipBLASLt 都没有），矩阵乘全是自己的内核，所以不像 Inkling 那样“缺内核用不了”。MI50 上 SQ-64 读提示词：512 token 11.3 s（45 tok/s），2048 token 16.8–18.6 s（110–122 tok/s）。2048 token 的分段计时（`--prof --prof2`）：等放不进显存的专家从内存经 PCIe 传过来（每遍约 35 GB）约 6 s，专家层 GPU 计算 3.2 s，稠密层（o_proj、linear_gate、q_b、共享专家等）约 2.5 s，MLA 注意力 1.6 s；rocprofv3 量到 GPU 实际计算 7.9 s，不到读入时间的一半。rocBLAS 只能加速稠密层（估计读长提示词快约 10%，未实测），生成阶段（每步 1 个 token）不受影响；瓶颈是内存：生成时 GPU 等 CPU 算内存里的专家，引擎能用的内存随 NAS 上其它服务变化（这几次拿到 29–44 GB），生成 7.3–10.5 tok/s。
- **没有实测**：CUDA 版 0.2.22 装到 NAS 上的升级、加载和推理（NAS 上暂时没装 CUDA 版）。

## 0.2.28-cob.2：gfx906 的引擎全部换成 0.1.75.2 源码（2026-12-06）

0.2.28-cob.1 的 gfx906 包里，主引擎是 0.1.73、Qwen4 GGUF 是 0.1.74，Inkling 和 Hy4 还是 0.1.69。cob.2 把四个引擎都换成上游 `main` 的 `209be8e61`（0.1.75.2）编译，CUDA 版内容不变（上游没有发更新的 CUDA 组件），只跟着换版本号。

- **补丁移植**：`0001`、`0004` 原样打上；`0002` 只是行号变了；`0003`（Inkling 生成提速）8 处改动有 2 处打不上——上游重写了解码的专家层调用，加了 R9700 的专用分支，还会在显存紧时把专家挪出显卡（elastic）。两处挪进新结构：R9700 分支和原来的通用路径不变，通用路径前多一个“gfx906 调优内核”分支。每层的编码表在加载时算好，专家挪出显卡后编码不变，所以结果仍然正确。新加 `0005`（0.1.75 起主引擎也要）和 `0006`（`libomp` 的许可证声明）。上游新加的打包检查还要求程序的 RUNPATH 只有 `$ORIGIN`：Inkling 0.1.75 链接 OpenMP 后 CMake 会写进 SDK 的目录，`build-engine.sh` 现在对 `strata-inkling`、`strata-hy4` 也做 `patchelf --set-rpath '$ORIGIN'`。
- **Inkling 的草稿（`patches/control/0007-gfx906-inkling-dspark.patch`）**：上游 0.1.74 起 Inkling 只用 DFlash 2 草稿（模型旁边的 `dflash2.safetensors`），它的 HIP 实现只支持 wave32 的 RDNA（引擎日志 “DFlash 2: needs a wave32 GPU (RDNA): no drafter”）；没有这个文件时 Control 传 `--draft off`，连模型自带的 DSpark 也关了——cob.1 在应用里跑 Inkling 就是这样，没有任何草稿。上游引擎留了开关 `STRATA_INK_DRAFTER=dspark` 用自带的 DSpark；gfx906 版的 `launch.sh` 设它，补丁让 Control 在它设了时传 `--draft dspark`（模型设置里选“关”仍然关）。
- **MI50 实测**（SQ-15，整个在显存，`--bench`；Qwen4 先停掉）：
  - Inkling 准确性：640 token 中英文真实文本，和 CPU 算的 logits 比，0.1.69 和 0.1.75.2 一样（KLD 0.003629、top-1 98.12%、PPL 5.394）；0.1.75.2 调优内核开和关，逐个 token 送入的 logits 文件逐字节相同，24 层全部用上调优内核。
  - Inkling 生成速度（tok/s，提示词 16 / 256 / 2048）：0.1.75.2 无草稿 39.9 / 39.0 / 36.9；**0.1.75.2 + DSpark 40.7 / 57.1 / 33.9**；0.1.69 + DSpark 40.8 / 57.2–58.5 / 33.8–35.6。读提示词 0.1.69 和 0.1.75.2 一样（256 token 约 245 tok/s，2048 token 约 315 tok/s）。调优内核在无草稿时快约 5%。
  - Hy4-Flash SQ-64（加 Engram，专家一部分在内存里由 CPU 算）：贪心续写 “The capital of France is Paris. The capital of Japan is Tokyo. The capital of Italy is”，0.1.69 和 0.1.75.2 生成的 64 个 token 完全相同（“ Rome. The capital of Brazil is Brasilia. … Canberra … Ottawa … Berlin … New Delhi … Cairo … Pretoria … Buenos Aires”），生成 14.7–16.4 tok/s，两者一样。
  - Qwen4-35B-A3B UD-Q4_K_XL（应用里的同一组参数）：0.1.74 和 0.1.75.2 贪心生成的 96 个 token 完全相同（“ Rome. The capital of Spain is Madrid. … Berlin … Moscow … Beijing …”），生成 60.8 / 60.0 tok/s。
  - 主引擎（Qwen3.8-Flash-Next）：NAS 上没有它的模型，只确认组件哈希和 `--version`，没有跑推理。
- gfx906 包从 462 MB 变成 343 MB：四个引擎现在用同一套 ROCm 库，打包时同样的库只存一份（硬链接）。

## gfx906 变体（AMD MI50 / MI60 / Radeon VII）

上游没有 gfx906 的现成引擎：它是单独的 `-DSTRATA_HIP_GFX906=ON` 构建（把 CUDA 源码当 HIP 编译，wave64），上游只说“社区测试过”，
安装程序也不认这张卡。这个变体自己编引擎，其余（界面、宿主、Control、代理、向导）和 CUDA 版共用。

**引擎怎么来的**（`gfx906/build-engine-docker.sh` → `gfx906/build-engine.sh`）：

- 在 **Ubuntu 22.04 容器**（glibc 2.35）里编译，和上游官方 HIP 包的做法一样，所以产物能跑在飞牛（Debian 12，glibc 2.36）上。实测产物最高要求 GLIBC_2.34、GLIBCXX_3.4.30。
- ROCm 用 **AMD TheRock 的 gfx906 wheel**（`rocm[libraries,devel]==7.14.0a20260612`，索引 `https://rocm.nightlies.amd.com/v2/gfx906/`）：AMD 正式版 ROCm 已经不带 gfx906，而 TheRock 的 rocBLAS 里有 gfx906 的内核（`rocblas/library/gfx906/`）。上游 gfx906 报告者用的也是 HIP 7.14。
- 源码：`0.2.28-cob.2` 起是上游 `main` 的 `209be8e61`（v0.2.28 加 Control 0.1.75.2，`engine/CMakeLists.txt` 的版本 0.1.75.2），主引擎、Inkling、Hy4、Qwen4 GGUF 四个引擎都用它；之前是 `v0.2.22` 里 0.1.69 引擎的那个提交（`a5bfe0369bfb`）。上游 0.2.16 改了目录结构，CMake 在 `engine/`，读图器在 `terminal/tools/vision/`，打包工具在 `tools/packaging/`；也不再用 llama.cpp（引擎自带 `strata-ggml`）。Inkling-2-Mini 的引擎（`strata-inkling`）的 CMake 在 gfx906 构建下会去找 nvcc，所以构建时关掉（`-DSTRATA_BUILD_INKLING=OFF -DSTRATA_BUILD_INKLING2=OFF`），它本来也是单独的组件。
- 引擎、CPU 图片读取器、**GPU 图片读取器**（ggml-hip 编给 gfx906，`strata-vision-hip`）、ROCm 运行库（HIP、HSA、rocBLAS、hipBLAS、comgr……）和 **只有 gfx906 的** rocBLAS 内核数据一起，用上游的 `tools/packaging/package_engine.py` 打成标准引擎组件 `<版本>-linux-x86_64-hip-gfx906`（RUNPATH 都是 `$ORIGIN`，`binary_deps.py` 检查通过）。**运行时连宿主机的用户态库都不需要**，只用内核自带的 amdgpu 驱动（`/dev/kfd`、`/dev/dri`）。
- 构建过程中踩过的坑都已经写进脚本：Python 环境放在容器自己的文件系统里（放在 ZFS 绑定挂载上，rocm-sdk 建硬链接会报 `Invalid cross-device link`）；用独立版 CPython 3.12（TheRock 的 `rocm-sdk` 在 22.04 的 Python 3.10 / 早期 3.11 上会报 `MetadataPathFinder.invalidate_caches()` 错）；可选的 `APT_MIRROR`、`PIP_MIRROR`（国内的官方源很慢或超时）。

**补丁**（都很小，打不上就让构建失败）：

| 补丁 | 打在哪 | 作用 |
|---|---|---|
| `gfx906/patches/0002-inkling-rocblas.patch` | 引擎源码（Inkling） | Inkling 的 BLAS 封装在 gfx906 上用 rocBLAS（见“gfx906 上 Inkling 读提示词用 rocBLAS”） |
| `gfx906/patches/0003-inkling-moe-decode-gfx906.patch` | 引擎源码（Inkling） | 生成阶段专家层内核按格式特化，结果逐位一致（见“gfx906 上 Inkling 生成提速”） |
| `gfx906/patches/0004-hy4-gfx906.patch` | 引擎源码（Hy4-Flash） | gfx9 走 RDNA2 的无 WMMA 内核，shuffle 默认宽度固定 32（见“gfx906 上跑 Tencent Hy4-Flash”） |
| `gfx906/patches/0005-hip-headers.patch` | 引擎源码 | `kv_fp8.hpp` 在 gfx906 构建里先包含 HIP 运行时头文件，兼容层补 `cudaErrorInvalidValue`、`cudaErrorUnknown`、`cudaDevAttrIntegrated`、`cudaMemset2DAsync`；0.1.74 起 Qwen4、0.1.75 起主引擎、0.1.78 起 `qsa_select.cu` / `session.cpp` 没有它编不过 |
| `gfx906/patches/0006-libomp-notice.patch` | 打包工具 | 0.1.75 起 Inkling 链接 LLVM OpenMP（`libomp.so`），上游的许可证检查表没有它就拒绝打包；补一条规则和声明文件 `notices/llvm-openmp.txt`（Apache 2.0 + LLVM 例外，和表里的 LLVM 库同一许可证） |
| `gfx906/patches/0007-gfx906-cuda-only-guards.patch` | 引擎源码 | CUDA-only deferred GDN 函数（`gdn_deferred_flush`、`gdn_step_norm_groups_deferred`）在 `.cu` 实现侧用 `!defined(__HIPCC__)` 关闭，调用侧 `session.cpp` / `verify.cpp` 补上 `STRATA_HIP_GFX906` 判断走回退路径（0.1.84 起上游已在 HIPCC 侧实现 `kv_append_q8_groups` / `native_qsa_indexer_append_groups`，不再需要单独屏蔽） |
| `gfx906/patches/0008-gfx906-gemm-guards.patch` | 引擎源码 | 0.1.84 新增的 `prefill/gemm.cu` 兼容修复：将 `#include "gemm_r9700.inc"` 移至 `#include <cuda_runtime.h>` 之后使 gfx906 兼容宏先就位，并为 `Gemm::bf16_out` 中 `try_hipblaslt_bf16_out` 的调用补上 `STRATA_HIPBLASLT_AVAILABLE` 宏保护 |
| `gfx906/patches/0001-hip-compat-p2p-attributes.patch` | 引擎源码 | gfx906 兼容层缺 `cudaDeviceGetP2PAttribute`、`cudaDevP2PAttrNativeAtomicSupported`、`cudaDeviceGetPCIBusId` 的映射，0.1.69 新加的 `src/core/peer_experts.cpp`（两张卡之间借专家）编不过；补三行 `#define`。上游文档说 gfx906 构建“检查过能编”，但 0.1.69 这个提交编不过 |
| `patches/0001-gpu-vendor.patch` | 宿主 | 只保留本变体厂商的卡（两个变体共用） |
| `patches/0002-no-online-updates.patch` | 宿主 | 关掉引擎 / Control 的在线更新（两个变体共用） |
| `patches/0003-q36-context-fallback.patch` | 宿主 | Qwen3.6 显存不够时自动降上下文并记住（两个变体共用；gfx906 不跑 Qwen3.6，不会触发） |
| `patches/0004-engine-port-base.patch` | 宿主 | 引擎端口从 `STRATA_FPK_ENGINE_PORT_BASE` 起找（CUDA 18500，gfx906 18600），两个应用同时加载不再抢同一个端口；设置里填了“模型服务端口”时以它为准（两个变体共用） |
| `patches/control/0001-backend-from-package.patch` | Control 的 `setup.py` | 安装时没指定后端就用 `STRATA_ENGINE_BACKEND`，否则同时有 NVIDIA 卡的机器会默认装成 CUDA |
| `patches/control/0003-gpu-vendor.patch` | Control | Control 的显卡列表也只留本变体厂商的卡（和宿主的 0001 一样），网页上不再把另一家的卡排在第一（两个变体共用） |
| `patches/control/0005-inkling-hf-endpoint.patch` | Control | Inkling 和 Hy4-Flash 的下载地址也走 `HF_ENDPOINT` 镜像（见“Inkling / Hy4 下载走 HF 镜像”） |
| `patches/0005-dedupe-bundled-engine.patch` | 宿主 | 宿主装好随包的主引擎后，用 Control 的去重逻辑把和已装组件相同的文件改成硬链接（两个变体共用） |
| `patches/control/0006-gfx906-qwen4-gguf.patch` | Control | gfx906 包带 Qwen4 GGUF 引擎时（`STRATA_FPK_QWEN4_GGUF=1`），Qwen4-35B-A3B 在 gfx906 上可选，只列 GGUF 量化 |
| `patches/control/0007-gfx906-inkling-dspark.patch` | Control | gfx906（`STRATA_INK_DRAFTER=dspark`，`launch.sh` 设）上 Inkling 用模型自带的 DSpark 草稿：上游 0.1.74 起只用 DFlash 2，它的 HIP 实现只支持 wave32 的 RDNA（见“0.2.28-cob.2”） |

升级到 0.2.22 时去掉的补丁（上游已经做了，或不再需要）：

| 原来的补丁 | 为什么去掉 |
|---|---|
| `gfx906/patches/0001-hip-compat-stream-priority.patch` | 上游的 gfx906 兼容层已经有这两个映射（新的 0001 是另外三个映射） |
| `gfx906/patches/0002-dsv41-on-gfx906.patch` | DeepSeek 上游不再支持 |
| `patches/control/0001-gfx906-opt-in-and-backend.patch` 的前半（`STRATA_EXPERIMENTAL_GFX906`） | 上游已经把 gfx906 列进 AMD 显卡名单；后半（按包选后端）留下来，成了新的 `control/0001-backend-from-package.patch` |
| `patches/control/0002-dflash2-hf-endpoint.patch` | 上游的 DFlash2 下载已经按 `HF_ENDPOINT` 走（#5083） |
| `patches/control/0004-shape-engine-installed.patch`（0.2.27 去掉） | 上游 Control 0.1.75 起自己处理：更新源里没有这台机器的形状引擎时，已装的照常用（`shape_engine.py`） |

`launch.sh` 按 `bin/variant.env`（构建时写入）设置：gfx906 版 `STRATA_FPK_GPU_VENDOR=amd`、`STRATA_ENGINE_BACKEND=hip`，不链接任何宿主机的库。

**能跑哪些模型**：这个引擎只有 `qwen4exp` 一个系列（`strata --families`），也就是 **Qwen3.8-Flash-Next 及其 Coder / Swift / Unsloth / Gyro 等量化**。**Qwen3.6-35B-A3B 不在 gfx906 构建里**（上游文档也这么说），目录里虽然列着，但装了也跑不起来。最小可用的是 Coder IQ1_M（58.4 GB）。0.2.13-cob.* 的 gfx906 包里有本包自己移植的 DeepSeek V4.1（见下面的历史记录），0.2.22 起去掉了。

### gfx906 实测（2026-11-15，0.2.13-cob.*，同一台 NAS，Instinct MI50 32 GB，和 RTX 3060 同机）

- `appcenter-cli install-fpk` 安装 `strata-gfx906`（端口 47832、共享文件夹 `Strata-gfx906`、应用用户在 video / render 组），和 CUDA 版的 `strata` **同时运行**互不影响（内部端口被占用时自动换一个）。
- 硬件识别为 MI50；Control 认为 MI50 可用、引擎 `0.1.59 (linux-x86_64-hip)` 可用；装模型时后端自动是 `hip`。
- 下载 **Qwen3.8-Flash-Next Coder IQ1_M（58.4 GB）**，hf-mirror.com，约 15 分钟（含校验和 MTP 草稿层）。
- 默认 **128K 上下文**直接加载成功（MI50 显存用到 31.3 / 32 GB，Strata 自动设为同时 2 个请求）。
- 推理：写 `is_prime` 函数（162 token，7.4 秒，代码正确），`17*23` 回答 391；**解码平均约 60 tokens/s，峰值约 78**。上游的社区报告是 2 张 MI50 16 GB 跑同一个模型约 50 tok/s。
- 停止约 6 秒，MI50 显存从 31352 MiB 回到 10 MiB。
- **图片**（上游文档写着 gfx906 “没做过”）：Coder 带图片重新准备后（补下 `mmproj-Qwen3.8-Flash-Next-BF16.gguf`），32 GB 显存下 Strata 选了 **GPU 读图器 `strata-vision-hip`**，测试图回答 “A red circle and a blue square are shown above the number 742.”，6 秒。
- API Key 和 Claude Code 的测试就是在这个版本上做的（见 CUDA 版实测）。
- **Qwen3.8-Flash-Next IQ3_XXS（上游首推的 ISTA-DASLab 版本，75.8 GB）**，2026-11-15 实测：hf-mirror.com 下载约 5 分钟 + 校验 3 分钟，进共享模型库；加载 276 秒（第一次从机械硬盘读 79 GB），128K 上下文、同时 2 个请求。

  | 测试 | 用时 | 结果 | 生成速度 |
  |---|---|---|---|
  | 写 `is_prime`（加载后第一个请求） | 28.8 秒 / 244 token | 正确 | 约 45 tok/s |
  | 鸡兔同笼（35 头 94 脚） | 5.3 秒 / 126 token | 鸡 23、兔 12，正确 | 约 47 tok/s |
  | 800 token 长输出 | 28.4 秒 | 全用在“思考”上，正文为空（模型习惯；放大输出上限即可） | 峰值 58，平均约 40 tok/s |
  | 4237 token 的长提示词 | 16.7 秒 | 正确回答 “OK” | 读入约 **436 tok/s** |

  和 Coder IQ1_M 比：生成慢一些（平均约 40 对 60 tok/s），但量化精度更高，适合日常聊天和推理；Coder 适合写代码。
- **没有实测**：MI60 和 Radeon VII（同一指令集，没跑过）、多张 gfx906 卡。DFlash2 草稿模型能用，但不比 MTP 快（见“补测”）。

### gfx906 上的 DeepSeek V4.1（2026-11-16，0.2.13-cob.* 的历史记录：本包移植，上游没有；0.2.22 起去掉）

下面是 0.2.13 时的做法和测量，留作记录。移植的补丁在 git 历史里（`packaging/fnos/gfx906/patches/0002-dsv41-on-gfx906.patch`，提交 4ea5a835）。

**怎么做的**：上游给 AMD 写的 DeepSeek 引擎只编给 RDNA 系列（wave32，如 R9700）。MI50 是 wave64，主引擎能跑靠的是 gfx906 兼容层：把一个 64 线程的 wave 当成两个 32 线程的 warp，CUDA 的 shuffle / ballot 都按 32 线程模拟。`gfx906/patches/0002-dsv41-on-gfx906.patch` 让 DeepSeek 引擎也走这条路：

- `src/dsv41` 里所有 `defined(STRATA_USE_HIP)` 改成 `(defined(STRATA_USE_HIP) || defined(STRATA_HIP_GFX906))`：走上游给 AMD 写的那套分支（FP8 / BF16 用普通算术转换、不用 NVIDIA 的 `globaltimer` 汇编和 `mma.sync`、`nvcuda::wmma` 等）。WMMA 矩阵核心的代码都有 gfx11 / gfx12 的架构条件，在 gfx906 上自动退回普通实现。
- CMake 允许 `STRATA_BUILD_DSV41` 和 `STRATA_HIP_GFX906` 一起开，DeepSeek 的目标和对拍测试按 HIP 编译，强制引入上游的 `include/strata/dsv41/hip_extra.h`（另补 `cublasSgemm`、`cudaDevAttrIntegrated` 两个映射，并按兼容层用 hipBLAS v2 API）。
- `src/dsv41/ds4_gfx906_stubs.cpp`：RDNA3 的 WMMA 稠密矩阵乘在 gfx906 上回答“没有”，调用方照常用 hipBLAS（和 `wmma_gemm.cu` 在非 gfx11 构建里的写法一样）。
- `gfx906/build-engine.sh` 在单独的构建目录里编 `strata-dsv41`，放进同一个引擎组件（共用 ROCm 库），`BUILD.json` 标 `"dsv41": true`。它没有上游签名，所以 `launch.sh` 用 Control 的 `STRATA_DSV41_EXE`（“自己编的引擎”）指给它；组件里的 `BUILD.json` 写着 `archs: ["gfx906"]`，Control 据此认为 MI50 能跑 DeepSeek。

**正确性**（MI50 上跑上游自己的对拍测试，和 CPU / ggml 参考实现比）：

| 测试 | 内容 | 结果 |
|---|---|---|
| `ds4_iq_test` | i-quant 专家（IQ1_M、IQ2_XS/S、IQ3_XXS/S、IQ4_XS）的单 token、批量、CPU 通道 | 全部在上游的容差内，`ALL OK` |
| `ds4_tq_test_portable` | trellis 专家（TQK4X/5X/4T/5T） | `ALL OK` |
| `ds4_dq_test`（`tests/dsv41/run_dq_test.sh`） | 16 种稠密权重类型 × 新旧内核 × rows / gguf / gemm / mv 路径 | 161 项结果全部 `fail=0`，没有崩溃、没有设备错误 |
| `tools/dsv41/smoke.py` | 2.00bpw 整个模型出 16 个字 | “The capital of France is Paris.”（第一次从机械硬盘读，334 秒） |

**在应用里实测**（cob.12，模型在共享模型库，机械硬盘 RAIDZ3）：

| 模型 | 安装（文件已有） | 加载 | 结果 |
|---|---|---|---|
| ISTA-DAS 2.00 bpw | 296 秒（含 Strata 自己的出字测试） | 272 秒，MI50 显存用满（2864 / 15360 个专家在卡上，其余 108 GB 由 CPU 从模型文件里读） | **约 0.4–0.5 tok/s**：内存只放得下 30 GB 最常用的专家，其余每个字都要从机械硬盘现读（CPU 只用了约 11%，在等硬盘）。非流式请求 5 分钟后报 `fetch failed`（见下） |
| **ISTA-DAS-Coder** | 60 秒 | **55 秒** | 写 `is_prime` 两次都正确：第一次 34 秒（第一个字 6 秒，之后 **4.9 tok/s**），第二次 15 秒（**8.4 tok/s**）；鸡兔同笼“鸡 23，兔 12”正确，42 秒。引擎统计解码平均 2.6 tok/s、读提示词 7.5 tok/s |

同一个 Coder 包在 RTX 3060（12 GB）上是 2.3–3.2 tok/s（见“已知问题”里 DeepSeek 一条）：MI50 显存大，放在卡上的专家多，所以更快。**想用 DeepSeek 选 Coder**；2.00 / 2.25 bpw 要把模型放到 NVMe 上才有可用的速度。

**Coder 的专家全在显存和内存里时**（2026-11-16 复测）：加载时 NAS 有 80 GB 可用内存，引擎自动把显存放不下的 41.2 GB 专家全部复制进内存（`--mmap-experts auto`，18.7 秒），显存 25.2 GB，加载 49 秒。上一次加载时只有约 30 GB 空闲，它只拿了 13.6 GB 内存放专家，其余从机械硬盘现读。ZFS 的读缓存（ARC）会自己让出内存（32 GB 缩到 4 GB），不用改系统设置。

| 测试（应用里，流式） | 结果 |
|---|---|
| 写 `is_prime` | 9.9 tok/s；再问一次 5.5 tok/s，都正确 |
| 鸡兔同笼 | 4.9 tok/s，正确 |
| LRU 缓存类（600 token） / 300 词说明（400 token） | 3.2 / 2.6 tok/s |
| 读提示词 | 30–43 tok/s（上一次 4–7） |

**慢在哪**：直接运行引擎（`strata-dsv41 --n 256`，提示词 17 token）加 `DS4_PROF=1`，三次 4.2–5.0 tok/s，每个 token 约 200 ms：

| 阶段（GPU 上每个 token） | 时间 |
|---|---|
| attention（含等 Engram） | 144–154 ms |
| 等 CPU 算专家 | 21–44 ms |
| routing + 共享专家 | 11–13 ms |
| 专家 gate/up、down 等 | 约 10 ms |

- **Engram 表在机械硬盘上**：DeepSeek 的 n-gram 表是一个 110 GB 的文件（`deepseek-v4.1-flash-shared/DeepSeek-V4.1-Flash-Engram-IQ4_NL.gguf`，Coder 和 2.00 bpw 共用），内存放不下。每个 token 要随机读约 47 行，在 RAIDZ3 上 110–150 ms，其中约 100 ms 和计算重叠不上，只能等。Engram 用在第 1 层和第 14 层，等待落在这两层的 attention 阶段里，所以 attention 显得很慢（这一点是看代码推出来的，没有单独测）。短回答、重复的提问更快（9.9 tok/s），是因为那些行已经在缓存里了。
- **专家计算不是瓶颈**：CPU 算一个专家 0.4 ms，每个 token 在 CPU 上的专家约 20%。
- **上游的单卡解码加速帮不上**：它的作用是把 CPU 那部分专家经 PCIe 搬到 GPU 上算。在 MI50 上用环境变量强制打开（`DS4_STREAM=1 DS4_STREAM_WIN=1 DS4_LAND=1 DS4_STREAM_ZC=1 DS4_IQ1S_ROWS=1`），引擎能跑、不出错，但搬一个专家要 1.7–2.2 ms，比 CPU 自己算（0.4 ms）慢得多；引擎自己的对比是慢 5.9% 和 74%，然后自动不再搬。结果 4.43 tok/s，比不开（4.68）还慢一点。原因之一：**这台 NAS 的 MI50 插在走芯片组的 PCIe 4.0 x4 上**（根端口 `00:1b.0`），带宽只有 x16 的四分之一。
- **逐个 GPU 函数的耗时**（`rocprofv3 --kernel-trace`，64 个 token，约 10 万次 GPU 函数调用）：GPU 占用率 98%，但每个 token 有 92 ms 是 `wait_seq_kernel` 在 GPU 上原地空转，等 CPU 算完它那份专家（这次运行时 NAS 可用内存只剩约 20 GB，部分专家又从机械硬盘读，所以等得比平时 21–44 ms 长）。真正在计算的 GPU 函数每个 token 约 44 ms，其中矩阵运算约 25 ms：

  | GPU 函数 | 每个 token | 说明 |
  |---|---|---|
  | `mv_kernel<13>`（Q5_K 稠密矩阵乘） | 16.6 ms | attention 的 `wq_b` / `wo_a` / `wo_b` 等投影；5.3 GB 权重约合 300 GB/s，MI50 实际能到 700–800 GB/s |
  | 专家 gate/up/down（IQ 格式） | 约 6 ms | |
  | 其余几十个小函数 | 约 20 ms | 归一化、路由、稀疏注意力等 |

  点积已经用的是 gfx906 的硬件指令（`v_dot4_i32_i8`，在 `include/strata/platform/hip_compat/strata_hip.h`）。MI50 没有矩阵核心（MFMA 从 MI100 才有），能优化的是用点积指令重写这些函数：Q5_K 矩阵乘有望提速到 2–2.5 倍，每个 token 省约 10 ms，整体只快 7–10%，本包没有做。等 CPU 和等 Engram 才是大头。
- **和 Qwen3.8 差这么多，主要是模型结构**：DeepSeek 多一张 110 GB 的 Engram 表（每个 token 都要查），注意力更宽更复杂（64 头 × 512 维，加压缩缓存和稀疏索引），专家一共 66 GB，比 MI50 的显存大一倍。上游在自己推荐的环境（RTX 3060 + NVMe）里，DeepSeek 2.00 bpw 也只有 6–9 tok/s，而同一张卡跑 Qwen3.8 是 35–40 tok/s。**MI50 上日常请用 Qwen3.8**（Coder IQ1_M 约 60 tok/s，IQ3_XXS 约 40–47 tok/s）。
- **能提速的办法**：把 110 GB 的 Engram 文件放到固态上（估计每个 token 能省约 100 ms，接近翻倍；没测）；把 MI50 换到 CPU 直连的 x16 槽（加载、读提示词更快，搬专家也可能变得划算；没测）；为 gfx906 优化 attention 内核（要改引擎，收益不确定）。

**限制**：

- 上游有一项单卡解码加速只给 NVIDIA（日志：`the one-GPU decode path ... off (not NVIDIA + one GPU)`），在这台 NAS 上强制打开反而慢一点（见上面“慢在哪”）；DSpark 草稿在专家远多于显存时自己不加载（CUDA 版也一样）。
- **非流式请求超过 5 分钟会失败**（`{"error":{"message":"fetch failed"}}`）：宿主转发 `/v1` 时等响应头最多 5 分钟，引擎其实还在出字。慢模型请用流式（`"stream": true`，Claude Code、Codex、OpenCode 和网页聊天都是流式）。这是上游宿主的行为，CUDA 版一样。
- 没有测（DeepSeek 在这台 NAS 上太慢，不再测）：DeepSeek 的读图、多张 gfx906 卡、MI60 / Radeon VII、长上下文。

**和 ComfyUI（gfx906）共用一张卡**：Strata 加载模型后几乎占满 MI50 的显存，这时 ComfyUI 出图会显存不足；反过来也一样。两个不要同时用，或者在 Strata 里卸载模型（停止应用也行）。

## 构建

从 `0.2.27-cob.2` 起，FPK 里的同内容、同权限引擎动态库以硬链接保存。各引擎保留自己的文件路径和组件清单。首次安装或升级时，随包安装的引擎也会用 Control 的去重逻辑复用组件目录里已校验的文件。文件系统不支持硬链接时保留独立副本。

gfx906 的 `0.2.27-cob.3` 增加 Qwen4-35B-A3B GGUF 引擎。模型页提供 Unsloth 的 GGUF 量化。命令行可用 `--family qwen4-35b-a3b --model UD-IQ3_XXS` 指定社区在 Radeon VII 验证过的量化。Compact、Balanced 和 Ultra 使用独立的 `.strata` 程序，gfx906 包未包含该程序。模型文件在安装模型时另外下载。

```bash
# CUDA 版：在 v0.2.28 源码工作树上用 CUDA 13 工具链构建两个组件。
OUT=/path/to/cuda-main tools/packaging/build_cuda_linux.sh
OUT=/path/to/cuda-qwen4 SHAPE=q4_lite tools/packaging/build_cuda_linux.sh
# 在 fnOS 打包分支上使用刚编好的组件。
CUDA_ENGINE_COMPONENT=/path/to/cuda-main/0.1.75.0-linux-x86_64-cuda-cuda13 \
    CUDA_QWEN4_COMPONENT=/path/to/cuda-qwen4/0.1.75.0-linux-x86_64-cuda-cuda13 packaging/fnos/build.sh

# gfx906 版：在有 Docker 的 x86_64 Linux 上编。默认源码是上游 209be8e61（0.1.75.2），一次编主引擎、Inkling、Hy4；
# Qwen4 GGUF 用 q4_lite 几何另编一次（INKLING=0 HY4=0 跳过两个专用引擎）。
APT_MIRROR=http://mirrors.ustc.edu.cn PIP_MIRROR=https://mirrors.cloud.tencent.com/pypi/simple \
    packaging/fnos/gfx906/build-engine-docker.sh /path/to/work
cp -a /path/to/work/out/components /path/to/work-main   # 第二次会清掉 out/components
SHAPE=q4_lite INKLING=0 HY4=0 packaging/fnos/gfx906/build-engine-docker.sh /path/to/work
# 再打 fpk：dist/strata-gfx906_<版本>_amd64.fpk
V=0.1.75.2-linux-x86_64-hip-gfx906
VARIANT=gfx906 ENGINE_COMPONENT=/path/to/work-main/engine/$V \
    INKLING_COMPONENT=/path/to/work-main/shapes/inkling2/engine/$V \
    HY4_COMPONENT=/path/to/work-main/shapes/hy4/engine/$V \
    QWEN4_COMPONENT=/path/to/work/out/components/shapes/q4_lite/engine/$V packaging/fnos/build.sh
```

`build.sh` 需要 Node 24.12+、python3、curl、`fnpack`（`~/.local/bin/fnpack` 或 `FNPACK=` 指定）、网络。两个变体的工作目录在 `packaging/fnos/build/<变体>/`，下载缓存共用 `packaging/fnos/build/cache/`。版本号形如 `0.2.34-1`（上游版本加本地小版本，见下面“版本号的写法”）。`HOST_REF` 决定网页宿主源码，`UPSTREAM_TAG` 决定 Control 的下载来源，`ENGINE_TAG` 决定默认 CUDA 主引擎与 Qwen4 的下载来源，`SHAPE_TAG` 决定 Inkling、Ling 和 Hy4 的下载来源。省略 CUDA 组件目录时，脚本下载并核对上游发布文件的 SHA-256。提供目录时，脚本核对目录中的组件清单及文件摘要。换上游版本时也要核对 `fnos/manifest` 的版本和打包补丁。

```bash
packaging/fnos/tests/test_proxy.sh             # 认证代理（用户名密码、/v1 的 API Key（Strata 自己的）、转发、打开网页时的令牌、流式、WebSocket、HTTPS），42 项
packaging/fnos/tests/test_settings.sh          # 安装 / 设置向导的处理（“保持不变”；更新安装时不用重放的向导答案覆盖现有设置和密码），15 项
packaging/fnos/tests/test_context_fallback.sh  # Qwen3.6 上下文自动降档的判断，11 项
packaging/fnos/tests/test_models_dir.sh        # 模型目录的选择（授权目录；gfx906 版授权 Model/Strata 本身），12 项
packaging/fnos/tests/test_port_base.sh         # 两个应用的引擎端口段，设置里的端口优先，5 项
packaging/fnos/tests/test_launch_engine.sh     # 升级时替换内容变了的同版本引擎组件、清掉 0.2.13 留下的 DeepSeek 引擎和 llama.cpp 链接，8 项
packaging/fnos/tests/test_launch_lifecycle.sh  # 两个变体的宿主端口、宿主退出自动重启、停止和启动失败时不留代理 / 宿主，11 项
packaging/fnos/tests/test_gpu_vendor_control.sh # Control 的显卡列表只留本变体厂商的卡，5 项
packaging/fnos/tests/test_inkling_dspark.sh    # gfx906 上 Inkling 的草稿参数（Control 补丁 0007 + launch.sh），7 项
# 都不需要 GPU / 飞牛
```

## 版本号的写法（2026-12-10 起）

版本号写成 `<上游版本>-<小版本>`，如 `0.2.29-1`、`0.2.29-2`，换上游版本后小版本从 1 起。这是 Cob 自己维护的版本，只是号里不带 `cob` 字样。

原因：飞牛应用中心（`trim_app_center` 的 `trimpkg.CompareVersion`，反汇编核对过）把版本号按 `.` 切开，每段转成整数，转不了的段算 0；最后一段里如果有 `-`，再切一次。所以以前的 `0.2.29-cob.1` 被读成 `0.2.0.1`，比已安装的 `0.2.28-cob.2`（`0.2.0.2`）还旧，手动安装时提示“已安装相同或更高版本”。0.2.13、0.2.22、0.2.27、0.2.28 换上游版本时都得先卸载，也是这个原因。`0.2.29-1` 被读成 `0.2.29.1`，能从任何旧的 `-cob.N` 版本直接升级。

## 目录

```
build.sh                  构建脚本（VARIANT=cuda|gfx906）
tools/make_icon.py        两个变体的应用图标（厂商色 + 厂商名）
gfx906/                   gfx906 引擎的构建：build-engine-docker.sh（宿主侧）、build-engine.sh（容器里）；patches/（引擎源码补丁）
patches/                  宿主补丁（0001-gpu-vendor、0002-no-online-updates、0003-q36-context-fallback、0004-engine-port-base）；patches/control/ 是 Control 的补丁（0001-backend-from-package、0003-gpu-vendor、0004-shape-engine-installed、0005-inkling-hf-endpoint）
fnos/                     fpk 骨架（@APPNAME@ 等占位符由 build.sh 替换）
├── manifest, config/     应用清单；privilege（应用用户 strata + video/render 组）、resource（共享文件夹、防火墙）
├── cmd/                  生命周期脚本（start/stop/status、安装/配置/升级/卸载回调）
├── wizard/               安装 / 设置 / 卸载向导
└── app/                  → /var/apps/strata/target
    ├── bin/launch.sh     环境（按 bin/variant.env 区分变体）、宿主机 NVIDIA 驱动库链接、宿主崩溃自动重启
    ├── bin/proxy.mjs     认证反向代理（HTTP / SSE / WebSocket；HTTPS 同端口）
    ├── bin/tls-cert.mjs  自签名证书（纯 Node）
    ├── bin/strata        终端命令入口（sudo 运行，切到应用用户和应用的环境）
    ├── bin/set-password.mjs   网页密码（scrypt）
    └── ui/               飞牛桌面入口（直接打开网页端口）
tests/test_proxy.sh       认证代理的本地测试
build/                    构建缓存（不入库）；成品在仓库根目录的 dist/（不入库）
```
