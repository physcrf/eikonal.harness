# 迁移手册：一条纵切怎么做

> 状态：2026-12-03 按 P7 当前形态刷新；2026-12-04 把检查表里的“CI/门禁”改为
> 证据套件/探针。P3 已完成：Cordis / Cordis-loader / Schemastery / `native.compat`
> 全部删除，服务、配置、loader 与事件都在 `native/host` 上。本文回答两个问题：
> **新增一条能力按什么顺序做**，以及**一个新行/服务怎样接进组合根**。
> 为什么见 [`native-architecture.md`](native-architecture.md)，阶段与证据见
> [`native-roadmap.md`](native-roadmap.md)。

## 0. 为什么是纵切

横切没有可回退点：框架换到一半，所有插件同时不可用。纵切是**一条能力链从作者面
到部署面全部走通**，最小单位是**一条用户可见的能力**（例如“写 todo 并让模型看到
结果”：authoring → registry → execution → projection → persistence 五层）。

## 1. 一条纵切的固定步骤

以 `todo` 工具为例；每一步都是可提交、可回退的提交。

| # | 步骤 | 产出 | 判据 |
|---|---|---|---|
| 1 | **冻结合同** | wire 形状写成 `fixtures/wire/` 的 fixture（真实样本） | fixture 回放通过 |
| 2 | **定义对象** | 协议数据用 `defclass` 表达 | 对象能被 `print-object` 读懂 |
| 3 | **定义 condition** | 可恢复（给 restart）与边界投影分类 | 每个错误路径有名字 |
| 4 | **原生服务** | `define-service` + `:initarg` 注入依赖 | 不出现外部容器符号 |
| 5 | **原生配置** | `defconfig` 生成 slot/默认值/校验 | 配置视图是实例 |
| 6 | **接进组合根** | driver 树里加 hosted-service 规则与 row | 两档驱动 `inactive=0` |
| 7 | **恢复与基准** | 制造一次失败并原地恢复；加 bench 用例 | 恢复成功；`BENCH-OK` |

第 6 步没有适配器：构造规则（hosted-service）就是唯一接缝，见 §2.6。

## 2. 每一步的检查清单

- **2.1 冻结合同**：fixture 一条能力一个 JSON，必须取自录制会话或真实调用，不手写
  理想形状。
- **2.2 定义对象**：类名 `能力-名词`，槽名与 wire 键一一对应、顺序稳定；
  `print-object` 只打摘要；不做值类型包装。
- **2.3 定义 condition**：每域一个根类，具体条件带 `code` 槽；可恢复用
  `define-condition` + `restart-case` + `handler-bind`；不可恢复由 `project-*` 转
  outcome；断言用 `check-type` / `assert`。
- **2.4 原生服务**：依赖只从 `:initarg` 进来，类内不出现 `context-get`；协议级测试
  用 `native/service` 的 `make-service-context` + `context-start`，真实组合用
  `native/host` 的 `make-host-context` + loader。`activate` 只做注册/订阅，
  `deactivate` 只做撤销并能处理“部分启动”；disposer 交给
  `disposable-service-mixin` 统一逆序 drain；状态迁移放 `migrate-state`。
- **2.5 原生配置**：`defconfig` 生成构造器、校验、默认值与文档；schema 解析失败是
  typed `validation-error`，没有 resolver 字符串。
- **2.6 接进组合根**：服务通过 **hosted-service 规则 + row** 接入。规则是
  `define-hosted-service`，依赖用 `host-service` 解析；row 声明 `:services`、
  `:provide` 与（需要时）`:inject`。规则拿到的 `config` **就是**该 row 的配置负载，
  不要再 `(getf config :config)`。`:provide` 的键映射 `((:native-key . consumer-key)…)`
  必须显式；纯工具型服务用 `:provide nil`。树数据只写 keyword。只注册监听器的服务用
  `context-on`，activate 收集 disposer、deactivate 逆序调用。两个驱动都要查；eikonal
  侧按 id 打的 patch 也要同步。判据：两档 `inactive=0`；生产代码无旧容器引用；新服务
  有 behavior 测试，而不是只断言插件元数据。
- **2.7 恢复与基准**：制造该能力最典型的失败（磁盘满、并发写、provider 500、PTY
  断连）并在 REPL 走 restart；wire 形状变化重冻 `fixtures/wire/` 并回放；入口函数进
  `tools/bench-native.lisp`（热路径）或 `tools/bench.lisp`（行为基线）。
- **2.8 移动被广泛消费的协议**：re-home 泛函、访问器、服务名常量、条件族到
  `native/<seam>/`，旧定义同提交删除；全局换包并用 `rg -l '<old-pkg>'` 复核；在
  `test-support/<name>-testkit` 用 `host:context-mount-bundle` 补 mount helper；重生成
  伞表并删旧系统；最后跑 `ci-test.sh` 与 `check-warnings.sh`。

## 3. 命名与形态约定

包名 `eikonal.harness.<域>`；内部函数 `%` 前缀；导出面只放协议。泛型函数用名词
（`encode-event`），不用 `do-`。宏只出现在定义面（`defconfig` / `define-tool` /
`define-harness-error`），并配 `macroexpand` 测试。`deftype` 域类型放拥有该域的模块，
规则见 [`type-conventions.md`](type-conventions.md)；`ftype` 只给导出函数。

## 4. 提交与分支

一条纵切一个分支（`slice/<能力>`）；每个提交 `./run-tests.sh` 全绿，不留红的中间态；
合并前 `check-warnings.sh` 必须 0；合并后更新
[`handler-case-inventory.md`](handler-case-inventory.md)（若 handler 状态变了）。

## 5. 检查脚本与常见陷阱

脚本：`tools/ci-test.sh`（`/tests` + wire fixtures + `bench-native` 预算 + image 探针）、
`./run-tests.sh`、`tools/audit-native.py`（七不变量观察面，只报告）、
`tools/classify-handler-case.py`、`tools/bench.lisp` / `tools/bench-native.lisp`、
`tools/wire-fixtures.lisp`、`tools/check-asd-coverage.py` 与
`tools/generate-umbrellas.py --check`。

陷阱：**把 row 当对象**（row 是数据，服务才是对象）；**两条配置并存**；**对象只包
一层**（`defclass` 里全是 plist slot）；**用宏收尾**；**只跑新自测**。
