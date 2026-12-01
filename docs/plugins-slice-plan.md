# 切片 5（plugins）：Cordis → ASDF + scope

> 2026-12-01：本文所述静态门禁 / 预算已撤销（见 [lispification-status.md](lispification-status.md) §11），以下内容作为迁移期历史记录。

> 状态：2026-11-07 建立。V0 清单、V1 协议、V2 ASDF 映射、V3 scope 基础、V4 迁移全部完成。
> 对应 [`refoundation-roadmap.md`](../../eikonal/documentation/archive/2026-11-refoundation-roadmap.md) §4.2 / §4.4 切片 5；
> 生命周期与并发的规则见 [`plugin-lifecycle-concurrency.md`](plugin-lifecycle-concurrency.md)，
> 不在这里重复。

## 0. 一句话

插件 = 一个 ASDF system + 一个 `plugin` 类；生命周期只有 `activate` / `deactivate`，
资源由 `with-plugin-scope` 按逆序释放。**没有事件循环**：事件在发出者线程同步分派。

## 1. V0 清单（已完成）

- 脚本：`tools/plugins-inventory.py`；产物：`tools/plugins-inventory.sexp` +
  [`plugins-inventory.md`](plugins-inventory.md)。
- 分类只按生产源码里是否出现 `defplugin` / `defservice`（注释与 `tests/` 不计）：
  - **V0 时点（2026-11-06）**：plugin 53、service 57、library 100、umbrella 2、
    test system 209，合计 212 个主 system；此后 RETIRE 清零，当前 168 个生产系统
    （见 [`lisp-ification-inventory.md`](lisp-ification-inventory.md)）。
- 这是**输入**，不是重写完成证明；它回答“先动谁”，不回答“怎么动”。

## 2. 分步

> 历史注记：下面的迁移日志保留当时的系统名。`skill-badge`、`web-search-exa` /
> `web-search-perplexity`、`subagent-acp` / `subagent-codex`、`tool-worktree` 等
> 已在 2026-11-07 的 RETIRE 批次中删除，相关条目只作迁移过程记录。

