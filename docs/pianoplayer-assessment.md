# pianoplayer 指法算法移植评估

> 评估对象：https://github.com/marcomusy/pianoplayer （master，v3.0.2，921★）
> 本地副本：`D:\tools\_ref\pianoplayer-master\`（zip 于 `D:\tools\_ref\pianoplayer.zip`）
> 评估时间：2026-12-29

## 结论

**值得移植。** 算法核心纯 Python 标准库、无第三方依赖，数据进出清晰，MIT 许可；
预计 Dart 移植 + 适配 + 测试约 0.5–1 天。主要风险是**计算量**（每音符做 9 步回溯搜索），
需要 isolate + 缓存 + 可调搜索深度。

## 代码结构（只取算法核心）

| 文件 | 行数 | 说明 | 是否移植 |
| --- | --- | --- | --- |
| `pianoplayer/hand.py` | ≈580（含注释/文档字符串） | `Hand` 类：指法优化全部逻辑 | ✅ 移植 |
| `pianoplayer/models.py` | 148 | 只需 `INote` 数据字段语义 + `keypos_midi()` | ✅ 按需重写 |
| `pianoplayer/core.py`、`musicxml_io.py`、`scorereader.py` 等 | — | I/O：MusicXML/pretty_midi/PIG 读取、输出、CLI、GUI | ❌ 不移植（用我们自己的 Song 适配） |

`hand.py` 的 import 仅：`logging`、`typing`、`pianoplayer.models.INote`。
`pyproject.toml` 唯一运行依赖 `rich`（仅 CLI 日志用，算法不需要）。
外部依赖：**零**（不需要 music21 / pretty_midi / numpy 跑核心）。

## 算法要点

- 对每个音符取**向前窗口**（autodepth：从 4 逐步到 9，按音符时间跨度 ≤3.5s 截断；手动 depth 3–9）。
- 窗口内 **DFS 回溯** 枚举手指 1–5；`skip()` 局部剪枝：
  同指不同音重复、反向跨越、黑键拇指规则、和弦内手指顺序（右手升序/左手降序）、
  各指对最大跨距阈值等。
- 代价函数 `ave_velocity()`：加权平均手指移动速度 dx/dt（cm/s），
  手指力度权重、黑键偏置、和弦惩罚（重复指、音高-手指单调性）。
- `_enforce_chord_group_consistency()`：同和弦组指法一致。
- **锚点**：已有 fingering 会保留并作为后续优化起点（可与我们的手动调整天然衔接）。
- 手大小预设 XXS..XXL 缩放指距/跨度；左手通过 x 镜像复用右手逻辑。
- 不含"左右手分配"（上游假设手已分好：MusicXML part / MIDI instrument）→ 我们的 `chooseSplitKey` 保留。
- 不含手形渲染（那是我们自己的绘制层）。

## 从我们的 Song 适配 INote（全部可得）

| INote 字段 | 来源 |
| --- | --- |
| `time`（秒） | `tempoMap.tickToSeconds(note.tickOn)`（上游 pretty_midi 也是秒） |
| `duration`（秒） | tickToSeconds(tickOff) − tickToSeconds(tickOn) |
| `x`（cm） | `keypos_midi(p) = 16.5*(p ~/ 12) + (p % 12)*16.5/7` |
| `isBlack` | `pitch % 12 ∈ {1,3,6,8,10}` |
| `isChord` / `chordID` / `chordnr` / `NinChord` | 按相同 tickOn 分组；上游还会把和弦内音符按 `chord_note_stagger_s`（默认 0.05s）错开 onset，使和弦音符按顺序处理 |
| `measure` | 置 0（不启用小节范围过滤）；需要时可用 `tempoMap.barAtTick` |
| `fingering` | 写回我们的 `Note.finger`（已有值可作锚点） |
| `octave` / `name` | 仅日志/显示用（pitch ~/ 12 等） |

## 性能实测（打包 Python 3.12.14，原版代码，未改）

| 输入 | 耗时 |
| --- | --- |
| 8 音 C 大调音阶 | 0.047 s（输出 1-2-3-1-2-3-5-1） |
| 30 音随机音阶 | 5.8 s |
| 80 音 | 14.2 s |
| 150 音 | 30.5 s |

约 **0.2 s/音符**（depth=9）。2000 音符的曲子 Python 原版需 ~7 分钟。

**对策**：
1. 在后台 isolate 里计算，可取消、带进度；
2. 结果按歌曲内容 hash 缓存到 sidecar，编辑后仅局部失效；
3. 默认降低搜索深度（如 6）或设节点预算，提供"质量/速度"档；
4. 可选复用上一个窗口的解（与原版结果可能略有差异，作为加速档）；
5. Dart 版实现后先 benchmark，再定默认档位。

## 移植与测试计划

- 新增 `lib/core/hand_assign/pianoplayer_hand.dart`（Hand 的 Dart 移植，保留原有逻辑与注释摘要）；
- 新增适配层：`Song` → 每手 `INote` 列表 → `Hand.generate` → 写回 `Note.finger`；
- 现 `HandAssigner` 的左右手分裂保留（指法引擎只处理"已分好手"的音符）；
- 现 home-row 启发式保留为 fallback / 快速模式；
- 测试：移植 `tests/test_hand_regression.py` 的行为要点（锚点保留、measure 范围、深度、和弦一致性），
  **差分测试**：捆绑 Python 3.12 可直接 `sys.path` 引用原版 `models.py`+`hand.py`（无需 pip），
  对同一批输入跑原版得 golden，比对 Dart 输出；
- 许可合规：加 `THIRD_PARTY_LICENSES`/`LICENSE-pianoplayer`（MIT，© 2017 Marco Musy），README 注明来源。

## 建议

- M5（虚拟双手）阶段实施移植，并在接入时做上面 5 项性能对策；
- 是否现在（M3 之前）就做：取决于是否想先验证指法效果——不影响音频/渲染里程碑。
