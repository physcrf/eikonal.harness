# 动作空间模式：落地规划

> 状态：**完成（2026-11-02）**。四档已按 §3.1 落地：`EIKONAL_CHAT_MODE` 选档（默认
> `:editor-act`），装树时按模式在树根 `agent/created` 上逐 agent `restrict` 工具面，
> 模式进会话投影与评测指纹。验收证据、实测可见集、指纹样例与遗留见文末 §10「结果」。
>
> 上位：[`platform-contract.md`](platform-contract.md) §2（四档定义）、
> [`platform-introspection-plan.md`](platform-introspection-plan.md) §3.1（三个机制）与 §6.2（指纹）。
> 口径：四档 = `:editor-read` / `:editor-act` / `:runtime-read` / `:runtime-dev`。

---

## 0. 一句话

**把「四档模式」从文档里的表变成装树时真的按模式裁剪工具表**：默认 `:editor-act`，
`runtime-*` 显式开启；模式写进会话记录与评测指纹；裁剪按 agent 作用域做，失败即中止创建，
**绝不出现无限制退化的 agent**。

## 1. 现状（2026-11-02 核代码）

| 事实 | 证据 |
|---|---|
| 契约定义了四档、每档工具族、默认 `:editor-act` | `platform-contract.md` §2 |
| 四个模式名的字符串在仓库里只出现在文档 | `grep -r 'action-space\|EIKONAL_CHAT_MODE'` 只命中 docs |
| eikonal 全仓没有 `tool-runtime-restrict` 调用 | 只有 harness 自己的 `subagent` 与测试用它 |
| 实际约束是「部署闸 + 审批」，不是模式 | `platform-write.lisp` 的 `EIKONAL_AGENT_RUNTIME_WRITE`；`tools/pre-execute` |
| runtime-dev 工具始终在 schema 里 | `%install-editor-tools` 无条件注册 27 个工具（`harness-tool-registration.lisp:389`） |
| 工具数已从契约的 25 长到 27 | 多出 `lisp-load-file`、`lisp-generation`（2026-11-01） |

后果：模型在**任何**会话里都看得见 `lisp-eval` / `lisp-load-system`（调用时才被拒），
而 `:runtime-read` 与 `:editor-act` 的工具面完全一样——四档目前**只有文档差异**。

## 2. 目标与非目标

**目标（可验收）**

1. 四个模式各自可见的工具集合 = §3.1 的表；默认 `:editor-act`。
2. 隐藏是**真的隐藏**：不在解析出来的工具表里，调用得到 `UNKNOWN_TOOL`，不是「调用时拒绝」。
3. `:runtime-dev` 必须显式开启；即使开启，`lisp-eval` / `lisp-load-system` / `lisp-load-file` 仍然逐次审批。
4. 模式进会话记录、进状态栏、进评测指纹；旧基线因指纹变化而明确作废。
5. 裁剪失败 = agent 创建失败（fail-closed），不存在「限制没装上但 agent 照跑」。

**非目标（明确不做）**

- 不做 `editor-build`（另一条待办，与本文无关）。
- 不做运行中热切换模式；模式是部署属性，换模式 = 换部署（见 §3.4）。
- 不做按标签页/按会话区分模式（一个工作目录一棵树、一个 agent，标签页共享）。
- 不做第五档，也不做「editor-act + runtime-read」的正交组合（v1 按契约四档，见 §7）。
- 不碰目标 image、MCP、外部 agent。

## 3. 设计

### 3.1 模式表（以当前 27 个工具为准）

工具名以 `harness-tool-registration.lisp` 注册的为准。`editor-build` 尚未实现，
将来落地时归 `:editor-act` / `:runtime-dev`。

> **ED1 已合入（2026-11-02）**：`editor-write` 已改为 `editor-edit`（范围 ops + revision
> 校验 + 目标缓冲区事务），档位归属不变（仍归 `:editor-act`）。下表按新名字写。

| 模式 | 允许 | 数量 | 默认 |
|---|---|---|---|
| `:editor-read` | editor-buffers / read / commands / command / where-is / mode / modes / selection / node-at-point / document / page | 11 | |
| `:editor-act` | `:editor-read` + edit / call-command / undo / redo | 15 | ✅ |
| `:runtime-read` | `:editor-read` + lisp-describe / arglist / callers / macroexpand / class / system / generation | 18 | |
| `:runtime-dev` | `:editor-act` + `:runtime-read` + lisp-compile / eval / load-system / load-file / build | 27 | |

