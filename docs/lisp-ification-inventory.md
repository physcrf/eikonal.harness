# harness 的 Lisp 化：四桶清单与基线

> 2026-12-01：当前数字以 `tools/stats.py` 为准（170 系统 / 168,028 行）；本文
> 的 168 / 165,949 是 2026-11 快照。本文所述静态门禁 / 预算已撤销（见 [lispification-status.md](lispification-status.md) §11），以下内容作为迁移期历史记录。

> 状态：2026-11-06 建立。这是 `eikonal/documentation/refoundation-roadmap.md` §10 第 2 项
> （baseline + inventory + 四桶）的交付。
> 四桶的定义与判据在 roadmap §4.3；本文只落**分类结果、基线与出口**。
> 分类真源 `lisp-ification-buckets.sexp` 与一致性检查脚本已随静态门禁删除
> （2026-12-01）；本文的分类结果是迁移期快照。
> 数字口径：2026-11-06 的 checkout，`**/*.lisp` 去掉 `/tests/`，按目录归属系统。
>
> **2026-11-16 收口**：`WRAP` 桶更名为 `PORTED`，含义改为「保留公共 API 与 wire；
> 内部对象化到六片为止，不再全局推进」。本文保留 2026-11-06 的基线正文，正文里的
> `WRAP` 即今 `PORTED`；当前口径与三条局部债见
> [`lispification-status.md`](lispification-status.md) §10。
> 2026-11-16 的 `defconfig` 下沉新增了 KEEP 系统 `settings.config`；当前为
> **66 KEEP / 103 PORTED / 169 系统**，本文表格仍是 2026-11-06 基线。

## 0. 一句话

168 个有源码的系统、16.6 万行生产代码，按「留着当能力 / 包住换内部 / 重写成 Lisp 协议 /
冻结待删」分成 **65 / 103 / 0**，另有 30 个待核——**2026-11-06 已复核清零**（§4）。分类是可机器校验的，所以「某个包到底算什么」
不再靠记忆，也不再随每次讨论漂移。

## 1. 判据与口径

三条判据（roadmap §4.3）：

1. **eikonal 的聊天主链路是否依赖它**——依赖的是能力或骨架，不依赖的才是冻结候选；
2. **是不是叶子能力**——只被上层调用、不反向依赖会话/代理的，进 KEEP；
3. **是不是 TS 形状的基础设施**——Cordis / Schemastery / fiber / epoch 这类，进 REWRITE 或 RETIRE。

主链路的机器口径：`eikonal.chat.harness` 的 21 条直接依赖在 ASDF `:depends-on` 上的传递闭包，
**128 个系统 / 14.8 万行**。注意它只走声明依赖，不走 profile / tree 行的动态装挂——30 个
`PENDING-REVIEW` 全部出在这个盲区里（§4）。

基线的四个可数指标（都能一条命令复跑，见 §5）：`getf` 8168、plist 字面量 3066、
`define-condition` 814、`restart-case` **2**。这与 roadmap §1 写的「约 814 个 condition、
644 处生产 handler-case、2 处 restart-case」对得上（本文实测 handler-case 635），说明那份
盘点不是估的。

## 2. 总量

| 桶 | 系统 | 行数（不含测试） | 处理 | 出口 |
|---|---|---|---|---|
| **KEEP** | 65 | 45,008 | 能力实现，保留；只在边界加 codec | 边界 codec 有名字、有测试 |
| **PORTED（原 WRAP）** | 103 | 120,941 | 保留公共 API 与 wire；内部对象化到六片为止，不再全局推进（2026-11-16） | 回归守卫 |
| **REWRITE** | 0（不占系统） | — | 插件 SDK，切现有系统的内部 | 六个切片各自出口 |
| **RETIRE** | 0 | 0 | 先冻结：不改、不新增依赖 | 替代品通过测试后删 |

合计 168 个系统 / 165,949 行。

## 3. 分桶明细

### 3.1 KEEP（65 个 / 44,963 行）

叶子能力。它们的问题从来不是「plist 太多」，而是「边界没名字」。