- **V1 协议**——试点完成（2026-11-07）：`plugin` 基类、`activate` / `deactivate`
  泛型、`plugin-scope` 与 `defplugin-class` 宏已落；**`logger-console`** 从
  `defplugin` 函数改成 lifecycle 类，激活注册 exporter、fiber dispose 时移除。
  logger 套件 25 checks、boot/standard-driver 136 checks 全 0/0。
  第二个试点：**`skill-badge`**（带 `:inject` 的类插件）也已迁移，skill-badge
  18 checks 0/0。
  第三个试点：**`command-feedback`**（带嵌套 service 的 inject 插件）迁移，
  feedback 56 checks 0/0；`defplugin-class` 的 `:config` 校验用 cordis 测试
  `validated-lifecycle-plugin` 覆盖（坏配置 → failed fiber，好配置 → active）。
  第四个：**`llm-retry`**（带 `:config` 校验 + projection/waterfall 注册）迁移，
  retry 96 checks 0/0。
  第五个：**`timeout-policy`**（tool-runtime inject，无配置）迁移，
  timeout 25 checks 0/0。
  第六个：**`session-checkpoint-policy`**（四服务 inject）迁移，
  checkpoint 25 checks 0/0。
  第七个：**`fs-observation-policy`**（四事件监听 + gate）迁移，
  observation 47 checks 0/0。
  第八个：**`skill-filesystem`**（带 `:config` 与服务注册）迁移，
  skill-filesystem 142 checks 0/0。
  第九个：**`web-fetch-http`**（带 `:config` 的 fetch provider）迁移，
  web-fetch 78 checks 0/0。
  第十个：**`session-log-deepseek`**（带 `:config` 与 request-extension 注册）迁移，
  session-log 143 checks 0/0。
  第十一/十二个：**`web-search-exa`**、**`web-search-perplexity`** 迁移，
  exa 31 / perplexity 35 checks 0/0（2026-11-07 两系统整体删除，见下）。
  第十三/十四个：**`web-search-deepseek`**、**`spill-policy`** 迁移；
  deepseek-search 92 / spill 65 checks 0/0。
  第十五/十六个：**`storage-json`**、**`session-title-first-prompt-llm`** 迁移；
  storage-json 94 / title-first-prompt 23 checks 0/0。
  第十七：**`compaction-image-offload`** 迁移，image-offload 192 checks 0/0。
  ASDF 入口补上 config 校验：`activate-plugin-class` 默认走 validator，registry
  路径传 `resolved-p t` 避免二次解析。
  第十八：**`command-compact`** 迁移，command-compact 107 checks 0/0。
  第十九：**`command-goal`** 迁移，command-goal 75 checks 0/0（测试改为
  `context-plugin` 与 message accessor）。
  第二十：**`experimental-auto-review`** 迁移，auto-review 92 checks 0/0。
  第二十一：**`persona`**（带 `:config` 的 prompt shadow）迁移，persona 27 checks 0/0。
  第二十二：**`agent-instructions`**（带 `:config` 的指令加载器）迁移，
  agent-instructions 266 checks 0/0。
  第二十三：**`tool-skill`** 迁移，tool-skill 98 checks 0/0（扫描函数改用
  `message-content`）。
  第二十四：**`tool-todo`** 迁移，tool-todo 61 checks 0/0。
  第二十五：**`tool-present`** 迁移，tool-present 43 checks 0/0。
  第二十六：**`tool-jobs`** 迁移，tool-jobs 172 checks 0/0（fake-agent 记录
  注入消息时 encode，测试继续读 wire plist）。
  第二十七：**`tool-web`** 迁移，tool-web 236 checks 0/0。
  第二十八：**`tool-fs`** 迁移，fs 486 checks 0/0。
  第二十九：**`tool-bash`** 迁移，tool-bash 206 checks 0/0。
  第三十：**`subagent-acp`** 迁移，acp 58 checks 0/0。
  第三十一：**`goal-round-driver`** 迁移，round-driver 91 checks 0/0。
  第三十二：**`tool-str-replace-editor`** 迁移，editor 113 checks 0/0。
  第三十三：**`tool-ask-user`** 迁移，ask-user 64 checks 0/0。
  第三十四：**`tool-fs-search`** 迁移，fs-search 369 checks 0/0。
  同时修 core/tools 的结果物化：`:additional-contexts` 是内存消息对象，不参与
  JSON 快照，物化后原样挂回；此前会被 `%materialize-presentation` 误判为
  lossy，导致 glob/grep 的 caps/spill 用例失败。
  第三十五：**`tool-goal`** 迁移，tool-goal 184 checks 0/0；`:config` 直接用
  `resolve-tool-goal-config`（自带默认与校验），测试改用 `activate-plugin-class`
  与 message accessor。
  第三十六：**`tool-bash-persistent`** 迁移，bash-persistent 118 checks 0/0。
  第三十七：**`tool-working-directory`** 迁移，working-directory 11 checks 0/0。
  第三十八/三十九：**`tool-subagent-control`**、**`tool-subagent-list-agents`** 迁移，
  control 23 / list-agents 43 checks 0/0。
  第四十：**`terminal-bash`** 迁移，terminal-bash 984 checks 0/0。
  第四十一：**`tool-worktree`** 迁移，worktree 30 checks 0/0。
  第四十二：**`tool-terminal`** 迁移，tool-terminal 58 checks 0/0。
  第四十三：**`tool-subagent`** 迁移，tool 159 / model-selection 93 checks 0/0。
  第四十四/四十五：**`subagent-codex`**、**`subagent-fork-in-process`** 迁移，
  codex 80 / fork 20 checks 0/0。
  第四十六：**`subagent-spawn-in-process`** 迁移，spawn 12 checks 0/0。
  第四十七：**`tool-presentation`** 迁移，presentation 13 checks 0/0。
  第四十八：**`tool-workflow`** 迁移，tool-workflow 35 checks 0/0。
  第四十九：**`llm-deepseek`** 迁移，deepseek 622 checks 0/0。
  第五十：**`agent-preset-plugin`** 迁移，agent-preset 9 checks 0/0。
  第五十一：**`shell-env`** 迁移，shell-env 30 checks 0/0。
  第五十二/五十三：**`native-tool-executor`**、**`ptc-tool-executor`** 迁移，
  native 6 / ptc 8 checks 0/0（测试改成与 core 契约一致的“卸载后无 executor”，
  并在 PTC 夹具里挂载 runtime 与语言/隔离描述）。
  第五十四：**`repeat-tool-reminder`** 迁移，repeat-reminder 52 checks 0/0
  （此前 31 个失败随 core/tools 的 additional-contexts 物化修复消失）。
  **V4 完成：48 个 lifecycle plugin 类 / 47 个 plugin system**（一个 system 可含
  两个类，如 `tool-subagent-control` 的 control 与 list-agents；2026-11-07 删除
  上游已移除的 `web-search-exa` / `web-search-perplexity` 后由 54/53 减为 52/51，
  2026-11-07 删除 `skill-badge` 后减为 51/50，删除 experimental 整组后减为 50/49，删除 lsp 与 subagent-acp/codex 后减为 48/47）；
  源码中已无 `defplugin` 函数式插件。**守卫**：`tools/check-lispification-stage.py` 把
  “0 个函数式 defplugin + 48 个类 + 切片 3 消息树无 `(getf message …)` +
  两个棘轮 + 切片 6 错误 code 审计 + restart 词汇表 + config 边界”固定成
  一条可重跑断言。
