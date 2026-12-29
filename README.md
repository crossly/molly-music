<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/store_banner_dark_1280x720.png">
  <source media="(prefers-color-scheme: light)" srcset="assets/store_banner_1280x720.png">
  <img src="assets/store_banner_1280x720.png" width="100%" alt="Molly Music · 茉莉音乐" style="border-radius: 18px;">
</picture>

<br />
<br />

# Molly Music · 茉莉音乐

**献给鸿蒙全形态设备的优雅、开放、插件化原生音乐播放器**

[![Derived from MyGo Music](https://img.shields.io/badge/Derived%20from-egoist%2Fmygo--music-E62442?style=flat-square&logo=github)](https://github.com/egoist/mygo-music)
[![CalVer](https://img.shields.io/badge/CalVer-YYYY.0M.0D.MICRO-10B981?style=flat-square)](https://calver.org/)
[![HarmonyOS NEXT](https://img.shields.io/badge/HarmonyOS-NEXT%20(API%2012%2B)-0A59F7?style=flat-square)](https://developer.huawei.com/)
[![ArkUI V2](https://img.shields.io/badge/UI-ArkUI%20%2F%20ArkTS%20V2-FF4D6A?style=flat-square)](https://developer.huawei.com/)
[![Plugin Engine](https://img.shields.io/badge/Plugin%20VM-Native%20JSVM%20(V8)-1F883D?style=flat-square)](entry/src/main/cpp/)

<br />
<br />

<a href="https://mart.qabc.net/apps/molly-music">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://mart.qabc.net/badges/qmart-badge-zh-CN-light.svg" />
    <img alt="在 Qmart 下载 Molly Music 茉莉音乐" src="https://mart.qabc.net/badges/qmart-badge-zh-CN-dark.svg" height="54" />
  </picture>
</a>

</div>

> [!IMPORTANT]
> ### 致敬与衍生声明 / Origin & Attribution
>
> **Molly Music（茉莉音乐）完全衍生自开源项目 [egoist/mygo-music](https://github.com/egoist/mygo-music)**，并完整集成了 **MyGo Music 的开放插件系统与社区插件生态**。
>
> 原项目 [**egoist/mygo-music**](https://github.com/egoist/mygo-music) 优雅地定义了「播放器本体与音源完全解耦」的现代化插件架构；茉莉音乐在此设计哲学与完整插件协议之上，使用 **ArkUI / ArkTS V2 + 原生 C++ JSVM (V8)** 为 **HarmonyOS NEXT** 全形态设备打造了一套从底层运行时到交互动效全面重塑的原生音乐体验。
>
> 👉 **原项目仓库：[https://github.com/egoist/mygo-music](https://github.com/egoist/mygo-music)**

---

## 为什么是茉莉音乐？

音乐播放器不该被单一平台的曲库、臃肿的社交动态和冗长的开屏广告绑架。

**茉莉音乐（Molly Music）** 把纯粹还给聆听本身——一首歌、一张贴盘慢转的黑胶、一片随旋律呼吸的舞台光影，以及一个由全球开发者共建的 **MyGo 开放音源生态**。无论是主流在线曲库、播客电台，还是设备里珍藏的无损本地专辑，都能在手机、阔直板、折叠屏与平板之间自在流转。

---

## 全形态真实运行预览（20 张实机模拟截图）

> 以下 4 组共 20 张截图全部采自 HarmonyOS NEXT 模拟器真实运行画面，完整覆盖 **普通直板、阔直板、折叠屏（展开双栏 & 90° 悬停分屏）与大屏平板** 四大设备形态。

### 📱 普通直板（Phone · 5 张）

<div align="center">
<table>
  <tr>
    <td align="center" width="20%">
      <img src="assets/screenshots/phone/01_home.jpg" alt="直板发现首页" />
      <br /><sub><b>发现首页</b><br />液态玻璃与悬浮底栏</sub>
    </td>
    <td align="center" width="20%">
      <img src="assets/screenshots/phone/02_vinyl.jpg" alt="直板黑胶唱盘" />
      <br /><sub><b>黑胶唱盘</b><br />120Hz 恒速贴盘旋转</sub>
    </td>
    <td align="center" width="20%">
      <img src="assets/screenshots/phone/03_cassette.jpg" alt="直板磁带机" />
      <br /><sub><b>烟熏磁带机</b><br />双磁轴与实时视窗</sub>
    </td>
    <td align="center" width="20%">
      <img src="assets/screenshots/phone/04_stage.jpg" alt="直板动态舞台" />
      <br /><sub><b>动态舞台</b><br />体积光束与 3D 歌词</sub>
    </td>
    <td align="center" width="20%">
      <img src="assets/screenshots/phone/05_plugins.jpg" alt="直板社区插件商店" />
      <br /><sub><b>MyGo 社区商店</b><br />一键安装扩展音源</sub>
    </td>
  </tr>
</table>
</div>

### 📲 阔直板（Wide Phone / Pura X View · 5 张）

> 专为 16:10 阔比例屏打造的悬浮液态玻璃侧边导航栏（Duo Side Rail），并支持结合系统握持手势左右自适应贴合拇指热区。

<div align="center">
<table>
  <tr>
    <td align="center" width="20%">
      <img src="assets/screenshots/wide-phone/01_home.jpg" alt="阔直板发现首页" />
      <br /><sub><b>悬浮侧栏首页</b><br />宽屏单手黄金动线</sub>
    </td>
    <td align="center" width="20%">
      <img src="assets/screenshots/wide-phone/02_vinyl.jpg" alt="阔直板黑胶唱盘" />
      <br /><sub><b>黑胶唱盘</b><br />唱臂联动与高品徽章</sub>
    </td>
    <td align="center" width="20%">
      <img src="assets/screenshots/wide-phone/03_cassette.jpg" alt="阔直板磁带机" />
      <br /><sub><b>烟熏磁带机</b><br />阔屏动态等比适配</sub>
    </td>
    <td align="center" width="20%">
      <img src="assets/screenshots/wide-phone/04_stage.jpg" alt="阔直板动态舞台" />
      <br /><sub><b>动态舞台</b><br />五重聚光灯与悬浮尘粒</sub>
    </td>
    <td align="center" width="20%">
      <img src="assets/screenshots/wide-phone/05_plugins.jpg" alt="阔直板插件商店" />
      <br /><sub><b>MyGo 社区商店</b><br />侧栏常驻随时切换</sub>
    </td>
  </tr>
</table>
</div>

### 📖 折叠屏（Foldable / Mate X8 · 5 张）

> 展开态提供悬浮液态玻璃宽侧边栏与双栏沉浸播放页；半折 90° 自动进入桌摆悬停分屏，精准避让物理折痕区。

<div align="center">
<table>
  <tr>
    <td align="center" width="33%">
      <img src="assets/screenshots/foldable/01_home.jpg" alt="折叠屏展开首页" />
      <br /><sub><b>展开态发现首页</b> · 悬浮宽侧栏与曲库一览</sub>
    </td>
    <td align="center" width="33%">
      <img src="assets/screenshots/foldable/02_vinyl_dual.jpg" alt="折叠屏双栏黑胶与歌词" />
      <br /><sub><b>双栏黑胶 + 歌词</b> · 左黑胶唱盘，右逐字歌词</sub>
    </td>
    <td align="center" width="33%">
      <img src="assets/screenshots/foldable/03_cassette_stage.jpg" alt="折叠屏双栏磁带与舞台" />
      <br /><sub><b>双栏磁带 + 舞台</b> · 沉浸观演一体化</sub>
    </td>
  </tr>
</table>
<table>
  <tr>
    <td align="center" width="50%">
      <img src="assets/screenshots/foldable/04_hover_tabletop.jpg" width="360" alt="折叠屏 90 度悬停桌摆模式" />
      <br /><sub><b>90° 悬停分屏桌摆</b> · 智能避让物理折痕，上屏舞台下屏控台</sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/screenshots/foldable/05_plugins.jpg" width="360" alt="折叠屏 MyGo 插件商店" />
      <br /><sub><b>MyGo 社区商店</b> · 大屏舒展浏览全量社区插件</sub>
    </td>
  </tr>
</table>
</div>

### 🖥️ 平板（Tablet · 5 张）

> 面向大屏横屏生态深度定制：宽屏悬浮播控条（独立音量滑块 + 进度条 + 音质徽章）、双栏剧场级播放页与居中舒适阅读宽度。

<div align="center">
<table>
  <tr>
    <td align="center" width="33%">
      <img src="assets/screenshots/tablet/01_home.jpg" alt="平板发现首页" />
      <br /><sub><b>平板发现首页</b> · 宽侧栏与桌面级悬浮播控条</sub>
    </td>
    <td align="center" width="33%">
      <img src="assets/screenshots/tablet/02_vinyl_dual.jpg" alt="平板双栏黑胶与歌词" />
      <br /><sub><b>大屏双栏黑胶 + 歌词</b> · 宽阔从容的沉浸比例</sub>
    </td>
    <td align="center" width="33%">
      <img src="assets/screenshots/tablet/03_cassette_stage.jpg" alt="平板双栏磁带与动态舞台" />
      <br /><sub><b>大屏双栏磁带 + 舞台</b> · 剧场级体积光影视觉</sub>
    </td>
  </tr>
</table>
<table>
  <tr>
    <td align="center" width="50%">
      <img src="assets/screenshots/tablet/04_plugins.jpg" width="420" alt="平板 MyGo 社区插件商店" />
      <br /><sub><b>MyGo 社区商店</b> · 一键接入网易云、YouTube Music、Bilibili 等音源</sub>
    </td>
    <td align="center" width="50%">
      <img src="assets/screenshots/tablet/05_settings.jpg" width="420" alt="平板设置中心" />
      <br /><sub><b>极简设置中心</b> · 外观、音质、动效与存储偏好统一管理</sub>
    </td>
  </tr>
</table>
</div>

---

## 核心亮点

### 🔌 完整集成 MyGo Music 插件生态
- **独立隔离原生 JSVM 运行时**：基于系统内置 V8 引擎（`OH_JSVM` / C++ N-API）为每个插件提供独立沙箱虚拟机，无需 WebView 即可高速执行单文件 `.js` / `.ts` ESM 插件，完整支持 `top-level await` 与全部标准 MyGo 插件导出方法。
- **开箱即用的社区插件商店**：内置 GitHub `topic:mygo-music-plugin` 社区检索，支持输入 `owner/repo` 一键安装与增量更新、导入本地 `.zip` 插件包，以及 `mygo-music://` / `molly-music://` 深链直装；预置官方演示插件方便零配置上手。
- **严谨的权限与登录隔离**：安装前清晰展示网络域名与权限声明；内置原生二维码扫码登录、独立隐私模式网页登录（自动清理 Cookie 防串号）与本地 OAuth 回调服务；严格校验 `permissions.network`、逐跳防重定向 SSRF 与 ZIP 路径/软链安全。
- **移动端精准兼容过滤**：纯网络插件开箱即用，常见 `ffmpeg` 音频解码与 `yt-dlp` 音频解析均已内置直通支持；社区商店与本地导入会自动识别并过滤依赖桌面本地程序（如外部 CLI 辅助进程）的插件，免去复杂配置。

### 💿 令人沉醉的播放与视觉仪式感
- **三种播放视觉风格**：自由切换 **经典封面**、**贴盘黑胶唱盘**（120Hz `displaySync` 恒速旋转 + 金属唱臂联动）与 **烟熏玻璃磁带机**（双磁轴同步转动 + 实时磁带进度），轻点封面即可丝滑切换至歌词视图。
- **60fps 逐字丝滑歌词**：基于帧同步时间外推与平滑渐入曲线呈现逐字高亮，支持双语翻译对齐、日文字体自动识别，以及 ≥8 秒间奏时的轻柔热评浮层。
- **三大演唱会级动态舞台**：**Flow（流体星云与 3D 丝带）**、**Steps（48 频段棱镜频谱与声浪网格）**、**Tilt（五重体积光束、镜头光晕与悬浮光尘）**，暂停自动衰减休眠以节省功耗。
- **完整曲库与互动体验**：支持歌曲评论浏览、点赞与发表，我喜欢的音乐、歌单增删改与排序、私人电台无尽续播、播客订阅、无损音质切换、响度均衡、100MB 单曲边听边存以及本地音频导入与空间管理。

### 🪟 全形态原生适配与无闪屏秒开
- **全形态优雅自适应**：一套原生 ArkUI 代码深度覆盖 **直板手机 / 阔直板（Pura X View）/ 大折叠屏（展开双栏 & 90° 悬停避让折痕）/ 平板 & 2-in-1**。
- **智感握持手势适配**：阔直板与折叠屏侧栏模式下，支持依据系统握持手势自动将悬浮液态玻璃导航栏贴合至左/右手侧（并支持手动一键切换）。
- **无闪屏秒开架构**：透明启动窗彻底消除冷启动 Logo 一闪而过，结合两阶段初始化、首页本地快照首帧直出与按需懒挂载，实现百毫秒级直达首页，支持深浅色自动跟随与减少动态效果。

---

## 快速开始与编译

### 环境要求
- **DevEco Studio**（HarmonyOS SDK API 12+ / Target 26）
- HarmonyOS NEXT 真机或模拟器（`arm64-v8a`）

### 方式一：DevEco Studio 运行
1. 克隆本仓库并用 **DevEco Studio** 打开项目根目录。
2. 在 `File > Project Structure > Signing Configs` 登录账号并开启自动签名（本地签名目录 `.sign/` 已列入 `.gitignore`）。
3. 连接设备或启动模拟器，点击 **Run** 即可编译安装。

### 方式二：命令行编译 HAP
```bash
export DEVECO_SDK_HOME=/Applications/DevEco-Studio.app/Contents/sdk
export PATH="/Applications/DevEco-Studio.app/Contents/tools/node/bin:/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin:/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains:$PATH"

# 递增今日 CalVer 版本号（YYYY.0M.0D.MICRO / YYMMDDNN，发版前执行）
node scripts/bump_calver.mjs

ohpm install --all
hvigorw assembleHap --no-daemon -p product=default -p buildMode=debug

# 安装至已连接设备
hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
```

---

## 商店素材与项目结构

### 品牌与商店物料
- 主图标（1024×1024 PNG）：[`assets/molly_music_icon.png`](assets/molly_music_icon.png)
- 商店头图（50:29，1500×870 PNG）：[`assets/store_header_50x29_1500x870.png`](assets/store_header_50x29_1500x870.png)
- 商店横图 Banner（1280×720 浅色主版）：[`assets/store_banner_1280x720.png`](assets/store_banner_1280x720.png)
- 商店横图 Banner（1280×720 暗夜版）：[`assets/store_banner_dark_1280x720.png`](assets/store_banner_dark_1280x720.png)
- 图标视觉与分层规范：[`docs/ICON_DESIGN_SPEC.md`](docs/ICON_DESIGN_SPEC.md)

### 目录结构
```text
molly-music-hmos/
├── AppScope/                       # 全局应用配置与双层图标资源
├── assets/
│   ├── molly_music_icon.png        # 1024×1024 茉莉音符主图标
│   ├── icon.svg                    # 矢量图标源文件
│   ├── store_header_50x29_1500x870.png # 1500×870 应用商店 50:29 头图
│   ├── store_banner_1280x720.png   # 1280×720 应用商店横图 Banner（浅色主版）
│   ├── store_banner_dark_1280x720.png # 1280×720 应用商店横图 Banner（暗夜版）
│   └── screenshots/
│       ├── phone/                  # 普通直板 5 张
│       ├── wide-phone/             # 阔直板 5 张
│       ├── foldable/               # 折叠屏 5 张（含展开双栏与 90° 悬停分屏）
│       └── tablet/                 # 平板大屏 5 张
├── docs/
│   └── ICON_DESIGN_SPEC.md         # 图标视觉与无损 WebP 分层导出规范
└── entry/src/main/
    ├── cpp/                        # 原生 C++ JSVM (V8) 插件引擎与 N-API 桥接
    ├── resources/                  # 深浅色主题色板、透明启动窗与内置 demo-plugin
    └── ets/
        ├── common/                 # 主题 Token、动效曲线、断点系统、双语 I18n
        ├── components/             # 播放页、黑胶/磁带、逐字歌词、三大舞台、评论、登录弹窗
        ├── entryability/           # 窗口沉浸、折痕避让、握持手势与秒开生命周期
        ├── local/                  # 本地曲库导入、元数据解析与文件管理
        ├── model/                  # 与 MyGo Music 对齐的统一领域模型
        ├── pages/                  # 发现、搜索、音乐库、详情页、插件中心、设置页
        ├── player/                 # AVPlayer 播放引擎、AVSession 播控、LRU 歌曲缓存、歌词解析
        ├── plugin/                 # 插件转译器、VM 宿主桥接、ZIP 安全安装器、社区目录
        └── store/                  # 响应式全局状态管理与首页快照持久化
```

---

## 致谢

- 衷心感谢 [**egoist**](https://github.com/egoist) 与开源项目 [**egoist/mygo-music**](https://github.com/egoist/mygo-music) 提供的核心架构灵感与开放插件协议。
- 感谢活跃在 GitHub `mygo-music-plugin` 生态中的各位社区插件开发者，让每一位听众都能自由连接自己喜爱的音乐世界。
