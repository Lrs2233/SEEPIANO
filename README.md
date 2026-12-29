# MIDI 瀑布流练习器（midi_waterfall）

## 下载（Releases）

最新构建的二进制在 [Releases](../../releases/latest) 里：

| 平台 | 文件 | 说明 |
| --- | --- | --- |
| Windows x64 | `SEEPIANO-Setup-0.1.0.exe` | Inno Setup 安装包（per-user 安装到 `%LOCALAPPDATA%\Programs\SEEPIANO`，带卸载器） |
| Android arm64 | `SEEPIANO-android-arm64.apk` | 直接侧载安装（Android 8.0+） |

源码构建与使用说明见下文。

Flutter 钢琴 MIDI 播放/练习应用（Windows 桌面优先）：导入 MIDI → TinySoundFont 实时合成音频 →
Synthesia 风格的竖向瀑布流（琴键置底，音符块下落至命中线）→ 虚拟双手 → 可编辑音符并导出标准 MIDI。

> Material You（M3）主题：8 套 tonal 种子配色 × 浅色/深色、波浪进度条（M3 Expressive）、
> shape morph 播放按钮、Shared Axis 转场。全部渲染为 **CustomPainter + 音频时钟驱动**（不逐帧重建 Widget 树）。

## 快速开始（Windows）

```powershell
cd D:\deepseek-harness\default-workspace\midi_waterfall
$env:PUB_CACHE = 'D:\.pub-cache'          # 本机缓存在 D 盘
$env:FLUTTER_PREBUILT_ENGINE_VERSION = Get-Content D:\tools\flutter\bin\cache\engine.stamp   # 没装 git 时消除 engine version 报错噪音

D:\tools\flutter\bin\flutter.bat pub get
D:\tools\flutter\bin\flutter.bat run -d windows       # 运行（debug）
D:\tools\flutter\bin\flutter.bat test                 # 单元/Widget 测试
D:\tools\flutter\bin\flutter.bat analyze --no-pub
D:\tools\flutter\bin\flutter.bat build windows --release
```

- Flutter SDK：`D:\tools\flutter`（Flutter 3.50.4 / Dart 3.14.4）；PUB_CACHE `D:\.pub-cache`
- 构建产物：`build\windows\x64\runner\<Debug|Release>\midi_waterfall.exe`
  + 同目录 `midi_waterfall_native.dll`（原生音频引擎，CMake 自动构建并安装到同目录）
- 工程**不使用任何 Flutter 原生插件**（本机无法开 Windows 开发者模式符号链接）：
  文件选择是纯 Dart 文件浏览器；设置是 `dart:io` JSON 文件

## 功能（P0）

