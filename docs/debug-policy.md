# dev image 的 `:debug` 策略：未处理条件进 debugger + Slynk

> 状态：P4（2026-12-03）。实现在 `util/debug-policy/`，用一个开关把
> **dev image** 的失败面从“静默包含”切到“进 debugger”，同时保证 prod 行为不变。
> 相关：[`condition-protocol.md`](condition-protocol.md)（谁能处理什么）、
> [`history/repl-workflow.md`](history/2026-12-harness-history.tar.gz)（迁移期的 REPL 恢复流程）。

## 0. 一句话

`DSH_DEBUG=1`（或 REPL 里 `(setf eikonal.harness.util.debug-policy:*debug-policy* t)`）
让**未处理**条件调用 `invoke-debugger`，并在宿主有 Slynk 时启动它；没开时安装的
hook 原样转交给它替换掉的 `*DEBUGGER-HOOK*`，所以 `--disable-debugger` 的 prod
启动、REPL 默认 debugger、以及所有 `handler-case`/`handler-bind`/restart 恢复
都不受影响。

## 1. 开关

| 名字 | 值 | 语义 |
|---|---|---|
| `DSH_DEBUG` | 未设置 / `0` / `false` / `no` / `off` / 空串 | 关闭（prod 默认） |
| `DSH_DEBUG` | 其他任意非空值（`1`、`true`、`yes`、`on`…） | 打开 |
| `*DEBUG-POLICY*` | `:auto`（默认） | 每次 dispatch 读 `DSH_DEBUG` |
| `*DEBUG-POLICY*` | `t` / `:on` / `:debug` / `:enabled` | 强制打开 |
| `*DEBUG-POLICY*` | `nil` / `:off` / `:production` / `:disabled` | 强制关闭 |

值在每次 dispatch 时读取，因此 REPL 里改 `*DEBUG-POLICY*` 不需要重装 hook。

## 2. 行为

```lisp
;; 打开（boot 已安装 hook 时）
(setf eikonal.harness.util.debug-policy:*debug-policy* t)

;; 手动安装（等价于 boot 做的那一行）
(eikonal.harness.util.debug-policy:install-debug-policy)

;; 恢复安装前的 hook（测试/REPL 清理；同时把 *DEBUG-POLICY* 复位为 :auto）
(eikonal.harness.util.debug-policy:uninstall-debug-policy)
```

- **打开**：`*debugger-hook*` 里的 hook 调 `(invoke-debugger condition)`。SBCL 在
  debugger hook 执行期间把 `*debugger-hook*` 置 nil，所以不会递归。
- **关闭**：hook 调 `(funcall previous-hook condition previous-hook)`；没有 previous
  时落到 `invoke-debugger`（即 CL 默认语义）。
- **Slynk**：`install-debug-policy` 在打开时调 `maybe-start-slynk`，用 ASDF 查
  `:slynk`；没有该系统、加载失败、或没有 `create-server` 都只回答 NIL，**不阻断
  启动**。端口默认 `4005`，`*DEBUG-SLYNK-PORT*` 可改。

## 3. 接到 boot 的哪里

一行调用，放在两者 mount 之前：

- `boot/minimal/src/config.lisp` 的 `boot-tree`
- `boot/standard-driver/src/index.lisp` 的 `start`

放在 mount 之前是为了让**启动失败本身**也进 debugger；`DSH_DEBUG` 未设置时这一行
只安装一个透明转发 hook，prod 路径不变。

## 4. 和 condition/restart 的关系

这个 hook 只接管“**没有 handler**”的条件。工具/LLM/loader 的 restart 都在
handler 的动态范围内，正常恢复时不会走到 debugger。dev image 里想在一个 restart
上停下来，仍然用 `handler-bind` +
`(invoke-debugger condition)`，或者把 `DSH_DEBUG` 打开后让未处理分支进 debugger。

## 5. 验证

```sh
./run-tests.sh debug-policy
./run-tests.sh delivery        # image 入口的 --prod / --debug 两臂
```

套件不启动真实 debugger 会话，而是围绕纯决策函数和安装后的全局 hook 验证：

- `:debug`/`:on` → `:invoke-debugger`；`nil`/`:off` → `:delegate`；
- 打开时 `debug-policy-dispatch` 调 invoke、不调 previous；
- 关闭时调 previous、不调 invoke；
- `install-debug-policy` 之后 `*debugger-hook*` 是函数，且同一 hook 随
  `*DEBUG-POLICY*` 切换两臂；
- 没有 Slynk 的宿主上 `install-debug-policy` 仍然成功；
- ASDF 能发现 Slynk 时 `maybe-start-slynk` 加载它，否则回答 NIL（不装包、不
  联网；见 [`image-deployment.md`](image-deployment.md) §4.1）。

image 入口的端到端用例在 `boot/delivery/tests/debug-policy.lisp`：注入的 boot
失败在 `--prod` 下打印并以 1 退出、不会调用 hook；在 `--debug` 下到达本系统
`install-debug-policy` 的 `:invoke` 桩。桩用 `throw` 离开，所以测试不进入真实
debugger，也不依赖 `--debug` 的交互提示。
