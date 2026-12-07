# 审批策略（RH1.4）

> 状态：2026-12-07。与 [`threat-model.md`](threat-model.md) 配套；实现是
> `native/user-approval` 与 `native/permission-presets`。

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
| `:write` | 是 | 否 |
| `:execute` | 是 | 否 |
| `:network` | 是 | 否 |
<!-- END GENERATED: safety -->



`safety` 类别的询问决定由
`eikonal.harness.native.user-approval:approval-required-p` / `tool-allowed-p`
泛型给出（README 的「写/执行前问」不再是一句手写承诺，而是这张表）。

`danger-full-access` 是**用户显式选择**的边界：它绕过 bwrap（因此有网络、可写宿主），
不提供审批提示。把它当默认或在模型请求里静默切换，都是越界。

## 2. 策略词汇

`+approval-policies+` 是闭集（见 `native/user-approval`）；非法值在写入前 signal，
不写日志。

## 3. API

`eikonal.harness.api:set-approval-policy` 设置会话级 policy；`approve` 是它的
deprecated 别名（旧名字暗示「对一次待批请求做决定」，实际只是设策略）。一次具体工具的允许/拒绝由 approval service 在**回合内**决定，
并写 `approval/asked` + `approval/decided` 审计对；回合外请求直接拒绝（防止
裸事件在重放时变成垃圾）。

## 4. 已知缺口

- 没有「网络白名单」：只有沙箱无网络 / danger 全通两档。
- `danger-full-access` 无二次确认；它本身就是确认。
- 红队执行场景见 threat model §3/§4；本机无 namespace 权限时
  `tools/red-team-sandbox.sh` SKIP。
- 审批 UI（终端/编辑器）不在 harness 内；本页只描述策略对象与审计。

## 5. 不变量

- 沙箱模式与审批策略**分别**存储、分别生效。
- 非法 policy 不落日志。
- 每次审批都有 asked/decided 对；缺一即错误。
