# 钢琴 MIDI 瀑布流练习器 — 实现计划

## 0. 已确认决策（需求澄清结论）

| 项 | 决策 |
| --- | --- |
| 目标平台 | Windows 桌面优先（P0 验收）；架构保持跨平台，Android/iOS/macOS 归 P1 |
| 布局 | **仅竖向**（Synthesia 同款：琴键横向置底，音符自上而下落入命中线）。用户明确要求：不要横向布局 |
| 音频来源 | 仅 MIDI → SF2 实时合成；不支持导入外部音频文件 |
| SF2 引擎 | TinySoundFont（MIT）起步；引擎抽象层预留 FluidSynth 替换 |
| 导出行为 | 保存时询问用户：覆盖原 MIDI（警告确认）/ 另存为标准 MIDI 副本；退出时可丢弃修改 |
| 手部分配 | 自动分配（手 + 手指）→ 用户可进入"虚拟双手调整"模式逐音符指定手/手指 → 渲染按用户选择生成 |

**未确认项按合理假设实现，标注于 README**：
- "下落速度可调" = 时间轴视觉缩放（像素/秒），不改变音频速度
- 编辑 MVP 仅"移动 + 改长度"，不含增删音符/改力度（后续阶段扩展）
- 打击乐轨（通道 9/10）默认忽略（不显示、不发声），设置中可开关
- 无美术资源：虚拟双手用程序化绘制（贝塞尔手形），后续可替换 PNG
- UI 默认中文

## 1. 环境与前置条件

| 项 | 状态 |
| --- | --- |
| VS 2026 Community（C++ 工具链，FFI 构建必需） | ✅ 就绪 |
| Flutter SDK / Dart | ❌ 未安装 → 需下载官方 zip 解压（如 `D:\tools\flutter`）并加入 PATH，**开工前置项** |
| git / winget / scoop / choco | ❌ 均不可用，SDK 安装采用官方 zip 直下方式 |

## 2. 架构

### 2.1 模块拆分（`lib/`）

| 模块 | 职责 |
| --- | --- |
| `core/midi/` | SMF 解析 + 写入（纯 Dart）：Format 0/1、多轨、running status、Note On/Off、vel=0 即 Note Off、Meta（tempo / time signature）、PPQ；非法文件明确报错；大文件解析放 isolate，不阻塞 UI |
| `core/time_map/` | tick ↔ 秒换算，全部基于 Tempo Map（纯 Dart，单测重点） |
| `core/document/` | Song 模型：音符 + Tempo Map + 手/指分配；编辑命令（Command 模式 + undo/redo） |
| `core/hand_assign/` | 自动左右手 + 手指分配算法（纯 Dart、可测） |
| `audio/` | `AudioEngine` 抽象接口 → TinySoundFont 实现；Sequencer（事件调度）；音频时钟（原子采样位置） |
| `render/` | 瀑布流 CustomPainter、键盘 Painter、双手 Painter、布局策略（vertical/horizontal） |
| `ui/` | 播放页、编辑模式、虚拟双手调整模式、SF2 选择、设置 |
| `persist/` | 设置（shared_preferences）；手/指分配 sidecar（`.hands.json`，因标准 MIDI 无法承载手/指信息） |

### 2.2 时钟与线程模型（核心约束）

- **音频线程**（native，miniaudio 回调）：TSF 渲染 → WASAPI 输出；Sequencer 状态机在此消费事件队列，**绝不回调 Dart**
- **UI 线程**：Ticker 每帧读音频时钟（原子采样位置 + 输出延迟补偿）→ 换算 playhead 秒 → 仅触发瀑布流层重绘
- Dart ↔ 音频线程：无锁事件队列（预分配）；seek/编辑以命令下发，音频线程在安全点应用
- **seek 同步恢复**：停止排程 → 重算目标时刻的发声状态 → 补发 note on/off → 重置采样位置；目标 ≤200ms 恢复同步
- 未加载 SF2 时使用自研简单合成占位音色（正弦 + 包络，无采样版权问题）

### 2.3 渲染性能策略

- 全部音符块由**单个 CustomPainter** 绘制，`RepaintBoundary` 隔离；每帧不重建 Widget 树
- 键盘/背景/网格缓存为 `Picture`，仅音符层逐帧重绘
- 可见性裁剪：音符按时间排序，二分查找可见窗口
- `Paint` 对象复用，避免每帧分配；帧时间 EMA 监控，超预算自动降级特效（光晕/阴影/图片填充 → 纯色）
- Windows 默认 Skia 光栅器（Impeller Windows 仍实验性）；代码保持 Impeller 兼容写法，不依赖 Skia 专属 API

