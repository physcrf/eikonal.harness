# 迁移手册：一条纵切怎么做

> 状态：2026-12-03 按 P7 当前形态刷新；2026-12-04 把检查表里的“CI/门禁”改为证据套件/探针。P3 已完成：Cordis / Cordis-loader /
> Schemastery / `native.compat` 全部删除，服务、配置、loader 与事件都在
> `native/host` 上。本文现在回答两个问题：**新增一条能力按什么顺序做**，以及
> **一个新行/服务怎样接进组合根**。为什么见 [`native-architecture.md`](native-architecture.md)，
> 阶段与证据见 [`native-roadmap.md`](native-roadmap.md)。
>
> P3 之前的适配器配方已删除；需要查迁移史时看 roadmap 的 P3 段与
> [`history/log.md`](history/2026-12-harness-history.tar.gz)。

## 0. 为什么是纵切

横切（先整体换框架、再逐个搬插件）在 17.4 万行、186 个系统、单人的条件下没有
可回退点：框架换到一半，所有插件同时不可用。纵切是**一条能力链从作者面到
部署面全部走通**，每切完一条就多一条可运行的路径。

纵切的最小单位不是“一个文件”，是**一条用户可见的能力**：例如“写 todo 并让
模型看到结果”，它穿过 authoring → registry → execution → projection →
persistence 五层。

样板：`native/tool-bundle/tests/tool-todo`（配置对象 → 服务 → 注册 → 执行 → 会话记录 →
投影 fold）与它依赖的 `native/config`、`native/host`。

## 1. 一条纵切的固定步骤

以 `todo` 工具为例。每一步都是一个可提交、可回退的提交。

| # | 步骤 | 产出 | 判据 |
|---|---|---|---|
| 1 | **冻结合同** | 该能力的 wire 形状写成 fixture（输入/输出各一份） | fixture 回放通过 |
| 2 | **定义对象** | 能力自己的协议数据用 `defclass` 表达（参数、结果、错误） | 对象能被 `print-object` 读懂 |
| 3 | **定义 condition** | 失败分类：哪些可恢复（给 restart）、哪些是边界投影 | 每个错误路径有名字 |
| 4 | **原生服务** | `define-service` + `:initarg` 注入依赖 | 不出现外部容器符号 |
| 5 | **原生配置** | `defconfig` 生成 slot/默认值/校验 | 配置视图是实例，不是 plist |
| 6 | **接进组合根** | driver 树里加 `define-hosted-service` 规则与 row；由 host 构造、按依赖序激活 | 标准/最小两档 `inactive=0` |
| 7 | **恢复与基准** | 在 REPL 里制造一次失败并原地恢复；加 bench 用例 | 恢复成功；`BENCH-OK` |

第 6 步现在没有适配器：构造规则（hosted-service）就是唯一的接缝，见 §2.6。
任何一步失败，回退该提交即可，不需要回退整条链。

## 2. 每一步的检查清单

### 2.1 冻结合同

- fixture 存在 `fixtures/wire/`，一条能力一个 JSON 文本；见
  [`history/wire-fixtures.md`](history/2026-12-harness-history.tar.gz)。
- fixture 必须是**真实样本**：从一条录制会话或一次真实调用里取，不手写理想形状。
- fixture 回放通过是第 1 步的判据；不通过时先查 fixture 是不是真的取自真实调用。

### 2.2 定义对象

- 类名 `能力-名词`，槽名与 wire 键一一对应，顺序稳定。
- `print-object` 打印可读摘要，不打印整份 payload（`execution` 的先例）。
- 不做值类型包装（`native-architecture.md` §3）。

### 2.3 定义 condition

- 每个域一个根类；具体条件带 `code` 槽，`code` 只给外部投影用。
- 可恢复失败：`define-condition` + `restart-case` 具名 restart + `handler-bind` 策略。
- 不可恢复：让条件冒到边界，由 `project-*` 转成 outcome。
- 断言失败：`check-type` / `assert`，不新建条件类。

### 2.4 原生服务

```lisp
(define-service todo-tool (:mixins disposable-service-mixin :dependencies :store)
  ((store :initarg :store :reader todo-tool-store)
   (config :initarg :config :reader todo-tool-config)))

(defmethod activate ((service todo-tool))
  (service-add-disposers
   service
   (register-todo-tool (todo-tool-store service) service)))

;; No DEACTIVATE unless there is teardown beyond the drain; when there is,
;; call (call-next-method) exactly where the drain belongs.
```

