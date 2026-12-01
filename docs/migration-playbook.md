# 迁移手册：一条纵切怎么做

> 状态：草案（2026-12-01）。配套 [`native-architecture.md`](native-architecture.md)
> 的不变量与 [`native-roadmap.md`](native-roadmap.md) 的阶段。
>
> 本文只回答一个问题：**拿到一个系统/插件，从 cordis 形态改到原生形态，按什么
> 顺序改、改完怎么算完。** 不解释为什么（见架构文档），不排期（见路线图）。

## 0. 为什么是纵切

横切（先整体换框架、再逐个搬插件）在 16.8 万行、168 套件、单人的条件下没有
可回退点：框架换到一半，所有插件同时不可用。纵切是**一条能力链从作者面到
部署面全部走通**，每切完一条就多一条可运行的原生路径，旧路径原样保留。

纵切的最小单位不是“一个文件”，是**一条用户可见的能力**：例如“写 todo 并让
模型看到结果”，它穿过 authoring → registry → execution → projection →
persistence 五层。

已有的样板：`native/tool-todo`（配置对象 → 服务 → 注册 → 执行 → 会话记录 →
投影 fold，21 个 checks）与它依赖的 `native/config`（14 个 checks）。

## 1. 一条纵切的固定步骤

以 `todo` 工具为例。每一步都是一个可提交、可回退的提交。

| # | 步骤 | 产出 | 判据 |
|---|---|---|---|
| 1 | **冻结合同** | 该能力的 wire 形状写成 fixture（输入/输出各一份） | 旧实现跑 fixture 通过 |
| 2 | **定义对象** | 能力自己的协议数据用 `defclass` 表达（参数、结果、错误） | 对象能被 `print-object` 读懂 |
| 3 | **定义 condition** | 失败分类：哪些可恢复（给 restart）、哪些是边界投影 | 每个错误路径有名字 |
| 4 | **原生服务/插件类** | `define-service` + `:initarg` 注入依赖，替换 `defplugin-class` | 不出现 `cordis:` 符号 |
| 5 | **原生配置** | `defconfig` 生成 slot/默认值/校验，替换 schemastery | 配置视图是实例，不是 plist |
| 6 | **接回旧容器** | 用 `native.compat` 适配器把它挂进现有树 | 168 套件全绿 |
| 7 | **双跑与恢复** | 回放 fixture；在 REPL 里制造一次失败并原地恢复；跑 benchmark | 输出逐字节一致；恢复成功；有数字 |

第 6 步是关键：**纵切完成时旧容器还在**。适配器让原生插件与 cordis 插件共存，
直到 P3 才删容器。任何一步失败，回退该提交即可，不需要回退整条链。

## 2. 每一步的检查清单

### 2.1 冻结合同

- fixture 存在 `fixtures/wire/`，一条能力一个 JSON 文本；见 [`wire-fixtures.md`](wire-fixtures.md)。
- fixture 必须是**真实样本**：从一条录制会话或一次真实调用里取，不手写理想形状。
- 旧实现对新 fixture 的通过是第 1 步的唯一判据；不通过说明 fixture 错了。

### 2.2 定义对象

- 类名 `能力-名词`，槽名与 wire 键一一对应，顺序稳定。
- `print-object` 打印可读摘要，不打印整份 payload（`execution` 的先例）。
- 不做值类型包装（`native-architecture.md` §3）。

### 2.3 定义 condition

- 每个域一个根类；具体条件带 `code` 槽，`code` 只给外部投影用。
- 可恢复失败：`define-condition` + `restart-case` 具名 restart + `handler-bind` 策略。
- 不可恢复：让条件冒到边界，由 `project-*` 转成 outcome。
- 断言失败：`check-type` / `assert`，不新建条件类。

### 2.4 原生服务（P1 已可用）

