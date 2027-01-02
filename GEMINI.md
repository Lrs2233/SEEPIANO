# SEEPIANO 项目开发规则（Antigravity 记忆）

本项目是 **SEEPIANO**（包名/工程名 `midi_waterfall`，仓库 `https://github.com/Lrs2233/SEEPIANO`），由原作者 **Lrs2233** 使用 Flutter 开发的跨平台钢琴 MIDI 瀑布流播放、编辑、电钢琴练习与录制应用（Windows 桌面 + Android 手机/平板）。

- 默认使用**中文**交流。
- 详细迁移背景、历史踩坑记录与里程碑见 [docs/DSH_HANDOFF.md](docs/DSH_HANDOFF.md) 与 [docs/PLAN.md](docs/PLAN.md)。

---

## 1. 本机环境与硬性约束

- **磁盘约束**：C 盘空间紧张，**所有工具、缓存、依赖、临时大文件尽量放 D 盘**。
- **核心路径**：
  - Flutter SDK：`D:\tools\flutter`（Flutter 3.50.4 / Dart 3.14.4）
  - Pub 缓存：`D:\.pub-cache`
  - Android SDK：`D:\tools\android-sdk`（Platform 36 / Build-Tools 36.1.0 / NDK 28.2）
  - Gradle 缓存：`D:\tools\gradle-home`（已配 `init.gradle` 镜像）
  - Inno Setup：`C:\Users\Redmi\AppData\Local\Programs\Inno Setup 6\ISCC.exe`（脚本 `windows/installer/seepiano.iss`）
  - 参考文件：`D:\tools\_ref\`（如测试用 `florestan-subset.sf2`）
- **零 Flutter 原生插件（严禁违反）**：本机未开启 Windows 开发者模式（无法创建符号链接），工程**不得引入需要原生插件符号链接的 pub 包**。所有平台能力均通过纯 Dart、自定义 `dart:ffi`（C/C++）或手写 `MethodChannel`（`MainActivity.kt` / `flutter_window.cpp`）实现。
- **Flutter 3.50 UI 导入**：全工程使用 `package:material_ui/material_ui.dart`（而非已弃用的 `material.dart`）。
- **常用命令（PowerShell）**：
  ```powershell
  $env:PUB_CACHE = 'D:\.pub-cache'
  $env:FLUTTER_PREBUILT_ENGINE_VERSION = (Get-Content 'D:\tools\flutter\bin\cache\engine.stamp' -Raw).Trim()
  $env:GRADLE_USER_HOME = 'D:\tools\gradle-home'
  $env:ANDROID_HOME = 'D:\tools\android-sdk'
  $env:ANDROID_SDK_ROOT = 'D:\tools\android-sdk'

  & 'D:\tools\flutter\bin\cache\dart-sdk\bin\dart.exe' format lib test tool
  & 'D:\tools\flutter\bin\flutter.bat' analyze --no-pub
  & 'D:\tools\flutter\bin\flutter.bat' test --reporter compact
  & 'D:\tools\flutter\bin\flutter.bat' build windows --release
  & 'D:\tools\flutter\bin\flutter.bat' build apk --release --target-platform android-arm64
  ```
- **Windows 编译前注意**：先结束正在运行的 `midi_waterfall.exe` 进程，否则会锁文件导致构建失败。
- **发布流程**（仅在用户明确要求发版/推送时执行）：
  1. 拷贝 APK 到 `dist\SEEPIANO-android-arm64.apk`。
  2. 运行 `ISCC.exe windows\installer\seepiano.iss` 生成 `dist\SEEPIANO-Setup-0.1.0.exe`。
  3. 确认 exe/安装包不是 Low integrity（如有需要可执行 `icacls <exe> /setintegritylevel Medium`）。
  4. `git push` 后通过 `gh release upload v0.1.0 dist\SEEPIANO-Setup-0.1.0.exe dist\SEEPIANO-android-arm64.apk --clobber` 更新 Release 附件。

---

## 2. 产品设计与 UX 铁律（严禁回退）

### 视觉与风格
- **谷歌风 / Material You (M3)**：扁平化柔和色块、大圆角（音符块圆角 6、扁平大圆角琴键）、流畅的几何动画（波浪线进度条、shape morph 播放键、圆形扩张进设置页）。
- **配色与主题**：8 套 tonal 种子配色；**默认浅色主题**；用户手动选择配色前，每次启动随机挑一套配色。
- **仅竖向瀑布流**：**严禁添加横向布局**（作者明确否决）。底部为钢琴键盘，所有播放控制栏置于最顶部（波浪进度条在顶端）。
- **关于页**：必须保留两位开发者条目与点击外链：
  - **Lrs2233** → `https://github.com/Lrs2233`
  - **小肥鱼**（副标题 `DeepSeek v4.1 Flash`，像素头像 `assets/avatars/xiaofeiyu.webp`）→ `https://www.deepseek.com`