- `define-service` 生成类、`make-todo-tool` 构造器、`:name`（keyword）与
  `:dependencies` 默认值；实现见 `native/service`。
- 依赖只从 `:initarg` 进来；类内不出现 `context-get`。
- 协议级测试可以用 `native/service` 的
  `(make-service-context :services (list store todo))` + `context-start`；
  真实组合用 `native/host` 的 `make-host-context` + loader（§2.6）。
  两者都按依赖顺序激活，失败回滚已启动的服务。
- `activate` 只做注册/订阅；`deactivate` 只做撤销，且必须能处理“部分启动”；
  注册的 disposer 交给 `disposable-service-mixin` 统一保管和逆序 drain。
  状态迁移放 `migrate-state`，`reload-service` 保证对象身份不变。

### 2.5 原生配置

```lisp
(defconfig todo-config
  ((max-items :type integer :default 100 :documentation "……")
   (store-path :type pathname :default #p"todos.json")))
```

- `defconfig` 生成 `make-todo-config`、校验、默认值与文档。
- 没有第二套配置：schema 解析失败是 typed `validation-error`，不是运行期
  resolver 字符串。

### 2.6 接进组合根（host loader）

组合根是 driver 的数据树；一个服务通过 **hosted-service 规则 + row** 接进来。
没有适配器，也不需要“两个方向”的桥。

```lisp
;; 构造规则：组合知识住在 driver，服务本身不查宿主。
(eikonal.harness.native.host:define-hosted-service
    my-service (host config)
  :context host
  :dependency (eikonal.harness.native.host:host-service
               host eikonal.harness.native.foo:+foo-service-name+)
  :configuration config)

;; 树里的一行：声明构造哪个原生 keyword、对消费者发布成哪个 key。
(row "my-service" "native-context-plugin"
     (list :services (vector :my-service)
           :provide (list (cons :my-service +my-service-name+))))
```

规则：

- row 的 `:config` 到达规则时**就是**这一行的配置负载；规则里直接用 `config`，
  不要再 `(getf config :config)`。
- 需要宿主服务的行在 row 上声明 `:inject`（依赖的服务 key），loader 按 fixpoint
  等待就绪；规则内部用 `host-service` 解析实例，找不到会以
  `service-entry-error` 报出，不会静默挂半棵树。
- 服务型行的 `:provide` 是 `((:native-key . consumer-key) …)`：原生 keyword 与
  消费者 import 的符号通常不同名，必须显式映射。
- 纯工具型服务用 `:provide nil`：它自己注册到 tool registry，不向树发布服务。
- 树数据只写 keyword（`#(:my-service)`）；配置会经 JSON 克隆/序列化，不要写
  需要 package 前缀的符号。
- 服务类命名前先查重（`ask-user-tool`、`present-tool` 都曾自然重名），必要时
  加 `-service`。
- 只注册监听器的服务用 host 的 `context-on`，在 `activate` 里收集 disposer，
  `deactivate` 逆序调用；`todo-tool` 与 `listener-service` 是样板。
- **两个驱动都要查**（standard 与 minimal）；eikonal 侧按 id 打的 patch 也要同步。
- 判据：两档驱动 `inactive=0`；生产代码没有旧容器/兼容层引用；
  新服务有 behavior 测试，而不是只断言插件元数据。

### 2.7 恢复与基准

- 恢复：制造该能力最典型的失败（磁盘满、并发写、provider 500、PTY 断连），在
  REPL 里走 restart，确认会话没有中断；条件与 restart 命名遵守
  [`condition-protocol.md`](condition-protocol.md)。
- fixture：wire 形状变化必须重冻结 `fixtures/wire/`，并让
  `tools/wire-fixtures.lisp` 回放通过。
- benchmark：入口函数进 `tools/bench-native.lisp`（热路径）或 `tools/bench.lisp`
  （行为基线）；`bench-native` 的预算是相对的，回退会以 exit 1 拒绝。

### 2.8 移动一个被广泛消费的协议（P3 后的做法）

`session-projection`、`commands` 这类 seam 有 30+ 消费者，逐文件改 import 不可行：