两处对契约正文的**口径修正**（已同步进 `platform-contract.md` §2）：

1. `:runtime-dev` 是 `:editor-act` + `:runtime-read` + 写工具的**超集**；契约表只写了
   `:editor-act` + 写工具，漏了只读的 `lisp-*` 与后加的 `lisp-generation` / `lisp-build`。
2. `:runtime-read` 按契约**不含** `editor-edit`——它是只读审计档，不是「编辑器 + 只读运行时」。
   这一点要让用户看得见（§4 迁移）。

### 3.2 用 deny，不用 allow

`tool-runtime-restrict`（`core/tools/src/index.lisp:1474`）接受 `:allow` / `:deny`，
语义是「过滤这个作用域**继承**到的工具」，本作用域自己的注册不受影响
（`view` 的文档，`core/tools/src/index.lisp:1122` 起）。

- **不能用 `:allow`**：`allow` 是白名单，会把 harness 自带的 `bash` / `read` / `write` /
  `web_fetch` 一并藏掉——那是灾难，不是收紧。
- **用 `:deny`**：`deny = 本部署注册成功的平台工具名 − 本模式允许的集合`。计算基数取
  **实际注册成功的名字**（`%install-editor-tools` 逐个登记时收集），不硬编码 27 个常量：
  桥没装、provider 缺失时名字本来就不在表里，硬编码会让 `restrict` 报
  `restrict-unknown-global-tools`。
- `deny` 为空（`:runtime-dev`）就不调用 `restrict`，别用空过滤器——空过滤器本身被拒
  （`restrict-empty-filter-error`）。

工具注册与裁剪的**顺序是契约**：先把平台工具全部注册进树，再创建 agent。
晚于限制注册的新工具不在 deny 里（fail-open），这是已知边界，用一条审计钉住
（§5 判据 7），并在 `%install-editor-tools` 的文档里写明。

**模式不是沙箱。** 它只裁平台工具面；harness 自带的 `bash` / `read` / `write` 等仍在，
所以 `:editor-read` 不等于「只读」——真正的写边界还是沙箱、审批与文件围栏
（与契约 §1「安全级只决定暴露」同一口径）。文档里不要把模式写成权限层。

### 3.3 应用点：树根的 `agent/created` 监听

在装树时（`%install-editor-tools` 旁边）向树根 ctx 注册一个 `agent/created` 监听：

```
on agent/created (payload):
  agent ← payload[:agent]
  ctx   ← (agent-ctx agent)          ; 作用域已由 agent 工厂铸好，见 agent.lisp:195
  deny  ← registered-platform-tools − allowed(mode)
  when deny: (tool-runtime-restrict registry ctx (list :deny deny))
```

为什么是这里：

- **每个 agent 都过一遍**：主 agent、`resume`、子代理（subagent）创建都走
  `agent-registry-announce`（`core/agent/src/index.lisp:429`），监听挂在根上就能全收到；
  事件沿作用域链向上、不会向下（`core/agent/src/dispatch.lisp:51` 的 carrier 规则），
  所以根上的监听不会漏掉子代理。
- **子代理不继承父的限制**：`tool-runtime-restrict` 只过滤作用域链继承到的层，
  而这条链由 `bind-scope-parent` 决定（本仓只有 preset 绑定会连它），**子 agent 的链里没有
  父 agent 的 restriction**。所以不能只限制主 agent——必须逐个 agent 限制，否则子代理就是
  逃逸口。这是本设计的关键一条。
- **fail-closed**：`agent/created` 监听抛错会让创建回滚并把错误传出去
  （`core/agent/src/index.lisp:429` 起，announce 的文档："a failure propagates, which is what
  fails the creation"）。于是 `restrict` 抛错 = 这个 agent 建不出来，而不是建出一个没上锁的。

时序：preset 的挂载在 setup 里、发布之前（`core/agent-loop/src/index.lisp:824`），
监听在发布时跑，所以 preset 带来的工具已经在表里，`restrict` 能看到它们。