### 音频引擎与音源
- **唯一时间权威**：真实音频采样时钟 `AudioClock`（native 回调驱动，**音频线程绝不回调 Dart**）；无原生库时回退 `SimulatedClock`。
- **仅 MIDI 实时合成**：不支持导入外部音频文件。
- **默认无内置曲目、无内置 SF2**：除演示曲 `buildDemoSong()` 外不内置任何乐曲和大型 SF2 文件；未选 SF2 时使用 C 引擎内置的极小 48 复音占位合成音色。
- **SF2 引擎参数**：TinySoundFont + stb_vorbis + miniaudio（Windows DLL 与 Android `.so` 共用 `windows/native/` C 源码）；**最大声部 512**（128 会在密集踏板段失声）；主输出带 **5ms look-ahead 峰值限幅器（阈值 0.98）**防削波破音；SF2 文件大小守卫 **3.5 GiB**。
- **BPM 逻辑**：百分比滑块（25%–200%）是用户直接控制量；BPM 读数显示**绝对值**（`当前曲内 Tempo × 百分比`），曲内变速时 BPM 读数跟着变、百分比保持不变。
- **延音踏板（CC64）**：解析、播放音频延音、键盘高亮与导出均保留 CC64；播放页舞台右上角显示 5 格圆角方块组成的踏板指示器（仅在曲子含 CC64 且非编辑模式时显示）。

### 桌面端 vs Android 端差异（改功能时务必区分平台！）
| 功能 | Windows 桌面端 | Android 手机/平板 |
| --- | --- | --- |
| 编辑移动/改时值 | 拖音符移动；**拖上边缘白色把手改时值** | 无上边缘把手；单指空白拖=平移/seek；**长按音符悬浮拖动**；选中后**双指竖直扩/收改时值** |
| 编辑菜单/批量 | 空白拖动=**框选批量编辑**（`CompositeCommand` 一步撤销）；快捷键 `Q`/`E` 分 A/B 轨、`C` 添加、`Delete` 删除、`Ctrl+Z`/`Ctrl+Shift+Z`/`Ctrl+Y` | **双击音符**弹出 M3 旋转菜单（轨道A / 轨道B / 删除 / 力度）；右上角 `＋` FAB 添加音符 |
| 窗口/缩放 | 滚轮横向缩放音高轴（1×–8×）；支持拖放 MIDI；设置存 exe 同目录 `settings.json` | 播放页强制横屏 + `immersiveSticky` + `LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS`（仅顶栏 `SafeArea`）；设置存 `filesDir/settings.json` |
| 后台播放 | — | 有声播放启前台服务 + `PARTIAL_WAKE_LOCK`；**练习模式静音时严禁启停前台服务**（防止 Android 8+ FGS 崩溃） |

### 电钢琴（MIDI 输入）练习与录制
- **软件绝不代替电钢琴发声**：连接电钢琴后仅用于**练习判定**与**录制**，屏幕键盘可高亮按键，但不通过软件播音。
- **练习模式**：
  - 进入即 `mw_set_muted(true)` **全程静音**（退出或 dispose 必须恢复 `setMuted(false)`）。
  - 支持选择 **双手 / 左手（轨道A）/ 右手（轨道B）**，非目标轨道音符照常下落不卡点。
  - **30ms 和弦容差**（`lib/core/practice/practice_tolerance.dart`）：歌曲侧 30ms 内音符归同一卡点组，输入侧记录最近 30ms 提前按键缓冲。
  - **高亮保持规则**：卡点等待时，整组 30ms 和弦的所有键都通过 `practiceHintKeys` 高亮；**按对其中部分键时已按的键不能提前熄灭**，必须等整组全部按对完成卡点后才一起熄灭并继续播放。
  - **练习中拖拽**：与普通播放一致（拖整个瀑布流 seek/平移），拖拽时暂停，松手后**定住 500ms** 重算卡点再继续下落。