| 功能 | 说明 |
| --- | --- |
| MIDI 导入解析 | Format 0/1/2 多轨；running status；Note On/Off（vel=0=Off）；力度；Tempo Map；拍号；非法文件明确报错（含字节偏移）；≥2MB 用 isolate 解析不阻塞 UI（`core/song_loader.dart`） |
| 音频播放 | TinySoundFont（SF2）+ miniaudio（WASAPI）原生 DLL；播放/暂停/继续/停止；时间显示；**波浪进度条 seek**；BPM 百分比变速（不变调）；seek 重同步 |
| 瀑布流渲染 | 竖向：琴键底、命中线、网格（小节/拍线）、音符块长度=时值 / 位置=音高；下落速度（px/s 视觉缩放）可调；音域 88 键；单 CustomPainter；可见窗口裁剪 |
| 播放控制 | 顶部控制区（进度条在最顶端）；模拟时钟回退（无 DLL/无音频设备） |
| SF2 音色 | 文件浏览器选 `.sf2` → `tsf_load_filename` → preset 列表（名称/bank/program）→ 选择切换；错误提示；未导入时用内置占位音色（自研叠加正弦+包络，48 复音）；加载在后台 isolate；超过 3.5 GiB 拒绝并提示 |
| 虚拟双手 | 自动左右手分裂（2 轨不重叠→低音轨左/高音轨右；否则按音高分裂点）；**pianoplayer 手/指算法 Dart 移植**跑在后台 isolate；矢量手（扁平圆角色块手掌+五指粗线，颜色随主题）；可按手/指显示开关；**"双手调整"模式**逐音符选手+手指；sidecar 持久化 |
| 自定义外观 | 配色规则（手/轨道/音高范围，先匹配先生效）；图片填充（png/jpg/webp/bmp，缓存 ui.Image）；光晕特效开关；**帧耗时自动降级**（EMA>33ms 关特效，<22ms 恢复）；设置持久化 |
| 编辑模式 | 拖音符块移动（时间+音高）；拖上边缘改时值；网格吸附 1/16；实时预览；Ctrl+Z / Ctrl+Shift+Z / Ctrl+Y；撤销/重做按钮；**播放中编辑立即刷新音频排程**（`mw_update_song` 保持位置）；退出询问：丢弃 / 另存标准 MIDI / 覆盖原文件（二次确认） |
| 配置持久化 | `%APPDATA%\midi_waterfall\settings.json`：配色种子、主题模式、下落速度、BPM 百分比、双手开关、SF2 路径/preset、外观配置 |

补充交互：
- **横向缩放/平移**：瀑布流区域**鼠标滚轮 = 横向缩放**（只缩音高轴，1×–8×，以光标所在键为锚点）；
  放大后可**按住左键左右拖动**平移（编辑模式下点在音符块上是拖音符，点在空白处才是平移）。竖向不做缩放。
- 文件浏览器顶部有**磁盘盘符切换**（C:、D: …），可进入任意盘目录。
- 播放页顶栏最左有**退出/返回按钮**（有未保存编辑时走"保存/丢弃/覆盖"询问），`Esc` 同效。
- 钢琴键为**大圆角**扁平键（白键整块圆角、黑键缩窄居中成胶囊）。

快捷键：`Ctrl+Z` 撤销、`Ctrl+Shift+Z` / `Ctrl+Y` 重做（编辑模式下）。`Space` 未绑定（播放按钮/进度条操作）。

## 目录结构（`lib/`）

```
core/
  midi/        smf_types.dart  smf_parser.dart  smf_writer.dart      # SMF 解析/写入
               midi_export.dart                                    # 编辑后导出（重建音符事件，保留其它事件）
  time_map/    time_map.dart                                        # TempoMap: tick↔秒、小节、tempoAtTick/bpmAtTick
  document/    song.dart  edit_commands.dart                        # Song/Note/SongDocument + Command 模式 undo/redo
  hand_assign/ hand_assigner.dart                                  # 左右手分裂 + 手指启发式（即时）
               pianoplayer_hand.dart  pianoplayer_adapter.dart       # pianoplayer Hand 算法 Dart 移植（MIT）
               fingering_isolate.dart  hands_sidecar.dart           # 后台 isolate / sidecar 持久化
  song_loader.dart  demo/demo_song.dart
audio/
  native_audio_engine.dart   # DLL FFI 封装（setSong/updateSong/play/pause/seek/setRate/SF2 等）
  audio_clock.dart           # AudioClock：位置来自音频采样时钟，Ticker 仅通知重绘
render/
  waterfall_config.dart  layout_strategy.dart  watermark… 
  waterfall_painter.dart  keyboard_painter.dart  hand_painter.dart  wavy_progress_bar.dart
  note_window.dart  note_hit_test.dart  transport_clock.dart  appearance.dart
ui/
  home_screen.dart  player_screen.dart  settings_page.dart  sound_font_sheet.dart
  file_browser.dart  motion.dart  theme/app_theme.dart
app/settings.dart  main.dart
windows/native/   mw_audio.c  tsf_impl.c  miniaudio_impl.c  mw_tsf_bridge.h  CMakeLists.txt  third_party/
tool/             dump_midi.dart  audio_smoke.dart  sf2_smoke.dart  bench_fingering.dart  update_song_smoke.dart
```

