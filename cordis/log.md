# Cordis Common Lisp 移植日志

记录于 2026-09-19

## 一、目标与范围

把 `deepseek-harness/vendor/cordis/src/` 下的 TypeScript 插件框架核心改写成
Common Lisp。原版 9 个文件里有一个是 barrel `index.ts`，实际模块 8 个，本移植
编译成 9 个源文件，barrel 的角色由 `package.lisp` 承担。

移植是**显式函数式且同步**的。下面第六条记了并发那一处的语义判断。

## 二、模块对应

| 源文件 | 行数 | 对应原版 | 职责 |
|---|---|---|---|
| `src/package.lisp` | 99 | `index.ts` | 包定义、187 个导出符号、全局量的类型声明 |
| `src/utils.lisp` | 323 | `utils.ts` | 条件体系、`disposable-list`、跨模块数据结构 |
| `src/fiber.lisp` | 429 | `fiber.ts` | 插件生命周期状态机、effect 注册与逆序释放 |
| `src/context.lisp` | 265 | `context.ts` | 依赖容器、context 继承与隔离域 |
| `src/reflect.lisp` | 185 | `reflect.ts` | 服务注册表、accessor、mixin、可用性通知 |
| `src/events.lisp` | 260 | `events.ts` | 五种派发模式、监听器生命周期 |
| `src/logger.lisp` | 357 | `logger.ts` | 消息缓冲、exporter、256 色格式化 |
| `src/service.lisp` | 162 | `service.ts` | 服务基类、配置合并与拦截 |
| `src/registry.lisp` | 305 | `registry.ts` | 插件注册、形态解析、`defplugin` / `defservice` |
| 合计 | 2385 | | |

测试 1614 行，118 个 `test` 用例。文件对应见第七节。

## 三、关键决策

以下六处不是逐句翻译，是重写。

1. **Proxy 层取消**。原版用 Proxy 把属性访问劫持成 `context.events` / `ctx.foo`，
   本移植改成显式穿参 `(context-get ctx 'events)`。代价是调用点啰嗦，收益是调用
   关系完全可见。配套地 `@Inject` 装饰器不移植，因为「延迟到服务可用」的语义在
   CLOS 下没有对应物（服务是读出来的，不是注入字段），只保留它的依赖声明角色。

2. **Promise 链换成显式状态机**。`fiber-drive` 用一个 driver 循环处理
   pending / active / failed 的迁移与重入，取代原来的 `.then()` 链。这同时解决了
   原版里 effect 重入的坑。

3. **插件元数据挂名字符号**。JS 可以 `Object.assign(fn, {...})` 给函数挂属性，
   CL 函数不能，所以 `defplugin` / `defservice` 把元数据注册在名字符号上。
   `context-plugin` 接受名字、函数、CLOS 类与 `object-plugin` 实例四种形态。

4. **失败用条件而不是字符串**。原版只有 `INACTIVE_EFFECT` 一个错误码，其余全是
   带消息的裸 `Error`。这里统一成条件族，调用方按 `cordis-error-code` 分派而不是
   匹配消息文本。

   | 条件 | code | 基类 | 触发点 |
   |---|---|---|---|
   | `inactive-effect-error` | `:inactive-effect` | `cordis-error` | 在已释放或正在卸载的 fiber 上建 effect |
   | `invalid-effect-error` | `:invalid-effect` | `cordis-error` | effect 体返回的不是函数或函数列表 |
   | `invalid-plugin-error` | `:invalid-plugin` | `cordis-error` | 插件形态不认识，随带收到的值 |
   | `validation-error` | `:invalid-config` | `cordis-error` | 配置校验未通过，随带 issues |
   | `aggregate-error` | `:aggregate` | `cordis-error` | 监听器失败聚合，随带 errors |
   | `cannot-get-error` | `:cannot-get` | `property-error` | 缺 inject 声明，或在失活上下文里读必需服务 |
   | `cannot-set-error` | `:cannot-set` | `property-error` | 未 provide，或跨 fiber 写入 |
   | `duplicate-property-error` | `:duplicate-property` | `property-error` | 属性已声明为另一种类型 |
   | `duplicate-service-error` | `:duplicate-service` | `property-error` | 同名服务已被注册 |

   后四个继承 `property-error`，共享 `property-error-name` 读出出错的名字。