- **录制模式（独立页面 `RecordingPage`）**：
  - **严禁放回播放页**！入口位于 Android「我的录制」页面右上角红色 `●` 按钮。
  - **逆向瀑布**：音符从键盘命中线向上冒出生长，松开后继续向上飘走。
  - **未开始录制时也必须有空闲预览**：进入页面即启动 `Ticker` 驱动 `RecordingPainter(repaint: _elapsedMs)`（保证 60fps 不掉帧），电钢按键会往上冒出预览音符但不记录，飘出屏幕顶端即自动销毁；点「开始录制」时清空预览并正式计时。
  - 录制页支持开启「力度显示」（关 / 亮度 / 数字）；完整记录音符力度 + 全部 CC（含 CC64）+ Pitch Bend + Program Change。
  - 停止录制弹出命名对话框（可修改默认文件名），保存至 `Android/data/com.seepiano.app/files/recordings`，返回并刷新「我的录制」（支持播放、系统分享、删除）。
- **Android USB MIDI 权限**：打开 `TYPE_USB` MIDI 设备前必须走 `UsbManager.requestPermission()` 授权流程。

### 编辑模式、力度与导出
- **力度显示**：互斥三态（`velocityMode`: 0 关 / 1 亮度 / 2 数字），使用曲内 p10–p90 归一化百分比。
- **编辑改力度**：输入 **0–127 绝对值**弹窗（不做归一化），走 `SetVelocityCommand`（支持撤销/重做，桌面编辑条、桌面框选批量条、Android 旋转菜单均有入口）。
- **编辑导出**：保持 2 轨（A/B 轨），保留原 MIDI 的 tempo/拍号/CC 等非音符事件；默认不改动原文件，覆盖原文件需二次确认，写入失败时弹出提示并支持回退「另存为」。
- **渲染性能**：瀑布流单 `CustomPainter` + `RepaintBoundary` + 二分查找可见窗口（`Song.tickOffOrder`）+ 复用 `Paint`；顶栏拆分 `AnimatedBuilder` 不随播放头整栏重建；光晕仅对靠近命中线音符绘制，帧耗时超预算自动降级。

---

## 3. 核心目录速览

- `lib/core/midi/`：SMF 解析/写入/导出（`smf_parser.dart`, `smf_writer.dart`, `midi_export.dart`）、电钢 MIDI 输入（`midi_input.dart`）
- `lib/core/document/`：`Song` / `Note` / 延音区间 / 力度分位 / `tickOffOrder`（`song.dart`）、编辑命令（`edit_commands.dart`）
- `lib/core/practice/`：30ms 和弦容差分组与判定（`practice_tolerance.dart`）
- `lib/core/hand_assign/`：物理钢琴键盘几何（`piano_geometry.dart`）、重叠容忍双轨/动态双流左右手分离（`hand_separator.dart`）、全局最优 Viterbi 钢琴指法引擎（`viterbi_fingering.dart`）+ 后台 isolate + `.hands.json` sidecar
- `lib/audio/`：FFI 音频封装（`native_audio_engine.dart`）、主时钟（`audio_clock.dart`）
- `lib/render/`：瀑布流、键盘、逆向录制、波浪进度条、外观与降级配置
- `lib/ui/`：首页、播放页（`player_screen.dart`）、独立录制页（`recording_page.dart`）、我的录制（`recordings_page.dart`）、设置、音色面板、关于页
- `windows/native/`：Windows & Android 共用的原生音频 C 代码（`mw_audio.c`, `tsf_impl.c`, `miniaudio_impl.c`, `mw_midi.c`）
- `android/app/src/main/kotlin/com/seepiano/app/`：`MainActivity.kt`（SAF/USB MIDI/外链/服务控制）、`PlaybackService.kt`（前台服务 + WakeLock）

---

## 4. 每次改动的验证标准

1. 运行 `dart format`、`flutter analyze --no-pub`（必须零报错零警告）。
2. 运行 `flutter test --reporter compact`（当前基准 **116 tests passed**），核心逻辑改动需补充单测。
3. 改动 C/C++ 原生层后需重新构建对应平台产物（Windows DLL / Android APK）才能生效。
