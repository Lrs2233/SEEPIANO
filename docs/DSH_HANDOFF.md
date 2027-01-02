# SEEPIANO 从 DSH（DeepSeek Harness）迁移交接文档

- **迁移日期**：2027-01-01
- **原 DSH 路径**：`D:\deepseek-harness\default-workspace\midi_waterfall`（已保留为备份，未删除）
- **当前 Antigravity 路径**：`d:\Gemini\SEEPIANO`
- **Git 仓库**：`https://github.com/Lrs2233/SEEPIANO.git`（分支 `main`，迁移基线提交 `31af7da`，工作区干净且与 `origin/main` 完全同步）
- **原始开发会话**：提取自 `C:\Users\Redmi\.dsh\sessions\--D-deepseek-harness-default-workspace--`
  - 主会话 `session-7198c029-72d4-4f57-b9f7-e012f0e377b4`（94 轮，9.56 MB，更新至 2027-01-01 18:46）
  - 家庭版分支会话 `session-3b858b7f-94db-4236-97f0-3e1ab209c72b`（86 轮，5.84 MB）

---

## 1. 迁移带过来的本地文件（Git 之外）

除了完整 Git 仓库外，以下非 Git 追踪但有价值的本地文件已一并迁移到 `d:\Gemini\SEEPIANO`：

1. `docs/PLAN.md`：原位于 `D:\deepseek-harness\default-workspace\PLAN.md` 的初始需求与架构计划。
2. `dist/` 本地打包产物：
   - `SEEPIANO-Setup-0.1.0.exe`（Windows 安装包，已移除大音源，~18.2 MB）
   - `SEEPIANO-android-arm64.apk`（Android arm64 正式包，已移除大音源，~30.5 MB）
   - `SEEPIANO-family-android-arm64.apk`（本地家庭版留档：内置 96 MB Kawai SK-EX Warm SF2 与《少女所见的日本原风景》，未推 GitHub）
3. `android/local.properties`：指向本机 `D:\tools\flutter` 与 `D:\tools\android-sdk`。
4. 跳过未复制的目录：`build/`、`.dart_tool/`、`android/.gradle/`、`android/app/.cxx/`、`windows/flutter/ephemeral/`、`tool/__pycache__/`（含旧路径绝对引用，已通过 `flutter pub get` 在新位置重新生成）。

---

## 2. 历史演进与关键提交脉络（94 轮精华）

| 阶段 | 关键提交 | 核心功能与变更 |
| --- | --- | --- |
| P0 初版 & 发布 | `9152361`, `099bb3e` | Windows + Android 竖向瀑布流、TSF+miniaudio FFI、pianoplayer 指法、编辑模式、Material You 主题、Inno Setup 安装包、GitHub Release `v0.1.0` |
| 音质与声部修复 | `8640316` | TSF 最大声部 128 → 512（解决密集踏板段失声）；主输出新增 5ms look-ahead 峰值限幅器（0.98 阈值，根治削波破音） |
| 力度可视化 | `0da4925` | 互斥三态力度显示（关 / 亮度 / 数字 p10–p90 归一化） |
| 移动性能 & 桌面批编 | `fed2fc0` | 拆分顶栏 `AnimatedBuilder`、二分查找可见音符；Android `PARTIAL_WAKE_LOCK` 修复锁屏断音；桌面框选批量编辑 + `CompositeCommand` |
| 电钢琴 MIDI 输入 | `ea15cb0`, `0fed844` | Windows `winmm`（`mw_midi.c`）+ Android `MidiManager` + `UsbManager.requestPermission` USB 授权；逆向瀑布录制 |
| 练习模式 & 菜单整理 | `c0a4ad3`, `290c70c` | 去掉电钢软件代发声；A/B 轨分左右手/双手等待式练习；练习拖拽瀑布流 + 500ms 定住重算卡点；`⋮` 分类二级菜单；录制保存全部 CC/弯音/音色；Android「我的录制」页与 FileProvider 分享 |
| 稳定性 & 平板适配 | `a08013c`, `092ca9d` | Windows 覆盖失败回退另存为对话框；设置页大屏限宽（760px）与 3 组平板尺寸 Widget 测试 |
| 独立录制页 & 静音练习 | `03cd262`, `e9ac02f`, `d9b0922` | 录制彻底独立为 `RecordingPage`（仅「我的录制」右上角入口）、停录命名弹窗、录制页力度显示；练习模式 `mw_set_muted(true)` 彻底静音；录制页改 `Ticker + repaint` 修复 PPT 掉帧；舞台右上角 5 格 CC64 延音踏板指示器；禁止静音练习启停 Android 前台服务修复首键闪退 |
| 和弦容差 & 力度编辑 | `d90ccd9`, `7e90760`, `13fd8b8`, `e0690fe` | 练习模式 30ms 和弦容差（歌曲分组 + 输入提前缓冲）；编辑模式 0–127 绝对值力度修改（`SetVelocityCommand`）；恢复关于页小肥鱼条目与像素头像；修复 30ms 和弦全组高亮且按完才一起灭 |
| 轻量化 & 录制预览 | `31af7da` | 录制页未开始录制时也支持空闲逆向瀑布预览（不记录、飘出即销毁）；移除内置曲目与 96MB SF2，默认回退极小 C 占位合成音色 |

