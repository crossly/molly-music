# Molly Helper Bridge / 远端辅助服务

零依赖 Node.js 18+ 辅助服务，用于在局域网电脑、NAS、Docker 或服务器上安全运行部分插件所需的外部命令行工具（如 `yt-dlp`、`ffmpeg`、`librespot` 等），让依赖桌面工具链的 [MyGo Music](https://github.com/egoist/mygo-music) 插件也能在手机端流畅工作。

A zero-dependency Node.js 18+ companion server that safely executes external CLI tools (`yt-dlp`, `ffmpeg`, `librespot`, etc.) on your computer, NAS, Docker host, or VPS for MyGo Music plugins that require desktop helpers.

> **提示**：常见插件的 `ffmpeg` 解码与 `yt-dlp` 音频解析已在 Molly Music 内置支持，**绝大多数用户无需部署此服务**；仅当插件声明其他桌面端二进制依赖时按需启用。

---

## 安全特性

- 默认仅监听本机回环地址 `127.0.0.1`；绑定非回环地址（如 `HOST=0.0.0.0`）时，若未手动指定 `MOLLY_BRIDGE_TOKEN`，服务端会自动生成 32 字节随机访问令牌并使用常量时间比对（`timingSafeEqual`）校验。
- 内置 `Host` / `Origin` / `Sec-Fetch-Site` 与 `application/json` 校验，防范 CSRF 与 DNS Rebinding。
- 严格 `shell: false` 启动子进程，默认白名单不含通用脚本解释器（`node`/`deno`/`bun`/`python`），且拦截 `yt-dlp` 危险参数（如 `--exec`、`--alias`、`--plugin-dirs`）及 Windows `.cmd`/`.bat` 批处理。

---

## 快速开始

### 1. macOS / Linux

```bash
# 安装常用工具（以 macOS Homebrew 为例）
brew install node yt-dlp ffmpeg

# 局域网监听（自动生成一次性访问令牌并打印在终端，也可通过 MOLLY_BRIDGE_TOKEN 指定）
HOST=0.0.0.0 MOLLY_BRIDGE_TOKEN="your-strong-token" node tools/molly-helper-bridge/server.mjs
```

### 2. Docker / NAS

```bash
docker run -d --name molly-bridge --restart unless-stopped \
  -p 18960:18960 \
  -e HOST=0.0.0.0 \
  -e MOLLY_BRIDGE_TOKEN="your-strong-token" \
  -v "$(pwd)/tools/molly-helper-bridge/server.mjs:/app/server.mjs:ro" \
  node:20-alpine node /app/server.mjs
```

---

## 在茉莉音乐中连接

1. 启动服务后，复制终端打印的局域网地址（例如 `http://192.168.1.25:18960`）与访问令牌。
2. 打开手机上的 **茉莉音乐（Molly Music）** → **设置** → **扩展服务** → **远端服务**。
3. 填入 **服务地址** 与 **访问令牌**，点击 **测试连接**，显示「已连接」与可用工具列表即就绪。

---

## 环境变量

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `PORT` | `18960` | 监听端口 |
| `HOST` | `127.0.0.1` | 绑定网卡地址（局域网访问请设为 `0.0.0.0`） |
| `MOLLY_BRIDGE_TOKEN` | *(非回环自动生成)* | `Authorization: Bearer <token>` 鉴权令牌 |
| `MOLLY_BRIDGE_ALLOW_INTERPRETERS` | `0` | 设为 `1` 时额外放行 `node` / `deno` / `bun` / `python` / `python3` |
| `MOLLY_ALLOW_ALL` | `false` | 设为 `true` 放行白名单外命令（仅限完全受信任内网） |

---

## HTTP 接口

- `GET /v1/health`：检测本机可用工具并返回版本与平台信息。
- `POST /v1/spawn`：以 `shell: false` 安全执行单个命令（40s 超时、16 MB 输出上限）。
