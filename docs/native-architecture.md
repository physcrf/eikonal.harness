# 原生架构：Lisp 化的终态

> 状态：P7 刷新（2026-12-03）；2026-12-10 复核 I3 的 `context-get` 计数；2026-12-21
> 复核 I5 泛型名；2026-12-29 HN1.7 更新可数观察面（§1.2）并退役 RH3.5 预算棘轮。
> 本文定义
> 「Lisp 化完成」的判据，不描述迁移步骤。当前形态见 [`architecture.md`](architecture.md)
> §1，配方见 [`migration-playbook.md`](migration-playbook.md)，阶段结论见
> [`native-roadmap.md`](native-roadmap.md) §1。
> 定位：2026-11-16 的「停止全局 Lisp 化」是按**收益**收口；本文是按**终态**重开。

## 0. 一句话

**Lisp 化不是把 plist 换成 CLOS，而是让系统用 Lisp 的四种原生设施表达自己：
对象（协议边界）、condition/restart（失败）、宏（定义面）、image + 编译器
（部署与性能）。** 判据是这四件事在系统里是否可观察，不是 `getf` 计数。

## 1. 七个不变量

完成态必须同时满足下面七条，每条都有可机器检查的观察面。

### I1 边界只有两种表示

- wire plist 只存在于四个出口：`tool-result`、`event`/JSONL、LLM provider 请求/响应、
  config；之外模块之间只传对象。
- codec 是泛型函数（`encode-*` / `decode-*`），不是散落的 `getf`。
- 值类型（`session-id`、`call-id`、`time`）**不做包装**：用 `deftype` + 边界
  `check-type` 表达，不引入 defstruct。

### I2 失败是一等公民

- 每个域有 condition 根类；错误码只是向外投影时的 slot。
- 可恢复失败 signal condition，并提供具名 restart；策略用 `handler-bind` 组合。
- `handler-case` 只允许出现在边界投影层；协议层出现裸 `handler-case` 即违规。
- 断言失败用 `check-type` / `assert`，不伪装成业务 condition。

### I3 服务是对象，依赖是构造参数

- 服务 = `defclass`，依赖是 `:initarg`；`make-instance` 时注入，不在运行时从全局
  context 查找。
- 组合根持有 context 对象，context 的 slot 就是服务表；`native/*/src` 仍有 2 处
  `context-get` 边界例外（见 §1.1，2026-12-10 扫描）。
- 插件之间不通过名字互取；跨插件通信走显式协议对象或事件。

### I4 配置是数据 + 类型

- schema 是对象（`funcallable-standard-class`），可组合、可反射；配置视图是 CLOS
  实例，slot 有类型、默认值、文档。
- `defconfig` 同时生成 slot 定义、默认值、校验、文档、测试用构造器；没有 resolver
  字符串与运行期名称解析。

### I5 插件是类 + 泛函生命周期

- `activate` / `deactivate` / `reload-service` 是泛型函数；scope 是对象。
- 状态迁移显式声明（`migrate-state`），reload 有测试；依赖在类定义里声明，装载器据此
  排序，顺序错误在加载期报错。

### I6 部署是 image

- prod image 用 `save-lisp-and-die` 生成，启动不编译、不读 ASDF；dev image 带 Slynk。
- 启动时间与 image 体积有基线（[`bench-baseline.md`](bench-baseline.md)）；契约见
  [`image-deployment.md`](image-deployment.md)。

### I7 热路径有类型与基准

- `deftype` 域类型 + 公共 API `ftype`；热循环有 `(declare (type ...))`。
- 热路径（host event dispatch、session append/seq、tool lookup、JSONL encode、
  tool-call/message conversion）有 benchmark，有基线并进证据套件。

### 1.1 当前实现对照

| 不变量 | 系统 / 文件 | 观察面 |
|---|---|---|
| I1 wire | `fixtures/wire/` + 四个 owner 系统 | 冻结 fixture 逐字节回放；plist 只出现在四个 codec |
| I2 failure | `native/*/src/errors.lisp`、`docs/condition-protocol.md`、`docs/recovery-policies.md` | handler 分桶；22 条 restart / 27 个 clause / 12 个 `restart-case`；恢复行为用例 |
| I3 services | `native/service`、`native/host` | `define-service` + `:initarg`；`context-get` 剩 2 处（command-goal / session-title） |
| I4 config | `native/config` | `defconfig`、schema 对象、CLOS 视图 |
| I5 lifecycle | `native/service` 四泛函、`native/host` | `activate`/`deactivate`/`migrate-state`/`reload-service`；reload smoke |
| I6 image | `boot/delivery`、`tools/build-image.sh`、`tools/smoke-image.sh` | `save-lisp-and-die`；启动不读 ASDF |
| I7 perf | `tools/bench.lisp`、`tools/bench-native.lisp`、`docs/type-conventions.md` | 13 个用例；`bench-native` 预算探针在 `tools/ci-test.sh` |