| 族 | 系统（行数） | 依据 |
|---|---|---|
| LLM wire | `llm.llm-deepseek`(7135)、`llm.deepseek-llm-api-extensions`(449)、`llm.llm-deepseek-api-key`(104) | 协议适配，JSON 就是它的语言；只在消息编解码处开边界 |
| fs / sandbox | `fs.fs-local`(2029)、`fs.fs-sandbox`(308)、`fs.fs-patch`(487)、`fs.fs-observation-policy`(262)、`sandbox.*`(3) | 系统调用面，无会话语义；`fs.fs` 与三个 `tool-*` 属 PORTED（工具面） |
| 进程面 | `subprocess.*`(2)、`terminal.*`(2)、`shell.{shell,shell-env,bash-local,bash-sandbox}`、`ssh.*`(4) | 能力实现；`tool-bash*` 属 PORTED（工具面） |
| 存储与凭据 | `storage.*`(4)、`credentials.*`(4)、`attachment.*`(2) | 存取实现，格式在各自 codec 里 |
| MCP / PTC / SDK | `mcp.mcp-client`、`mcp.mcp-resources`、`ptc-runtime.*`(2)、`sdk.protocol` | 外部协议客户端，本就要吐 JSON |
| Web | `web.web-fetch-http`(674)、`web.web-search-deepseek`(700) | 传输实现 |
| 其它 | `spill.*`(2)、`telemetry.otel`、`identity.anonymous-user-id`、`session-query.*`(2)、`util/*`(35) | 工具函数与基础设施；`util.json` 是**允许的边界之一** |

`util/` 几乎整族在 KEEP，但 `util.json` 有特殊身份：它是 JSON ↔ Lisp 的唯一入口，
`util/` 的 `getf` 只出现在那里和 HTTP 头解析里。

### 3.2 PORTED（原 WRAP，103 个 / 118,509 行）

主链路骨架：公共 API 与 wire 契约不动，内部对象化只到六片到达的位置。2026-11-16 起
不再把这一桶当作待迁移工作面；各切片文档保留为历史。

| 族 | 系统 | 换什么 |
|---|---|---|
| `cordis*` + `cosmokit` + `schemastery`（7） | 2934 + 1887 + 608 + 475 + 182 + 442 + 1573 | 插件生命周期、schema 内部对象（roadmap §4.2） |
| `core/*`（10） | tools 6971、agent-loop 3143、session 4635、system-prompt 1153… | 工具/事件/回合对象化 |
| `boot/*`（4） | app-boot 3161、standard-driver 731、minimal 409、turn 294 | 装配与档位树，跟随上层改 |
| `session/*`（18） | 22,238 | 事件对象 + 持久化 codec |
| `llm.llm`、`llm-retry`、`token-meter`（3） | 4990 + 619 + 1579 | 消息类、重试策略 |
| 其它 | compaction 5、context 2、preset 4、interaction 5、goal 4、skill 4、schedule 3、jobs 3、workflow 3、subagent 5、web 2、fs 4、settings、plan、guard 2、deliverables 2、feedback、todo、workspace、test-support、extensions、host、computer-use、experimental 3、`spill.spill-policy` | 跟随所在切片 |

### 3.3 RETIRE（0 个 / 0 行）

**已清零（2026-11-07）**：`lsp.lsp` / `lsp.lsp-stdio` / `lsp.tool-lsp` 与
`subagent.{subagent-acp,subagent-codex}` 是最后 5 个，删除后 RETIRE 段为空。
删除历史见 [`retire-candidates.md`](retire-candidates.md)。

### 3.4 REWRITE（不占系统）

它不是第四个目录，而是六个切片对现有系统内部的替换（roadmap §4.4）。落点已经在 PORTED 里：
`core/tools` 的注册与 schema、`core/session` 的事件层、`llm` 的消息层、`core/agent-loop` 的回合对象、
`cordis`+`boot` 的插件界面、`settings`+`schemastery` 的配置对象。**不新增系统**——
`eikonal.agent-protocol` 是跨仓共享词汇用的，它不是 SDK。

## 4. 待核已清零（2026-11-06）

复核不能只看 `grep '"<system 名>"' boot/`：tree 行写的是 **plugin 名**，不是系统名。对 30 个
系统各查三处：

1. 系统源码里的 `cordis:defplugin` 名（5 个有：`experimental-auto-review`、`tool-terminal`、
   `skill-badge`、`subagent-acp`、`subagent-codex`）；
2. `boot/standard-driver/src/tree.lisp` 与 `boot/minimal/src/tree.lisp` 的 row 和
   `+OMITTED-*-ROWS+`；
3. `eikonal` 仓与其它生产系统的 `:depends-on`（生产 .asd，不含测试）。

结果：**0 个被装挂**。唯一的树命中是 `skill-badge`，它落在 `+OMITTED-HOST-ROWS+` 里，理由写明
`disabled: true`；其余 29 个既不进树，也没有生产依赖。`experimental.agent-team` 等
「切掉的家族」本来就只活在伞里。