**备选（只在监听覆盖不到时启用）**：给 `boot/turn` 的 `create-agent` / `resume-agent`
加一个宿主 `:setup` 关键字，在 preset 挂载之后、发布之前调；`setup` 失败本来就会回滚创建
（`core/agent-loop/src/index.lisp:824` 起）。代价是动 harness 的嵌入面，且子代理不走这条
`setup`（子代理由 subagent 自己创建），所以它单独用仍然盖不住子代理——只作为兜底，
不作为首选。

### 3.4 模式从哪来：部署级

- 新增 `EIKONAL_CHAT_MODE`（对照 `EIKONAL_CHAT_PROFILE` 的解析，
  `harness-backend.lisp:70`）：闭集四个值，空 = `:editor-act`，非法值**报错**而不是回退默认。
- 解析结果存进 `harness.chat.backend` 与每个 deployment plist；装树时用它注册监听。
- 一个工作目录一棵树、一次对话一个 agent、同一目录下的标签页共享一条会话——所以
  **模式天然是部署级**，不是标签页级。改环境变量对已经装好的树不生效：要关掉 agent、
  等树被回收（或显式拆树）之后重新装树。文档里要写这一句。
- 与 `:profile`（minimal/standard）正交：minimal 树没有持久化，但模式照装（工具面一样裁剪）。

### 3.5 会话投影：一条 log-only 事件

会话 header 是闭集（`:cwd` / `:parent-session` / `:origin` / `:delegation-depth` /
`:agent-preset`，`core/session/src/store.lisp:347`），**不加 header key**——那是上游
`SessionHeader` 的形状，会牵动迁移与读取端。

改为：在 `create-agent` / `resume-agent` 返回之后追加一条 log-only 事件

```
:action-space/selected   {:action-space "editor-act" :source :open}
```

- harness 侧只需在 `+known-session-event-types+` 加一行（`known-event-types.lisp:22`）。
  该文件的文件头本来就写明「插件新增事件类型加在这里」；不写就会让日志在读取端被判为
  「更新版本写的」，见 `session-persistence/src/storage-contract.lisp:118`。
- 读取端取**最后一条**（重复 open 只代表重新选择，不累积语义）。
- 为什么不在 `agent/created` 监听里写：会话的 append 有 published 门禁，监听运行在发布窗口里，
  写日志的时机不该压在发布链上；创建返回后写最稳。
- 子代理：由 subagent 自己记 `:agent-preset/selected` 的同一处也可以记模式，但 v1 只记主 agent，
  子代理按父的模式跑（§7 开放问题）。

### 3.6 评测指纹

`platform-introspection-plan.md` §6.2 已经写了
`SHA-256(canonical({action-space, tool-schemas, system-prompt, model, approval-policy}))`，
但 Tier A 的实现只算了 `api + tools + whitelist`（`check-agent-eval.lisp:35`）。

- Tier A：补 `space=<模式>`，并且工具表按**该模式**的表算（不同模式的指纹必须不同）。
- Tier B：runner 记录的每行加 `mode`，指纹按 §6.2 的口径补 action-space。
- 旧基线（45/45、14/18 那些）**不可比**：指纹变了就是新配置，重跑才能对比。
  在结果表里显式标注「旧基线作废」。

### 3.7 状态栏

现有 AI 状态栏（`harness-status.lisp`）从 deployment 读模式，显示短标签：
`read` / `act` / `rread` / `rdev`。不读会话事件（事件是持久层给评测用的，
状态栏要的是「这一棵树现在是什么」）。

## 4. 工作包（待办）

### M0 口径（0.5 天）

- [x] 固定四档与默认 `:editor-act`；确认 `runtime-dev ⊃ runtime-read`。
- [x] 确认模式是部署级；写下「改模式要重建部署」的迁移说明。
- [x] 修契约 §2：四档的工具计数（25 → 27）、`runtime-dev` 的超集关系、
      `runtime-read` 不含 `editor-edit` 这条。

### M1 harness 接缝（0.5 天）