```lisp
(define-service todo-tool (:dependencies :store)
  ((store :initarg :store :reader todo-tool-store)
   (config :initarg :config :reader todo-tool-config)))

(defmethod activate ((service todo-tool))
  (register-todo-tool (todo-tool-store service) service))

(defmethod deactivate ((service todo-tool))
  (unregister-todo-tool (todo-tool-store service)))
```

- `define-service` 生成类、`make-todo-tool` 构造器、`:name`（keyword）与
  `:dependencies` 默认值；实现见 `native/service`。
- 依赖只从 `:initarg` 进来；类内不出现 `context-get`。
- 组合根构造并注册：`(make-service-context :services (list store todo))`；
  `context-start` 按依赖顺序激活，失败回滚已启动的服务。
- `activate` 只做注册/订阅；`deactivate` 只做撤销，且必须能处理“部分启动”；
  状态迁移放 `migrate-state`，`context-reload` 保证对象身份不变。
- 插件级的 `register-tool`/`register-plugin` 钩子随各能力切片出现；P1 只到服务层。

### 2.5 原生配置

```lisp
(defconfig todo-config
  ((max-items :type integer :default 100 :documentation "……")
   (store-path :type pathname :default #p"todos.json")))
```

- `defconfig` 生成 `make-todo-config`、校验、默认值与文档。
- 旧的 schemastery schema 在同一提交里删除；不允许两套配置并存。

### 2.6 接回旧容器

`native.compat` 提供两个方向的适配器（P1 已可用）：

- `native-context-plugin`：把一组原生服务作为 cordis 插件挂进现有树；服务名
  成为 cordis 服务，`context-get` 拿到的就是原生对象。dispose 插件的 fiber
  会按依赖逆序停止原生上下文。
- `cordis-context-service`：一个原生服务，内部起一个 cordis context 并按列表
  挂载插件；`cordis-context-service-context` 把 context 交回原生消费者。

规则：

- 适配器只做两件事：解析配置、转发生命周期；不承载业务逻辑。
- 需要宿主服务的原生服务用 `define-hosted-service` 声明构造规则；规则里必须从
  `(cordis:context-root host)` 读兄弟服务——插件自己的子 context 在激活期看不到
  它们（这是实测出来的坑，不是理论）。规则的第二个参数是 row 的 `:config`，
  服务的设置以数据形式写在树里，不要硬编码。
- 有投影的服务把投影注册表也作为可选依赖注入，激活时注册、撤销时 dispose；
  `todo-tool` 是样板（投影 handle 的生命周期有测试）。
- 树数据里只写 keyword（`#(:todo-tool)`），不要写需要 package 前缀的符号：配置
  会经过克隆/序列化，奇数长度的 list 会被当成 plist 补 `NIL`（实测坑）。
- 移植模块可能已有与 `define-service` 自然命名冲突的类/构造器（如 `ask-user-tool`）；
  原生服务类命名前先查，必要时加 `-service`。
- 适配器交给托管规则的 `config` **已经是 row 的 `:config` 负载**，规则里直接用
  `config`，不要再 `(getf config :config)`（这一层多解了一次，曾让 todo 的
  `:allow-parallel-in-progress` 与 working-directory 的工具名静默失效）。
- 需要宿主服务的行在 row 上声明 `:inject`（不是 config 里）：适配器没有 inject，
  否则会在服务就绪前激活；规则里用 `host-service`（先 host 再 root）解析服务。
- row 级 `:inject` 的列表必须能被 loader 原样保留：整数个名字、奇数个名字都合法；
  loader 曾把名字列表当 plist 补 NIL（已修，见 roadmap）。遇到 `required service NIL`
  先查这一层。
- preset 内的行：原生服务从 composition root 拿到的 context 可能解析不到宿主服务，
  一律把需要的服务作为**实例**注入（构造参数），tool body 不要 `context-get`。
- service 型行的原生类**不能**继承框架的 `cordis:service`：经 `context-provide`
  提供它会让框架把它当服务再激活一次（`CONTEXT-REFLECT NIL`）。要么用普通类实现
  协议泛函，要么先把它变成纯协议类。
