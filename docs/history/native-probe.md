# D2 探针：一个不用框架的 500 行工具的替代实现

> 状态：完成（2026-12-01）。对应 [`deepening-roadmap.md`](deepening-roadmap.md) §4 D2。
> 探针系统：`eikonal.harness.experimental.native-probe`；它不替换
> `todo/tool-todo`，也不向任何组合注册自己。

## 0. 一句话

同一个 `todo_write` 合同，用 CLOS 类 + context struct + 宏展开期编译的
schema/predicate 写出来，源文件减 **58%**、测试文件减 **85%**、作者要理解的框架
概念从 **7 个降到 3 个**；但这只证明了**工具作者面**，没有证明注册、投影、生命周期
也能一起减。因此决策门落在 **20–40% 档：只换 schema/authoring 层，不动 service
容器**。

## 1. 方法

| 项 | 现有 `todo/tool-todo` | 探针 |
|---|---|---|
| 参数合同 | `%todo-write-parameters` 手写 JSON Schema + 手写 `%to-todo-list` 校验 | `define-native-tool` 在宏展开期同时生成 JSON Schema 与 predicate |
| 工具 | `define-tool`（registry authoring 宏）+ Cordis plugin | `defclass native-todo-write` + `defmethod execute-native-tool` |
| 执行上下文 | `execution` 对象 + `agent`/`session` | `native-tool-context` struct，只有一个 `append` 函数 |
| 配置 | SCHEMASTERY config + `defplugin-class` | 无（探针不接受配置） |
| 投影/注册 | session projection registry + tool runtime registry | 无（测试直接调用） |

探针**没有**使用 `defservice`、`defplugin-class`、`schemastery` 或 `cordis`。
模型边界仍是 JSON Schema；`native-todo-write-schema` 返回的 plist 就是模型看到的
参数对象。

## 2. 测量

`wc -l` 口径，不含 `.asd` 与测试 package：

| 指标 | 现有 | 探针 | 变化 |
|---|---:|---:|---:|
| 生产源行数 | 512（index 387 + errors 55 + package 70） | 214（index 194 + package 20） | **−58%** |
| 测试源行数 | 548（suite 473 + package 75） | 82（suite 75 + package 7） | **−85%** |
| 作者要理解的框架概念 | 7 | 3 | **−57%** |
| 新增一个参数的触点 | 3+（参数 schema、校验、测试） | 2（参数 spec、schema 期望） | — |
| 套件 checks | 现有 todo 套件 | 16 | 行为覆盖只到核心工具 |

概念计数的分母：现有实现要求作者理解 `defplugin-class`、`inject`、
`schemastery` config、`defservice`/service registry、session projection registry、
tool runtime registry、`define-tool`；探针只要求 CLOS 类、context struct、编译期
schema 宏。

**加参数试跑**：在探针的 `todos` item 里加一个可选 `priority integer`，改动
一处参数 spec 与一处 schema 期望，一次编译、零运行时/类型错误即通过其余 15 个
checks。现有实现的同一改动要同步 `%todo-write-parameters`、`%to-todo-list`
（如果新参数参与校验）与测试。

## 3. 行为等价的范围

探针套件覆盖：

1. 生成的 JSON Schema 与手写合同逐节点相等；
2. predicate 接受合法 wire、拒绝非法 status、缺字段、非数组顶层；
3. decoder 生成参数对象并在非法输入上报 `native-tool-arguments-error`；
4. execute 的核心语义：状态计数、追加一条 `todo/write` 快照、无 append seam 时仍返回；
5. 空列表与三个状态各一条。

**没有覆盖**：Cordis 注册、session projection 的 `todos` 读回、presentation card、
plugin 配置与 unload。它们不是"工具作者面"，也是现有 473 行套件的主要部分。

## 4. 决策门结论

按 `deepening-roadmap.md` §5 的表：

| 档位 | 判据 | 本次 |
|---|---|---|
| ≥40% 推广 | 行数/概念降 ≥40% **且行为等价** | 工具作者面满足（−58% / −57%），系统面不满足（注册/投影/生命周期未测） |
| **20–40% 只换单点** | — | **采用**：只换 schema/authoring 层 |
| <20% 停手 | — | 不采用 |

**行动**：保留 Cordis service 容器、session projection registry、tool runtime
registry 与现有 `define-tool` 的注册协议；后续若要继续，先把
`define-native-tool` 的宏展开期 schema/predicate 生成并回 `define-tool`，让 47 个
工具的作者面统一到「一份 spec 同时生成 schema 与 predicate」，不重写插件生命周期。

不做的：把 47 个工具逐个改写成探针这种无 registry 的类；那会同时重写注册、投影、
presentation 与生命周期，超出探针证明的范围。

**后续（2026-12-01 P2）**：探针里“参数 spec 同时生成 schema 与 predicate”的那一半
已经并回 `core/tools/src/tool.lisp` 的 `define-tool`：宏展开期生成一个 fast-accept
predicate，成功时跳过每次调用的 `validate-args`；失败时回退到原校验以保留
path-qualified 诊断。constructor 的 runtime `:parameters` 覆盖与编译期 map 不等时，
predicate 自动关闭，避免用旧形状接受新 schema。service 容器与注册协议未改。

## 5. 风险与回退

- **探针被误当成重写**：它不在伞的运行时路径上，也不被任何插件注入；删掉
  `experimental/native-probe/` 与 umbrella 的一行即可完全回退。
- **`define-native-tool` 的 schema 词汇比 `define-tool` 窄**：探针只支持
  string/integer/boolean/enum/array/object；并回时要保留 `define-tool` 的
  `oneOf`、`const`、数值 bound 等现有扩展点。
- **测量不是基准**：行数、概念数、触点数是静态计数；"加参数耗时"是一次试跑，
  不是多人计时。决策门只用它区分量级，不用它预测工期。

## 6. 复跑

```sh
./run-tests.sh native-probe
python3 tools/stats.py          # 系统数会多 1
wc -l experimental/native-probe/src/*.lisp todo/tool-todo/src/*.lisp
```