- [x] `+known-session-event-types+` 加 `:action-space/selected`。
- [x] 单测：写入后读回；未知类型仍然被读取端拒绝（确认没有把「未知类型」的口子开大）。
- [x] 复核 `agent/created` 监听失败会回滚创建（用现成用例
      `core/agent/tests/agent.lisp:105` 的形态补一条 restrict 抛错的用例）。

### M2 eikonal 实现（1.5 天）

- [x] `EIKONAL_CHAT_MODE` 解析：闭集、默认、非法值报错；写进 backend 与 deployment。
- [x] `%install-editor-tools` 收集**注册成功**的工具名，存进 deployment 的 `:tool-names`。
- [x] 装树时注册 `agent/created` 监听：按 §3.2 算 deny、按 §3.3 调 `restrict`；失败向上抛。
- [x] `create-agent` / `resume-agent` 之后追加 `:action-space/selected`。
- [x] 状态栏显示模式短标签（§3.7）：后端状态数据带 `:action-space`（read/act/rread/rdev）；顶栏绘制见 §10 遗留。
- [ ] （加固，可后置）树根挂一个全局 `tool-runtime-guard`：对「名字属于平台工具且不在模式允许集」
      的调用返回拒绝理由。它只防**晚注册/漏网**，不承担可见性（guard 不能隐藏）。

### M3 审计与评测（1.5 天）

- [x] 新审计 `check-action-space`：
      - 四模式 × 可见集 = §3.1（用真实注册 + 真实 restrict，不用 mock）；
      - 隐藏的工具「不在解析结果里」，拿它的名字调用得 `UNKNOWN_TOOL`；
      - 子代理不逃逸：`:editor-act` 树里起的子代理看不到 `lisp-*`；
        `:runtime-dev` 树里起的子代理不比父多出工具；
      - `restrict` 抛错（喂一个没收进名字集的假模式）时 agent 创建失败、没有半成品；
      - `:action-space/selected` 事件在日志里，且重复 open 后读最后一条；
      - 空 deny（runtime-dev）不调用 `restrict`，也不报空过滤器错。
- [x] 适配 `check-platform-query`（原 125 项 → 现 133 项）：接线段的 27 个工具断言按模式分组。
- [x] `check-agent-eval`：指纹加模式；Tier A 每个模式至少一条任务（`editor-act` 下
      `lisp-*` 必须 `UNKNOWN_TOOL`，`runtime-dev` 下 `lisp-eval` 无审批人被拒）。
- [x] 旧基线（45/45、14/18）在契约与结果里标作废（§10.4）；Tier B runner 的 `mode`
      行**未改**（`dev/eval` 不在本窗口所有权内，见 §10.5 遗留 8）。

### M4 文档与迁移（0.5 天）

- [x] `platform-contract.md` §2：状态改「已实现（2026-11-02）」，写选择方式、默认、
      失败语义、与审批的关系（安全级 ≠ 审批这条不变）。
- [x] 本文顶部状态改「完成」，把验收证据（审计项数、指纹样例）追加到 §5（§10 结果）。
- [x] `eikonal/documentation/status.md` 的「聊天 / harness」一行补「模式」；
      `chat.md` §5 的后端小节补 `EIKONAL_CHAT_MODE`。
- [x] 迁移说明：默认收紧后 `lisp-*` 在 `:editor-act` 下不可见；要用就
      `EIKONAL_CHAT_MODE=runtime-dev`（写工具仍审批）或 `runtime-read`（只读、但没有
      `editor-edit`）。

## 5. 验收判据

1. 四模式可见集逐项等于 §3.1；`(default)` 是 `:editor-act`。
2. `:editor-act` 下 12 个 `lisp-*`/写工具真的不在工具表里；直接按名字调用得 `UNKNOWN_TOOL`。
3. `:runtime-dev` 必须显式设置；即使开启，`lisp-eval` / `lisp-load-system` / `lisp-load-file`
   在无审批人时仍被拒（现有 `check-platform-query` 已钉）。
4. 子代理不逃逸（§3.3 的两条断言）。
5. `restrict` 失败 → agent 创建失败；进程里不存在「限制没装上」的活 agent。
6. 会话日志有 `:action-space/selected`，读最后一条；Tier A 指纹随模式变化。
7. 平台工具先注册后建 agent：审计模拟「限制之后又注册一个平台工具」，
   断言它不被 deny（记录为已知 fail-open 边界，而不是默默漏掉）。
