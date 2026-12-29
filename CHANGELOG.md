# Changelog

## v2026.12.29.1 (2026-12-29)

### 版本体系与工程规范（Versioning & Engineering）
- **全面升级至 [CalVer](https://calver.org/)（`YYYY.0M.0D.MICRO`）版本管理**：
  - `AppScope/app.json5` 切换为 `versionName: "2026.12.29.1"`、`versionCode: 26122901`（`YYMMDDNN` 8 位单调递增正整数，平滑兼容旧版覆盖升级）；`libmolly_jsvm` 同步为 3 段式 `ohpm` 兼容 CalVer（`2026.12.29`）。
  - 新增统一版本递增脚本 [`scripts/bump_calver.mjs`](scripts/bump_calver.mjs)（支持 `--dry-run`）与 ArkTS 版本单一真源 [`entry/src/main/ets/common/AppVersion.ets`](entry/src/main/ets/common/AppVersion.ets)，设置页版本号统一由 `AppVersion` 与 `bundleManager` 联动展示。
  - 更新 GitHub Actions 发布工作流 [`.github/workflows/release.yml`](.github/workflows/release.yml)，兼容 `vYYYY.0M.0D.MICRO` 与无 `v` 前缀的 CalVer 标签触发及 `CHANGELOG.md` 自动提取。
  - 新增 [`AGENTS.md`](AGENTS.md) 规范，落地 CalVer 发版流程及 **Mate 90 Pro / Pura X View / Mate X8** 三台全形态鸿蒙模拟器强制验收流程。

### 三设备实机验收（Verified）
- **Mate 90 Pro (`m90`)**、**Pura X View (`purax`)**、**Mate X8 (`x8`)** 三台模拟器全量实机安装 `v2026.12.29.1`（`26122901`）验证通过：发现页（原生动态 JSVM 加载）、插件页、设置页 `v2026.12.29.1` 徽章、宽屏/折叠屏侧栏适配与播放控制均零崩溃、零 `JSERROR`、零排版溢出。

## v0.1.5 (2026-12-28)

### 适配与优化（Improvements）
- **HarmonyOS PC（`2in1`）原生 JSVM 插件引擎动态加载与深度诊断**：
  - 将 `libmolly_jsvm.so` 对 `libjsvm.so` 的编译期强链接改为运行时 `dlopen`/`dlsym` 动态解析（按 `libjsvm.so` 与系统 NDK 路径逐级探测），并采用 HarmonyOS 官方标准 `static napi_module` 显式构造器注册；新增 `getLastError()` 与设备/API/JSVM/签名结构化诊断信息，避免在 `2in1` 设备或不同签名环境下出现 `Cannot read property createVM of undefined`。
  - 启用 `module.json5` `compressNativeLibs: true`，显著缩小 HAP 安装包体积并提升跨签名重签场景下的原生 `.so` 兼容性。
- **规范应用名称中英文多语言资源**：
  - 统一默认/中文环境应用名为 **「茉莉音乐」**，补充 `en` 与 `en_US` 英文环境资源为 **「Molly Music」**，消除桌面图标显示中英拼接名或非美式英语回退不一致的问题。

### 修复（Fixes）
- **彻底修复锁屏与系统播控中心暂停/切歌状态卡死及无响应**：
  - 修复 `AVPlaybackState.speed` 在暂停/缓冲态传入 `0.0` 触发鸿蒙 `AVPlaybackState::IsValid()`（`Error 401`）导致暂停/播完状态无法同步到锁屏卡片（进度条满格停留在暂停图标）的根因问题，改为统一传入 `speed: 1.0` 并通过 `state` 区分播放态。
  - 为 `AUDIO_PLAYBACK` 后台长时任务引入 120s 暂停/播完宽限期、订阅 `continuousTaskCancel` 系统回收事件、补齐指数退避重试定时器与销毁态防护；解耦状态同步与后台任务启停并引入单调序号 `stateSyncSeq`，消除旧状态覆写与锁屏按钮失灵。
  - 完善 `PlaybackEngine` 外部播控（`resumeFromExternalControl` / `pauseFromExternalControl` 兼容 `stopped` / `initialized` / 淡出中状态）与系统 `audioInterrupt` 音频焦点中断/自动恢复处理；修复 `durationUpdate` 覆盖空间音频 `TAG_AUDIO_VIVID` 角标的问题。

## v0.1.4 (2026-12-25)

### 优化与精简（Improvements）
- **移动端插件兼容性自动过滤与保护**：
  - 社区商店检索（`topic:mygo-music-plugin`）自动并发校验各插件仓库的 `plugin.json` `permissions.process`，隐藏需要桌面本地程序 / CLI 的不兼容仓库（如外置 helper 进程、桌面歌词/状态栏/WASAPI 等）及缺少根目录 `plugin.json` 的仓库，仅展示纯网络请求插件及已内置兼容 `ffmpeg` / `yt-dlp` 的音源插件；支持自动跨页补齐并保留手动刷新绕过缓存能力。
  - GitHub 仓库与本地 `.zip` 手动安装增加安装前强拦截与明确双语提示；对升级前手机上**已安装**的不兼容旧插件自动锁定禁用、禁止重新启用、跳过更新检查并保留一键卸载入口。
- **彻底移除远端依赖桥接与插件诊断日志**：下线实用性较低的「远端辅助服务（`molly-helper-bridge`）」及设置页对应入口，移除插件页「诊断日志」面板及主线程 `@Trace pluginLogs` 内存开销，界面与代码更轻量纯粹。
- **封面切换与音源切源流畅度提升**：优化 `CoverArt` 切源监听与 `AppStore.switchSource()` 异步设置落盘及错峰加载歌单/最近播放，切源动效更跟手顺滑。

### 修复（Fixes）
- **修复插件行启停与更新徽章未即时响应**：`InstalledPluginRow` 改为从 `@Trace store.sources` 实时解析当前插件状态，修复关闭插件开关后无法再次打开、检查更新后按钮未即时刷新的问题。
- **修复禁用状态下编辑兼容插件配置报错**：`PluginSource.setSetting()` 在禁用时仅持久化本地配置、不强制拉起 VM 触发 `invoke()`，重新启用时自动注入最新配置；同时为布尔开关与下拉选择器补齐异常回滚与提示。
- **修复插件更新按钮双 `v` 前缀与网络错误 `[object Object]`**：统一 `formatVersionTag()`（`更新 v0.1.11`）与 `formatErrorMessage()`（完整呈现鸿蒙 `BusinessError` 错误信息与错误码）。

### 文档与资源（Docs & Assets）
- **新增 50:29 应用商店浅色液态玻璃头图**：[`assets/store_header_50x29_1500x870.png`](assets/store_header_50x29_1500x870.png)（`1500×870` PNG）。

## v0.1.3 (2026-12-22)

### 新增（Features）
- **通用音质、编码与空间音频透传（全插件适用）**：向后兼容扩展 `StreamInfo`（可选 `codec`、`label`）并新增统一解析器 `resolveQualityBadge()`，自动兼容 `kbps` / `bps` 两种码率单位，为华为音乐、网易云、QQ 音乐等所有插件统一识别并透传 `AUDIO VIVID`、`SPATIAL`、`DOLBY`、`MASTER`、`HI-RES`、`LOSSLESS`、`HQ`、`STANDARD` 音质标识。
- **全场景音质徽章与系统播控角标联动**：播放页标题区、宽屏与窄屏底部迷你播放条（精简展示 `VIVID` / `SPATIAL` / `MASTER` / `HR` / `SQ`）及磁带机带面统一展示真实音质并区分青色（空间音频）/ 琥珀金（Hi-Res/Master）/ 玫瑰红（Lossless）玻璃配色；播放 Audio Vivid 资源时同步点亮系统播控中心 `avSession.DisplayTag.TAG_AUDIO_VIVID` 角标。
- **应用内音量条与系统物理音量键双向同步**：启动时静默读取系统 `MEDIA` 音量并订阅 `volumeChange` 实时联动滑块；通过隐藏的官方 `@kit.AudioKit` `AVVolumePanel` 将滑块与静音操作反向同步至系统媒体音量（冷启动不弹窗、零私有 API），同时取消本地 `AVPlayer` 二次衰减（仅保留 ReplayGain 响度均衡），远端投播模式维持独立 `remoteVolume` 控制。

### 修复（Fixes）
- **修复插件页更新插件后不自动重载的问题**：
  - `PluginVM` 新增全局递增实例序号生成唯一 `vmId`，杜绝新旧 VM 异步回调与销毁事件串扰；新增 `ensureStartedAsync()`（15s 超时）等待 Worker 返回 `created` 确认；
  - `PluginManager` 与 `PluginSource` 在清理旧备份前清除更新标记并 `await verifyLoadAsync()`；
  - `PluginsTab` 的 `ForEach` 键纳入版本号，更新后版本号、图标与设置项立即刷新；
  - `AppStore` 区分当前/非当前音源更新策略：更新当前音源立即重载，更新非当前音源仅刷新账号状态，不再打断当前播放。
- **修复 `mp4` 音频流被缓存重命名为 `.mp3` 及切换音质命中旧缓存**：`SongCache` 白名单放行 `mp4` 并持久化 `rawQuality` / `codec` / `label` 元数据；新增 `clearSource()`，在任意插件切换 `quality` 覆盖设置时自动清理该音源未占用的旧缓存。
- **修复退出应用时账号状态徽章偶发未落盘**：`AppStore.destroy()` 中同步冲刷待执行的 `plugin-accounts.json` 防抖写入定时器。

## v0.1.2 (2026-12-22)

### 架构与性能优化（Performance & Architecture）
- **独立 Worker 线程 JSVM 隔离与二进制 `ArrayBuffer` 桥接**：将插件 `OH_JSVM` (V8) 引擎迁移至独立 `ThreadWorker` 执行，与主 UI 线程彻底解耦；新增 `resolveAsyncBinary`（`OH_JSVM_CreateArraybuffer` + 单次内存拷贝），消除大响应体的 Base64 编解码开销；支持心跳检测与异常卡死熔断自愈。
- **插件按需懒加载与闲置回收**：冷启动仅激活当前音源（不再全量拉起所有已安装插件 VM），并持久化 `plugin-accounts.json` 账号徽章缓存；新增 30s 定时巡检与 90s 闲置 VM 回收，显著降低常驻内存与启动耗时。
- **全面性能、内存与稳定性加固**（五路专项审查）：
  - **渲染与动效**：`CoverArt` 引入引用计数 `PixelMap.release()` 与按显示尺寸降采样；`StageVisualizer` 缓存渐变并节流至 60Hz、移除循环内冗余 `save/restore`、切后台自动暂停黑胶/磁带/舞台/逐字歌词动画；`MiniPlayerBar` 与播放页进度条改用 GPU `.scale()`；全面移除高开销嵌套模糊与 API 12–17 `backgroundEffect(undefined)` 崩溃隐患。
  - **播放与缓存**：`SongCache` 建立内存索引、异步 10s 节流 LRU 落盘、单并发可取消预取与 64MB 容量上限，并支持正在播放路径钉扎防误删；`PlaybackEngine` 增加异步锁、`reloadSeq` 与 `release()` 前句柄安全释放；`AVSessionManager` 增加最大 3 次退避重试；`LocalMusicSource` 改用异步拷贝并增加 5s 元数据超时；`LyricsParser`、`PluginTranspiler`、`CryptoUtil` 优化为低复杂度算法。
  - **交互与菜单**：`HomeTab`、`LibraryTab`、`DetailPages`、`PluginsTab` 弹出菜单统一改用纯不透明页内液态玻璃浮层，消除半透明文字重影与系统子窗卡顿；`QueueSheet`、`CommentsView` 补齐稳定 `ForEach` 键与定时器清理；`EntryAbility` 严格按设备类型与 API 等级守护 `motion` 监听、语言切换与前后台状态。

### 体验优化与横屏适配（UX & Responsive）
- **小屏 / 阔直板横屏播放页全新双列布局**：针对 `heightVp < 520` 的常规直板与阔直板横屏，将 `封面 / 黑胶 / 磁带` 切换栏移至左侧竖排液态玻璃胶囊、主视觉居中右侧，释放纵向空间并显著放大封面与磁带比例；播控栏新增圆形音量图标，点击弹出居中对齐的**纵向液态玻璃音量条浮层**（百分比 + 底→顶滑块 + 一键静音）。折叠屏展开态与平板继续保持宽敞原布局。
- **修复磁带机外框溢出与比例**：`CassetteDeckCard` 改为显式宽高比高度并替换嵌套 `backgroundEffect` 为烟熏玻璃渐变，修复各尺寸下外框截止与 `STEREO` 换行问题。
- **紧凑横屏侧边栏优化**：`DuoCompactSideRail` 在矮横屏自动收拢图标尺寸与留白并裁剪中部滚动区，防止与底部头像重叠。

### 修复（Fixes）
- **修复插件 `host.t()` 多语言翻译返回空字符串**：修复 Worker 重构后 `translate` 同步桥误读 `p.key`（实际传入 `{ text }`）导致的「发现音乐」空白条、「私人电台」无名称及插件板块标题缺失问题（影响全部插件）。
- **修复私人电台 2 列网格卡片文字挤压省略**：`StationCard` 在 `compact` 模式下改为两行便当卡片布局（上行图标 + 播放按钮，下行全宽标题与描述），完整展示电台名称与简介。
- **修复折叠屏展开态侧边栏高亮停留在「发现」**：`Index.ets` 中 `SidebarItem` 改为传入 `activeKey` 并在 `@Builder` 内直读响应式状态，修复 `@ComponentV2` 下切换页面高亮不更新的问题。
- **修复折叠屏展开态音乐库快捷入口截断**：调整 `LibraryTab` 快捷入口 3/4 列断点至 `560 / 760vp`，完整显示「我喜欢的音乐」。
- **修复扫码登录弹窗提示文字裁切**：放大 `SignInDialog` 滚动区最大高度并补充 `.flexShrink(1)`，兼容竖屏与矮横屏。

## v0.1.1 (2026-12-21)

### 新增（Features）
- **插件网页登录支持自定义协议回调拦截**（`3eac252`）：为 `host.webSignIn` 增量支持可选 `redirectPrefix` 参数（向后兼容既有 Cookie 登录插件），可直接捕获华为账号 OAuth2 PKCE 等 `hms://redirect_uri` 回调链接并完成自动授权交换。

### 修复（Fixes）
- **修复插件页右上角 `+` 号菜单点击卡死**（`c1f775a`）：移除 `+` 按钮上的系统 `.bindMenu` 子窗调用，改为无子窗的页内液态玻璃下拉浮层（支持点击外部收起、图标 `＋`/`×` 切换与 `getUIContext().animateTo` 动画）。
- **修复卸载已安装插件后 App 假死无响应**（`c1f775a`）：彻底移除 `PluginsTab` 中会残留透明全屏 `ModalPage` 吞噬点击的 `.bindContentCover(..., ModalTransition.NONE)`；同时新增统一根级确认弹窗 `AppConfirmDialog`（支持系统返回键关闭与全屏遮罩），并一并清理 `HomeTab`、`SettingsPage`、`LibraryTab`、`DetailPages` 中的全部同类 `.bindContentCover` 隐患。
- **修复插件切换后原插件登录态消失**（`c1f775a`）：在 `AppStore` 新增按插件隔离的登录态缓存 `pluginAccounts` 与并发安全的刷新机制（覆盖启动、插件页刷新、登录/登出、修改配置、启停与卸载），无论当前是否激活或是否导出 `signIn()`，已登录插件均持续显示 `已登录 · 用户名` 徽章与对应操作菜单。
- **修复安装/切换插件后其他插件图标与封面卡在加载圈**（`c1f775a`）：修复 `CoverArt` 在 `store.activeSourceId` 变更时无条件重置 `loaded` 导致相同 URL 不再触发 `onComplete()` 的问题；并为社区商店 GitHub 头像启用 `skipPluginHeaders`，防止插件通配请求头影响头像加载。
- **修复播放页收起时的半屏灰色模糊遮罩异常**（`c1f775a`）：播放页主体增加纯色不透明底 `#0A090C` 并改为按真实屏高整页下滑收起，去除退出时的 `OPACITY` 混合，改为由根级独立纯色遮罩淡出，并统一展开/收起曲线（`Curve.FastOutSlowIn`）。
- **修复舞台模式 Flow / Steps / Tilt 高亮歌词卡死**（`c9490cd`）：将按值传参的 `@Builder ActiveLyricText` 替换为响应式 `@ComponentV2` 子组件 `StageActiveLyric`，确保逐行 LRC 与逐字高亮均随播放实时推进；同时将歌词进度推进移出 `canvasReady` 守卫避免画布未就绪时阻塞同步。
- **加固网页登录重定向捕获与错误恢复**（`e0f810d`、`1e852be`）：`WebSignInSheet` 顶栏改为实时展示脱敏地址（仅 `origin + path`），补充 `onOverrideUrlLoading`、`onRefreshAccessedHistory`、`250ms getUrl()` 轮询、单窗约束及渲染进程崩溃恢复，并增加脱敏 HTTP/加载错误诊断日志与回调兑换过渡加载态。

### 文档与资源（Docs & Assets）
- **恢复 4 种设备形态全高清商店截图**（`91c8d2f`）：普通直板 `1260×2720`、阔直板 `1320×2232`、折叠屏 `2340×2424`、平板 `3184×2232`，共 20 张符合 AGC 上架规范。
- **README 新增 Qmart 下载徽章**（`6d99976`）：支持深浅色主题自动切换。

## v0.1.0 (2026-12-21)

### 首个公开预览发行版 · Initial Public Release

- **完整集成 MyGo Music 插件生态**：衍生自 [egoist/mygo-music](https://github.com/egoist/mygo-music)，内置基于 HarmonyOS 原生 `OH_JSVM` (V8) 的 C++ 独立沙箱插件引擎，支持 `.js` / `.ts` ESM 插件、社区商店一键安装与增量更新、本地 ZIP 导入、深链直装、二维码扫码与隐私网页登录隔离、内置 `ffmpeg` / `yt-dlp` 直通兼容及可选远端辅助服务。
- **沉浸式视觉播放体验**：支持经典封面、120Hz 恒速贴盘黑胶唱盘、烟熏玻璃磁带机三种播放风格；60fps 逐字丝滑歌词与间奏热评浮层；Flow / Steps / Tilt 三大演唱会级动态光影舞台；完整歌曲评论、点赞与发表。
- **全形态原生适配**：深度覆盖普通直板手机、阔直板（Pura X View 悬浮侧栏与智感握持手势左右自适应）、大折叠屏（展开双栏与 90° 悬停避让折痕桌摆模式）及大屏平板（宽屏播控条与双栏剧场播放页）。
- **无闪屏秒开与安全加固**：透明启动窗消除冷启动 Logo 闪屏，首页本地快照首帧直出，按需懒挂载避免冷启动拉起 ArkWeb；内置重定向 SSRF 防护、ZIP 双重校验与两阶段原子更新回滚。