- service 型行用 `:provide ((:native-name . cordis-key) ...)`：移植服务的消费者按
  它所在包导出的符号解析，和原生类的 keyword 不同名，必须显式映射。
- 纯工具型原生服务用 `:provide nil`：它自己注册到 registry，不向树发布服务；
  preset 会拒绝未隔离 realm 里的服务。
- 只注册监听器的插件（无 inject、无 provide）用宿主能力：`listener-capability`
  交出 `(name handler) -> disposer`，`emitter-capability` 交出 emit；服务在
  activate 里注册、deactivate 里调用 disposer。`listener-service` 是测试样板。
- 判据：`./run-tests.sh` 全绿；被迁移的服务不再出现在 `defplugin-class`
  注册表里；两个方向各至少一条行为测试（`native.compat/tests` 是范例）。

### 2.7 双跑与恢复

- 回放：同一 fixture 喂旧实现与新实现，逐事件比较 JSON 文本（不是对象相等）。
- 恢复：制造该能力最典型的失败（磁盘满、并发写、provider 500），在 REPL 里
  走 restart，确认会话没有中断。
- benchmark：该能力的入口函数进 `tools/bench.lisp` 的用例表。

## 2.7 P3 行迁移配方（2026-12 实践）

一条**行**（loader entry）的迁移与纵切不同：不新增能力，只把已存在的 cordis
插件换成一个原生服务，再接回同一棵树。19 条行迁完后，步骤已经固定：

1. **复制模块**：`src/*.lisp` 与 `tests/*.lisp` 复制到 `native/<name>/`，包名改成
   `eikonal.harness.native.<name>`；保留原模块直到新套件全绿。
2. **类/构造器先查重**：移植模块里可能已有同名类或构造器（`ask-user-tool`、
   `present-tool`）。原生服务类名冲突时加 `-service`。
3. **服务化**：删除 `defplugin-class`/`cordis:activate` 尾巴，换成
   `define-service`；**所有**原 `cordis:context-get` 的服务改由构造参数注入
   （`:context` 只用于注册所有权）。`activate` 收集每个注册的 disposer，
   `deactivate` 逆序撤销；监听器/投影/定时器都算注册。
4. **测试改挂**：fixture 里的 `plug ctx 'plugin` 换成局部 `mount-<name>`：
   通过 `native-context-plugin` 挂载、`:provide nil`、实例用
   `native.compat:host-service` 解析（scope/preset 内可用）。插件元数据断言
   （`find-plugin-by-name`/`plugin-spec-*`）删掉或换成行为/配置校验用例；
   与源码套件的 check 数逐项对齐。
5. **行切换**：驱动树里加 `define-hosted-service` 规则（`host-service` 取实例，
   `:configuration config`），row 改成 `"native-context-plugin"` +
   `:services #(:<name>-service)` + `:provide nil` + 行级 `:inject`（服务名）。
   **两个驱动都要查**（standard 与 minimal），eikonal 侧有按 id 打的 patch 也要
   同步成适配器配置形状。
6. **退役**：先确认没有其他系统依赖移植包（`rg -l '<pkg>'`），删除移植目录，
   `python3 tools/generate-umbrellas.py` 重生成，`check-asd-coverage.py` 通过。
7. **验证**：新套件 + `standard-driver` + 全量 `run-tests.sh`（唯一已知红是
   fs-sandbox 的只读 `/tmp`）+ `check-warnings.sh`（project=0）。

踩过的坑（都已在框架/手册里修掉或记录）：

- 行级 `:inject` 曾被 loader 的 `interpolate` 当 plist 补 NIL（已修，见 roadmap）；
- preset 内的行必须实例注入，不能靠 context 查找；
- 适配器提供的服务类不能继承 `cordis:service`（`CONTEXT-REFLECT NIL`）；
- 提交时用 `git add -A`，手写路径清单已三次漏掉 `boot/` 或 `native/compat`。