- **V2 ASDF 映射**——`:config`/`:provide` 已接；命名规则已落（2026-11-07）：
  `tools/check-plugin-systems.py` 断言每个 `defplugin-class` 属于唯一 system
  （嵌套目录取最长前缀），当前 3 个 lifecycle plugin / 3 个 system。
  **ASDF 入口**（2026-11-07）：`cordis:activate-plugin-class` 允许 `asdf:load-system`
  后直接按类激活，provide/config 元数据仍生效，所有权归 CTX fiber；Cordis 的
  plugin spec 与它是同一条实现，两条入口并存。
- **V3 scope**——基础完成（2026-11-07）：`plugin-scope` 有 LIFO disposer 栈，
  `with-plugin-scope` 在异常路径也释放；`plugin-scope-dispose` 只运行一次。
  测试覆盖逆序与异常；`register-lifecycle-plugin` 在 deactivate 后清空 scope。
  完整 `context-effect` 替代仍待后续。
- **V4 迁移**：按 V0 的 plugin 清单逐个迁移；service 先保留 Cordis 的
  `defservice`，只把 plugin 生命周期换掉。

## 3. 不做什么

- 不模拟微任务 / 事件循环；条件工具只允许同步谓词，这是已写进契约的限制。
- 不一次性重写 47 个 plugin；V1 只选 1 个试点。
- 不改 `defservice` 的服务注册协议（切片 6 的配置对象已经在其上）。
- 不在 V1 动 waterfall：`context-waterfall` 仍是 Cordis 的同步实现。

## 4. 判据

- V1：试点 plugin 的 `activate` / `deactivate` 各一条测试；卸载后其注册全部消失。
- V2：试点 system 能被 `asdf:load-system` + `activate` 装配，不依赖 boot 的 Cordis 行。
- V3 基础：scope 逆序释放 + 异常路径释放一次（已完成）；完整 effect 替代待定。
- V4：清单里 plugin 的数量每轮只减不增；service/library 不改分类。