8. `make audit` 全绿；`check-platform-query` 适配后仍全绿；Tier A 确定性（连跑两次同指纹）。

## 6. 风险

| 风险 | 处置 |
|---|---|
| 默认收紧是**行为倒退**：用户今天在聊天里用 `lisp-describe`，升级后消失 | 迁移说明写清楚 + 状态栏显示模式 + 环境变量一键切 `runtime-read` |
| 旧评测基线不可比 | 指纹变更即作废；重跑并把旧数标灰，不混在一起比 |
| 晚注册的工具 fail-open | 注册顺序写进 `%install-editor-tools` 文档 + 判据 7 的审计 + 全局 guard（加固项） |
| 子代理逃逸（链不继承） | 每个 agent 都过监听；判据 4 专门钉 |
| preset 工具与 deny 名单的交互 | 监听在发布时跑、preset 已挂载；审计里加一条带 preset 的树 |
| `deny` 名单漏掉新工具 | 基数取自「实际注册成功的名字」，不硬编码；新增工具自动进入 deny（除非模式允许） |

## 7. 开放问题（v1 先按契约，不阻塞）

1. **要不要「正交组合」（2026-11-02 建议：改成严格链 + 默认 `:runtime-read`）**：
   编辑器聊天最自然的其实是 `editor-act + runtime-read`，而契约的四档把读运行时和写缓冲区
   做成了互斥。建议（未定）：
   - `:runtime-read` 改成 `:editor-act` + 7 个只读运行时工具（严格链：read ⊂ act ⊂ runtime-read
     ⊂ runtime-dev），消除「没有一档能同时改缓冲区 + describe」的洞；
   - **默认 `:runtime-read`**：今天 27 个工具全可见，21/22 个的新默认是收紧而不是倒退；
   - **`lisp-macroexpand` 挪到 `:runtime-dev`**：让「只读」= 不执行任何形式，默认档没有执行边；
   - `lisp-describe` 打印值按符号名脱敏（KEY/PASSWORD/SECRET/TOKEN/CREDENTIAL 只报类型），
     否则默认档就成了读宿主 image 里凭据的通道。
   这些一旦确认，M0 直接按新表写，避免先按旧表落代码再改一遍。
2. **子代理的模式**：v1 与父同模式；将来要不要允许收窄（子代理只能更严）？
   实现上是在 delegation 的 `tool-filter` 上再交一次，不是新模式。
3. **运行中切换**：要不要 `M-x chat-set-mode`？那需要拆 agent 再重建（模式进树），
   成本比看起来大，v2 再谈。
4. **事件的 `:source`**：`:open` / `:reopen` / `:resume` 三种值够不够，取决于评测要不要
   区分「同一会话两次打开」。

## 8. 顺序与工作量

M0 → M1 → M2 → M3 → M4，约 **4.5 天**。

- M1 与 M2 无强依赖（事件写入依赖 M1 的那一行），可并行。
- **ED1 先于本计划 M0**：`editor-write` → `editor-edit` 会改工具表，指纹只能改一次；
  ED1 的 ED0/ED1 落完再写本计划的模式表与指纹（见 §3.1 的注）。
- M3 的 `check-action-space` 依赖 M2；Tier B 重跑可以放到 M4 之后单独一轮（不阻塞文档收口）。
- 建议 M2 落地后先在 eikonal 自己的聊天里跑一周 `runtime-read` 当 dogfood，再决定 §7.1。

## 9. 锚点（写代码时按这些行号复核）

