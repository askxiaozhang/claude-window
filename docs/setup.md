# 从 Linux 桌面到手机

这里用一台有独立桌面会话的 Debian 系虚拟机演示。已有虚拟机可以继续沿用。以下的 `desktop.example.org` 和 `192.0.2.10` 都是文档占位符。请替换为自己的内网主机名、局域网地址和端口。

所有命令默认从仓库根目录运行。安装模板前先检查目标目录、端口、用户和服务名是否已被使用。以下示例假设全新部署，更新已有服务时应保留本地配置和凭据。

## 1. 确认桌面环境

需要已登录的 Linux Claude Desktop 窗口，运行在支持 XComposite 和 XTest 的 X11 桌面上，例如 Xpra。使用专门的低权限用户，示例为 `pureapps`。启动桌面应用时传入 `--force-renderer-accessibility`。服务需要能访问该会话的 AT-SPI 总线和 X11 授权文件。

在该桌面内的终端核对以下值。保留在本机，勿粘贴到 Issue。

```bash
printenv DISPLAY XAUTHORITY XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS
xdotool search --classname '^com\.anthropic\.claude$'
```

默认窗口匹配要求 WM_CLASS 为 `com.anthropic.claude` / `com.anthropic.Claude`，实际可执行文件为 `/usr/lib/claude-desktop/claude-desktop`。其他打包方式需要根据本机结果调整 [target()](../server/mobile/mobile.py)。请保留精确的进程与窗口检查。控件名称按英文桌面适配。

## 2. 安装桌面端服务

```bash
sudo apt-get install nginx apache2-utils xdotool python3-xlib python3-pil python3-gi at-spi2-core gir1.2-atspi-2.0
sudo install -d -m 755 /opt/claude-window /etc/nginx/snippets
sudo install -d -m 700 /etc/claude-window
sudo install -m 644 server/mobile/*.py server/mobile/*.html server/mobile/*.css server/mobile/*.js /opt/claude-window/
sudo install -m 755 server/mobile/ime /opt/claude-window/ime
sudo install -m 644 server/mobile/cw-mobile.service server/mobile/cw-mobile.socket /etc/systemd/system/
sudo install -m 600 server/mobile/session.env.example /etc/claude-window/session.env
sudoedit /etc/claude-window/session.env
```

把前面确认的会话变量填入文件。如使用不同用户，请同时调整 systemd 的 `User=`。若桌面另设 `AT_SPI_BUS_ADDRESS`，也要同步。更换会话后这些值可能变化。

`CW_ORIGINS` 是允许提交操作的 HTTPS 来源列表，按空格分隔。填写协议、域名和非默认端口，不含路径或末尾斜杠。例如 `CW_ORIGINS="https://desktop.example.org:18643"`。留空时服务拒绝提交。

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now cw-mobile.socket
sudo systemctl status cw-mobile.socket
```

systemd 通过 Unix socket 按需启动进程。调整会话配置后，执行 `sudo systemctl restart cw-mobile.service` 重新读取。

## 3. 局域网 HTTPS 和浏览器

准备专用 CA 签发的服务器证书和私钥。证书 SAN 必须包含手机实际访问的主机名或 IP。将服务器证书链放在 `/etc/claude-window/lan.crt`，私钥放在 `/etc/claude-window/lan.key` 并限定 root 可读。CA 私钥不应放入此仓库。手机浏览器需要信任该证书链。iOS 原生客户端使用配对时提供的 CA。

```bash
sudo install -m 644 server/mobile/cw-mobile.conf /etc/nginx/snippets/
sudo install -m 644 server/mobile/lan.conf.example /etc/nginx/conf.d/cw-lan.conf
sudoedit /etc/nginx/conf.d/cw-lan.conf
sudo htpasswd -B -c /etc/nginx/cw-mobile.htpasswd pv
sudo chown root:www-data /etc/nginx/cw-mobile.htpasswd
sudo chmod 640 /etc/nginx/cw-mobile.htpasswd
sudo nginx -t && sudo systemctl reload nginx
```

编辑 `listen` 和 `server_name`，只绑定受信任的内网接口，并通过防火墙限制来源。用户名为 `pv`，设置独立的随机密码。上面的 `-c` 只用于首次创建密码文件，更新密码时去掉它。

从持有 CA 公共证书的设备测试。第一个请求应返回 401，第二个会提示密码并返回原生数据的状态码，不打印聊天内容。

```bash
url=https://desktop.example.org:18643/mobile/frame
curl --cacert lan-ca.pem -so /dev/null -w '%{http_code}\n' "$url"
curl --cacert lan-ca.pem -su pv -H 'X-PV: 1' -H 'X-PV-Reader: 1' -o /dev/null -w '%{http_code}\n' "$url"
```

打开 `https://desktop.example.org:18643/mobile/` 即可使用网页版。若只使用局域网和浏览器，到此即可。

## 4. 可选的远程通道

局域网用户可以直接跳到第 5 步。以下通道需要一个仅监听回环的 HTTP 网关。它继续使用相同的 Nginx 认证。