### 1.2 HN1.7 可数观察面（2026-12-29）

HN1.4/HN1.5 之后，`tools/audit-native.py` 在原有七行之外报告：

- **双表示残留**：I1 的 `getf` 总数与 allowlist 外站点数；wire fixtures 仍为
  8 条冻结字节。
- **restart / 决策覆盖**：I2 的 handler 分桶之外，加 `restart-case`、`decide-*-recovery`
  方法与 `:turn/recovery` 事件站点。
- **配置 schema 范围**：I4 的 `schemastery: refs=0` 与 `defconfig` 计数。
- **组合与依赖元数据**：I3 的 `:requires`、I5 的 `defharness`/`defpreset` 与
  driver rows。
- **API 边界**：`eikonal.harness.api` 的导出数，以及（本仓旁有 eikonal 检出时）
  eikonal 聊天后端在 api/api.values/util 之外的 ASDF 依赖与源码引用数。
- **reload/live**：reload 命名的测试、reload 矩阵行、`tools/smoke-reload.lisp`
  是否存在、`migrate-state` 专门方法数。

这些数字只报告，不设阈值。HN1.7 退役了 RH3.5 的 `tools/audit-budget.txt` 棘轮：
它跟踪的 `api_exports`、`handler_case` 等数字按 HN1.1/HN1.2/HN1.5 的设计增长
（或迁移期间已回不到旧值），继续把它当门禁只会逼着改错口径；上游兼容的新需求
统一按 [`native-contract.md`](native-contract.md) §6“证明外部消费者 + 显式格式
工作”处理。[`PORT-DIFF.md`](PORT-DIFF.md) 与模块头的“Differences from the original”
从 HN1.7 起是语义出处与历史记录，不是每次变更必填的对齐项。
`tools/nightly.sh` 的 audit 步骤改为只报告。

## 2. 分层

依赖方向自上而下：`boot`（组合根：数据树 + image 入口）→ `native`（host：context /
loader / events / fiber；service / config：CLOS+MOP）→ `caps`（fs / shell / llm wire /
storage）；**只有 codec 内部允许 plist**。`native/host` 是唯一运行时容器；
`native/service`、`native/config` 是它挂载的协议层；wire codec 跟着四个出口的 owner。
`caps` 本来就说外部协议的语言（POSIX、HTTP、JSON），不需要对象化内部形状。

## 3. 允许与禁止

允许：用 `defclass` 表示跨模块传递的协议数据（I1）、plist 表示 wire 行（I1）、`deftype`
表达 `session-id` 等域类型、边界 `handler-case` 投影（I2）、用宏消除定义面样板（I4/I5）、
用 MOP 实现 schema/可调用对象（I4）。
禁止：把 `session-id` 包成 defstruct（要穿 JSON/文件名/`equal`）、协议层 `handler-case`
吞错后返回 nil、为减少行数加宏、服务之间用 `context-get` 取依赖、用 `find-symbol`/
字符串查插件、运行期用 MOP 改插件类。
wire 兼容只保本仓格式（格式迁移走 `session-format-*` codec）；平台 SBCL + Linux 不变；
[`decision-protocols.md`](decision-protocols.md) 的保留 plist 在 I1 下仍成立：它们是插件
组合协议，不是模块间的普通数据。

## 5. 完成判据（Definition of Done）

七条全部可观察：

1. 四个出口之外，生产代码的 `getf` 只出现在 codec 与显式标注的协议里；
2. 协议层 `handler-case` 为 0，restart 覆盖表里每个可恢复失败都有测试；
3. 服务依赖走构造注入（协议读取用 `context-service`/`host-service`）；生产
   `context-get` 的 `native/*/src` 只剩 2 处边界例外，不再新增；
4. 配置视图全是 CLOS 实例，没有第二套 schema 实现；
5. 生产代码（剥掉注释与字符串）零旧容器符号，reload 测试通过；
6. `save-lisp-and-die` 入口存在，冷启动不编译；
7. 热路径有基线，`bench-native` 预算探针在 `tools/ci-test.sh` 里。

这七条以 [`tools/audit-native.py`](../tools/audit-native.py) 一次跑完并打印，不设
预算——只报告，是迁移进度的唯一口径。
