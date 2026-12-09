# 原生架构：Lisp 化的终态

> 状态：P7 刷新（2026-12-03）；2026-12-04 复核 I3 的 `context-get` 计数并把预算“门禁”措辞改为探针。本文定义「Lisp 化完成」的判据，不描述迁移步骤——
> 当前形态见 [`architecture.md`](architecture.md) §1，配方见
> [`migration-playbook.md`](migration-playbook.md)，阶段与审计证据见
> [`native-roadmap.md`](native-roadmap.md) §5。
>
> 定位：2026-11-16 的「停止全局 Lisp 化」是**按收益**收口；本文是**按终态**
> 重开。两者不矛盾：前者说“现在做不值”，后者说“如果要做，做到什么算完”。
> 一旦按本文推进，[`history/lispification-status.md`](history/2026-12-harness-history.tar.gz) §10 的
> 三件局部事被本文的七个不变量取代，§9.1 的「明确不做」条目仍有效。

## 0. 一句话

**Lisp 化不是把 plist 换成 CLOS，而是让系统用 Lisp 的四种原生设施表达自己：
对象（协议边界）、condition/restart（失败）、宏（定义面）、image + 编译器
（部署与性能）。** 判据是这四件事在系统里是否可观察，不是 `getf` 计数。

## 1. 七个不变量

完成态必须同时满足下面七条。每条都有可机器检查的观察面；检查脚本见
[`migration-playbook.md`](migration-playbook.md) §5。

### I1 边界只有两种表示

- wire plist 只存在于四个出口：`tool-result`、`event`/JSONL、LLM
  provider 请求/响应、config。
- 四个出口之外，模块之间只传对象。
- codec 是泛型函数（`encode-*` / `decode-*`），不是散落的 `getf`。
- 值类型（`session-id`、`call-id`、`time`）**不做包装**：它们是 wire 契约，
  用 `deftype` + 边界 `check-type` 表达，不引入 defstruct。

### I2 失败是一等公民

- 每个域有 condition 根类；错误码只是向外投影时的 slot。
- 可恢复失败 signal condition，并提供具名 restart；策略用 `handler-bind` 组合。
- `handler-case` 只允许出现在边界投影层；协议层出现裸 `handler-case` 即违规。
- 断言失败用 `check-type` / `assert`，不伪装成业务 condition。

### I3 服务是对象，依赖是构造参数

- 服务 = `defclass`，依赖是 `:initarg`；`make-instance` 时注入，不在运行时
  从全局 context 查找。
- 组合根（boot）持有 context 对象，context 的 slot 就是服务表；服务依赖走构造注入，
  不通过 `context-get` 名称查找（`native/*/src` 仍有 2 处边界例外，见 §1.1，2026-12-10 扫描）。
- 插件之间不通过名字互取；跨插件通信走显式协议对象或事件。

### I4 配置是数据 + 类型

- schema 是对象（`funcallable-standard-class`），可以组合、可以反射。
- 配置视图是 CLOS 实例，slot 有类型、默认值、文档。
- `defconfig` 一个宏同时生成：slot 定义、默认值、校验、文档、测试用的构造器。
- 没有 resolver 字符串与运行期名称解析。

### I5 插件是类 + 泛函生命周期

- `activate` / `deactivate` / `reload` 是泛型函数；scope 是对象。
- 状态迁移显式声明（`migrate-state`），reload 有测试。
- 插件的依赖在类定义里声明，装载器据此排序；顺序错误在加载期报错。

### I6 部署是 image

- prod image 用 `save-lisp-and-die` 生成，启动不编译、不读 ASDF。
- dev image 带 Slynk，可 attach 到运行中的 agent 进程。
- 启动时间与 image 体积有基线（[`bench-baseline.md`](bench-baseline.md)）。
- 构建命令、CLI、配置文件与 debug policy 契约见
  [`image-deployment.md`](image-deployment.md)。

### I7 热路径有类型与基准

- `deftype` 域类型 + 公共 API `ftype`；热循环有 `(declare (type ...))`。
- 热路径（host event dispatch、session append/seq、tool lookup、JSONL encode、
  tool-call/message conversion）有 benchmark。
- benchmark 有基线并进证据套件（相对阈值，不追绝对数）。

### 1.1 当前实现对照

七个不变量在今天的代码里各自由谁承担：