```bash
sudo install -m 644 server/mobile/cw-loopback.conf /etc/nginx/conf.d/cw-loopback.conf
sudo nginx -t && sudo systemctl reload nginx
```

如果网关运行在独立的 Linux 宿主机上，请从宿主机建立到虚拟机的本地转发。请事先核验虚拟机 SSH 主机密钥。网关就在同一台机器时，跳过此步。

```bash
ssh -NT -o StrictHostKeyChecking=yes -o ExitOnForwardFailure=yes \
  -o ServerAliveInterval=15 -L 127.0.0.1:18645:127.0.0.1:18645 user@vm.example.org
```

### Tailcat

在有 Go 和 Git 的 Linux 网关上操作。构建脚本与 iOS 使用同一个上游提交。Go 版本须满足该提交的 [go.mod](https://github.com/tailscale/tailcat/blob/99a157626aa205966c71d416d581069b551a178e/go.mod)。

```bash
bash scripts/tailcat.sh
cd server/tailcat
umask 077
./tailcat genkey --key=./server.private.json --fixed-region
```

将打印出来的 Tailcat 地址作为第 5 步的 `tailcat` 字段，通过私密渠道传送。生成配对资料后，只把 `device.pub` 复制到网关的 `server/tailcat/` 下，随后在该目录执行 `python3 -I serve.py`。该进程必须保持运行。请保护其终端输出。服务只转发 18645 到本地回环，缺少有效的设备公钥时会拒绝启动。不要将 `server.private.json` 复制到手机。

### Tailscale 备用入口

在已登录你的 tailnet 的网关上，用 Tailscale Serve 将私有 HTTPS 入口转发到 `http://127.0.0.1:18645`。可用 `tailscale serve --bg http://127.0.0.1:18645`，先确认没有占用同一入口的现有服务。仅使用私有 Serve，勿开启 Funnel。将得到的完整 HTTPS 来源追加到 `CW_ORIGINS` 并重启窗口服务，同时在配对设置中填写 `backup`。手机须能访问该 tailnet。

## 5. 生成自己的 iOS 配对资料

在 Mac 上安装完整的 Xcode、XcodeGen、Go、Git 和 Make。把 CA 公共证书转换为 DER。以下命令假设 CA 文件在仓库外。

```bash
umask 077
mkdir -p ios/Private
openssl x509 -in "$HOME/lan-ca.pem" -outform der -out ios/Private/lan-ca.der
cp ios/site.example.json ios/Private/site.json
```

编辑 `ios/Private/site.json`。只使用局域网时只需要 `home`，删除不使用的可选字段。示例里的地址均需替换。

```json
{
  "home": "https://desktop.example.org:18643",
  "tailcat": "REPLACE_WITH_YOUR_PRIVATE_TAILCAT_ADDRESS",
  "backup": "https://gateway.example.ts.net"
}
```

```bash
bash scripts/ios.sh pair
open ios/ClaudeWindow.xcodeproj
```

根据提示输入 Nginx 用户 `pv` 的密码。配对工具在本地生成密钥、设备身份和加密资料。配对后若启用 Tailcat，按上一步部署设备公钥，再运行 `bash scripts/ios.sh check` 分别测试配置的线路。检查命令仅读取窗口状态。

| 文件 | 去向 |
| --- | --- |
| `ios/Private/PV.sealed` | 自动包含在本机构建的 App 内 |
| `ios/Private/unlock.txt` | 首次配对码，只在自己的手机上输入，与安装包分开保管 |
| `ios/Private/device.pub` | 可选 Tailcat 网关的设备白名单 |
| `ios/Private/site.json`、`lan-ca.der` | 本机构建输入，不随源码发布 |

在 Xcode 的 Signing & Capabilities 选择你的开发团队，替换示例 Bundle ID，然后运行到自己的 iPhone。升级时沿用同一 Bundle ID 和签名团队。需要反复生成工程时，在本地维护自己的标识，避免提交个人团队配置。已有配对资料时使用 `bash scripts/ios.sh project`，无需重新配对。

## 6. 验证与排查

| 现象 | 检查 |
| --- | --- |
| 401 | Nginx 密码和配对时的密码是否一致 |
| 403 | 提交来源是否与 `CW_ORIGINS` 完全匹配，是否保留了请求头 |
| 409 | 窗口是否可见、控件名称、焦点、草稿和会话是否变化 |
| 502 或 503 | Unix socket 权限、systemd 日志和当前 X11 会话环境 |
| 原生页没有内容 | 确认应用启用了辅助功能，当前位于新建或对话页，且没有模态对话框 |
| 局域网 TLS 无法连接 | 核对 CA、证书有效期、SAN、主机名和本地网络授权，不要关闭证书验证 |

在装有 AT-SPI 依赖的 Linux 上运行 `PYTHONPATH=server/mobile /usr/bin/python3 ios/Tests/test_reader.py`。在已安装 Python Playwright 和 Chromium 的环境执行 `python3 ios/Tests/test_send.py`。两组测试使用模拟数据。