## 2.8 协议换根波次（一个服务被几十个系统消费时）

`session-projection`、`commands` 这类 seam 有 30+ 消费者，逐文件迁移不可行；固定流程：

1. **先做原生实现 + 桥接**：native 类实现同一组协议函数；legacy 包里的泛函/访问器
   若被消费者读取，在 native 包给原生类加方法，并让 native 包 import/再导出 legacy
   的服务名常量（保证 key 是同一个符号）。
2. **全局改包引用**：把所有消费者文件里的 legacy 包名替换成 native 包名
   （源文件、测试包、asd 依赖）。
3. **跑全量拿到失败清单**：失败通常全是"测试直接挂载旧插件"的调用点。
4. **做一个共享挂载 helper**（`test-support/<name>-testkit`），通过适配器挂原生
   实例并 provide 回消费者 key；把失败清单里的挂载点替换成 helper，并给对应
   `/tests` 系统加依赖。
5. **再删 legacy 系统之前**：`rg` 确认没有 asd 依赖它；**注意 native 系统自身可能
   依赖 legacy 的协议类/常量**（桥接锚点）——这种情况 legacy 必须保留，只换行。
6. **验证**：全量 + check-warnings + 必要时 eikonal 受限 registry 加载。

两类错误会反复出现，已踩过：全局改名会误伤前缀相同的名字（把
`#:command-runtime` 改掉时 `#:command-runtime-execute` 也被误改）；删除 legacy前
没查 native 对它的依赖。

## 3. 命名与形态约定

- 包名 `eikonal.harness.<域>`；内部函数 `%` 前缀；导出面只放协议。
- 泛型函数用名词（`encode-event`），不用 `do-`。
- 宏只出现在定义面（`defconfig` / `define-tool` / `with-recovery`），并配
  `macroexpand` 测试。
- 类型：`deftype` 域类型放 `util/types`；`ftype` 只给导出函数。

## 4. 提交与分支

- 一条纵切一个分支，名字 `slice/<能力>`。
- 每个提交必须 `./run-tests.sh` 全绿；第 6 步之前的提交可以带适配器，但不能红。
- 合并前跑 `./check-warnings.sh`；`WARNING` 必须为 0。
- 合并后更新 `docs/handler-case-inventory.md`（若该切片的 handler 状态变了）。

## 5. 检查脚本（待建）

| 脚本 | 查什么 | 进 CI |
|---|---|---|
| `tools/audit-native.py` | 七个不变量的可数观察面（§6） | 只报告 |
| `tools/classify-handler-case.py` | 把 `handler-case` 分四类，产出 inventory | 只报告 |
| `tools/bench.lisp` | 三条热路径的耗时基线 | 相对门禁（P5 起） |
| `tools/wire-fixtures.lisp` | 回放 `fixtures/wire/` 的往返 | 是（独立脚本） |

## 6. 原生审计的七个观察面

`tools/audit-native.py` 打印，不做判定：

1. 四出口之外的 `getf` 数（按目录）；
2. 协议层 `handler-case` 数（来自 inventory 的 protocol 桶）；
3. `cordis:context-get` / `cordis:inject` 的生产引用数；
4. `schemastery:` 引用数与 `defconfig` 数；
5. `cordis:` 引用的插件类数；
6. `save-lisp-and-die` 入口是否存在；
7. benchmark 是否至少有 3 条用例。

## 7. 常见陷阱

- **把适配器当终态**：`native.compat` 的每个导出都要在 P3 的删除清单里。
- **两条配置并存**：schemastery 与 `defconfig` 同时生效，后患比迁移本身大。
- **对象只包一层**：`defclass` 里全是 plist slot，等于没对象化；槽必须是域类型。
- **用宏收尾**：宏是定义面的工具，不是压缩行数的手段。
- **跳过双跑**：只跑新实现的自测，回归会以“概率性”出现，而不是以失败出现。
