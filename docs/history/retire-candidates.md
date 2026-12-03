# RETIRE 删除候选（2026-11-07）

> 2026-12-01：本文所述静态门禁 / 预算已撤销（见 [lispification-status.md](lispification-status.md) §11），以下内容作为迁移期历史记录。

> 四桶分类文件与 retire 报告脚本已随静态门禁删除（2026-12-01）；下表为当时的
> 快照，不再可复跑。

## 0. 一句话

**RETIRE 已清零（2026-11-07）**：最后一个批次删除了 `lsp.lsp` / `lsp.lsp-stdio` /
`lsp.tool-lsp` 与 `subagent.subagent-acp` / `subagent.subagent-codex`，共 5 个系统 /
2,825 行。**当时**四桶是 **65 KEEP / 103 PORTED / 0 RETIRE**，共 168 个生产系统、
165,949 行；2026-11-16 局部债新增 `settings.config` 后为 66 / 103 / 169，见
[`lispification-status.md`](lispification-status.md) §10。

## 1. 删除历史

| 批次 | 系统 | 行数 |
|---|---|---|
| 0 | `web-search-exa` / `web-search-perplexity` | 678 |
| 1 | 3 个未接线系统（session-log-export 等） | 421 |
| 2 | 插件市场 / 配置编辑器 7 系统 | 3,276 |
| 3 | 外部客户端 6 系统（api/*、apps.cli、acp、minimal-driver） | 1,371 |
| 4 | `skill-badge` / `llm-deepseek-account` | 1,129 |
| 5 | experimental 整组 17 系统 | 9,279 |
| 6 | `lsp/*` 3 系统 + `subagent-acp`/`subagent-codex` | 2,825 |
| 合计 | 42 → 0 | 18,979 → 0（冻结预算 18,958） |


## 2. 复查

- `python3 tools/check-lisp-ification-buckets.py --loc` 应打印 `RETIRE 0 个系统 / 0 行`；
- `RETIRE-LOC` 预算为 0，后续任何 RETIRE 分类都会让该检查变红；
- 被删能力的替代/保留判断记录在各批次提交信息与 inventory §4。

## 3. P3 退役候选（2026-12-01）

| 系统 | 取代它的原生实现 | 状态 |
|---|---|---|
| `fs/fs` | `native/fs`（37 个用例与源码逐项对齐；16 个协议泛函双向桥接，条件/代码/服务名与 legacy 同一对象） | **行已生效（2026-12-02）**：`fs-sandbox` 行已换成原生 provider，`fs` key 由它 provide 映射到原生 seam；消费者 wave 完成；base backend 仍是 legacy `fs-local`（下一步） |
| `fs/fs` | `native/fs` | **已退役（2026-12-02）**：条件/错误码/key/16 条协议泛函全部 re-home 原生；双向桥删除；消费者 wave；legacy 目录删除 |
| `web/web` | `native/web` | **已退役（2026-12-02）**：`+web-service-name+` 搬到原生，双向桥删除；provider/消费者 key 同步；legacy 目录删除 |
| `cordis-timer` | `native/timer`（32 个用例与源码逐项对齐；条件 re-home，服务持有 lifetime/注册表） | **已退役（2026-12-02）**：standard + minimal 的 row 都换；移植系统删除 |
| `core/agent-loop` | `native/agent-loop`（2522 个用例与源码逐项对齐；无 legacy 依赖） | **已退役（2026-12-02）**：服务 key 搬进原生（`agent-loop-service`），14+ 消费者与 `agent-loop-testkit` 切原生，minimal row 同步；legacy 目录删除 |
| `llm/deepseek-llm-api-extensions` | `native/deepseek-llm-api-extensions`（30 个用例与源码逐项对齐；**无 legacy 依赖**，条件已 re-home） | **已退役（2026-12-02）**：standard + minimal 的 row 都换，key 用原生新符号；`llm-deepseek` 与 `session-log-deepseek` 的 lookup/inject 同步；移植系统删除 |
| `core/agent-loop` | `native/agent-loop`（2522 个用例与源码逐项对齐；条件/设置常量已 re-home，无 legacy 依赖） | **行已换（2026-12-02）**：`agent-loop` 行换适配器（9 个依赖注入）；legacy 包暂留（消费者 wave 待做，见"未退役"） |
| `core/agent` | `native/agent`（128 个用例 = 源码 103 + 桥接 25；entry/条件/initiator/投影定义共享） | **行已换、系统保留（2026-12-02）**：`agent` 行换适配器（context/projections/on 注入）；消费者（agent-loop/tool-skill/goal/user-approval/subagent）+ `agent-testkit` 切原生；legacy 暂留锚点 |
| `preset/agent-preset-registry` | `native/agent-preset-registry`（174 个用例与源码逐项对齐；context/config 必需，projections/agents 可选） | **行已换、系统保留（2026-12-02）**：`agent-presets` 行换适配器；preset 消费者切原生；legacy 暂留锚点。driver 测试改为断言原生 service 类 |
| `plan/plan-mode` | `native/plan-mode`（121 个用例与源码逐项对齐；tools/prompts/projections 必需，agents 可选） | **已退役（2026-12-02）**：`+plan-mode-service-name+`、`+plan-policy-section-name+` 与条件已由原生拥有；standard-driver 与 eikonal 改 import 原生；legacy 目录删除 |
| `core/system-prompt` | `native/system-prompt`（163 个用例 = 源码 161 + 生命周期 2；条件族、key 与注册存储全部 re-home） | **已退役（2026-12-02）**：`+system-prompt-service-name+`、persona/`+tool-order-rest+` 常量、拒绝条件族与 layer 存储搬到原生；双向桥删除；standard/minimal 与 40+ 消费者切原生；legacy 目录删除 |
| `interaction/user-approval` | `native/user-approval`（93 个用例与源码逐项对齐；projections 必需，prompt 可选） | **行已换、系统保留（2026-12-02）**：`approval` 行换适配器；`core.tools`、`tool-bash` 测试切原生；legacy 暂留锚点（key/outcomes/policies/条件共享） |
| `interaction/permission-presets` | `native/permission-presets`（147 个用例 = 源码 127 + 桥接 20；shell/approval/sessions/projections 必需，settings/commands 可选） | **行已换、系统保留（2026-12-02）**：`permission` 行换适配器；auto-review、subagent 切原生；legacy 暂留锚点（slot 访问器/条件共享） |
| `llm/token-meter` | `native/token-meter`（70 个用例与源码逐项对齐；context/registry/llm/config 注入） | **已退役（2026-12-02）**：row 换适配器，provide 回 token-meter seam key；`spill-policy` 改 import 原生；移植系统删除 |
| `core/agent-default-model` | `native/agent-default-model`（12 个用例与源码逐项对齐；context/settings/config 注入） | **已退役（2026-12-02）**：row 换适配器；移植系统删除 |
| `sandbox/sandbox` | `native/sandbox`（109 个用例与源码逐项对齐；key/条件/协议泛函/升级阶梯/writable-roots/runner 诊断全部 re-home） | **已退役（2026-12-02）**：`+sandbox-service-name+`、`sandbox-provider`/`sandbox-confine`/fail-closed 条件、升级与 roots/diagnostics helpers 由原生包自有；`sandbox-local`/`fs-sandbox`/`bash-sandbox`/`tool-bash`/`tool-fs`/`core.tools`/`terminal-bash`/boot 与测试全部切原生，asd 依赖同步；legacy 目录删除 |
| `sandbox/sandbox-policy` | `native/sandbox-policy`（62 个用例 = 源码 52 + 桥接/身份 10；key/模式/条件/`%projection-handle` 共享） | **行已换、系统保留（2026-12-02）**：standard + minimal 的 row 都换适配器；10 个消费者 + `sandbox-policy-testkit` 切原生；legacy 暂留锚点（顺带修掉 legacy suite 的 scratch 目录 pid 复用碰撞） |
| `ptc-runtime/ptc-runtime` | `native/ptc-runtime`（64 个用例 = 源码 46 + 生命周期/桥接/身份 18；九条协议泛函双向桥接） | **行已换、系统保留（2026-12-02）**：`ptc-runtime` 行换适配器；`tool-executor-ptc` 与 `core.tools` 测试改用原生 + `ptc-runtime-testkit`；legacy 暂留锚点 |
| `goal/goal` | `native/goal`（242 个用例 = 源码 233 + 桥接 9；服务/常量/拒绝条件共享） | **行已换、系统保留（2026-12-02）**：`goal` 行换适配器并 provide 回原 key；消费者（tool-goal/command-goal/goal-round-driver）+ `goal-testkit` 切原生；legacy 暂留桥接锚点 |
| `skill/skill` | `native/skill`（155 个用例与源码逐项对齐；记录结构/条件/常量共享，双向 provider 桥接） | **行已换、系统保留（2026-12-02）**：`skill` 行换适配器；消费者（tool-skill/skill-filesystem）+ `skill-testkit` 切原生；legacy 暂留桥接锚点 |
| `llm/llm` | `native/llm`（786 个用例 = 源码 780 + 桥接 6；key/条件共享，双向 adapter 桥接） | **行已换、系统保留（2026-12-02）**：`llm` 行换成原生 runtime 并 provide 回原 key；消费者 wave 224 个文件切 import + `llm-testkit`；legacy 暂留作桥接锚点 |
| `session/session-persistence-jsonl` | `native/session-persistence-jsonl`（756 个用例与源码逐项对齐；context/config 注入，config 构造期校验） | **已退役（2026-12-02）**：row 换适配器，provide 回 persistence seam key；`agent-loop`/`subagent` 的测试挂载改原生；移植系统删除 |
| `llm/llm-deepseek` | `native/llm-deepseek`（631 个用例 = 源码 630 + 1；28 个源文件逐字节对齐；context/config/fetch + settings/credentials/extensions/attachments/fs 注入） | **已退役（2026-12-02）**：standard + minimal 两个 driver 的 row 都换适配器（`:provide nil`，inject `llm` seam）；移植系统删除 |
| `shell/bash-local` | `native/bash-local`（100 个用例与源码逐项对齐；subprocess/config/settings/context 注入） | **已退役（2026-12-02）**：无行；`tool-bash` 测试挂载改原生；移植系统删除 |
| `storage/storage` | `native/storage-protocol`（24 个用例与源码逐项对齐；协议类/泛函/条件/注册表；四个原生消费者已切 import） | **已退役（2026-12-02）**：注册表类、条件、服务/后端 key 与双向桥接全部并入 `native/storage-protocol`；boot 的 provide/inject 改用原生 `+storage-service-name+`；legacy 系统删除 |
| `compaction/compaction` | `native/compaction`（60 个用例 = 源码 55 + 拒绝 5；key/条件/泛函全部 re-home 原生） | **已退役（2026-12-02）**：`+compaction-service-name+`、五条件族、七条协议泛函与 brand/checkpoint/vocabulary/tool-pairing 都由原生包自有；双向桥与桥接测试删除；boot provide/inject、消费者与 ASD 依赖同步；legacy 目录删除 |
| `shell/shell` | `native/shell`（19 个用例与源码逐项对齐；key/条件/协议泛函全部 re-home 原生） | **已退役（2026-12-02）**：`+shell-service-name+`/`+shell-settings-namespace+`、条件与四个协议泛函搬进原生；双向桥删除；消费者、boot key 与 ASD 依赖同步；legacy 目录删除 |
| `jobs/jobs` | `native/jobs`（27 个用例 = 源码 21 + 双向桥接 6；`job-completion` 结构跨包共享） | **已退役（2026-12-02）**：key、`job-completion` 结构、条件与十四条协议泛函搬进原生；双向桥与桥接测试删除；消费者、boot key 与 ASD 依赖同步；legacy 目录删除 |
| `shell/bash-sandbox` | `native/bash-sandbox`（56 个用例与源码逐项对齐；subprocess/sandbox/policy 注入） | **已退役（2026-12-02）**：row 换适配器（provide 到原生 shell key）；移植系统删除 |
| `jobs/jobs-local` | `native/jobs-local`（214 个用例与源码逐项对齐；agents/warn/config 注入） | **已退役（2026-12-02）**：row 换适配器（provide 到原生 jobs key）；消费者挂载点改原生 + `jobs-testkit`；移植系统删除 |
| `credentials/credentials-local` | `native/credentials-local`（157 个用例与源码逐项对齐；context/environment/config 注入，seam 泛函直接特化） | **已退役（2026-12-02）**：row 换适配器，provide 回 `credentials` seam key；移植系统删除 |
| `fs/fs-local` | `native/fs-local`（423 个用例 = 源码 418 + 桥接/配置 5；可显式 `:name`，config 校验在构造期） | **已退役（2026-12-02）**：fs-sandbox base 已切原生；`core/tools`、`session/working-directory`、`tool-working-directory`、`tool-present` 的测试挂载点全部迁移后删除 legacy |
| `subprocess/subprocess-local` | `native/subprocess-local`（226 个用例与源码逐项对齐；internals 注入） | **已退役（2026-12-02）**：standard + minimal 两个 driver 的 row 都换适配器；6 个消费者与 `subprocess-testkit` 同步；移植系统删除 |
| `fs/fs-sandbox` | `native/fs-sandbox`（51 个用例与源码逐项对齐；组合 base backend + sandbox policy） | **已退役（2026-12-02）**：row 换适配器，`fs` key provide 到原生 seam；移植系统删除 |
| `sandbox/sandbox-local` | `native/sandbox-local`（86 个用例与源码逐项对齐；只吃配置） | **已退役（2026-12-02）**：row 换适配器，provide 回 `sandbox` seam key；移植系统删除 |
| `settings/settings` | `native/settings`（273 个用例 = 源码 269 + 桥接 4；settings-service 与 settings-file 两个原生服务） | **行已换（2026-12-02）**：`settings` 行换适配器挂 `settings-file-service`（注册名 `:settings-service`）；9 个消费者的 import/asd/测试挂载切到原生 + `settings-testkit`；legacy 暂留作桥接锚点 |
| `context/agent-instructions` | `native/agent-instructions`（266 个用例与源码逐项对齐；agents 必需，fs/on/warn 注入） | **已退役（2026-12-02）**：row 换适配器（`:provide nil`），移植系统删除 |
| `web/web` | `native/web`（33 个用例与源码逐项对齐；context/config/environment 注入，provide 回原 `web` key） | **行已换、系统保留（2026-12-02）**：消费者（tool-web、fetch/search provider）改 import；新增 `test-support/web-testkit` 挂载原生 seam；legacy 暂留作双向桥接锚点 |
| `mcp/mcp-resources` | `native/mcp-resources`（91 个用例与源码逐项对齐；tools 必需，prompts 可选） | **已退役（2026-12-02）**：row 换适配器（`:provide nil`；源码没有 in-tree 消费者用该 key）；移植系统删除 |
| `skill/skill-filesystem` | `native/skill-filesystem`（142 个用例与源码逐项对齐；skills 必需，fs/on/warn 可选） | **已退役（2026-12-02）**：row 换适配器，provider 注册进 skills registry；移植系统删除 |
| `spill/spill-local` | `native/spill-local`（96 个用例 = 源码 94 + 生命周期 2；root/cleanup/warn 注入，sweep 在 activate 同步执行） | **已退役（2026-12-02）**：row 换适配器并把服务 provide 回 `spill-store` seam key；consumers（spill-policy、tool-fs-search）零改动；移植系统删除 |
| `storage/storage-domain` | `native/storage-domain`（84 个用例 = 源码 72 + 原生 JSON/桥接 12；hub/config/provide/emit/warn/log-error 注入） | **已退役（2026-12-02）**：泛函 `domain-*`/`kv-table-*`、`make-domain-table`、服务常量与条件都由原生包自有；`session-projection-cache` 与 boot 依赖已切原生；legacy 系统删除 |
| `core/tool-executor-ptc` | `native/tool-executor-ptc`（PTC executor 与三个方法原样；registry/max-parallel 注入） | **已退役（2026-12-02）**：13 个用例（源码 8 + 生命周期/上限 5）；core/tools 的 PTC 测试改用原生挂载；一处行为差异：原生行无条件选择 executor、缺 runtime 在首次使用时拒绝（源码靠 inject 挂起），测试已改写 |
| `interaction/user-questions` | `native/user-questions`（68 个用例与源码逐项对齐；agents/context 注入） | **已退役（2026-12-02）**：`+user-questions-service-name+`、请求/答案形状、条件族与 waits 访问器 re-home 原生；双向桥与 `service-ctx` 方法删除；`native/tool-ask-user` 的测试挂载改原生；legacy 目录删除 |
| `spill/spill-policy` | `native/spill-policy`（65 个用例与源码逐项对齐；tools 必需，spill-store/llm/attachments/fs 可选） | **已退役（2026-12-02）**：该行此前在"未移植"表里；原生移植完成后从表中移除并真正挂载（`max-inline-tokens 200`），driver 的宿主行清单与计数同步；移植系统删除 |
| `goal/goal-round-driver` | `native/goal-round-driver`（91 个用例与源码逐项对齐；十个监听 + shutdown 顺序保留） | **已退役（2026-12-02）**：row 换适配器，移植系统删除 |
| `feedback/command-feedback` | `native/command-feedback`（两个原生服务：session-feedback store 与 command-feedback 命令；56 个用例与源码逐项对齐） | **已退役（2026-12-02）**：row 换适配器并 provide `session-feedback` key；移植系统删除 |
| `workflow/tool-workflow` | `native/tool-workflow`（42 个用例 = 源码 35 + 生命周期/配置 7；engine/tools/prompts 注入） | **已退役（2026-12-02）**：标准树裁掉 workflow family，eikonal 的 extra-row 改原生并在 driver 补 hosted rule；移植系统删除 |
| `storage/storage-json` | `native/storage-json`（94 个用例与源码逐项对齐；hub/provide 注入，后端仍是 `storage-backend` 子类） | **已退役（2026-12-02）**：row 换适配器（provide 生命周期 key），唯一消费者 `session-projection-cache` 的测试改用原生挂载；移植系统删除 |
| `shell/shell-env` | `native/shell-env`（30 个用例与源码逐项对齐；环境层注册表协议保留） | **行已换、系统保留（2026-12-02）**：row provide 回原 key；native tool-bash 的 import 改到 native 包并改用原生挂载；legacy 暂留作桥接锚点 |
| `shell/tool-bash-persistent` | `native/tool-bash-persistent`（PTY 池、清理、工具注册原样；tools/terminals 注入） | **已退役（2026-12-02）**：118 个用例与源码逐项对齐；minimal 驱动的 row 换适配器，移植系统删除 |
| `fs/tool-str-replace-editor` | `native/tool-str-replace-editor`（113 个用例与源码逐项对齐；tools/fs 注入，sandbox-policy 可选） | **移植完成但无行**：本仓与 eikonal 都不挂载它（upstream 行的省略是有意的）；原生系统保留作行就绪的移植，**移植系统删除** |
| `fs/tool-fs-search` | `native/tool-fs-search`（glob/grep 工具、presentation、spill、argv/解析原样；tools/prompts/subprocess 注入，spill 可选） | **已退役（2026-12-02）**：369 个用例与源码逐项对齐；row 换适配器，移植系统删除 |
| `web/web-search-deepseek` | `native/web-search-deepseek`（provider 行为与 policy 原样；web/credentials/agents 注入） | **已退役（2026-12-02）**：99 个用例（源码 92 + 生命周期/配置），row 换适配器（`:provide nil`），移植系统删除 |
| `web/web-fetch-http` | `native/web-fetch-http`（78 个用例与源码逐项对齐；注册的仍是 `http-fetch-provider`，seam 协议无变化） | **已退役（2026-12-02）**：row 换适配器（`:provide nil`，效果是把 provider 注册进 web seam），移植系统删除 |
| `subagent/subagent-spawn-in-process` | `native/subagent-spawn-in-process`（23 个用例 = 源码 12 + 生命周期/配置 11；runtime 注入） | **未挂载（标准树裁掉 delegation family）**：provider 已原生，eikonal 的 extra-row 与 asd 依赖已切到原生；driver 里补了 fork/spawn 的 hosted rule，并加回归测试防止再漏 |
| `shell/tool-bash` | `native/tool-bash`（bash 工具、后台、渲染、sandbox 原样；tools/prompts/shell/shell-env 注入，sandbox-policy/jobs/approval 可选） | **已退役（2026-12-02）**：206 个用例与源码逐项对齐；row 换适配器，移植系统删除 |
| `interaction/commands` | `native/commands`（122 个用例与源码逐项对齐；command registry 协议完整保留） | **已退役（2026-12-02）**：`+commands-service-name+`、命令结构、条件族、registry 状态与 `command-runtime-*` 操作 re-home 原生；四种 slot 访问器与 `service-ctx` 的桥接方法删除；boot、消费者与测试依赖切到原生；legacy 目录删除 |
| `fs/tool-fs` | `native/tool-fs`（read/read_image/write/edit/apply_patch 五个工具与 sandbox、guidance、teardown 原样；tools/prompts/fs/working-directory 注入，attachments/sandbox-policy/approval/llm 可选） | **已退役（2026-12-02）**：486 个用例与源码逐项对齐；row 换适配器，P2 的 `fs_read` 切片被完整移植取代；移植系统删除 |
| `session/session-title` | `native/session-title`（24 tests/93 checks 与源码逐项对齐；store/projections/agents 注入，两个 listener 能力） | **已退役（2026-12-02）**：`+session-title-service-name+`、projection keys、条件、配置 schema 与全部操作 re-home 原生；十个 slot 访问器与 `service-ctx` 的桥接方法删除；boot、first-prompt provider 与测试依赖切到原生；legacy 目录删除 |
| `session/session-title-llm` | `native/session-title-first-prompt-llm`（共享 route/framing/timeout/assembly/validation policy、条件与配置 helper 原样；唯一消费者是 first-prompt provider） | **已退役（2026-12-02）**：policy 与 9 个用例搬进 first-prompt 原生系统的 `LLM-POLICY.LISP` / `shared-policy.lisp`，导出名保持不变；legacy 目录删除 |
| `compaction/compaction-image-offload` | `native/compaction-image-offload`（192 个用例与源码逐项对齐；sessions/agents 注入，两个 waterfall 监听） | **已退役（2026-12-02）**：row 换适配器（`:provide nil`），唯一消费者 `session-format-catalog` 的常量 import 改到 native；移植系统删除 |
| `compaction/compaction-tool-result-pruner` | `native/compaction-tool-result-pruner`（61 个用例与源码逐项对齐；key/协议/条件全部 re-home 原生） | **已退役（2026-12-02）**：`+tool-result-pruner-service-name+` 由原生包自有，legacy 泛函桥删除；row provide 改用原生 key，inject 直接指向原生 token-meter key；移植系统删除 |
| `attachment/attachment-local` | `native/attachment-local`（provider 的 15 个 seam 方法重挂到原生类；配置注入） | **已退役（2026-12-02）**：211 个用例与源码逐项对齐；row 换适配器并把服务 provide 回 `"attachments"` key，消费者零改动，移植系统删除 |
| `compaction/compaction-basic` | `native/compaction-basic`（247 个用例与源码逐项对齐；token-meter seam 类/泛函与全部条件 re-home 原生） | **已退役（2026-12-02）**：token-meter key/类/泛函和条件族搬进原生 `METER.LISP`；`native/token-meter` 的 import 与 ASD 依赖切到原生；row 与 hosted rule 不变；移植系统删除 |
| `session/working-directory` | `native/working-directory`（39 个用例与源码逐项对齐；key/投影 key/操作/访问器/条件全部由原生包自有） | **已退役（2026-12-02）**：`+working-directory-service-name+` 与条件族搬到原生，旧包桥接方法与 `service-ctx` 桥删除；boot、`core.tools`、`tool-fs`、`tool-working-directory`、`subagent`、auto-review、tool-terminal 及测试挂载全部切原生；legacy 目录删除 |
| `session/session-projection` | `native/session-projection`（91 个用例与源码逐项对齐；registry 协议函数泛函化） | **已退役（2026-12-02）**：消费者迁移波次完成——119 个文件的包引用改到 native，52 处旧插件挂载改走 `test-support/session-projection-testkit` 的原生挂载 helper，row 换原生并 provide 回消费者 key；旧系统删除，全量 175/176 |
| `session/session-projection-cache` | `native/session-projection-cache`（五条公开读取路径与三个节流监听原样；store/projections/facility/on/warn 注入） | **已退役（2026-12-02）**：52 个用例与源码套件逐项对齐；row 换适配器并把服务 **provide 回原来的 cordis key 符号**（`session-query` 的可选加速按该符号查找），subagent 的消费者与测试同步到原生类 |
| `subagent/subagent-fork-in-process` | `native/subagent-fork-in-process`（provider 行为与 seed/continuable 语义原样；subagent-runtime 注入） | **已退役（2026-12-02）**：31 个用例（源码 20 + 生命周期/配置 11）；标准树本就行内省略（delegation family 被裁掉），**eikonal 的 extra-row 改为原生行**，harness 与 eikonal 均可加载 |
| `web/tool-web` | `native/tool-web`（web search/fetch 工具与 guidance 原样；tools/web/prompts 实例注入） | **已退役（2026-12-02）**：236 个移植用例与源码套件逐项对齐（插件元数据断言换成注册/撤销行为用例）；row 换适配器，移植系统删除 |
| `session/session-log-deepseek` | `native/session-log-deepseek`（请求字段 fold/wire 翻译原样；store 注入，字段注册 disposer 由服务持有） | **已退役（2026-12-02）**：148 个移植用例（源码 143 + 配置校验 5），row 换适配器，移植系统删除 |
| `skill/tool-skill` | `native/tool-skill`（工具、catalog、错误原样；agents/tools/skills 实例注入） | **已退役（2026-12-02）**：98 个移植用例与源码套件逐项对齐；row 换适配器，移植系统删除 |
| `jobs/tool-jobs` | `native/tool-jobs`（工具、prompt section、delivery 原样；job/prompt/tool 三个注册表实例注入，disposer 列表按注册顺序保存） | **已退役（2026-12-02）**：172 个移植用例改挂后全绿（与源码套件逐项对齐，无断言丢失）；row 换适配器；`tool-subagent` 的测试夹具改用原生服务挂载 |
| `session/session-title-first-prompt-llm` | `native/session-title-first-prompt-llm`（provider 与消息选择器原样；注册 disposer 由服务持有；`session-title-llm` 的共享 policy 也并入本系统） | **已退役（2026-12-02）**：19 个移植用例全绿（元数据断言换成配置校验）；row 换适配器，移植系统删除 |
| `llm/llm-retry` | `native/llm-retry`（重试策略、投影单元、恢复环境原样；registry/logger 注入，projection handle 与 abort lifetime 归实例） | **已退役（2026-12-02）**：96 个移植用例改挂后全绿；standard 与 minimal 两个驱动都换 row（minimal 编译通过） |
| `compaction/command-compact` | `native/command-compact`（命令定义与错误映射原样；commands/compaction 实例注入） | **已退役（2026-12-02）**：105 个移植用例改挂后全绿（仅删插件元数据断言）；row 在 compaction 隔离组内换适配器，host-service 解析正常 |
| `preset/persona` | `native/persona`（两个 prompt section 与 runtime-context 抑制原样；prompt registry 注入） | **已退役（2026-12-02）**：27 个移植用例改挂后全绿；根因是 loader 的 `interpolate` 把单名/奇数长度的 `:inject` 列表当成 plist 补成 `(name nil)`，审计随后解析 NIL 服务名。已在 `interpolate` 修掉并加回归用例，row 换适配器、`:inject` 只留 `system-prompt`，移植系统删除 | |
| `deliverables/tool-present` | `native/tool-present`（工具定义、文件校验、staged delivery 记录器原样；tools/fs/agents 实例注入，pending 表按实例） | **已退役（2026-12-01）**：39 个移植用例改挂后全绿；row 换适配器（preset 内，`:provide nil`），driver 136 checks |
| `goal/tool-goal` | `native/tool-goal`（三个工具定义、presentation、共享策略段原样；registry/prompts/agents/goal/projections 全部实例注入） | **已退役（2026-12-01）**：182 个移植用例改挂后全绿；row 换适配器，启动后 registry 注册出 `get_goal`/`create_goal`/`update_goal`，`inactive=0`。注意 row 级 `:inject` 只保留 `tools`/`system-prompt` 两个门禁——5 个名字在 preset 内会解析出尾部 NIL（原因未定位，记为教训） |
| `goal/command-goal` | `native/command-goal`（语法/渲染/执行器原样；命令 registry 注入） | **已退役（2026-12-01）**：row 换适配器（agent face 内、`:provide nil`），移植的 71 个行为用例改挂后全绿，仅删掉 cordis 插件元数据断言 |
| `interaction/tool-ask-user` | `native/tool-ask-user`（工具定义与 timed 变体原样；registry/context/seam 注入） | **已退役（2026-12-01）**：row 换适配器，移植的 64 个行为用例改挂后全绿；移植系统删除 |
| `session/tool-working-directory` | `native/tool-working-directory`（工具体与 wire 合同原样；registry/context/服务注入） | **已退役（2026-12-01）**：row 换适配器，移植的 11 个行为用例原样改挂后全绿；eikonal 的按 id patch 同步改成适配器配置形状 |
| `storage/storage` 的 hub 插件 | `native/storage`（普通类实现协议泛函，供在 `storage` 符号下；协议词汇仍留在原系统） | **插件已退役（2026-12-01）**：`defservice` 降为 `defclass`，hub 的挂载测试移到原生套件；storage-json/domain、projection-cache 的测试改挂原生 hub，四套件全绿。协议类/条件/泛函保留 |
| `session/session-checkpoint-policy` | `native/checkpoint-policy`（三个边界与 fail-closed 顺序、`retry-checkpoint`/`skip-checkpoint` 原样；store 与监听能力注入，四个服务改由 row 级 `:inject` 把关） | **已退役（2026-12-01）**：移植的 21 个行为用例改挂原生服务后全绿（仅删掉 cordis 插件元数据那一例），`standard-driver` 136 checks |
| `core/agent-tool-presentation` | 无（部署默认 presentation 已覆盖；本仓没有任何 tree 行挂载它） | **已退役（2026-12-01）**：两仓均无引用，仅伞表加载；删除系统与其测试 |
| `core/tool-executor-native` | `native/tool-executor`（选择 native executor，dispose 恢复“未选择”） | **已退役（2026-12-01）**：standard 与 minimal 两个驱动的 row 都换成适配器；testkit 与四个工具族的测试改用 `mount-native-executor`；移植系统删除 |
| `guard/repeat-tool-reminder` | `native/repeat-tool-reminder`（链计数、canonicalize、通配、两档提醒原样；监听能力注入） | **已退役（2026-12-01）**：row 换适配器，移植的整份行为套件（含 agent-loop 脚本化模型）改为挂原生服务后全绿；`standard-driver` 136 checks |
| `guard/timeout-policy` | `native/timeout-policy`（enforcement 原样；registry 与监听能力作为构造参数注入） | **已退役（2026-12-01）**：row 换适配器，`standard-driver` 136 checks 全绿，原生 suite 9 checks（无预算委派、快预算保留结果、协作超时替换为 `TOOL_TIMEOUT`、dispose 撤销包装） |
| `fs/fs-observation-policy` | `native/fs-observation`（gate 逻辑与 owner seam 移入原生服务；owner seam 下沉到 `fs.fs`，tool-fs/str-replace-editor 的测试改挂原生 gate） | **已退役（2026-12-01）**：row 已换 `native-context-plugin`，启动后的树里 `fs/write-intent` 返回 gate 决策（实测 `(:KIND :CREATE-IF-ABSENT)`） |
| `todo/tool-todo` | `native/tool-todo`（描述变体、trim/唯一/并行校验、present-call、会话记录、`todos` 投影） | **已退役（2026-12-01）**：eikonal 的依赖已先摘除并验证 `eikonal.chat.harness` 可加载；harness 侧删除系统与测试（−2 生产/测试系统），`todo/write` 事件的字节先由 `fixtures/wire/event-todo-write.json` 钉住 |
