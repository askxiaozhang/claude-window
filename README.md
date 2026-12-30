# Claude Window

在 iPhone 上接着用 Linux 桌面里已经打开的 Claude 对话。手机负责排版和交互，Claude 在原来的桌面会话里运行。也可以用手机浏览器查看并操作同一扇窗口。

**Claude Window** is a self-hosted iOS and web companion for an existing Claude Desktop session on Linux. Read and reply on your phone while the desktop runs the conversation. Independent project, unaffiliated with Anthropic.

[安装指南](docs/setup.md) · [连接与安全边界](SECURITY.md) · [MIT License](LICENSE)

<p align="center">
  <img src="docs/home.png" width="30%" alt="原生新建对话页">
  <img src="docs/chat.png" width="30%" alt="原生对话正文">
  <img src="docs/history.png" width="30%" alt="侧栏与最近对话">
</p>

<p align="center"><sub>iOS 模拟器演示，使用虚构数据。界面语言以中文为主。</sub></p>

## 可以做什么

- **新建和续聊**　从侧栏切换最近或置顶的对话，按标题搜索，在手机上直接发出第一条消息。
- **本地阅读**　SwiftUI 用手机分辨率绘制文字。长对话可以滚动、调字号、复制文字。
- **单击发送**　发送前核对桌面窗口、会话、焦点和草稿。无法确认结果时保留提示，客户端不自动重发。
- **远程窗口**　复杂卡片、附件和模型切换可回到原窗口处理。网页版支持触控、缩放和高清文字覆盖。
- **随网络切换**　可只用局域网 HTTPS，也可配置 [Tailcat](https://github.com/tailscale/tailcat) 和 Tailscale 备用入口。仅在读取时尝试其他线路。

## 工作方式

```mermaid
flowchart LR
  I[iPhone 原生客户端] -->|局域网 HTTPS| N
  I -->|可选 Tailcat| G[私有网关]
  W[浏览器] -->|HTTPS| N
  I -->|可选 Tailscale| G
  G -->|回环或 SSH 隧道| N[Nginx 认证]
  N -->|Unix socket| B[Linux 窗口服务]
  B -->|AT-SPI 与 X11| C[已有 Claude Desktop 窗口]
```

服务读取当前窗口的无障碍树，为手机生成文字和导航数据。远程模式按需传输窗口画面。Claude 的登录状态与模型请求留在桌面端，手机收到的内容包括消息、标题、画面等敏感数据。手机与桌面操作同一个会话，请避免同时输入。

## 先试界面

在有完整 Xcode、XcodeGen、Go、Git 和 GNU Make 的 Mac 上执行以下命令。首次构建会从上游拉取固定版本的 Tailcat 并编译 XCFramework。

```bash
git clone https://github.com/askxiaozhang/claude-window.git
cd claude-window
bash scripts/ios.sh preview
open ios/ClaudeWindow.xcodeproj
```

选择 iPhone 模拟器，在 **Product → Scheme → Edit Scheme → Run → Arguments** 中添加 `-previewChat`。再加 `-previewNew` 查看新建页，或加 `-previewHistory` 查看侧栏。预览只提供示例内容，无法操作真实桌面。

**连接真实窗口**需要自己的 Linux 桌面或虚拟机、兼容的 Claude Desktop 安装、X11 合成环境、AT-SPI 和 HTTPS 入口。按[从 Linux 到 iPhone 的安装步骤](docs/setup.md)配置。只用网页版可跳过 Xcode 和手机配对。

## 适用范围

| 项目 | 当前行为 |
| --- | --- |
| 原生客户端 | iPhone，iOS 17 及以上，需自行构建签名 |
| 桌面端 | 针对 Linux X11 / Xpra 的特定 Claude Desktop 打包布局。未适配纯 Wayland、macOS 或 Windows 宿主窗口 |
| 消息历史 | 当前已载入内容，最多最近 80 个消息块，超长内容按时间和体积截断 |
| 发送 | 单行最多 128 个 Unicode 码位。远端已有草稿时需先处理 |
| 身份 | 单用户、单个配对身份。桌面 UI 更新可能影响控件识别 |

项目仅包含连接与窗口操作部分。虚拟机创建、Claude 客户端、账号、代理、出口限制和签名证书均由使用者自行准备。仓库不提供预配对 IPA。

## 源码

- [ios/App](ios/App) — 原生对话、新建页、侧栏与 WebKit 备用窗口
- [ios/Shared](ios/Shared) — 传输、配对、会话数据
- [server/mobile](server/mobile) — 窗口服务、手机网页、Nginx 与 systemd 模板
- [server/tailcat](server/tailcat) — 只接受指定设备公钥的转发入口
- [ios/Tests](ios/Tests) — 传输、会话切换、控件与浏览器发送测试

请只连接你有权操作的桌面。报告问题时请使用模拟数据，勿上传真实消息、配对文件或网络地址。项目自有代码使用 MIT 许可证。Tailcat 由脚本从上游构建，使用其[独立许可证](https://github.com/tailscale/tailcat/blob/99a157626aa205966c71d416d581069b551a178e/LICENSE)。Claude 名称归其权利人所有。