| 东西 | 位置 |
|---|---|
| 限制入口与语义 | `eikonal.harness/core/tools/src/index.lisp:1474`、`:1122` |
| 限制只过滤继承层、不动本作用域 | `eikonal.harness/core/tools/src/index.lisp:1122` 起 |
| agent 作用域在创建时铸好 | `eikonal.harness/core/agent-loop/src/agent.lisp:195` |
| setup 在发布前跑 | `eikonal.harness/core/agent-loop/src/index.lisp:824` |
| `agent/created` 失败会回滚创建 | `eikonal.harness/core/agent/src/index.lisp:429` |
| 事件沿作用域链向上 | `eikonal.harness/core/agent/src/dispatch.lisp:51` |
| 已知事件类型表 | `eikonal.harness/core/session/src/known-event-types.lisp:22` |
| 会话 header 的闭集键 | `eikonal.harness/core/session/src/store.lisp:347` |
| 工具注册入口 | `eikonal/code/chat/harness/harness-tool-registration.lisp:389` |
| 装树顺序 | `eikonal/code/chat/harness/harness-deployment.lisp:44`–`:53` |
| 模式环境变量的样板 | `eikonal/code/chat/harness/harness-backend.lisp:70` |
| 命令白名单与元数据 | `eikonal/code/gui/clim-esa/platform.lisp:88` |
| Tier A 指纹 | `eikonal/dev/audits/check-agent-eval.lisp:35` |

---

## 10. 结果（2026-11-02）

**四档已落地，默认档没动（仍是 `:editor-act`）。** 下面是验收证据与遗留。

### 10.1 改了哪些文件

eikonal 仓：

| 文件 | 改动 |
|---|---|
| `code/chat/harness/harness-mode.lisp` | 新建：`EIKONAL_CHAT_MODE` 解析、四档允许集、deny 计算、树根 `agent/created` 监听、`:action-space/selected` 写入 |
| `code/chat/harness/harness-backend.lisp` | 只接线：后端加部署级 `%action-space` 槽；`dispose-deployment` 摘模式监听 |
| `code/chat/harness/harness-deployment.lisp` | 装树时存 `:action-space` / `:tool-names` / `:action-space-guard`；open 后按新建/续聊记事件 |
| `code/chat/harness/harness-tool-registration.lisp` | `%install-editor-tools` 收集**注册成功**的名字（deny 基数），文档写明「先注册后建 agent」 |
| `code/chat/harness/harness-status.lisp` | 状态数据带 `:action-space` 短标签（read/act/rread/rdev） |
| `code/chat/harness/eikonal.chat.harness.asd` | 载入新文件（排在 BACKEND 前） |
| `dev/audits/check-action-space.lisp` | 新建：195 项审计 |
| `dev/audits/check-platform-query.lisp` | 27 个工具按四档分组（133 项） |
| `dev/audits/check-agent-eval.lisp` | 指纹带 `space=`、每行带 `mode`、每档至少一条 Tier A 任务（20 项） |
| `dev/check-all.sh`、`dev/audits/README.md` | 接 `action-space` 审计并同步计数（`--full` 102） |
| `documentation/status.md`、`documentation/chat.md` | 聊天/harness 行补模式；§5 补 `EIKONAL_CHAT_MODE` 与迁移 |

eikonal.harness 仓：

| 文件 | 改动 |
|---|---|
| `core/session/src/known-event-types.lisp` | `+known-session-event-types+` 加 `:action-space/selected` |
| `core/session/tests/types.lisp` | 单测：只多认这一个类型、事件 log-only、重复选择 last-wins |
| `docs/platform-contract.md` §2 | 计数 11/15/18/27、`editor-edit`、超集关系、状态改「已实现」 |
| `docs/action-space-modes-plan.md` | M0–M4 勾选、本文与本节 |

### 10.2 四模式可见集实测（真实注册 + 真实 restrict）

每档起一棵 minimal 树、装假桥、真实注册 27 个平台工具、真实 `restrict`，读该 agent
作用域的 `view`。实测：`:editor-read` 11、`:editor-act` 15、`:runtime-read` 18、
`:runtime-dev` 27，逐项等于 §3.1；harness 自带的 `bash` 在四档里都仍然可见（模式只裁
平台工具面，不是沙箱）。隐藏的工具在解析结果里不存在：不审批的工具（如 `lisp-describe`、
`editor-edit`）调用得 `UNKNOWN_TOOL`；`lisp-eval` / `lisp-compile` / `lisp-load-system` /
`lisp-load-file` / `editor-call-command` 先撞审批门（无审批人时得到「继续吗 / 确认执行吗」），
**都没有执行**——harness 对「缺失工具」仍让 `tools/pre-execute` 看到名字，这是策略可见性
的既有行为，不是模式漏洞（见 §10.5）。

### 10.3 审计项数

