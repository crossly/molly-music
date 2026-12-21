# Changelog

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
