# REPL 工作流：起树、看进去、用 restart 恢复一次

> 状态：D4 验收（2026-12-01）。对应
> [`deepening-roadmap.md`](deepening-roadmap.md) §4 D4。本文不定义 API，只记录
> 一次真实的 SBCL REPL 会话：从加载系统到起树、`inspect` 一个 session、让一个
> 工具失败、在 debugger 里选 restart 继续。

## 0. 前置

> dev image 里想让**未处理**条件自动进 debugger（而不是只在下面手动
> `handler-bind`/`invoke-debugger`），用 `DSH_DEBUG=1` 或
> `(setf eikonal.harness.util.debug-policy:*debug-policy* t)`；
> 见 [`debug-policy.md`](debug-policy.md)。



只支持 SBCL + Linux（[`README.md`](../README.md)）。在 checkout 根目录起 SBCL，
先加载 Quicklisp 与本仓：

```lisp
(require :asdf)
(ql:quickload "eikonal.harness")
```

## 1. 起一棵标准树（不写脚本）

`BOOT/STANDARD-DRIVER:START` 是 D4.2 的入口：它读一个 options plist，挂载
host face + preset 行，回答一个 driver plist。

```lisp
(defparameter *driver*
  (eikonal.harness.boot.standard-driver:start
   '(:workspace "/home/crf/work"
     :home "/home/crf/.dsh"
     :permission-mode "workspace-write")))

(getf *driver* :inactive)   ; 没有激活的行，逐条列出原因
(getf *driver* :ctx)        ; root context
```

`:inactive` 为空表示整棵树激活。进程宿主（minimal-driver 的 socket/terminal）
不在这棵树里；标准树只证明组合本身能起。

## 2. 看进去：session / agent / execution

对象都有自己的 `PRINT-OBJECT`，所以裸求值就是可读摘要：

```lisp
(defparameter *ctx* (getf *driver* :ctx))
(defparameter *agent*
  (multiple-value-bind (agent id dispose)
      (eikonal.harness.boot.turn:create-agent
       *ctx* (getf *driver* :config) "/home/crf/work")
    (declare (ignore id dispose))
    agent))

*agent*        ; #<AGENT …>
*agent* 的 session:
(eikonal.harness.core.agent:agent-session *agent*)
```

`INSPECT-SESSION` / `INSPECT-TURN` 打印事件流与最近一个 turn；两者都返回原对象
或 turn 号，方便继续在 REPL 里操作：

```lisp
(eikonal.harness.core.session:inspect-session
 (eikonal.harness.core.agent:agent-session *agent*) *standard-output* 20)

(eikonal.harness.core.session:inspect-turn
 (eikonal.harness.core.agent:agent-session *agent*))
```

CL 自己的 `(inspect execution)` 仍可用；`EXECUTION` 的 `DESCRIBE-OBJECT` 只打印
name/call-id/agent/parent/token/conclude-turn，不打印整份 arguments。

## 3. 让一个工具失败，再从 debugger 里恢复

下面是一次真实的会话（在一个只挂 prompt + tool registry 的最小 context 里，
避免依赖模型 key；标准树里同样适用）。工具第一次抛错，第二次成功：

```lisp
(defparameter *ctx* (cordis:make-context))
(eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt *ctx*)
(cordis:context-plugin *ctx* 'eikonal.harness.core.tools:tool-runtime)
(defparameter *registry*
  (cordis:context-get *ctx* eikonal.harness.core.tools:+tool-runtime-service-name+))
(eikonal.harness.core.tools:tool-runtime-set-executor
 *registry* (eikonal.harness.core.tools:make-native-tool-executor))

(defparameter *attempts* 0)
(eikonal.harness.core.tools:tool-runtime-register
 *registry* *ctx*
 (eikonal.harness.core.tools:define-tool
  (list :name "flaky"
        :description "Fails once, then succeeds."
        :parameters (list "note" (list "type" "string"))
        :output (list :schema (list "type" "string")
                      :render (lambda (args value)
                                (declare (ignore args))
                                (vector (list :type :text :text value))))
        :execute (lambda (args exec)
                   (declare (ignore args exec))
                   (incf *attempts*)
                   (when (= *attempts* 1)
                     (error "transient disk hiccup"))
                   "recovered"))))
```

不带 handler 时，失败被投影成普通失败结果（这是边界 `handler-case` 的职责）：