| 审计 | 项数 | 内容 |
|---|---|---|
| `check-action-space` | **195** | 4 档 × 27 工具逐项可见性、隐藏调用、逐 agent、restrict 失败回滚、空 deny 不调用、事件 last-wins、晚注册 fail-open |
| `check-platform-query` | **133**（原 125） | 27 个工具按四档分组 + 原有渲染/审批断言 |
| `check-agent-eval` | **20** | 原 11 条 + 4 档可见集/隐藏工具 + runtime-dev 无审批人拒绝 + editor-act 无运行时工具 |

### 10.4 指纹样例（Tier A，`space=` + 该模式工具表）

```
EDITOR-READ  fd91ee62f0ba69daa0adf8e31a506f3c2dd2d06fc3128bedabe0149157f5d2d9
EDITOR-ACT   4276713bcee4af0ff3ca40aabf1ba3d7d6764efed39fd954caba99fe8cbf05c9
RUNTIME-READ eb3a3035c3fc6584f654376a6614b28752a96139fb16d9aba12b9c55e3f32daf
RUNTIME-DEV  d56b368625ea9c51ac36d1a76181f286d4cfc8c89ffc252fc917bb651d671d7c
```

**旧基线作废**：45/45、14/18 那批指纹没有 `space` 项、工具表也没按模式算，与新指纹
不可比；要对比只能重跑。

### 10.4b Tier B 基线（2026-11-02 收尾）

两个 runner 的记录现在都带 `mode` 与 `fingerprint`（`dev/eval/tier-b.lisp`、
`tier-b-editor.lisp`；`TIERB_DRY_RUN=1` 只解析配置、打印指纹，不建树不调模型）。
plain 臂与 editor 臂的档位解析共用 `dev/eval/tier-b-mode.lisp`（口径同
`harness-mode.lisp` 的 `action-space-from-environment`）。重跑：

```
arm=tools  mode=editor-act  fingerprint=01ffd7c416a937300db69621f7cdebda00e52ba60831ff12d7d562116e8c7c2e
15 个任务 × 3 次 = 45/45 通过（每个任务 3/3）
```

旧 Tier B 记录（无 `mode`）作废。**45/45 已经打满**：这套任务对当前模型没有区分度，
下一步要么加难度、要么换更弱的模型，否则配对检验没有信号。

### 10.5 遗留与已知边界

1. **审批门先于 UNKNOWN_TOOL**（隐藏的审批门工具）：见 §10.2，调用不执行但不是字面
   `UNKNOWN_TOOL`。根因在 harness 的 `create-execution`（缺失工具仍走 pre-execute 策略），
   不在本次所有权内；要改得动 harness 核心。
2. **晚注册 fail-open**：限制装好之后再注册的平台工具不被 deny（审计第 7 节钉住）。
   注册顺序「先平台工具、后 agent」是契约；`%install-editor-tools` 的文档写了。
3. ~~顶栏绘制未接~~：已接（2026-11-02 集成时）。`ai-status-bar.lisp` 的
   `ai-status-action-space-piece` 把后端给的短标签摆进顶栏，`check-ai-status-bar`
   补了两条断言（11 项）。
4. §7 四个开放问题**维持现状**：严格链与默认 `:runtime-read`（未采纳，默认仍是
   `:editor-act`）、子代理模式（v1 与父同档）、运行中切换（v2）、事件 `:source`
   （v1 只有 `:open` / `:resume`，读取端取最后一条）。
5. 子代理「不逃逸」用同一棵树上由 agent 工厂再造一个 agent 验证（与 subagent 同一条
   `agent/created` announce）；没有跑真实 subagent 回合（那要模型）。
6. minimal 档没有持久化：`:action-space/selected` 只留在内存会话里，不落盘。
7. M2 的加固项（树根全局 `tool-runtime-guard`）未做：它只防晚注册，而晚注册已有审计
   钉成已知边界；且 guard 跑在审批之后，挡不住第 1 条。
8. ~~Tier B runner 未记 `mode`~~：已补（2026-11-02 收尾）：两个 runner 的 JSONL 每行带
   `mode` 与 `fingerprint`，`TIERB_DRY_RUN=1` 可冒烟；基线重跑 45/45，见 §10.4b。

### 10.6 阻塞

无。