## 关键设计

- **唯一时间权威**：音频时钟（native 采样位置）→ `AudioClock.positionSeconds`。UI 每帧读同一个 `now`：
  瀑布流 `WaterfallPainter`（`repaint: clock`）、键盘高亮、双手姿态（`handPoseAt`）全部由它驱动；无单独定时器。
  无 DLL 时回退 `SimulatedClock`（同样支持 rate）。
- **Tempo Map**：所有 tick↔秒换算走 `TempoMap`（分段积分，支持中途变速/变拍号）。
  播放速度百分比不修改 TempoMap：位置按 song 秒推进，`rate = 百分比/100`；
  **顶部 BPM 读数 = 播放头处原谱 tempo × 百分比**（随曲内 tempo 变，百分比是用户操控量）。
- **音频线程零 Dart 调用**：全部调度在 native 回调里（事件表按秒排序 + 游标）。
  seek = `tsf_reset` + 重放当前发声音符 + 校正游标。`mw_update_song` 保持位置重排（编辑即时生效）。
- **渲染**：单个 `CustomPainter`：背景→网格→键盘→双手→音符块→命中线；`RepaintBoundary`；
  `shouldRepaint` 仅比较引用。`WaterfallPainter` 无 Widget 重建即可逐帧重绘。
- **命令模式**：`MoveNoteCommand / ResizeNoteCommand / AssignHandFingerCommand` + `CommandHistory`；
  `SongDocument` 通知 → `engine.updateSong` + `setState`。
- **双手指法**：加载后立即 `HandAssigner`（O(n) 启发式）给手+指；后台 `compute` 跑 pianoplayer 算法
  逐音符覆盖 finger；用户点音符可改（hand+finger）。有 sidecar 则直接恢复并跳过自动优化。
- **外观**：`AppearanceConfig`（rules/glow/imagePath/autoDegrade）→ painter；
  `SchedulerBinding.addTimingsCallback` 帧耗时 EMA 触达 33ms → `degraded` 跳过光晕；<22ms 恢复。

## 已知限制 / 已知问题

- **平台**：仅 Windows x64（P0）。Android/iOS/macOS 未验证（FFI 原生层需各自编译）。
- **SF2 内存**：TSF 把整个采样库读入并转成 float（稳态≈2×文件大小，加载峰值≈4×）。
  >3.5 GiB 拒绝加载（提示）。**2GB SF2 未实测**（没有真实大文件；按源码推算可行，需约 4GB 峰值内存）。
  SF2 单文件格式上限 4GB；20GB 级音源不支持（需流式引擎，未实现）。
- **音色**：整首曲子用同一个选中 preset（不按轨/通道做 program change、不处理 CC/弯音/踏板）；
  占位音色为简化叠加正弦。
- **手形**：扁平风格化矢量手（手掌+大鱼际+手腕+五指轮廓；非写实）。动态：
  起音 50ms 按下缓动 / 抬指 80ms 缓出 / **起音前 0.25–0.6s 滑向下一键的预备动作**（easeInOutCubic，
  按 `hand/finger` 指法驱动的 lookahead）；手掌锚点取所有手指当前落点的连续均值（平滑跟手）。
  自动手指分配是启发式+pianoplayer（其质量未经人工听感评估；golden 只对照了 3 组输入）。
- **编辑**：只支持移动/改时值（固定 1/16 吸附，不可调）；不增删音符、不编辑力度；
  导出用 Format 1 重建音符事件（其它事件原样保留）；原文件只有点"覆盖"才改（有二次确认）。
- **sidecar**：只有在用户改过手/指后才保存（存整份 hand+finger 快照）；自动计算结果不单独保存。
  文件 hash 变化（音符 id/key/tick）→ 旧 sidecar 被忽略。