### 2.4 状态管理选型

**Riverpod**：无 BuildContext 耦合、粒度化重建、易测。**播放头/音频时钟不经过状态管理层**——用 `ValueListenable` + `repaint` 直接驱动 painter，避免每帧 Widget 重建。

## 3. 依赖选型与许可证

| 依赖 | 用途 | 许可证 | 风险/说明 |
| --- | --- | --- | --- |
| Flutter 3.x stable | 框架 | BSD-3 | — |
| TinySoundFont（tsf.h/tsf.c） | SF2 合成 | MIT | 纯 C 单文件，FFI 静态链接，许可证零负担 |
| TML（tml.h/tml.c） | SMF→TSF 事件桥 | MIT / 公有领域双许可 | 仅作为合成器输入桥，解析仍自研 |
| stb_vorbis | SF2 内 OGG 压缩采样解码 | MIT / 公有领域 | 部分 SF2 使用 OGG 采样 |
| miniaudio（单头文件） | 音频后端（Windows=WASAPI） | 公有领域 / MIT-0 | 跨桌面+移动，预留迁移能力 |
| dart:ffi + ffigen | 原生绑定 | BSD-3 | 生成绑定而非手写 |
| riverpod | 状态管理 | MIT | — |
| shared_preferences | 配置持久化 | BSD-3 | 仅存设置与路径字符串 |
| file_picker | 选择 MIDI/SF2 文件 | MIT | — |

**许可合规**：不内置任何版权音色。默认占位音色为自研合成。README 指引用户自备音源（如 MIT 许可的 FluidR3_GM，以官方许可声明为准）。
**替代方案**（已评估、不采用，写入 README）：FluidSynth（LGPL-2.1，功能全但需动态链接与分发合规，预留抽象接口）；flutter_soloud（zlib，可作为音频后端备选）；系统 GS wavetable（不支持自定义 SF2，仅 Windows）。

## 4. 坐标定义

世界坐标：时间 `t`（秒，0 = 乐曲起点）、音高 `p`（MIDI note，默认显示 88 键 A0–C8，范围可配置）。

**竖向布局（默认）**：
- X：`x = leftPad + (p - firstKey) × keyW`；keyW 随窗口宽度自适应，白键等宽、黑键按标准钢琴比例
- Y：命中线固定 `y = hitY`（约窗口高 0.7）；音符块顶 `y = hitY - (t_on - t_now) × pps`；块高 `= 时值 × pps`（`pps` = 像素/秒，即"下落速度"，可调）
- 琴键高亮：`t_on ≤ t_now < t_off` 的键处于按下状态

**不做横向布局**（用户明确要求）：只保留上述竖向坐标。

## 5. 里程碑（每阶段可运行：dart format + flutter analyze + flutter test）

| 阶段 | 内容 | 可运行标准 |
| --- | --- | --- |
| M0 环境 | 安装 Flutter SDK → `flutter create` | `flutter doctor` 通过 |
| M1 MIDI 解析与时间轴 | 解析/写入 + TimeMap + CLI 验证工具 | 单测：时间换算/非法文件/多轨合并 |
| M2 瀑布流渲染 | 模拟时钟驱动，60fps，竖向布局 | 内置样例 MIDI 可视滚动 |
| M3 音频同步与 seek | TSF+miniaudio FFI；播放/暂停/停止/seek | 真实音频时钟接管渲染，seek 同步恢复 |
| M4 SF2 | 加载/选 preset/bank、错误提示、默认音色 | 切换音色不崩溃 |
| M5 虚拟双手 | 自动分配 + 调整模式 + 程序化手形 + 开关 + sidecar 持久化 | 手/指事件与音符同步 ≤50ms |
| M6 自定义外观 | 颜色/图片填充/特效开关 + 持久化 + 自动降级 | 设置即时生效并保存 |
| M7 编辑模式 | 拖拽移动/缩放、网格吸附、undo/redo、播放中编辑、导出询问 | 编辑立即反映播放；原文件不被静默覆盖 |
| M8 测试与性能 | 单测（时间换算/手分配/撤销重做）、性能测量、README、已知问题 | 验收标准逐条核对 |

## 6. 风险