5. **跨模块数据结构集中在 `utils.lisp`**。`prop`、`impl`、`plugin-spec` 三个 struct
   定义在最先编译的 `utils.lisp`，而不是挨着各自的拥有者。原因写在文件注释里，
   `context.lisp` 在 `reflect.lisp` 编译前就要读 `prop` / `impl`，`service.lisp`
   在 `registry.lisp` 编译前就要读 `plugin-spec`。**这一处安放之后，全部源文件都能
   按依赖顺序编译，不需要任何前置函数声明**，原先 `package.lisp` 里约 250 个名字的
   `ftype` 表和整块 `notinline` 都删掉了。实测冷编译的 `undefined function` 警告数
   为 0。

6. **`events-parallel` 保持顺序执行**。原版 `events.ts` 是
   `await Promise.allSettled(dispatch(...).map(async cb => cb(...)))`，那个 `map`
   本身是同步跑完的。监听器体没有 await 点，就是一个跑完再跑下一个，`allSettled`
   只负责收集失败。

   上游的实际用法支持这个判断。生产代码里 `ctx.parallel(` 只有一处真调用
   （`message-feedback/src/index.ts` 派发 `feedback/committed`），另两处命中是文档
   字符串和注释。挂在 parallel 事件上的监听器全是同步函数，20 个生产插件的
   `apply` 体里也只有 1 个是 `async`。

   | 事件 | 监听器 | 是否 async |
   |---|---|---|
   | `feedback/committed` | `session-telemetry-otel/src/index.ts` | 否 |
   | `session/flush` | `session-telemetry/src/coordinator.ts` | 否 |
   | `session/flush` | `session-persistence-jsonl/src/storage.ts` | 否 |

   所以 `parallel` 在这个代码库里实际承担的是**错误聚合**而不是并行。调用点也是这么
   用的，`message-feedback` 把 AggregateError 捕获后降级成一条 warn 日志，OTel 的
   测试特意注册一个会抛的监听器来验证聚合路径。**错误聚合是必须保留的契约，执行
   顺序不是。**

   引真线程不是还原语义，而是引入原版不可能出现的非确定性，故不引入
   bordeaux-threads / lparallel。真需要并行的触发条件见第六节。

其他两处：context 继承用 CLOS `:initarg` 加 `initialize-instance :after` 复制父槽，
`isolate` 与 `intercept` 两张表永不继承；`disposable-list` 改成「一格一元素的链表
加值到格的哈希」，删除是 O(1) 且天然保插入序。

## 四、依赖

`:depends-on ("alexandria" "serapeum" "cl-ppcre" "trivia")`，测试侧另加 `fiveam`。

| 库 | 用途 |
|---|---|
| alexandria | `hash-table-alist` / `hash-table-keys` / `hash-table-values` / `copy-hash-table` |
| serapeum | `assocdr`（内建属性表）、`filter`（事件派发按 scope 过滤） |
| cl-ppcre | `split-lines` 用 `\r?\n` 加 `:limit -1`，保住尾部空串 |
| trivia | `match` + `guard`，`registry-resolve` 的插件形态分派 |

`serapeum` 是唯一重量级的（连带 closer-mop），所以压到只有两处调用。

三处未采纳，理由是实测而非偏好。

- **uiop**。它的 `split-string` 无法把 CRLF 当作单个换行，传
  `:separator '(#\Newline #\Return)` 对 `"a\r\na\r\n"` 给出 `("a" "" "a" "" "")`，
  不传则把 `\r` 留在元素尾部。
- **trivia 的 `type` pattern**。它 intern 在 `trivia.level2.impl`，不是 `:trivia` 的
  导出符号，用它等于依赖 trivia 内部实现，故用公开的 `guard` 加 `typep`。
- **bordeaux-threads / lparallel**。理由见第三节第 6 条。

## 五、验证

**冷缓存全量构建**。删掉本项目在 `~/.cache/common-lisp` 下的 fasl 后从零编译。

- 编译 20 个文件（9 源 + 11 测试），构建期 warning 与 error 均为 0
- 118 个用例、349 个 check 全部通过，`Fail: 0`、`Skip: 0`
- 退出码 0，`PASSED: Cordis Common Lisp port`

**外部消费者冒烟**。用项目外的临时脚本，只用公开接口
（`ql:quickload "cordis"` 加自建包 `(:use #:cl #:cordis)`）验证过，脚本已删。

