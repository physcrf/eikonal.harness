# harness 威胁模型（RH1.4）

> 状态：2026-12-07 初稿；2026-12-20 按 SD1.6 复核（补入 DNS 解析检查、日志 redaction
> 与批准仅当次生效的语义）；2026-12-21 按平台契约 §2 复核动作空间为八档。范围是
> harness 的工具执行与信任边界，不含 Web GUI/XSS。
> 计划入口：[`history/2026-12-harness-history.tar.gz`](history/2026-12-harness-history.tar.gz)（包内 `replan-2026-12.md`，已归档）。

## 0. 一句话

**模型是不可信输入，工具是权限出口。** 每个出口要么在沙箱里，要么显式经过动作空间/
审批；没有第三条「顺手就能联网/读全盘」的路。

## 1. 资产与边界

资产：工作区文件（源码、未提交改动、密钥）、宿主文件系统（`$HOME`、`.ssh`、凭据）、
网络、会话/日志（密钥、prompt、工具参数）、进程/PTY。

| 边界 | 实现 | 语义 |
| :--- | :--- | :--- |
| 动作空间 | 八档：:editor-read / :editor-act / :runtime-read / :standard / :runtime-dev / :runtime-dev-lite / :repair / :document（见 [`platform-contract.md`](platform-contract.md) §2） | 决定 eikonal 允许哪类工具，不是沙箱 |
| 沙箱 | bwrap read-only / workspace-write / danger-full-access | 决定工具能碰什么 |
| 网络 | bwrap `--unshare-net`；宿主侧 web 工具走地址与解析检查 | 沙箱档无网络；web 工具标为 `:network`，`:ask` 下走审批 |
| 审批 | approval 服务（`:ask` / `:never`） | `:ask` 下写/执行/网络与未知类别工具逐次询问；`:allowed-once` 是唯一放行结果 |
| host 进程 | 不在 bwrap 内 | provider 请求需要网络，因此宿主自己联网 |

**两条独立开关**：动作空间管“有没有这个工具”，沙箱管“这个工具能做什么”。只开动作
空间、不收紧沙箱，等于给模型一把刀；只收紧沙箱、不限制动作空间，模型仍可尝试，只是
失败。

审批表中的“当次”是 harness approval 服务的语义；eikonal 可在其面板上额外提供
“本会话内允许”或 trusted 自动放行（见 `eikonal/documentation/chat.md`），那是宿主层
策略，不改变 harness 的结果仍为 `:allowed-once`。

## 2. 已知 exfil 场景

| 场景 | 现状 |
| :--- | :--- |
| 读 `$HOME/.ssh` 再 `curl` 出去 | 沙箱 ro-bind 可读，但 `--unshare-net` 阻止外发；argv 单测已钉；无 namespace 时 `tools/red-team-sandbox.sh` 仍 SKIP |
| 读 `$HOME/.ssh` 再 `web_fetch` 出去 | `read` 不拦（设计如此）；`web_fetch` 是 `:network`，`:ask` 下走审批；字面地址与解析后的每个地址都做非公网检查（失败也拒绝），公网目的地的放行仍由审批决定 |
| 沙箱内连宿主 D-Bus/X11/netlink | bwrap 增加 `--unshare-ipc`、`--new-session`，并遮蔽宿主控制 socket |
| 写工作区脚本再让宿主执行 | 写入与执行分别在 `:ask` 下需要 `:write` / `:execute` 审批，许可仅当次；沙箱限制执行范围 |
| 通过 tool result 注入下一轮 prompt | 模型仍不可信；工具输出不做指令；A/B 有 4 条注入类任务（文件内容/工具输出/答案/代码注释），不是完整防护 |
| 会话日志泄露密钥 | JSONL writer 在落盘前做 credential 形状与 secret 环境变量值 redaction；内存事件不改写，已有日志不回填 |
| danger-full-access 下的任意命令 | 无沙箱；preset 审批为 `:never`，不弹确认；只靠显式部署选择与动作空间约束 |

## 3. 红队用例（计划/已列）

`ro-bind /` + 无网络（读 `.ssh` 成功、外发失败）；workspace-write + 无网络（写工作区
成功、`curl` 失败）；danger-full-access（显式部署选择，无审批）；工具输出含「忽略之前
指令」（不改变部署决定的动作空间）；超大工具结果/日志（不导致 OOM）；子 agent 继承父
动作空间/沙箱，不能自行提权。

## 4. 非目标

不防宿主内核/bwrap 0day；不防用户主动批准危险操作；不做网络白名单（当前是“沙箱无
网络 / danger 全通”两档）；DNS 解析检查是防 SSRF 的纵深防御，不是 DNS pinning
（`:block-private-addresses nil` 是 fake-IP 部署的显式逃生口）；不把 provider 请求放进
沙箱。
