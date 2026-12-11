# 当前版本交接

更新时间 2026-12-11。当前优先试装 [iPhone 版研究随记](docs/APPLE_DELIVERY.md#iphone-本地试装)。Watch 后续验收沿用 [目标设计](docs/WATCH_PRODUCT_DESIGN.md)。

- [PR #1](https://github.com/Weihao-Zhou03/personal-research-agent/pull/1) 继续使用 `codex/watch-capture`，保留阶段提交，暂不合并。
- iPhone 原生入口 `ResearchPhone` 使用既有设备配对、离线队列、资料问答和简报接口。源码 `d64608dda1acc4d183c1e243cb08059fdbd3945d` 通过 iPhone 模拟器及设备架构无签名编译、Watch 模拟器编译及归档检查。Node 135 项、Swift 30 项、Python 工具 17 项通过。重新登录 Xcode 后 Personal Team 签名和 iPhone USB 安装通过，真机应用列表确认「研究随记」0.2.0。首次启动被系统安全检查拒绝，待用户在 iPhone 核对开发者信任提示，然后重试启动与真机 HTTPS。 [iPhone 验证记录](docs/VERIFICATION.md#2026-12-11-iphone-优先试装)
- Mac 浏览器用隔离 SQLite 与真实本机 ThinkFlow 完成导入、提问、引用核对、编辑及确认写回。q13 重放历史响应，在修订 2 补上「单用户串行」；重复确认仍为一份已核对文档。q32 用受控 HTTP 超时复现单次请求、用量未知、待人工核对。真实模型待 Mac 安全配置。 [逐项验证](docs/VERIFICATION.md#2026-11-23-mac-本机验证)
- Watch 原试装包已安装并启动。Watch 直连 HTTPS 和经 iPhone 中继均待验证，本轮优先验收 iPhone 助手。 [局域网与中继记录](docs/VERIFICATION.md#2026-12-11-现有局域网替代路径)
