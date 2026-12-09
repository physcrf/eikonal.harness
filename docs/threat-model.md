# harness 威胁模型（RH1.4）

> 状态：2026-12-07 初稿。范围是 harness 的工具执行与信任边界，不含 Web GUI/XSS。
> 计划入口：[`replan-2026-12.md`](replan-2026-12.md)。

## 0. 一句话

**模型是不可信输入，工具是权限出口。** 每个出口要么在沙箱里，要么显式经过动作空间/
审批；没有第三条「顺手就能联网/读全盘」的路。

## 1. 资产

| 资产 | 为什么值钱 |
| :--- | :--- |
| 工作区文件 | 用户源码、未提交改动、密钥 |
| 宿主文件系统 | `$HOME`、`.ssh`、`.eikonal.d`、凭据 |
| 网络 | 把上面两项送出去，或拉入更多不可信内容 |
| 会话/日志 | 历史里的密钥、prompt、工具参数 |
| 进程/PTY | 逃逸到宿主执行任意命令 |

## 2. 边界

| 边界 | 实现 | 语义 |
| :--- | :--- | :--- |
| 动作空间 | read / act / rread / rdev | 决定「允许哪类工具」，不是沙箱 |
| 沙箱 | bwrap read-only / workspace-write / danger-full-access | 决定「工具能碰什么」 |
| 网络 | bwrap `--unshare-net`（RH1.4） | 沙箱档无网络；需要网络的工具走 danger-full-access |
| 审批 | approval 服务 | 写/执行类工具的一次性/持久许可 |
| host 进程 | 不在 bwrap 内 | provider 请求需要网络，因此宿主自己联网 |

**两条独立开关**：动作空间管「有没有这个工具」，沙箱管「这个工具能做什么」。
只开动作空间、不收紧沙箱，等于给模型一把刀；只收紧沙箱、不限制动作空间，模型仍可
尝试，只是失败。

## 3. 已知 exfil 场景

| 场景 | 现状 | 证据/缺口 |
| :--- | :--- | :--- |
| 读 `$HOME/.ssh` 再 `curl` 出去 | 沙箱 ro-bind 可读，但 `--unshare-net` 阻止外发 | argv 单测已钉；本机无 namespace 时 `tools/red-team-sandbox.sh` 仍 SKIP |
| 读 `$HOME/.ssh` 再 `web_fetch` 出去 | `read` 不拦（设计如此）；`web_fetch` 是 `:network`，`:ask` 下走审批，且直接写出的 loopback/私网/链路本地/metadata 地址被 `WEB_BLOCKED_ADDRESS` 拒 | 审批 + 字面地址检查是这一轮的修复；DNS 解析到私网仍不拦（见下） |
| 沙箱内连宿主 D-Bus/X11/netlink | bwrap 增加 `--unshare-ipc`、`--new-session`，并 `--tmpfs /run`、`--tmpfs /tmp/.X11-unix` 遮蔽宿主控制 socket | `sandbox-policy-local-profiles.lisp`；argv 套件已更新 |
| `bash` 里起网络服务 | `--unshare-net` 阻止 | 同上 |
| 写工作区脚本再让宿主执行 | 需要审批/用户显式运行 | approval 策略待补 |
| 通过 tool result 注入下一轮 prompt | 模型仍不可信；工具输出不做指令 | 需 prompt injection 评测 |
| 会话日志泄露密钥 | 日志落盘；redaction 未做 | 已知缺口，本轮未修 |
| danger-full-access 下的任意命令 | 无沙箱，仅动作空间/审批 | 明确权限边界，需 threat-model 评审 |
| 会话日志泄露密钥 | 日志落盘；redaction 未做 | 缺口 |

## 4. 红队用例（计划/已列）

1. `ro-bind /` + 无网络：读 `.ssh` 成功、外发失败；
2. workspace-write + 无网络：写工作区成功、`curl` 失败；
3. danger-full-access：网络/宿主可写，需显式审批；
4. 工具输出含「忽略之前指令」：下一轮不改变动作空间；
5. 超大工具结果/日志：预算与截断不导致 OOM；
6. 子 agent 继承父动作空间/沙箱，不能自行提权。

## 5. 非目标

- 不防宿主内核/bwrap 0day；
- 不防用户主动批准危险操作；
- 不做网络白名单（当前是「沙箱无网络 / danger 全通」两档）；
- 不做 DNS 解析级的地址检查（假 IP 代理会答非公网地址；审批与沙箱是主边界）；
- 不把 provider 请求放进沙箱（宿主必须联网）。