- `quickload` 无需知道路径即可按系统名找到，版本 0.1.0
- 消费者包内 `defservice` / `defplugin` 正常工作，`:inject` 生效
- 释放服务后依赖方从 ACTIVE 回到 PENDING，effect 逆序回收
- 错误是可 `handler-case` 捕获的条件，能读到 code 与 reason
- 插件的 context 从外部经 `fiber-ctx` 可达，不需要内部钩子

## 六、已知边界

- **无线程安全保证**。容器里的哈希表与 fiber store 全无锁，多线程使用需自行串行化。
  这是当前唯一未定义的契约。并行的触发条件与届时代价见下条。
- **什么时候会真需要并行**。只有一个触发点，某个监听器在 parallel 派发的事件上
  `await` 真实 I/O，例如 OTel exporter 改成 await 一次网络上报。那时原版会交错执行
  而本移植会把它前后一起堵住，差别体现为那条路径的尾延迟。届时不是引个库就完事，
  要付的代价是容器级线程安全契约。所有哈希表与 fiber store 无锁，`fiber-drive` 的
  重入保护也是单线程假设。要么全加锁，加完并行收益基本被吃掉，要么约定监听器不得
  改动容器，后者是文档约定，违约即未定义行为。动态变量这一块倒是天然正确的，线程
  局部就是所需语义。选型上 lparallel 优于 bordeaux-threads，因为事件派发是高频短
  任务，常驻线程池比每次创建线程合适。`waterfall`、`bail`、`serial` 三种模式本身
  就是顺序的，只有 `parallel` 是候选，插件启动并行也没有收益，20 个生产插件体里
  只有 1 个是 async，其余都是注册动作。
- `context-slot-value` 对 7 个内建属性仍按**字符串**匹配名字。这是符号模型决定的，
  跨包调用者传的是自己包里的符号，改成符号比较会破坏语义。
- 传非 context 对象给 `context-get` 得到的是 CLOS 原生 `no-applicable-method` 报错，
  不是 cordis 条件。属使用者错误，热路径不加运行时类型检查。
- 187 个导出符号同处一个包，没有内外之分，`dl-entries`、`reflect-store` 这类内部件
  也在对外面。无 LICENSE 文件，无 README 与示例。

## 七、变更过程

1. **初版移植**。9 个源文件加 10 个测试文件，106 个用例、300 个 check 全过。
2. **风格重构**。引入四个第三方库，补条件体系，`context-extend` 由 30 行收成 1 行，
   重写 `disposable-list`，删掉 `notinline` 块与约 250 个名字的 `ftype` 表。
3. **补测试**。算导出符号与测试引用的差集定出空白，新增 `tests/utils.lisp`（10 个
   用例）钉住第 2 轮重写过的 `disposable-list` 与 `split-lines`；新增条件 code 与
   `registry-resolve` 形态分派的用例。顺带发现 `plugin-spec-invoke` 漏了导出并补上。
4. **补并行的判断依据**。查了上游对 `ctx.parallel` 的实际用法，第三节第 6 条与第六节
   第 2 条据此改写，「不引入线程」从语义推断变成有数据支撑的结论，并写明将来的触发
   条件与届时代价。

### 测试文件对应

| 测试文件 | 用例数 | 覆盖 |
|---|---|---|
| `tests/utils.lisp` | 10 | `disposable-list`、`split-lines`、`hyphenate`、`bailed-p` |
| `tests/context.lisp` | 7 | context 继承、隔离域、属性读写 |
| `tests/reflect.lisp` | 15 | 服务解析、accessor、mixin、条件 code |
| `tests/fiber.lisp` | 11 | 生命周期迁移、配置校验、错误传播 |
| `tests/effect.lisp` | 10 | effect 注册、逆序释放、嵌套归属 |
| `tests/events.lisp` | 20 | 五种派发模式、监听器、内建钩子 |
| `tests/registry.lisp` | 16 | 插件形态、注入、配置校验、形态分派 |
| `tests/service.lisp` | 12 | 服务基类、配置合并、拦截 |
| `tests/logger.lisp` | 16 | 消息缓冲、exporter、格式化 |
| `tests/suite.lisp` | 1 | 端到端服务生命周期 |

`tests/package.lisp` 只有包定义，无用例。