1. **re-home 协议**：把泛函、访问器、服务名常量、条件族移到 `native/<seam>/`；
   原生类实现同一组泛函，旧定义在同一提交删除。
2. **全局换包**：消费者源文件、测试包与 `.asd` 依赖里的旧包名一次替换；用
   `rg -l '<old-pkg>'` 复核，注意前缀相同的名字（`command-runtime` 会误伤
   `command-runtime-execute`）。
3. **补 shared mount helper**：在 `test-support/<name>-testkit` 用
   `host:context-mount-bundle` 挂原生实例并 provide 消费者 key；把 fixture 的
   旧插件挂载替换成 helper。
4. **删旧系统**：`python3 tools/generate-umbrellas.py` 重生成，
   `python3 tools/check-asd-coverage.py` 通过，全量套件绿。
5. **验证**：`HOME=/home/crf ./tools/ci-test.sh`、`check-warnings.sh`（project=0）、
   必要时 eikonal 受限 registry 加载。

P3 的“逐行迁移”历史阶段已经结束；现在新增能力直接按 §1/§2.6 做，不需要
“先复制旧模块、再双跑、最后退役”。

## 3. 命名与形态约定

- 包名 `eikonal.harness.<域>`；内部函数 `%` 前缀；导出面只放协议。
- 泛型函数用名词（`encode-event`），不用 `do-`。
- 宏只出现在定义面（`defconfig` / `define-tool` / `with-recovery`），并配
  `macroexpand` 测试。
- 类型：`deftype` 域类型放拥有该域的模块（如 `native/session/src/types.lisp`），
  规则见 [`type-conventions.md`](type-conventions.md)；`ftype` 只给导出函数。

## 4. 提交与分支

- 一条纵切一个分支，名字 `slice/<能力>`。
- 每个提交必须 `./run-tests.sh` 全绿；不得留下红的中间态。
- 合并前跑 `HOME=/home/crf ./check-warnings.sh`；`WARNING` 必须为 0。
- 合并后更新 `docs/handler-case-inventory.md`（若该切片的 handler 状态变了）。

## 5. 检查脚本

| 脚本 | 查什么 | 进证据套件 |
|---|---|---|
| `tools/ci-test.sh` | 全量 `/tests`、wire fixtures、`bench-native` 预算、image 探针 | 是（本地证据套件） |
| `./run-tests.sh` | 全部 `/tests` 套件 | 被 ci-test 调用 |
| `tools/audit-native.py` | 七个不变量的可数观察面（§6） | 只报告 |
| `tools/classify-handler-case.py` | 把 `handler-case` 分四类，产出 inventory | 只报告 |
| `tools/bench.lisp` / `tools/bench-native.lisp` | 行为基线与热路径预算 | bench-native 是预算探针 |
| `tools/wire-fixtures.lisp` | 回放 `fixtures/wire/` 的往返 | 是（ci-test 调用） |
| `tools/check-asd-coverage.py` / `generate-umbrellas.py` | source/ASD 覆盖与伞表 | 是（--check） |

## 6. 原生审计的七个观察面

`tools/audit-native.py` 打印，不做判定：

1. 源码规模与 `getf`（wire 出口外）+ `fixtures/wire/` 数量；
2. `handler-case` 分桶（restart / resignal / codec / isolation / review）；
3. 旧容器符号（`context-get` 与上游 provenance 注释）的残留；生产代码命中为 0；
4. 配置 schema 的旧框架引用数（0）；`defconfig` 的分布见各模块头；
5. 原生核心系统是否齐（service/config/wire/host）、`native/*` 模块数、驱动行数；
6. `save-lisp-and-die` 入口数；
7. benchmark 用例数（`bench.lisp` + `bench-native.lisp`）。

## 7. 常见陷阱

- **把 row 当对象**：row 是数据，服务才是对象；不要把交付依赖藏进 config plist。
- **两条配置并存**：schema 与手写 `getf` 同时解释同一份配置，后患比迁移本身大。
- **对象只包一层**：`defclass` 里全是 plist slot，等于没对象化；槽必须是域类型。
- **用宏收尾**：宏是定义面的工具，不是压缩行数的手段。
- **只跑新自测**：没有全量与 fixture 回放，回归会以“概率性”出现，而不是以失败出现。