- **性能**：未做真实帧率自动测量（仅 EMA 降级启发式）；拖拽没有 widget 级自动化测试；
  pianoplayer 27 音 184–423ms（AOT/JIT），大曲需后台算（已做 isolate）+ 用户可在未算完时正常播放。
- **导入的 MIDI 去掉了原 Channel 语义**（仅保留 channel 字段用于写回）；不含歌词/文字显示。
- UI 仅中文；无本地化。
- `flutter analyze` 干净、`flutter test` 63 passed（见下）；`flutter build windows --debug` 通过。
  Release 构建默认同路径 `--release`（未专门冒烟）。

## 许可证 / 第三方

本工程代码许可证：未最终确定（建议 MIT，见 PLAN.md）。

| 组件 | 来源 | 许可证 | 用法 |
| --- | --- | --- | --- |
| TinySoundFont v0.9 | github.com/schellingb/TinySoundFont | MIT（© 2017-2025 Bernhard Schelling，基于 SFZero © 2012 Steve Folta） | `windows/native/third_party/tsf.h` 静态编译 |
| stb_vorbis | github.com/nothings/stb | MIT / 公有领域 | SF3/OGG 采样解码（同编译单元） |
| miniaudio | github.com/mackron/miniaudio | 公有领域 / MIT-0 | WASAPI 输出 |
| pianoplayer | github.com/marcomusy/pianoplayer v3.0.2 | MIT（© 2017 Marco Musy） | `pianoplayer_hand.dart` 为其 `hand.py` 的 Dart 移植（非原包） |
| Flutter / material_ui | flutter.dev | BSD-3 | 框架 |
| flutter_riverpod / path / ffi | pub.dev | MIT / BSD-3 | 依赖（riverpod 暂未实际使用） |

完整许可文本在 `windows/native/third_party/LICENSE-*.txt` 与 `THIRD_PARTY_LICENSES.md`。
App **不内置任何 SF2/音色**；测试用 `florestan-subset.sf2` 仅在 `D:\tools\_ref\`（未随工程/包分发）。

## 测试

`flutter test`：**63 passed**（时间换算 / MIDI 解析写入 / 手分配 / 编辑命令撤销重做 / pianoplayer golden /
外观规则 / sidecar / 设置持久化 / 布局 / 时钟窗口 / UI 冒烟）。

差分基准：pianoplayer Python 原版在相同输入映射下：
右手音阶 `[1,2,3,1,2,3,5,1]`、右手和弦 `[1,2,5,1,2,5,1,2,3,4]`、左手音阶 `[5,4,3,2,1]` → Dart 移植完全一致。

原生冒烟工具（需先 `flutter build windows --debug` 产出 DLL）：
- `dart run tool/audio_smoke.dart`：播放位置推进 / 暂停不动 / seek(4.0) / rate=2.0
- `dart run tool/sf2_smoke.dart`：加载 florestan-subset.sf2 → 17 presets → selectPreset → 播放；非法 SF2 → -1 且原音色保留
- `dart run tool/update_song_smoke.dart`：edit 后 updateSong 位置不归零（0.4 → 0.4 → 0.7）
- `dart run tool/bench_fingering.dart`：27 音 246ms(JIT) / 184ms(AOT)
- `dart run tool/dump_midi.dart <file.mid>`：解析/时间轴验证

## 决策记录 / 假设

- 布局：**仅竖向**（用户明确不要横向布局）。
- 音频仅由 MIDI + SF2 实时合成（不支持导入外部音频文件）。
- BPM 百分比是用户操控量（默认 100%，25–200%），BPM 读数 = 当前 tempo × 百分比（绝对值，随曲内变速）。
- 虚拟双手默认关闭，从播放页右上角 ⋮ 菜单（或设置页）打开。
- 所有时间换算基于 TempoMap；编辑不覆盖原文件（除非用户在确认后选择"覆盖"）。