| 风险 | 应对 |
| --- | --- |
| FFI/CMake 构建问题 | VS C++ 已就绪；绑定用 ffigen 自动生成；Android/iOS NDK/Xcode 归 P1 |
| 音频线程与 Dart 交互引起爆音/卡顿 | 无锁事件队列 + 原子时钟，音频线程零 Dart 调用 |
| 大 MIDI 卡顿 | 解析入 isolate；渲染二分裁剪；目标 60fps |
| 编辑播放中音符的语义 | 移动发声中的音符 → 立即停旧、按新值重排；已过部分不追溯 |
| SF2 版权 | 不内置音源；默认自研占位音色 |
| 手/指信息无法存进标准 MIDI | sidecar `.hands.json`（按文件路径 + 内容 hash 关联），另存 MIDI 时一并复制/询问 |

## 7. 剩余需确认项

1. **Flutter SDK 安装**：是否允许我下载官方 zip 解压到 `D:\tools\flutter` 并配置 PATH（唯一硬前置）？
2. 项目目录/应用名：默认 `D:\deepseek-harness\default-workspace\midi_waterfall`、应用名 `midi_waterfall`（可改）。
3. UI 语言：默认中文；英文切换是否入 P1？
4. 打击乐轨默认忽略——是否接受（设置中可开关）？
5. 仓库 LICENSE：建议 MIT；若 App 计划闭源可后续调整（TSF/MIT 依赖均允许）。

## 8. 补充决策记录（开工后，2026-12-29）

- **环境事实**：原计划依赖的 file_picker / shared_preferences 需要 Windows 开发者模式符号链接（本机无权限开启）→ 已改为零插件方案：纯 Dart 文件浏览器、dart:io JSON 设置文件。Flutter 3.50 废弃 `flutter/material.dart` → 改用 `material_ui` 包。
- **虚拟双手渲染**：CustomPainter + Canvas **程序化矢量手**（贝塞尔手掌 + 五指锥形路径），与瀑布流共用同一 repaint 管线与同一音频时钟；`HandSkin` 抽象预留换皮（贴图）；每手可独立开关。
- **指法算法**：移植 marcomusy/pianoplayer（MIT，© 2017 Marco Musy）的 `Hand` 算法到 Dart
  （`lib/core/hand_assign/pianoplayer_hand.dart` + 适配器）。评估文档：`midi_waterfall/docs/pianoplayer-assessment.md`。
  保留我们的左右手分裂（`chooseSplitKey`）与 home-row 启发式作 fallback；用户手动指法作为锚点输入算法。
- **指法计算 UX**：导入后先用快速启发式立刻显示手 → pianoplayer 在**后台 isolate 分段产出**，
  逐段替换为优化指法（先算窗口、边播边补后面的指法）；非阻塞进度显示；
  可选"等待指法完成"的加载动画（约十几秒，CustomPainter 动画）。
  编辑后取消旧计算并从受影响处重算；结果按内容 hash 缓存进 sidecar。
- **性能**：Dart 移植后先做 release AOT benchmark；默认 depth 5–6（实测 depth5/6/7/9 对 80 音为
  0.06/0.27/1.15/10.4s，样本上指法一致）。若仍不够快，再把内层热循环 C 化（放进现有 native DLL）。
- 本机工具：Flutter `D:\tools\flutter`；PUB_CACHE `D:\.pub-cache`；可用 `FLUTTER_PREBUILT_ENGINE_VERSION`
  = 读 `D:\tools\flutter\bin\cache\engine.stamp`（避免无 git 时的 engine version 报错噪音）。
- **BPM 控制（参考 Synthesia；用户已澄清语义）**：
  - 顶部**上方是百分比**（用户速度倍率，相对原谱 tempo，默认 100%，暂定 25%–200%）——
    **百分比才是用户操控的控件**（滑杆 / ± / 复位）；
  - **下方是绝对 BPM 读数**：`显示 BPM = 播放头处的原谱 tempo(BPM) × 百分比`，
    **实时诚实地跟随 MIDI 曲内变速**（例：原谱 120→90 BPM，百分比 80% 时读数 96→72，百分比不变）；
    暂停 / seek 时显示播放头所在位置的 tempo。
  - 实现：倍率标量作用于 TempoMap 的全部 tick↔秒 换算；播放中改动不重启、位置连续；
    MIDI 实时合成 → 变速不变调。需要一个 `TempoMap.tempoAt(tick/seconds)` 查询接口（待加）。
  - 与"下落速度"（纯视觉 px/s 缩放）是两个独立控件。默认不改写原 MIDI tempo map（仅播放设置）。
