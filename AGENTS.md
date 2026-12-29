# AGENTS.md — Molly Music (茉莉音乐 · HarmonyOS NEXT)

## 1. 版本规范（CalVer — https://calver.org/）

- 每次迭代 / 发版均必须遵循 **[CalVer](https://calver.org/)** 规范：
  - `versionName`：`YYYY.0M.0D.MICRO`（例如 `2026.12.29.1` → `2026.12.29.2` → `2026.12.30.1`）
  - `versionCode`：`YYMMDDNN`（8 位严格单调递增正整数，例如 `26122901`）
  - Native NAPI `oh-package.json5`（`libmolly_jsvm`）：`YYYY.M.D`（3 段式 `ohpm` 兼容 CalVer，例如 `2026.12.29`）
  - Git Release Tag：`vYYYY.0M.0D.MICRO`（例如 `v2026.12.29.1`）
- 打包或发版前统一执行 `node scripts/bump_calver.mjs`（支持 `--dry-run` 预览），自动同步 [AppScope/app.json5](AppScope/app.json5)、[entry/src/main/cpp/types/libmolly_jsvm/oh-package.json5](entry/src/main/cpp/types/libmolly_jsvm/oh-package.json5) 与 [entry/src/main/ets/common/AppVersion.ets](entry/src/main/ets/common/AppVersion.ets)。
- `PluginManifest.ets` 中的 `COMPAT_APP_VERSION` 仅表示 MyGo 插件协议兼容基线，不随应用 CalVer 改动。

## 2. 鸿蒙模拟器环境与三设备验收规范（强制）

本机已通过 `hm-lite`（`~/.local/bin/hm-lite`）配置并精简以下 3 台鸿蒙模拟器，所有 **UI、交互、响应式布局、播放及核心功能验收均必须完整覆盖全部 3 台设备**，不得仅在单台机型上验收通过即交付：

| 实例名 | 快捷别名 | 形态 / 测试定位 | 内存上限 | 精简后分辨率（保持逻辑 `vp` 一致） | 宿主机实测内存 | 磁盘占用 | 状态 | 配置文件 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **Mate 90 Pro** | `m90` / `mate90` | 主力直板旗舰（含已装应用） | `2560 MB` | `960×2124 @ 420 dpi`（0.75×，像素 -43.8%） | ~2.9 GB | 2.2 GB | **已精简 · 就绪** | `~/.Huawei/Emulator/deployed/Mate 90 Pro/config.ini` |
| **Pura X View** | `purax` / `pxv` | 16:10 宽屏直板适配测试 | `2560 MB` | `992×1676 @ 360 dpi`（0.75×，像素 -43.6%） | ~2.9 GB | 1.4 GB | **已精简 · 就绪** | `~/.Huawei/Emulator/deployed/Pura X View/config.ini` |
| **Mate X8** | `x8` / `matex8` | 大折叠屏内外屏 / 分屏适配测试 | `2560 MB` | 外 `816×1760` / 内 `1684×1744 @ 360 dpi`（0.72×，展开态像素 -48.2%） | ~2.9–3.1 GB | 1.4 GB | **已精简 · 就绪** | `~/.Huawei/Emulator/deployed/Mate X8/config.ini` |

### 2.1 强制验收流程

1. **串行切换防爆内存**：**禁止同时启动多台模拟器**。统一使用 `hm-lite switch` 自动关闭旧实例并启动目标实例：
   ```bash
   hm-lite switch m90      # 1. 主力直板机（Mate 90 Pro）
   hm-lite switch purax    # 2. 16:10 阔直板（Pura X View）
   hm-lite switch x8       # 3. 大折叠屏（Mate X8，需覆盖折叠外屏 + 展开内屏 / 分屏态）
   ```
2. **每台设备必查项**：
   - 安装最新构建的 HAP 并冷启动，确认无崩溃、无 `hilog` 异常报错；
   - 检查页面避让区（状态栏 / 挖孔 / 底部导航条）、文字与控件无溢出或裁切；
   - 核验对应形态的专属布局（直板紧凑态、阔直板侧边/宽屏态、折叠屏外屏与展开态/悬停态）及核心播放/插件交互；
   - 截取实机界面截图确认视觉与排版质量。
3. **验收结束释放资源**：全部 3 台设备验收完成后，执行清理并关闭模拟器：
   ```bash
   hm-lite stop all
   ```

### 2.2 `hm-lite` 常用命令

```bash
hm-lite list             # 查看全部模拟器清单、配置、磁盘与运行状态
hm-lite switch <别名>    # 单机防爆内存切换（推荐）
hm-lite start <别名>     # 启动指定模拟器并自动减负
hm-lite trim <别名>      # 立即释放运行中模拟器的后台服务与缓存内存
hm-lite status <别名>    # 查看宿主机物理内存与 Guest 内存占用
hm-lite stop all         # 停止全部运行中的模拟器并清理 ram.bin
hm-lite clean            # 清理模拟器日志与缓存（不删除应用数据）
```

## 3. 构建、安装与调试速查

- **Bundle / Ability**：`dev.mollystudio.music` / `EntryAbility`
- **构建 Release HAP**：
  ```bash
  export DEVECO_SDK_HOME="/Applications/DevEco-Studio.app/Contents/sdk"
  "/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw" assembleHap \
    --mode module -p module=entry@default -p product=default -p buildMode=release --no-daemon
  ```
- **通过 `hdc` 安装与启动**：
  ```bash
  HDC="/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc"
  "$HDC" list targets
  "$HDC" install -r entry/build/default/outputs/default/entry-default-signed.hap
  "$HDC" shell aa start -a EntryAbility -b dev.mollystudio.music
  ```

## 4. 代码与仓库约定

- **Strict ArkTS**：严禁使用 `any`、`unknown`、`for..in`、`delete`、非 `Record` 动态索引及 `FontWeight.SemiBold`。
- **签名目录保护**：切勿将 `.sign/` 目录或任何本地签名证书/密钥提交到 Git 仓库。
