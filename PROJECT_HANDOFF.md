# 当前版本交接

更新时间 2026-12-10。继续沿用 [目标设计](docs/WATCH_PRODUCT_DESIGN.md)。本机安装与配置入口见 [Mac 接手与真机验证](docs/APPLE_DELIVERY.md#mac-接手与真机验证)。

- [PR #1](https://github.com/Weihao-Zhou03/personal-research-agent/pull/1) 继续使用 `codex/watch-capture`，保留阶段提交，暂不合并。
- Mac 验证源码 `094e956392971c9108a4aa96404e73e9a8b7669a`。本机 Xcode 27.2 通过无签名 Watch 模拟器编译、wrapper 归档及 13 项检查。Node 135 项、Swift 30 项、Python 工具 17 项通过。`4438940` 的后端和 Watch 无签名 CI 均通过。 [逐项验证](docs/VERIFICATION.md#2026-11-23-mac-本机验证)
- Mac 浏览器用隔离 SQLite 与真实本机 ThinkFlow 完成导入、提问、引用核对、编辑及确认写回。q13 重放历史响应，在修订 2 补上「单用户串行」；重复确认仍为一份已核对文档。q32 用受控 HTTP 超时复现单次请求、用量未知、待人工核对。真实模型待 Mac 安全配置。 [逐项验证](docs/VERIFICATION.md#2026-11-23-mac-本机验证)
- 12 月 10 日，Mac 和 iPhone Safari 的隔离局域网 HTTPS 均收到 HTTP 200。iPhone 截图的请求 ID 与网关一致，Safari 仍标示「不安全」。Personal Team 续签版在 Apple Watch Series 12（watchOS 27.2.1）安装和启动成功。临时诊断包记录常规连接下 `NSURLErrorDomain -1004`，关闭 iPhone 蓝牙和 Wi‑Fi、保留 Watch Wi‑Fi 后得到 `-1001`（超时）。两轮网关均无对应设备 TCP 建连。待定位 Watch 到 Mac 的请求路径，之后再验证应用配对、中文输入、离线保存和恢复去重。 [局域网验证](docs/VERIFICATION.md#2026-12-10-局域网-https-联调)