因此 `:PENDING-REVIEW` 清空。分桶只改 3 个：`session.session-log-export`(119)、
`skill.tool-workspace-dependencies`(176)、`context.harness-dev-context`(126) 从 WRAP 移入
RETIRE——这不是新判断，而是让 `.sexp` 回到本文 §3.3 已经写下的分类。这 3 个
在 2026-11-07 复核后确认无装挂、无测试依赖，已整目录删除（共 421 行）；
删除后 `:SYSTEMS` 205、`:RETIRE-LOC` 17,880。2026-11-07 又删除整族
插件市场 / 配置编辑器 7 个系统，以及外部客户端 6 个系统（见
`retire-candidates.md`）：`:SYSTEMS` 190、`:RETIRE-LOC` 12,104（同批还删了
`skill-badge` / `llm-deepseek-account`）。随后删除 experimental 整组 17 系统
（9,279 行）：`:SYSTEMS` 173、`:RETIRE-LOC` 2,825；最后删除 `lsp/*` 3 个与
`subagent-acp`/`subagent-codex`（2,825 行）：`:SYSTEMS` 168、RETIRE 清零。
另外 3 个
`experimental.*`（auto-review 1101、tool-session-query 272、tool-terminal 635）保持 PORTED：
它们是端口携带的可选装挂面（§3.2 的「experimental 3」），复核只证明 eikonal 当前没装，
不证明它该冻。

RETIRE 冻结预算 `:RETIRE-LOC 0` 已写进 `.sexp`（每次删除批次后下调，最后一批 5 系统删除后降到 0）；检查脚本同时拒绝两件事：行数反弹，
以及任何 KEEP/PORTED 生产系统的 `:depends-on` 指向 RETIRE。测试系统依赖 RETIRE 是合法的，
不在检查范围内。

## 5. 基线（可复跑）

```sh
# 总量与分桶
python3 tools/check-lisp-ification-buckets.py --loc --list

# 逐目录的行数 / getf / plist / handler-case / condition / restart-case
for d in */; do …; done   # 见 eikonal.harness 仓库 2026-11-06 的 log
```

| 目录 | 文件 | 行 | getf | plist | handler-case | condition |
|---|---|---|---|---|---|---|
| session | 96 | 22,238 | 1811 | 239 | 84 | 63 |
| core | 59 | 18,613 | 726 | 326 | 61 | 177 |
| llm | 68 | 15,842 | 950 | 395 | 42 | 73 |
| subagent | 48 | 11,298 | 455 | 238 | 67 | 10 |
| experimental | 102 | 11,285 | 704 | 263 | 38 | 20 |
| fs | 43 | 9,657 | 345 | 171 | 30 | 35 |
| boot | 55 | 7,300 | 319 | 204 | 35 | 30 |
| util | 56 | 6,784 | 91 | 81 | 17 | 23 |
| … | | | | | | |
| **合计** | **978** | **182,430**（2026-11-06 基线） | **8168** | **3066** | **635** | **814** |

`restart-case` 全仓 2（都在 `core/tools/src/index.lisp` 的审批与调用重试上），`sb-thread` 类
27 处（`util/threads` 21、`llm` 3、其它 3）。

`RETIRE-LOC` 是冻结预算：`check-lisp-ification-buckets.py --loc` 打印实测与预算，超出即红；
只允许在删除 RETIRE 代码后改小，不许为了容纳新代码改大。

## 6. 顺序（历史）

1. **复核 30 个 PENDING**——已完成（2026-11-06，0 个装挂，见 §4）；
2. **冻结 RETIRE**——已生效：RETIRE 已清零，本冻结条款不再有约束对象，`:RETIRE-LOC` 与
   `:depends-on` 两道检查由 `check-lisp-ification-buckets.py` 执行；
3. **（历史）按 roadmap §4.4 的六个切片推进**，每片只动 WRAP 里该族的内部；
   2026-11-16 收口后不再作为工作顺序，见 `lispification-status.md` §10；
4. **（历史）切片 4 之后**才允许删 RETIRE 的第一批；RETIRE 已于 2026-11-07 清零。

## 7. 判据

> 2026-11-16 收口后，只有第 1、2、4 条仍作为回归守卫；切片出口不再追。

- `check-lisp-ification-buckets.py` 全绿；改分类必须同时改 `.sexp`，不许在脚本里加特例。
- `:RETIRE-LOC` 只降不升；KEEP / PORTED 的生产 `:depends-on` 不得指向 RETIRE。
- （历史）每个切片出口：`check-plist-boundary.py` 的预算只降不升，且该族 `getf` 下降 ≥ 30%；
  2026-11-16 后不再设新的切片出口。
- RETIRE 冻结后行数只减不增；出现反向增长说明有人在偷偷接线。
- 删除的 TS 形状代码 ≥ 新增协议代码（roadmap §7 原文）。

## 8. 不做什么

- 不按包平均推进：KEEP 桶 65 个系统在整条线里**一行都不用改**（除边界 codec）。
- 不在 PENDING 复核前删任何 RETIRE 系统。
- 不给 KEEP 桶加抽象层：它有 plist 是合法的，规则见 `plist-boundary.md`。