- **页面布局（用户要求）**：进度条 / 时间 / 播放控制 / BPM 等**控制区全部置于窗口最顶端**；
  其下整块区域全部留给瀑布流 + 键盘（视觉主角），**底部不再放任何控件**。
  低频设置（下落速度、音色等）收进顶栏按钮/弹出面板，保持顶栏紧凑。

## 9. 视觉与动效规范（用户重点要求：Google 风）

> 用户原话："我非常在意软件动画和风格……我是谷歌风（扁平化的图形设计+流畅独特的动画）的忠实爱好者"。
> 这是重点验收维度，不是附加项。

### 设计语言
- **Material 3 / Material You**，`useMaterial3: true`；`ColorScheme.fromSeed(seed: #1A73E8 Google Blue)`，浅色 + 深色两套，默认跟随系统。
- **扁平**：不堆阴影/拟物/重渐变；靠 **tonal surface 色阶** + 圆角形状（12/16/28px 家族）+ pill 按钮 + state layer 区分层次。
- 字阶用 M3 typescale；**数字用 tabular figures**（BPM 读数、时间不抖动）。
- 形状/尺寸/间距用统一 token，风格一致。

### 动效系统（`lib/ui/motion.dart` + 实现清单）
- 时长 token（short 50–200ms / medium 250–400ms / long 450–600ms）+ **M3 emphasized easing** `Cubic(0.2, 0, 0, 1)`；标准 easing 用于常规状态变化。
- 页面转场：Material Motion **Shared Axis**（home → player 横向轴）+ Fade Through（设置类页面）→ 用 flutter.dev 官方 `animations` 包（BSD-3，纯 Dart，无插件，符合零插件约束）。
- 组件微动：
  - 播放/暂停 icon morph（AnimatedSwitcher）+ ripple/state layer
  - 时间文本、**BPM 绝对读数滚动切换**（仅数值变化才重建那个小部件）
  - 百分比控制：M3 Slider + 数值徽标；进度条 seek 用 M3 样式
  - 顶栏菜单/面板：MenuAnchor / bottom sheet 的 M3 进出场动效
  - 主题切换：AnimatedTheme
  - 加载 / 指法优化：M3 进度指示器或自绘**音符脉冲**加载动画（CustomPainter）
  - 瀑布流微动：命中线脉冲、按键高亮颜色过渡、音符块 flat 圆角；光晕等重特效默认关闭、可开关
- **尊重 reduced motion**（`MediaQuery.disableAnimations`）：不可用动画时降级为即时切换。
- 性能约束不变：舞台层（瀑布流+双手）仍由音频时钟驱动的 CustomPainter 绘制、**不重建 Widget 树**；
  转场/微动用 Flutter 隐式动画或显式 controller；特效不足时自动降级。
- 落地文件：`lib/ui/theme.dart`、`lib/ui/motion.dart`；重做 HomeScreen / PlayerScreen 顶栏。
  当前 M2 界面仅为功能占位（Material 默认组件），**会按本节重做**。

### 9.1 用户补充确认（Material You / M3 Expressive 细节）

- **多套配色**：内置 6–8 套 Material You tonal 种子配色（Google Blue / 松绿 Teal / 丁香紫 / 珊瑚橙 / 玫瑰粉 /
  青 / 金 / 石墨…），每套用 `ColorScheme.fromSeed` 生成完整 **浅色 + 深色**角色；
  设置里色块网格选择（选中态 + 即时预览），切换用 AnimatedTheme，持久化。
  瀑布流音符块/双手/键盘高亮全部跟随当前配色的 tonal 角色。
- **波浪进度条 = Material 3 Expressive 的 wavy progress indicator**：
  顶部进度条，**已播放部分是流动的正弦波浪线**（振幅/波长/相位动画），未播放部分是平直细轨道；
  可点击/拖动 seek（M3 交互：拖动时 thumb 放大 + 数值气泡），播放中波浪向前流动、暂停时静止。
  **自绘 CustomPainter**，不引第三方包（与音频时钟、拖动 seek 完全同步可控）。
  参考：Android 16 / Compose Material3 的 `WavyLinearProgressIndicator`（Flutter 核心 SDK 未内置）；
  社区同类参考实现：material3_indicators、expressive_wavy_progress、process_bar_with_sine。
- **抽象几何图形入动画**：M3 Expressive 的 **shape morph（形状形变）**——
  播放按钮圆 ↔ 圆角方形形变、加载指示器几何形变、波浪/色块几何装饰；作为转场与 loading 的签名动效。
