# dev image 的 `:debug` 策略：未处理条件进 debugger + Slynk

> 状态：P4（2026-12-03）。实现在 `util/output-retention` 的 debug-policy
> （包名仍是 `eikonal.harness.util.debug-policy`）。相关：
> [`condition-protocol.md`](condition-protocol.md)、
> [`history/repl-workflow.md`](history/2026-12-harness-history.tar.gz)。

## 0. 一句话

`DSH_DEBUG=1`（或 REPL 里设 `*debug-policy*` 为 T）让**未处理**条件调用
`invoke-debugger`，并在宿主有 Slynk 时启动它；没开时安装的 hook 原样转交给它
替换掉的 `*DEBUGGER-HOOK*`，所以 prod 启动、REPL 默认 debugger 和所有
`handler-case`/`handler-bind`/restart 恢复都不受影响。

## 1. 开关

| 名字 | 值 | 语义 |
|---|---|---|
| `DSH_DEBUG` | 未设置 / `0` / `false` / `no` / `off` / 空串 | 关闭（prod 默认） |
| `DSH_DEBUG` | 其他任意非空值（`1`、`true`、`yes`、`on`…） | 打开 |
| `*DEBUG-POLICY*` | `:auto`（默认） | 每次 dispatch 读 `DSH_DEBUG` |
| `*DEBUG-POLICY*` | `t` / `:on` / `:debug` / `:enabled` | 强制打开 |
| `*DEBUG-POLICY*` | `nil` / `:off` / `:production` / `:disabled` | 强制关闭 |

值在每次 dispatch 时读取，REPL 里改 `*DEBUG-POLICY*` 不需要重装 hook。

## 2. 行为

- 打开：hook 调 `(invoke-debugger condition)`；SBCL 在 hook 执行期间把
  `*debugger-hook*` 置 nil，不会递归。
- 关闭：调 `(funcall previous-hook condition previous-hook)`；没有 previous 时落到
  `invoke-debugger`。
- Slynk：`install-debug-policy` 打开时调 `maybe-start-slynk`，用 ASDF 查 `:slynk`；
  缺系统、加载失败或没有 `create-server` 都只回答 NIL，不阻断启动。端口默认
  `4005`，`*DEBUG-SLYNK-PORT*` 可改。
- 接口：`install-debug-policy` / `uninstall-debug-policy`（后者恢复安装前的 hook
  并把 `*DEBUG-POLICY*` 复位为 `:auto`）。

## 3. 接到 boot 的哪里

一行调用，放在 mount 之前：`boot/minimal/src/config.lisp` 的 `boot-tree` 与
`boot/standard-driver/src/index.lisp` 的 `start`。这样启动失败本身也进 debugger；
`DSH_DEBUG` 未设置时只安装透明转发 hook，prod 路径不变。

## 4. 和 condition/restart 的关系

hook 只接管**没有 handler** 的条件。工具/LLM/loader 的 restart 都在 handler 的
动态范围内，正常恢复不会到 debugger。dev image 里想在 restart 上停下，仍用
`handler-bind` + `(invoke-debugger condition)`。

## 5. 验证

```sh
./run-tests.sh output-retention
./run-tests.sh delivery        # image 入口的 --prod / --debug 两臂
```

套件验证纯决策函数与安装后的全局 hook（`:debug`/`:on` → `:invoke-debugger`，
`:off` → `:delegate`；无 Slynk 时安装仍成功；ASDF 能发现 Slynk 时加载它，否则 NIL）。
端到端用例在 `boot/delivery/tests/debug-policy.lisp`：注入的 boot 失败在 `--prod` 下
打印并退出 1；在 `--debug` 下到达 `install-debug-policy` 的 `:invoke` 桩（用 `throw`
离开，不进真实 debugger）。
