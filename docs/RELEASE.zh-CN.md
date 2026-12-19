# 发布与验证
- [项目发布页](https://github.com/lilei9370-glitch/LaunchpadReplica/releases) · [安装与权限](INSTALL.zh-CN.md) · [操作手册](MANUAL.zh-CN.md)
- v0.1.0 的下载名是 `LaunchpadReplica-0.1.0-macos-arm64.zip`，配套 SHA-256 文件为 `LaunchpadReplica-0.1.0-macos-arm64.zip.sha256`。这是 **未 Apple 公证预览**，提供给明确理解该限制的测试者。它不是 Apple 审核的安装包；哈希不能替代公证。
- 源码自构建：用已安装命令行开发工具的 Mac 执行 `Scripts/build.sh`。可选 `OUTPUT_DIR` 和 `BUNDLE_ID`；默认 ID 为 `org.launchpadreplica.app`。只验过 Apple 芯片的 macOS 27.3 真机。
- 将来发布 Apple 公证的下载包时，用维护者自己的 Developer ID Application 身份传入 `SIGN_IDENTITY` 构建，走 Apple 正常签名、公证、贴票流程并执行 `Scripts/verify-distribution.sh`。不要把证书私钥、团队账号、真实用户布局或测试文件放进仓库。项目脚本不自动提交公证、不改 Gatekeeper。