| 不变量 | 系统 / 文件 | 观察面 |
|---|---|---|
| I1 wire | `fixtures/wire/` + 四个 owner 系统（session / tools / llm-deepseek / config） | 冻结 fixture 逐字节回放；plist 只出现在四个 codec |
| I2 failure | `native/*/src/errors.lisp`、`docs/condition-protocol.md`、`docs/recovery-policies.md` | handler 分桶；restart 表 21 条（26 个 clause / 11 个 `restart-case`）；fault-injection 套件 |
| I3 services | `native/service`、`native/host` | `define-service` + `:initarg`；host context 的服务表；`native/*/src` 的 `context-get` 剩 2 处（command-goal / session-title），boot 与 api/turn 是组合/嵌入面 |
| I4 config | `native/config` | `defconfig`、schema 对象、CLOS 视图；零第二套 schema 实现 |
| I5 lifecycle | `native/service` 四泛函、`native/host` loader/lifecycle | `activate`/`deactivate`/`migrate-state`/`reload-service`；reload smoke |
| I6 image | `boot/delivery`、`tools/build-image.sh`、`tools/smoke-image.sh` | `save-lisp-and-die`；启动不读 ASDF；当前数字见 [`bench-baseline.md`](bench-baseline.md) §7 |
| I7 perf | `tools/bench.lisp`、`tools/bench-native.lisp`、`docs/type-conventions.md` | 12 个用例；`bench-native` 预算探针在 `tools/ci-test.sh` |

## 2. 分层

依赖方向自上而下，禁止反向：

```
        ┌──────────────────────────────────────────────┐
  boot  │ 组合根：数据树 + image 入口                   │
        ├──────────────────────────────────────────────┤
 native │ host：context / loader / events / fiber        │
        │ service / config（CLOS+MOP）                   │
        ├──────────────────────────────────────────────┤
  caps  │ fs / shell / terminal / llm wire / storage     │
        └──────────────────────────────────────────────┘
              ↑ 只有这里允许 plist（codec 内部）
```

- `native/host` 是唯一的运行时容器，不是又一层 DSL；
  `native/service`、`native/config` 是它挂载的协议层；wire codec 不在单独系统里，
  而是跟着四个出口的 owner（session / tools / llm-deepseek / config）。
- `caps` 是能力实现，它们本来就说外部协议的语言（POSIX、HTTP、JSON），
  不需要对象化内部形状。
- `core` 只依赖 `native` 的对象协议，不依赖具体服务。
- `boot` 是唯一允许知道全部服务的地方，它是数据不是代码。

## 3. 允许与禁止

| 做法 | 判断 | 理由 |
|---|---|---|
| 用 `defclass` 表示跨模块传递的协议数据 | 允许 | I1 |
| 用 plist 表示 wire 行 | 允许 | I1，wire 就是 plist |
| 用 `deftype` 表达 `session-id` 等域类型 | 允许 | 类型安全，零运行时成本 |
| 把 `session-id` 包成 defstruct | 禁止 | 要穿 JSON/文件名/`equal`，行为不变收益为负 |
| 用 `handler-case` 在边界把 condition 投影成 outcome | 允许 | I2 |
| 用 `handler-case` 在协议层吞错后返回 nil | 禁止 | 丢失恢复点 |
| 用宏消除定义面的样板（`defconfig`、`define-tool`） | 允许 | 定义面收益 |
| 为减少行数加宏 | 禁止 | 提高 `macroexpand`/定位/审计成本 |
| 服务之间用 `context-get` 取依赖 | 禁止 | I3，改成构造注入 |
| 用 `find-symbol` / 字符串查插件 | 禁止 | I5，改成类引用 |
| 用 MOP 实现 schema/可调用对象 | 允许 | I4，框架层本来就需要 |
| 用 MOP 在运行期改插件类 | 禁止 | 不可预测；reload 走显式生命周期 |

## 4. 与既有决定的关系

- **wire 兼容**：[`history/upstream-strategy.md`](history/2026-12-harness-history.tar.gz) §6 仍然有效——
  只保本仓自己的格式，不保 dsh 的。本仓格式的迁移走 `session-format-*` codec。
- **平台**：SBCL + Linux 不变（[`README.md`](../README.md)）。I6/I7 正是钉在
  SBCL 上才成立；不为可移植性做 shim。
- **非目标**：事件循环/异步回合句柄、跨实现、跨 OS 不变（逐字增量已由 adapter 的 chunk 回调提供）。
- **三套 decision**：[`decision-protocols.md`](decision-protocols.md) 的
  「`agent/pre-step` 与 `tools/post-execute` 保留 plist」在 I1 下仍然成立——
  它们是插件组合协议，不是模块间的普通数据；对象化会把每个 listener 边界变成
  转换点。本文不推翻它。

## 5. 完成判据（Definition of Done）

七条全部可观察：

1. 四个出口之外，生产代码的 `getf` 只出现在 codec 与显式标注的协议里；
2. 协议层 `handler-case` 为 0，restart 覆盖表里每个可恢复失败都有测试；
3. 服务依赖走构造注入（协议读取用 `context-service`/`host-service`）；生产 `context-get`
   `native/*/src` 只剩 2 处边界例外，不再新增；
4. 配置视图全是 CLOS 实例，没有第二套 schema 实现；
5. 生产代码（剥掉注释与字符串）零旧容器符号，reload 测试通过；
6. `save-lisp-and-die` 入口存在，冷启动不编译；
7. 热路径有基线，`bench-native` 预算探针在 `tools/ci-test.sh` 里。

这七条以 [`tools/audit-native.py`](../tools/audit-native.py)一次
跑完并打印，不设预算——只报告，作为迁移进度的唯一口径。
