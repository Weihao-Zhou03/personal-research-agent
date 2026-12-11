# 验证记录

PR [#1](https://github.com/Weihao-Zhou03/personal-research-agent/pull/1)。2026-10-21 的程序与 CI 基线为 `5e874f40a208ebee6f1fb11400e9950efaeb0828`。以下各轮结果按实际源码和运行环境记录。

## 2026-12-11 iPhone 优先试装

本轮代码 `d64608dda1acc4d183c1e243cb08059fdbd3945d` 新增独立的原生 `ResearchPhone`，复用设备范围权限、Keychain、持久待发送队列，以及已有的资料问答与简报接口。iPhone 展示短简报和引文编号。完整证据、修订及确认写回继续使用资料库网页。

| 检查 | 实际结果 |
| --- | --- |
| 自动测试 | Node 24.19.0 的 135 项、Swift 30 项、Python 工具 17 项通过。 |
| 无签名编译 | Xcode 27.2 的 iPhone 模拟器与通用 iOS 真机架构均编译通过，设备架构产物包含「研究随记」可执行文件。Watch 模拟器编译、原 wrapper 归档及 13 项结构检查通过。 |
| iPhone 开发签名 | CoreDevice 显示 iPhone 15 Pro Max / iOS 27.3 已经通过 USB 连接且开发者模式已开启。初次签名报 `No Accounts` 和缺少 iPhone 开发描述文件。用户登录 Xcode 后续试通过，核对 `codesign --verify --strict`、bundle ID、成品 HTTPS 配置、目标 iPhone 与开发权限。签名的应用标识、团队标识和调试权限与描述文件相符。描述文件有效至 12 月 18 日 00:40 EST。 |
| iPhone 安装与启动 | CoreDevice 安装返回 success，设备应用列表确认「研究随记」0.2.0。通过 CoreDevice 首次启动返回 10002，底层 `SBMainWorkspace` 安全检查拒绝。待用户从主屏幕打开并核对开发者信任提示，再验证启动。 |
| iPhone 真机验收 | 原生 App 的局域网 HTTPS、配对、中文输入、离线保存、恢复去重、实际问答未运行。模型继续由用户在 Mac 的管理界面配置。此前 iPhone Safari 的诊断在下方单独记录。 |

## 2026-12-11 现有局域网替代路径

| 检查 | 实际结果 |
| --- | --- |
| 同网链路本地 IPv6 | 00:13 EST 通过 Bonjour 公告仅指向 Mac 链路本地 IPv6 的名称，测试 TLS 入口只绑定该链路地址，诊断代理转到原隔离后端。Mac 经 IPv6、名称解析和证书校验收到 HTTP 200。Watch 使用同一临时签名诊断包请求该名称得到 `NSURLErrorDomain -1001`，IPv6 入口无该次 TCP 或 TLS 记录。IPv6 入口与公告已关闭，原 Watch 试装包重新安装和启动通过。 |
| iPhone 只读中继原型 | 基于 `55578c244c36c949cae1186103ea7edb78a9ea10` 的本机副本编译「研究联调」。Watch 用 Watch Connectivity 向已配对 iPhone 发固定的诊断命令，iPhone 只请求 Mac 的 `GET /api/v1/diagnostics` 并回传版本和请求 ID。Xcode 的 iOS 真机架构无签名构建通过，已核对 iPhone 可执行文件、内嵌 Watch 可执行文件、bundle 关联和局域网权限说明。尚未签名、安装或从真机执行中继。此路径验证的是经手机转发的诊断，Watch 独立 HTTPS 与应用功能矩阵仍待验证。 |

## 2026-12-10 局域网 HTTPS 联调

使用 `9ea043ba8f54ae2461626368e8c3624f71f977c9` 启动新的隔离 SQLite 空间。Node 后端仅监听 loopback，TLS 入口仅绑定 Mac 的私有 IPv4 地址并校验来源子网与 Host。使用短期测试 CA 签发包含该 IP 的服务端证书。证书和网络配置保留在本机，网关无公网入口。

| 检查 | 实际结果 |
| --- | --- |
| Mac HTTPS | curl 使用本次 CA 校验证书和 IP，`GET /api/v1/diagnostics` 返回 HTTP 200、版本 `0.2.0` 和 request ID。无测试 CA 的客户端拒绝连接，不匹配的 Host 返回 403，未认证的管理 API 返回 401。恢复进程后重复诊断通过。 |
| 设备信任 | CoreDevice 配置描述文件清单确认 Watch 和 iPhone 均安装仅含测试 CA 公钥证书的配置描述文件。用户随后确认已在 iPhone 开启完全信任。 |
| iPhone Safari 对照 | 安装描述文件前，网关记录局域网 TCP 建连，TLS 握手收到 `CERTIFICATE_UNKNOWN`。用户确认在 iPhone 开启完全信任后，23:20:53 EST 的 Safari 诊断 JSON 显示 `schema_version` 为 `1`、版本 `0.2.0`、请求 ID `req_0022db80-8f04-4932-9687-05fd67633ead`。网关核对该 ID 经过 TLS 并返回 HTTP 200。截图地址栏仍标示「不安全」，仅验收该手机到网关的诊断响应。 |
| Watch 续签 | 原 Personal Team 描述文件 11 月 30 日已到期。首次续签因 Xcode `No Accounts` 退出 65。用户重登 Apple Account 后，在 `146bdf5061522a86e86daac692a0943eec6ae480` 上签好开发包，构建成功，`codesign --verify --strict` 通过。已核对成品 HTTPS origin、目标 Watch 包含在开发描述文件内，有效期至 12 月 17 日 22:42 EST。 |
| Watch 安装与启动 | iPhone USB 连接恢复后，Watch 初次重连和安装分别返回 CoreDevice 4000、4016。Watch 恢复本地网络开发连接后，向真机安装已续签的局域网包成功，CoreDevice 返回应用启动进程，Device Hub 实际显示「研究随记」0.2.0。 |
| Watch HTTPS 诊断 | 在真机的「设置与连接 → 读取真实服务响应」发起请求。系统提示该应用蜂窝数据已关闭，保持关闭。23:03 EST 在 Watch 安装测试描述文件后重试，23:08 EST 在两台设备安装后重试，23:12 EST 在用户确认 iPhone 完全信任后重试，均显示 `NETWORK_UNAVAILABLE`。网关在这些 Watch 重试窗口内无设备 TCP、TLS 或 HTTP 记录，暂无 Watch 请求 ID。Mac 同轮对照返回 200 和版本 `0.2.0`。Watch 的系统日志流未返回记录。 |
| Watch 系统错误码 | iPhone 收到诊断后，于 23:22 EST 重新启动既有开发版并复测，Watch 仍显示 `NETWORK_UNAVAILABLE`。基于 `10f732eeca0e8f58332da2daaed9d2692ddbd3d8` 的本机副本构建、签名并安装临时诊断包。该包在诊断失败时额外显示错误域和整数码，并支持通过启动参数执行同一诊断入口。签名验证和真机安装通过。23:24 EST 用该包从真机得到 `NSURLErrorDomain -1004`（无法连接主机）。`devicectl --console` 已收到应用的诊断输出，随后在等待应用退出时达到命令超时。对应时段网关无设备 TCP、TLS 或 HTTP 记录，暂无 Watch 请求 ID。临时包保留原 URLSession 信任验证，调试改动仅在本机。 |
| Watch 直连 Wi‑Fi 对照 | 23:43 EST，用户确认 iPhone 在系统设置中关闭蓝牙和 Wi‑Fi，USB 仍连接，Watch 的 Wi‑Fi 保持开启。CoreDevice 显示 Watch 的开发连接为 `localNetwork`，iPhone 为 `wired`。使用同一临时诊断包发起请求，Watch 进程输出 `NSURLErrorDomain -1001`（请求超时）。网关未记录相应的 TCP、TLS 或 HTTP，未取得 Watch 请求 ID。Mac 对照再次返回 HTTP 200 和版本 `0.2.0`。目前无法确定 Watch 请求停在网关前的哪一段。 |
| Watch 双端口和路径观测 | 恢复 iPhone 的蓝牙和 Wi‑Fi 后，23:49 EST 安装本机构建的签名诊断包。从真机向同一 Mac 私有地址上的两个隔离 HTTPS 端口 `4443` 与 `8443` 发起诊断。两者在 Watch 均返回 `NSURLErrorDomain -1004` 和 POSIX `65`（`EHOSTUNREACH`），URLSession 指标无 TCP 建连和 TLS 时间戳，两侧网关均无设备记录。Watch 的 `NWPathMonitor` 同时报告 `unsatisfied`、`wifi=false`、`other=true`，这是应用当时的系统路径快照。Mac 使用同一 CA 对两个端口均收到 HTTP 200，应用防火墙查询为关闭。CoreDevice 开发隧道仍可用，其 IPv6 走独立虚拟接口。随后在 Mac 和 Watch 的设置中核对为同一 Wi‑Fi，用户也确认手表原已连接。 |
| 同网主机名对照 | 23:53 EST，使用 Bonjour 公告局域网主机名。在同一私有地址及 `9443` 端口，以同一张同时包含 IP 和 DNS SAN 的证书对照 IP 与 `.local` 名称。临时 Watch 签名包仅为该对照使用专用短期 CA 且按对应主机身份验证。Mac 由 Bonjour 解析名称并校验 TLS 后收到 HTTP 200。真机 IP 请求返回 `-1004`，`.local` 请求返回 `-1001`，两者窗口内网关均无设备 TCP、TLS 或 HTTP 记录，暂无 Watch 请求 ID。随后关闭两个对照网关及 Bonjour 公告，使用原签名包成功重新安装和启动 Watch 应用。 |
| Watch 功能流程 | 应用配对、中文输入、离线保存、恢复去重均未运行，先完成真机 HTTPS 诊断。 |

## 2026-11-23 Mac 本机验证

克隆时工作区干净，分支和 PR #1 的 head 同为交接提交 `3ca88c7722fabd54233f7553f1cc061c94c8e8f1`，PR 开放，base 为 `main`。Mac 验证源码阶段为 `094e956392971c9108a4aa96404e73e9a8b7669a`。该阶段增加无签名脚本的显式 Xcode 路径覆盖和服务启动时的隔离 ThinkFlow 地址。核对了历史 [后端](https://github.com/Weihao-Zhou03/personal-research-agent/actions/runs/39573171787) 和 [Watch](https://github.com/Weihao-Zhou03/personal-research-agent/actions/runs/39573171480) 的公开运行与步骤状态，均为成功；本次匿名日志 ZIP 请求返回 HTTP 403，历史归档检查 JSON 仍在仓库。

| 检查 | Mac 实际结果 |
| --- | --- |
| macOS / Xcode / SDK | Apple silicon，macOS 27.2.1 (26B131)，Xcode 27.2 (27B52)，Swift 6.4.2，iOS/watchOS 27.2 真机及模拟器 SDK。项目最低部署版本仍为 iOS 17 / watchOS 10。 |
| iPhone 真机 | iPhone 15 Pro Max，iOS 27.3 (24C5037i)。USB 连接，CoreDevice 显示已配对、开发者模式已开启、开发服务可用。 |
| Apple Watch 真机 | Apple Watch Series 12，watchOS 27.2.1 (24S132)。通过 Device Hub 的 `Pair Nearby Device…` 连接，CoreDevice 确认本地网络隧道已连接、已配对、开发者模式已开启、开发服务可用。`ResearchWatch` 可选择该真机为运行目的地。 |
| 自动测试 | Node 24.19.0 / SQLite 3.53.3，135/135；Swift 30/30；Python 工具 17/17。均为 0 失败。公开词法基准 30/30 有答案题全部召回必要证据，Recall@8 为 1.0。 |
| Watch 模拟器编译 | `BUILD SUCCEEDED`，XcodeGen 2.46.0。仅编译。 |
| 无签名 iOS wrapper 归档 | `ARCHIVE SUCCEEDED`，结构、bundle 关联、版本及合成 HTTPS 配置 13/13 通过。检查 JSON SHA-256 为 `4de7719f5afe9ee99451c9b99a7030d67b5ac7bc0c76383738e2ed3c0d0d446e`。 |
| 开发签名 | 预检最初因缺少 Team 退出 65。选择 Personal Team 后，首次 `CodeSign` 因钥匙串访问被拒绝返回 `errSecInternalComponent`；用户在 macOS 弹窗允许后重试，`BUILD SUCCEEDED`，`codesign --verify --strict` 通过。开发 profile 包含目标 Watch，签发与到期相隔 7 天，到期时间为 2026-11-30 12:34 EST。 |
| 真机安装 | `xcrun devicectl device install app` 返回 success；目标是 Apple Watch Series 12，开发包版本 `0.2.0`。安装后的独立应用列表查询超时，安装结果来自设备返回的安装回执。 |
| 真机启动 | `xcrun devicectl device process launch` 返回 success 并给出应用进程。 |
| Watch 真实 HTTPS 诊断 | 未运行。已安装开发包使用占位 origin，待配置受信且设备可达的测试地址。Mac loopback HTTP 返回版本 `0.2.0`、request ID `req_33f5e902-d2ba-4062-ad6e-8ffb499df3ff`。 |
| Watch 配对、中文输入、离线保存、恢复去重 | 分别未运行。先从 Watch 读 HTTPS 诊断，再按此顺序使用隔离合成资料。 |

用 `APPLE_CHECK_DEVELOPER_DIR="$(xcode-select -p)" APPLE_CHECK_OUTPUT="$PWD/apple/Generated/check-mac" bash scripts/apple-check.sh` 完成无签名流程。首次直接执行默认命令停在缺少固定的 Xcode 26.6。CI 继续使用原有默认路径。生成工程和日志留在本机的忽略目录。

本轮已推送的验证记录阶段为 `44389401a42519a5bbb5a2bacdf5e5ee79f9664a`，对应的 [后端 CI](https://github.com/Weihao-Zhou03/personal-research-agent/actions/runs/45225251333) 和 [Watch 无签名 CI](https://github.com/Weihao-Zhou03/personal-research-agent/actions/runs/45225251338) 均通过。

Watch 已签名、安装和启动的构建来自 `fa33dbd3edc932905df836ee4f9eddc9f3d19986`，使用 `ResearchWatch` Debug、自动签名和本机唯一的试用 bundle ID。签名记录和设备回执保留在本机工作目录；团队和设备标识留在本机。此次只安装 Watch 开发应用，iOS wrapper 证据仍为上面的无签名归档。

### 桌面浏览器与评测复核

使用隔离 SQLite、合成 TXT 和 Chromium 143.0.7499.4。Mac ThinkFlow 在 loopback 18437 用 Python 3.11.16 和 184 项锁定依赖启动，固定上游 `1eecae5d6e0423ee047702a5b9193ffb2f0ea6c3`，outputs 独立。使用 `THINKFLOW_SOURCE_ROOT=<固定上游路径> THINKFLOW_PORT=18437 <私有虚拟环境>/bin/python deploy/thinkflow-run-linux.py`，此 Mac 实测覆盖 ThinkFlow API。单独运行 `node scripts/smoke-thinkflow.mjs --base-url http://127.0.0.1:18437 --allow-write` 也通过了真实原文同步、两次不同修订读回及重复确认复用。

1. 在浏览器登录、绑定 ThinkFlow 并同步所选合成资料、上传 TXT、提交 q13。后台从 loopback 的 OpenAI 兼容替身获得已保存的历史 q13 响应，本轮真实外部生成 0 次。
2. 展开 E1 冻结原文，核对 Unicode 区间 `[0, 251)` 和正文 SHA-256。原文及完整报告均给出 300 份合成资料、单用户串行、50 次本地词法查询、中位 18 ms / P95 43 ms。历史简报标题和首条结论漏「单用户串行」；在浏览器补入两处并保存为修订 2。模型提示词与历史评测结果保留，真实模型重新生成待验证。
3. 先取消原生确认弹窗，确认 POST 和 ThinkFlow 文档均为 0；再确认修订 2，浏览器显示「写回已核对」。从实际 ThinkFlow 读回唯一文档，核对修订文字和正文哈希。再次确认复用同一意图，文档仍为 1。
4. q32 的历史评测在 90 秒后保存 `MODEL_REQUEST_UNKNOWN`，没有收到回答。Mac 用真实 loopback HTTP 收到 q32 请求后故意不返回，约 90,004 ms 后 UI 显示「待人工核对」和可能已产生用量。持久尝试记录为 1 次已发、0 次收到响应、`usage: unknown`、0 个结果。取消「明确重新研究」后刷新，状态与次数保留。此项覆盖超时处理，q32 的真实回答质量仍未知。

浏览器证据文件在本机工作目录 `work/browser-mac-verification.json`，SHA-256 `c8f7312edcbfaa05413632bc85c6e12872f636e133c2d5396a71e56635ba37f3`。浏览器确认由自动化操作。真实模型需在 Mac 管理页配置可达的兼容服务；本轮未使用 Windows 代理、旧数据、付费或公网部署。设备准备与后续入口见 [Mac 接手与真机验证](APPLE_DELIVERY.md#mac-接手与真机验证)。

## 2026-10-26执行方式与安装条件更新

用户改为由Codex主导自审与实施，不再等待另一个ChatGPT审查；当前选择先完成Windows电脑端试用，暂不购买或部署服务器/域名，不执行Apple付费、签名上传或合并。已有Watch/iPhone，型号与系统尚待确认；本地Mac和付费Apple会员均未具备。`APPLE_DELIVERY.md`补充官方免费Personal Team与GitHub/TestFlight的区别，未将免费安装方案标为实测成功。

本轮重新读取本地状态、PR #1与现有CI实际日志，确认PR开放未合并、程序仍为5e874f4。本轮只修改协作、交接和安装说明；自动测试、模型评测、真实服务及真机测试**未运行**。下列2026-10-21验证结果保留其原提交和边界；q13质量问题及人工支持度仍未解决，不因改由Codex主导而视为通过。

## 对照设计的当前状态

| 阶段 | 已实现与已执行 | 未验收部分 |
| --- | --- | --- |
| M0A | 基线差异/API/迁移契约、最小原生Watch、真实macOS云构建和无签名归档 | 已过该阶段代码/构建门槛 |
| M0B | 严格非秘密配置、实际归档核对、受保护main手动签名/导出/上传脚本、ASC状态及独立安装记录 | Apple账户/真实Team与bundle/profile/cert、签名、上传、TestFlight、Watch启动真实HTTPS响应均未运行 |
| M1 | SQLite/显式旧JSON迁移核验、owner认证/配对、固定身份与空间outbox、未知提交/重启/429、原文保存与独立索引、Web可见 | 后端/Swift替身测试不代替原生断网、听写、Keychain、磁盘错误或真机验收 |
| M2 | 不可变来源/语料、中文预分词FTS5/BM25与短词补召回、持久Ask/lease/预算/恢复、结构化简报/引用、只读Feed | 真实模型36题有1次结果未知；私人资料泛化及人工支持度仍待核对；Watch真实请求未运行 |
| M3 | 长报告/编辑修订、人工本地归档、独立写回意图/真实正文核对、账目保留、活跃WAL备份/新目录恢复 | 语义支持仍需人工；生产数据没有迁移；未做生产灾备切换 |
| M4 | Linux单机systemd/Caddy/私有env/每日7份备份、固定ThinkFlow Linux安装与真实隔离smoke、运行安装说明 | 没有常开主机/公网域名TLS/生产systemd/异机备份/目标Watch设备矩阵；电脑关闭后服务可用未验证 |

可选的embedding/向量融合、APNs、SmartStack、通用解析/OCR、联网搜索、本地生成模型及额外产品平台不在本轮实现范围。未通过M0B，不宣称原生交付完成。

## 自动验证与提交对应

| 检查 | 结果 | 对应源码/边界 |
| --- | --- | --- |
| Windows `npm test` | 135通过、0失败、0跳过 | `eb0ac87a76b88c8186fc9c978863f8e7d79308c4`之前同工作区完整执行；最后仅增加store:false，7项LLM测试另通过；最终完整跨平台CI见下方 |
| 后端Windows/Linux CI | 两个系统各135通过、0失败/跳过；公开词法Recall@8均1.0 | [run39573171787](https://github.com/Weihao-Zhou03/personal-research-agent/actions/runs/39573171787)，head为5e874f4 |
| Python `scripts/apple-tools-test.py` | 17通过 | 合成配置/profile/归档、stderr工具帮助、内部测试组/上传未知journal、清理边界；不访问真实Apple账户 |
| macOS Swift + Watch SDK | 30项Swift/17项Python通过；BUILD SUCCEEDED、ARCHIVE SUCCEEDED；13项实际结构/配置检查全true | [run39573171480](https://github.com/Weihao-Zhou03/personal-research-agent/actions/runs/39573171480)，head5e874f4，实际checkout同7c4f441 |
| 公开词法基准 | 36题中30有答案题Recall@8=1.0，必要事实全部召回；6无答案题也有相关候选 | 实际SQLite/FTS5；本机P95约2.3ms，仅12份小型合成资料；不证明模型拒答、引用支持或私人语料性能 |
| WSL日备+KB | 20通过 | 当时日备6+KB14；活跃WAL、新目录、历史引文/FTS、7份保留、失败不清旧、越界拒绝、锁；后续新增测试由最终CI覆盖 |
| 语法/内容保护 | JS语法、Python工具、bash -n、diff检查、附件hash通过 | 设计文件SHA256仍为0849edaf6df25707e1487198a269fd4dd909bc307c6e03ae49e8f3b613a85bba，与原附件相同 |

后端CI实际checkout为PR合并测试提交 `7c4f4410e0c9705425857a4c7ca8add1f8e87545`，其父为main基线f871d18与分支5e874f4；已通过GitHub API核对两者tree同为 `ea4950a2b4a517a89a072ae0d3944ece3c053f68`。记录这个合并测试提交不代表PR已合并。CI日志实际Node24.19.0、SQLite3.53.3；词法P95 Windows约3.78ms、Linux约3.28ms，仅本次小型合成基准。

测试使用真实SQLite/HTTP，模型与ThinkFlow故障注入通常为受控HTTP替身；它们不等于真实服务或设备测试。

自动覆盖的主要行为：原30项兼容保护；同步事务回滚；正文/时间精确保留；owner+operation幂等与删除tombstone；撤销/到期/范围/Origin/CSRF；响应头后断开及进程重启；独立Capture索引和坏模型配置隔离；中文恶意FTS输入与授权范围先过滤；来源失败不清旧/不可变历史证据；lease竞争/过期fencing/取消胜出；2次共享调用预算/429/未知usage；改修订hash冲突；写回失响应重启核对、重复/错hash冲突和不重复POST；删除不重置额度；恢复旧引用；迟到文件/401/旧刷新不能回灌私有Web正文。UI七项为实际脚本+合成DOM/网络边界，不是浏览器视觉验收。

复现：

```sh
node --version
npm test
python scripts/apple-tools-test.py
node eval/run-lexical.mjs --output lexical-eval.json
# 仅macOS/Xcode 26.6
bash scripts/apple-check.sh
```

## 真实服务闭环

已在干净源码 `5e874f40a208ebee6f1fb11400e9950efaeb0828` 执行：

```sh
node scripts/smoke-research.mjs --allow-generation --allow-write --local-proxy --output .runtime/research-smoke-5e874f4.json
```

报告原样保存到 `docs/ci/research-smoke-5e874f4.json`；SHA256 `e23cf946c847ef06b590961b56a6a98a84ae701f0dbbf87b2ef9666ba4f0d058`；working_tree_dirty=false。实际应用HTTP、SQLite、8317本机代理/gpt-6-luna、WSL18437真实ThinkFlow，原文全部公开合成。08:57:19.526Z至08:57:31.487Z约11.96秒；1次真实生成，usage840输入+343输出=1183 token，接受store:false。密钥只在请求内存，报告逐项排除凭据。

通过：直接导入保留空白；ThinkFlow实际资料读取与原子同步；HTTP模拟Watch配对；Capture201/重放200同ID及零模型索引；Ask202/重放200同ID、后台完成；冻结引文码点/正文hash核对；重复读Feed/状态/简报零新增模型；编辑修订2；显式程序确认/同意图重确认；真实原生文档创建和正文/metadata读回verified；人工GET reconcile不新增写入。保留合成笔记本 `local_1792573039523_b4d4a27c`、文档 `doc_50d0d488ed30`，临时应用和SQLite已清理。

该脚本明确使用程序模拟设备和人工确认动作，不是Watch真机或用户亲自审阅。未验证公网TLS、Keychain、原生outbox、常开主机或TestFlight。此前eb0ac87的干净SHA同链路也通过（1333 token），增加store:false后只重跑这一次完整smoke，没有为请求参数重复36题。

## 真实模型评测与遗留质量问题

`eval/lexical-cases.json`为12份公开合成教学资料、36题及必要证据；数字属于虚构材料。实际使用gpt-6-luna，没有将模型替身记作真实生成。四份原始报告与逐单元初审在 `eval/results/`、`eval/review-model-2026-10-21.json`，保留失败，不选择性删除案例。

- v1的30道有答案题完成；无答案题出现正确说明缺口却被应用额外的fact类型限制拒收。该限制超出设计§8.3，已最小修正；任何状态的fact/inference仍必须引用有效证据。提示词v2同时强调简报的条件、时间与合成属性。
- v2主32题+后续4题覆盖36：35 completed，q32一次调用90秒后needs_attention；已发结果未知、usage未知，未重发。6道无答案题5道正常说明不足，1道未知，不能记成6/6正确拒答。
- 30道有答案题预算截断前后必要证据Recall均1.0。实现团队内独立AI初审201个Watch/headline/fact/inference单元：199支持、2缺条件、0判为无支持；**这不是人工支持率，人工审查待完成**。q13简报标题和首条结论遗漏单用户串行条件，完整报告有条件，已明确留给集中审查。
- 已知完成任务耗时P50约8.08s/P95约16.82s；供应商已知响应attempt约8.06s/16.79s，不含Watch网络，不是纯推理或真机端到端测量。q32未知不塞入成功响应百分位。
- v2实际36已发调用，35次已知usage共82532 token，另1次未知不估0。留存v1/v2诊断与评测共80次已发调用、79次已知181716 token、1次未知；额外真实smoke和浏览器调用另计，没有假定货币价格。
- 首次代理尚未监听时还有36个连接尝试未收到响应，未记为成功模型评测；脚本随后增加只读连接预检和首个未知停止。评测不是生产每日额度账本，所有数据与owner都在隔离临时库。

评测保留执行时base SHA与working_tree_dirty=true，不能将工作区v2运行冒称为该base提交独立通过。最终代码CI和上述干净提交的真实smoke分别绑定明确SHA；不为抹掉dirty标记再消耗整轮模型额度。增加store:false后另做36题纯本地请求重建，实际证据ID全部不变、输入上界全部≤8000（0模型调用，`docs/ci/evaluation-transport-check.json`），只核对传输参数对上下文选择的影响，没有重测答案。真实私人语料、人工支持度和设备质量尚未验证。

## Linux、备份与常开边界

Ubuntu WSL2 x86_64独立私有目录完成固定ThinkFlow提交 `1eecae5d6e0423ee047702a5b9193ffb2f0ea6c3` 克隆、184项锁定Python依赖、npm ci/Vite build及重复安装；Node24.19.0、uv0.12.15官方下载包核验，Python3.11.16。端口18437与独立outputs，未使用用户8437/生产资料。`scripts/smoke-thinkflow.mjs`实际验证旧写回和新M3两修订写回/读回，生成替身1次、真实生成0；与上述全真实模型smoke分开记录。

实际发现固定上游source_manager.py:103在导入时.strip()，同步精确保留的是上游已存正文，无法恢复上游已删边界空白。没有改固定上游；Capture/本应用直接导入仍完整保留原文。

Caddy2.11.7官方包SHA-512核验、caddy validate=Valid configuration，未启动Caddy或申请证书。systemd255对私有unit副本语法校验exit0，仅把示例Node路径替换为本次便携路径；没有安装/启动生产unit。每日备份脚本通过Windows/WSL测试，实际生产timer/主机重启/异机备份未执行。部署步骤见 `deploy/README.md`；WSL随Windows关机而停，不是常开交付。

## 浏览器与Apple验证边界

浏览器实际操作已验证隔离4319管理页登录、TXT原文导入、HTML按文字显示、真实模型结果及引用显示、编辑保存新修订。归档确认之后浏览器自动化被原生confirm/CDP阻塞，未声称该浏览器点击完成归档；确认/写回由真实HTTPsmoke独立通过。最终隐私竞态用七项脚本VM交互验证，未重跑最终浏览器视觉、手机尺寸或真机界面。此前M1浏览器配对/撤销/重载会话也实际执行过，属于合成设备验证。

Apple最终CI实际Xcode26.6/build17F113、Swift6.3.3、watchOS SDK26.5；最低部署版本仍watchOS10。实际归档报告 `docs/ci/watch-archive-39573171480.json` SHA256为4de7719f5afe9ee99451c9b99a7030d67b5ac7bc0c76383738e2ed3c0d0d446e；13项检查含真正注入的合成API/bundle/version/build。工具帮助真实stdout=0、stderr=24217字节，两个支持检查true，报告 `docs/ci/xcode-tool-support-39573171480.json`。artifact ID12332993035，ZIP digest sha256:74df2fe9b73cf70e8ba1ffe26f33c343fa09c29e076e5139d0598a76db7f980f，计划2026-11-04到期；只含日志/JSON，未上传archive/IPA。仓库永久保留上述JSON。

Apple历史证据：首轮run39562283553失败于Swift泛型函数内嵌类型，修复后run39563062510在c8e0e32264b709963bd70f4be50449dc609eee98通过15项、build/archive及8项结构。run39567460679在196e2c4通过23项；run39571296244在f852510通过配置注入后的23项及17项工具测试。历史原始归档报告仍保留 `docs/ci/watch-archive-39563062510.json`。

未运行：实际Apple签名/导出/上传、ASC处理/测试组权限、Missing Compliance操作、TestFlight安装、目标Watch听写/Keychain/断网/切后台/电量/卸载重装/真实HTTPS请求。发布workflow只允许用户审查合并后，对受信main SHA另行明确授权并通过环境review gate执行；本轮没有启用授权变量或读取Apple Secrets。

## 后续验证与外部操作

1. Mac 配置可达的真实模型后，复跑同一隔离桌面流程并重新验 q13 简报。全评测人工支持度核查仍待完成。
2. 选定常开Linux主机及真实域名/DNS/TLS，按部署说明安装服务/私有备份；在目标主机配置可达模型服务。云主机的127.0.0.1不能访问Windows代理。
3. 用户确认目标 Watch 和 iPhone 的型号与系统，在 Xcode 登录 Apple Account、信任设备并启用开发者模式。先尝试本地试装，再按设计 §17.3 逐项记录。首次真实 HTTPS 响应至少记录版本和 request_id。
4. 若用户后续选择 TestFlight，再准备 Team、bundle、ASC App、签名材料和受保护环境。由用户决定合并并另行授权指定 main SHA 的签名上传，按 [分发说明](APPLE_DELIVERY.md) 记录处理、合规和安装结果。
5. 若切换现用数据，另行审查私有路径、停旧写入者、备份并显式迁移；本轮没有迁移或清除用户现有data，不自动合并PR。