---

## 3. 历史踩坑记录（避免重蹈覆辙）

1. **自选大 SF2 密集踏板段失声**
   - 根因：立体声 SF2 单音占 2 声部，踏板叠加时超 200 声部，`tsf_set_max_voices(128)` 直接丢弃新音。
   - 方案：已提高至 **512**（`windows/native/tsf_impl.c`）。
2. **多音叠加频繁破音 / 炸耳朵**
   - 根因：TSF 直接叠加声部输出超过 ±1.0，在声卡端硬削波。
   - 方案：`mw_audio.c` 主输出增加 5ms look-ahead 峰值限幅器（阈值 0.98），seek/reset 时清零状态。
3. **Android 练习模式按第一个正确键 100% 闪退**
   - 根因：卡点暂停→按键恢复导致短时间内反复 `startForegroundService` / `stopService`，触发 Android 8+ 前台服务 5 秒契约异常。
   - 方案：练习模式全程静音，`_onClockPlayState` 中 `wantService = playing && !_practiceMode`，且 Kotlin 端 `try/catch` 兜底。
4. **Android 锁屏后台播放越来越卡直至消失**
   - 根因：`PlaybackService` 只起了前台服务但未申请 `PARTIAL_WAKE_LOCK`。
   - 方案：`onStartCommand` 申请 WakeLock、`onDestroy` 释放。
5. **Android USB 电钢琴连接失败**
   - 根因：`MidiManager` 枚举不需权限，但打开 USB 设备前必须调用 `UsbManager.requestPermission()` 并在广播回调后再 `openDevice`。
6. **录制页动画卡成 PPT**
   - 根因：`RecordingPainter` 未接入 `repaint: _elapsedMs`，且原用 `Timer.periodic(16ms)` 驱动。
   - 方案：改用 `SingleTickerProviderStateMixin` + `Ticker` 更新 `ValueNotifier<double>`，直接传入 `CustomPainter(repaint: _elapsedMs)`。
7. **Windows 直接运行 `build/.../midi_waterfall.exe` 覆盖原文件报 `errno = 5` 拒绝访问**
   - 根因：原 DSH 沙盒目录带 `Low Mandatory Level` 标签，导致编译出的 exe 以低完整性运行、无法写入 Downloads 等 Medium 完整性目录。
   - 方案：迁移到 `d:\Gemini\SEEPIANO` 后已脱离 DSH 低完整性目录；若仍遇到，可执行 `icacls <exe> /setintegritylevel Medium`，或使用 Inno Setup 安装版。
8. **改移动端交互时误伤桌面端**
   - 教训：曾把「取消上边缘拖拉把手改时值」误应用到 Windows 端。任何手势/菜单改动必须显式按 `!Platform.isAndroid` / `Platform.isAndroid` 隔离并核对双方行为。
9. **平板高分屏掉帧**
   - 根因：所有可见音符都画 `MaskFilter.blur` 且循环内重复分配 `Paint`。
   - 方案：仅靠近命中线的音符绘制光晕、复用 `Paint`、更灵敏的帧耗时 EMA 自动降级。

---

## 4. 已知待办与注意事项

- **两处旧路径引用（尚未改，以免污染迁移后的 Git 工作区）**：
  - `tool/midi_ffi_smoke.dart`（第 15 行）与 `tool/preview_smoke.dart`（第 7 行）里仍硬编码了旧 DLL 路径 `D:\deepseek-harness\default-workspace\midi_waterfall\...`，后续需要跑这两个冒烟脚本时改一下即可。
  - `README.md` 仍停留在早期 P0 说明（未包含后续的 Android 完整功能、电钢琴练习/录制、力度显示、延音踏板指示器、批量编辑等），后续可按现状刷新。
- **尚未实现的可选增强**：
  - Android 双指缩放音高轴
  - Windows 端独立录制入口（目前录制入口在 Android「我的录制」页）
  - 练习模式命中率/评分统计
  - 录音多轨叠录
- **本地环境备注**：
  - 本机 git 仓库曾配置 `user.name = Lrs2233`、`user.email = 375343002+Lrs2233@users.noreply.github.com`（写在 `.git/config`，已随 `.git` 一并复制过来）。
