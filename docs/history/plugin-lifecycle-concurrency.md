# 插件生命周期与并发：ASDF + scope，没有事件循环

> 状态：2026-11-06 建立。对应 roadmap §4.2（Cordis → ASDF + scope）。
> 它回答的是 roadmap 没写的那一问：**删掉 fiber / epoch / proxy / 事件循环模拟之后，
> 用什么替代**。以及 §4.4 切片 5 的出口条件。
> 前提：E0 的结论「image 内没有硬超时」（`platform-introspection-plan.md` §0.6）不变。

## 0. 一句话

插件是一个 ASDF system 加一个 `plugin` 类；生命周期只有 `activate` / `deactivate` 两个
泛型函数，资源由 `with-plugin-scope` 的栈按逆序释放。**没有全局事件循环**：事件在发出者
线程上同步分派，需要异步的地方用显式线程 + 队列，取消是协作式的。

## 1. 为什么不能照搬 Cordis

Cordis 的 `effect` / `dispose` / `waterfall` 语义建立在 Node 的微任务上：`ctx.effect` 的
清理顺序、`bail` 的短路、fiber 的让出点，都是「下一个微任务」给的。CL 没有这个东西，
用线程模拟只会得到「有时同步、有时异步」的二义性——同一个监听器在两种时序下走不同分支，
而这种差异不会在测试里稳定复现。

所以不模拟。代价是能力收窄：**条件工具只允许同步谓词**（`core/tools/src/index.lisp:1211`），
这条限制保留，写进契约，而不是偷偷用线程包一层。

## 2. 插件

```lisp
(defplugin web-search
  (:requires settings llm)          ; 拓扑排序，缺依赖在 activate 前报错
  (:provides web/search-provider)   ; 服务键
  ...)

(defmethod activate ((plugin web-search) scope) ...)
(defmethod deactivate ((plugin web-search) scope) ...)
```

- `defplugin` 展开到：`defclass`（`plugin` 的子类）+ `make-instance` + `:requires` 的拓扑检查；
- `defservice` 展开到 `service` 类 + 注册；`context` / `service` 两个概念保留——它们本来就是
  CLOS 对象，删掉的是 `fiber` / `epoch` / `proxy`；
- ASDF 是加载器：插件就是一个 system，`asdf:load-system` + `activate`；卸载不走 ASDF，
  走 scope 的 disposer + `remove-method`；
- **热重载只对叶子插件**；核心插件（core/session、core/tools、llm）仍然「改完重启」。

## 3. scope

```lisp
(with-plugin-scope (scope)
  (activate plugin scope))
```

- `scope` 持一个 disposer 栈；`(on-dispose scope fn)` 压栈，退出时**逆序**跑；
- 逆序用 `unwind-protect` 兜底：`activate` 中途 `error`，已激活的依赖按逆序回滚；
- disposer 抛错不打断其余 disposer（`handler-case` 记录后继续），最后以第一个错误重抛；
  已由 `plugin-scope-keeps-running-after-a-disposer-error` 测试固定；栈在第一次
  调用前清空，`plugin-scope-dispose-is-not-reentrant` 固定重入只释放一次；
- scope 是**线程局部的**：跨线程共享的对象不归 scope 管，归显式所有权（§4）。

## 4. 线程归属

| 阶段 | 跑在哪个线程 | 规则 |
|---|---|---|
| 装配 / `activate` | 加载线程（通常是主线程） | 不许起线程；要后台服务的登记到 jobs |
| 回合（turn / step / tool） | **调用线程**（eikonal 是它自己的界面线程） | 工具体可以起子线程，但结果必须汇回调用线程再返回 |
| 事件分派 | 发出者线程，**同步** | 监听器不得阻塞；阻塞操作丢给 jobs 或显式线程 |
| 子代理 / jobs | 显式线程 | 通过队列回传，不直接碰调用线程的状态 |
| eikonal 的回收线程 | eikonal 自己的 | 只做事件消费与轮询回退，不参与 harness 内部状态 |

三条硬规则：

1. **谁创建，谁收尾**：线程只由创建它的 scope 拥有，disposer 里 join（带超时报告，不硬杀）。
2. **不跨线程改会话状态**：回合内状态只属于调用线程；跨线程只投递事件。
3. **同步分派 + 有界监听器**：任一监听器超时只记录（`timeout-policy` 已有），不打断。

## 5. 取消

- 取消仍是 `abort-signal` 对象（不是 condition），检查点是协作的：工具执行前、每次 LLM
  请求前、PTC 程序的每条语句边界的现有实现不动；
- 唯一取消出口是 `%aborted-result` / `tool-aborted-result`，保证 wire 形状一致；
- **打不断的 body**：`bt:with-timeout` 只能发出信号，不能保证打断后状态干净。因此
  「已取消」在那种情形下要带 `:unrecoverable t`，而不是假装干净收尾——这是 E0 的立场，
  这里继承；
- 取消优先级高于成功（§condition/outcome 的 `status` 判定顺序）。

## 6. 判据（切片 5 出口）

- 新插件 30–50 行（roadmap §7），从 `defplugin` 到被 eikonal 装挂；
- `activate` 失败时，已激活依赖按逆序回滚，且有测试（注入一个 activate 抛错的插件）；
- scope 退出后无残留线程：测试里 `(bt:all-threads)` 与进入前逐一对齐；
- 取消后回合在 30 秒内结束（含 LLM 往返），或者带 `:unrecoverable` 诚实收尾；
- 核心插件不提供 `deactivate` 后继续使用的路径——「假装核心插件可热卸载」在 roadmap §8 里
  已列为不做。

## 7. 不做什么

- 不做 worker 池 / 线程池抽象：现在没有需要它的并发量，抽象会比问题活得久。
- 不做 fiber、continuation、green thread 模拟。
- 不把 `bt:with-timeout` 当硬超时用。
- 不做 image dump / 冷启动快照（roadmap §8 已列）。
- 不在 scope 里管跨进程资源（子进程、socket）：它们的生命周期归 `subprocess` / `host` 各自的
  ownership，scope 只持有「如何关闭」的闭包。