```lisp
(eikonal.harness.core.tools:tool-runtime-execute
 *registry*
 (list :call-id "c1" :name "flaky" :arguments (list "note" "x")
       :signal (eikonal.harness.util.timeout:make-abort-signal)))
;; => (:IS-ERROR T :ERROR (:MESSAGE "transient disk hiccup") ...)
```

在 debugger 里恢复，等价于下面这个 `handler-bind`（把 `invoke-restart` 换成
debugger 的 `0`/`retry-tool-call` 即可）：

```lisp
(setf *attempts* 0)
(handler-bind
    ((eikonal.harness.core.tools:tool-call-failed
       (lambda (condition)
         (declare (ignore condition))
         ;; 交互时这里是 (invoke-debugger condition)，然后在 debugger 里
         ;; 选 RETRY-TOOL-CALL restart。
         (invoke-restart 'eikonal.harness.core.tools:retry-tool-call))))
  (eikonal.harness.core.tools:tool-runtime-execute
   *registry*
   (list :call-id "c2" :name "flaky" :arguments (list "note" "x")
         :signal (eikonal.harness.util.timeout:make-abort-signal))))
;; => (:IS-ERROR NIL :CONTENT #((:TYPE :TEXT :TEXT "recovered")) :VALUE "recovered")
*attempts*  ; => 2
```

本次实测输出：

```text
first call without a handler: T
recording handler: (:IS-ERROR NIL :CONTENT #((:TYPE :TEXT :TEXT "recovered"))
                    :VALUE "recovered")
attempts: 2
```

三个 restart 的选择：

| restart | 什么时候选 |
|---|---|
| `retry-tool-call` | 失败是瞬时的，重跑体是安全的；默认只对 `:retryable` 声明的工具自动发生 |
| `continue-tool-call` | 宿主有缓存/降级值，直接把它当作本次结果 |
| `abort-tool-call` | 不再重试，用 `TOOL_RECOVERY_ABORTED` 结束本次调用 |

完整语义、自动策略与生产 handler 见
[`recovery-policies.md`](recovery-policies.md)、
[`condition-outcome.md`](condition-outcome.md)。

## 4. 在真实 turn 里复现

把上面第 3 节的 `handler-bind` 包在 `BOOT/TURN:RUN-TURN` 外面；工具在 turn 内
第一次失败时会 signal `tool-call-failed`，handler 在同一个动态 extent 里
invoke restart，turn 继续到下一个 step：

```lisp
(handler-bind
    ((eikonal.harness.core.tools:tool-call-failed
       (lambda (condition)
         (declare (ignore condition))
         (invoke-restart 'eikonal.harness.core.tools:retry-tool-call))))
  (eikonal.harness.boot.turn:run-turn *agent* "call flaky once"))
```

## 4.1 原生服务：在 debugger 里恢复一次启动失败

原生上下文把启动失败变成可恢复的：`context-start` 在 `service-activation-failed`
外面提供 `retry-service` / `skip-service` / `abort-start`。交互时不用改代码，
在 debugger 里选 restart 即可：

```lisp
(handler-bind
    ((eikonal.harness.native.service:service-activation-failed
       (lambda (condition)
         ;; 交互时这里是 (invoke-debugger condition)，然后在 debugger 里选
         ;; RETRY-SERVICE / SKIP-SERVICE / ABORT-START。
         (invoke-restart 'eikonal.harness.native.service:retry-service))))
  (eikonal.harness.native.service:context-start *native-context*))
```

本次实测输出：

```text
attempts=2 active=T started=T
```

没有 handler 时行为不变：已启动的服务按逆序回滚，条件原样抛给调用者——
`native/service/tests` 的 `a-failed-start-rolls-back` 钉住这一点。

## 5. 收尾

```lisp
(funcall (getf *driver* :stop))
```

`STOP` 是幂等的；它 dispose context 并删掉 tree 文件。没有 `:stop` 的
driver plist 来自旧调用方，不在本工作流里。

## 6. 判据

- 不写脚本就能 `START`（§1）；
- session/agent/execution/decision 的 REPL 输出可读（§2 + `PRINT-OBJECT`）；
- 故意失败后能在 debugger 里选 restart 并继续（§3/§4 的同一动态 extent）；
- 本文件与 `recovery-policies.md` 的 restart 名一致。
