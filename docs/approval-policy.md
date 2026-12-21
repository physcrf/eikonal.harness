# 审批策略（RH1.4）

> 状态：2026-12-07；2026-12-20 按 SD1.6 复核。配套 [`threat-model.md`](threat-model.md)；实现是
> `native/user-approval` 与 `native/commands`（permission-presets）。

## 0. 一句话

**沙箱决定「能碰什么」，审批决定「这一次要不要问」。** 两者独立；只收紧一个
不构成安全边界。

## 1. 预设

<!-- BEGIN GENERATED: presets -->
| 预设 | 沙箱 | 审批 |
| :--- | :--- | :--- |
| `workspace-write` | `:workspace-write` | `:ask` |
| `danger-full-access` | `:danger-full-access` | `:never` |
<!-- END GENERATED: presets -->







<!-- BEGIN GENERATED: safety -->
| 安全类别 | `:ask` 会问吗 | `:never` 会问吗 |
| :--- | :--- | :--- |
| `:read` | 否 | 否 |
| `:session` | 否 | 否 |
| `:write` | 是 | 否 |
| `:execute` | 是 | 否 |
| `:network` | 是 | 否 |
| `:unknown` | 是 | 否 |
<!-- END GENERATED: safety -->





`safety` 类别由
`eikonal.harness.native.user-approval:approval-required-p` / `tool-allowed-p` 泛型
决定。执行管线在 waterfall 给出默认 `:allow` 后自己调用安全门，只把 `:source :default`
的放行升级为 `:ask`；listener 显式 allow/deny 优先。没有 answerer 时按 `:unavailable`
失败关闭。

`danger-full-access` 是用户显式选择的边界：绕过 bwrap（有网络、可写宿主），不提供
审批提示。把它当默认或在模型请求里静默切换都越界。

## 2. 策略词汇与 API

`+approval-policies+` 是闭集（`native/user-approval`）；非法值写入前 signal，不写日志。
`eikonal.harness.api:set-approval-policy` 设置会话级 policy（`:ask` / `:never`）。API
没有对单个待批请求的 `approve` 入口：一次具体工具的结果（`:allowed-once` /
`:rejected` / `:cancelled` / `:unavailable`）由 approval service 在回合内决定，并写
`approval/asked` + `approval/decided` 审计对；回合外请求直接拒绝。

## 3. 已知缺口与不变量

- 没有网络白名单：只有沙箱无网络 / danger 全通两档；`danger-full-access` 无二次确认。
- `web_fetch` 先检查 URL 字面地址，再检查解析出的每个地址；解析失败或任一地址是
  loopback/私网/链路本地/metadata 等非公网地址即拒绝。主边界仍是 `:network` 审批与
  沙箱；DNS 解析检查不是 pinning。JSONL 落盘前会对 credential 形状和 secret 环境
  变量值做 redaction；历史日志不回填，内存事件不改写。审批 UI 不在 harness 内。
- 不变量：沙箱模式与审批策略分别存储、分别生效；非法 policy 不落日志；每次审批都有
  asked/decided 对，缺一即错误。
