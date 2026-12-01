# 切片 6（config / errors）：配置对象与错误投影

> 2026-12-01：本文所述静态门禁 / 预算已撤销（见 [lispification-status.md](lispification-status.md) §11），以下内容作为迁移期历史记录。

> 状态：2026-11-07 建立，**2026-11-07 收口**。对应
> [`refoundation-roadmap.md`](../../eikonal/documentation/archive/2026-11-refoundation-roadmap.md) §4.4 切片 6；
> 数值出口见 [`plist-boundary.md`](plist-boundary.md) §5，错误三层的规则见
> [`condition-outcome.md`](condition-outcome.md)。
> 前置：切片 1–4 的 message/tool/event 对象化已经落地；本片只动
> `settings/`、`schemastery/` 与 `harness.error` 的投影。
>
> 收口证据：C0–C3、C1.5、C1.6 全部落地；出口由 4 个守卫
> （`check-error-codes.py`、`check-restarts.py`、`check-plist-boundary.py`、
> `check-config-boundary.py`）与 settings / schemastery / core.tools 套件锁定。
> 不在本片内的两项：由类生成 schemastery schema（已在 `bash-local` 试点，完整
> 类型覆盖未做）、`driver-config` / `minimal-config` 仍是 defstruct。

## 0. 一句话

配置的**文档**仍是 JSON/plist 边界，但解析后的配置是对象；错误仍是 condition，
但每条都带 code，跨界只经 `tool-outcome` 一个投影。

## 1. 现状

- `settings/settings/src/object.lisp` 明确把配置文档建模为 plist：
  `object` 是 plist 或 `+EMPTY-OBJECT+`，`null` 是符号 `NULL`，`false` 是 NIL。
  这是**边界模型**，不是内部对象。
- `schemastery` 的 schema 本身是 callable CLOS 实例，校验失败是
  `validation-error`；它已经比 plist 前进了一步。
- 错误：`harness.error` 带 code/message/cause；实测约 110 个 code，635 处生产
  `handler-case`，2 处 `restart-case`。
- 棘轮基线：`settings/` **43 getf / 17 plist**，`schemastery/` **44 / 6**。

## 2. 目标

1. **配置对象**：`settings` 把“已解析的配置”包成对象，按 section 读；
   文档/补丁/持久化仍在 `object.lisp` 的 plist 边界上编解码。
2. **错误投影**：`condition → tool-result / outcome` 只有
   `condition-outcome.md` §6 的一条路径；生产代码不再出现裸字符串
   `(error "…")`（例外见 §5）。
3. **code 完备**：每个 `harness.error` 子类要么有 `:code`，要么显式
   `:no-outcome`；新增 code 必须同时有声明、族归属、测试。

## 3. 分步

- **C0 错误审计**——已完成（2026-11-07），并已接进
  `tools/check-lispification-stage.py`（`--strict`）：`tools/check-error-codes.py` 扫
  `define-condition ... (harness.error)` 的 `:code` / `:no-outcome`、构造器里的
  `:code`、以及子类继承的基类；首轮 17 个“缺 code”全部是抽象基类或由
  `make-*` 构造器供 code，分类后为 0。裸 `(error "…")` 从 5 降到 2，剩下的两处是
  `core/tools/src/index.lisp` 文件头注明的刻意例外（外部 abort 原因与 run_code
  绑定的 re-signal）。settings 的两处文档错误改为 `settings-document-error`
  （code `:document-not-json`，文案不变）。
- **C1 配置对象**——读取侧已起步（2026-11-07）：`settings` 的 descriptor、
  path op、redacted、secret、schema meta、config、hooks 读取全部改走
  `object-field`（`json-object-field` 的 settings 包装）；只留一处
  `(setf (getf entries key))` 的构造点。settings 棘轮 43 → 1 getf。
  下一步：resolved config 换成带 section 访问器的对象，文档 codec 留在
  `object.lisp`；`schemastery:schema-validate` 仍返回 plist/值。
- **C1 构造侧试点**（2026-11-07）：`settings-file` 的 provider 配置先落成
  `provider-config` 对象（`path` / `dsh-home` 槽 + `make-provider-config`），
  `resolve-file-document` 对象/plist 双读；provider 现在把对象存在
  `settings-file-provider-config` 槽里，而不是每次从 plist 重建。
  第二轮试点：`settings-options` 对象（base / base-present / applies / validate /
  redact-secrets），`settings-register` 与 `settings-describe` 对象/plist 双读。
  第三轮：`settings-hooks` 对象（set-source / on-change / validate），
  `settings-install-section` 对象/plist 双读。
  第四轮：`resolved-config` 对象与 `settings-scope-resolved` 访问器；`GET` 仍答
  wire 兼容的 plist，消费方可选 typed view。
  C2 消费者：`shell/bash-local` 的 executor 配置读成 `bash-local-config`
  对象，resolve/spawn 路径不再 getf；bash-local 100 checks 0/0。
  第二个：`core/agent-default-model` 的 section 读成 `selection-config` 对象；
  default-model 12 checks 0/0。
  领域对象：`interaction/permission-presets` 的 preset spec 读成 `preset-spec`
  对象（settings schema 仍是 wire plist）；presets 127 checks 0/0。
  第四个消费者：`subagent/subagent` 的 section 读成 `subagent-config` 对象；
  subagent 1087 checks 0/0。
  第五个：`core/agent-loop` 的 cap/timeout 读成 `agent-loop-settings` 对象，
  AGENT-LOOP-CONFIG 仍答 wire plist；agent-loop 2451 checks 0/0。
  第六个（读取侧）：`llm/llm-deepseek` 的 config 读取全部改走
  `json-object-field`（35 处 getf → 0），deepseek 622 checks 0/0。
  第七个（读取侧）：`web/web-search-deepseek` 的 options/config/response 读取
  全部改走 `json-object-field`（27 处 → 0），web-search 92 checks 0/0。
  第八个（boot 侧）：`boot/standard-driver` 的 `driver-config` 对象
  （workspace/home/mode/provider/model/api-key-env/base-url/persona-prefix），
  `host-rows` 与 `persona-prefix` 全走 accessor；`resolve-config` 出口仍是
  wire plist，boot 136 checks 0/0。
  第九个（boot 侧）：`boot/minimal` 的 `minimal-config` 对象
  （workspace/port/provider/model/api-key-env/base-url/system-prompt/
  context-window/protocol/disable-tools），tree 全走 accessor；出口仍是 wire
  plist，minimal-driver 66 checks 0/0。
  第十个（host 侧）：`boot/minimal-driver` 的 socket 端口与 REPL banner 读同一
  `minimal-config` accessor；minimal-driver 66 checks 0/0。（`boot/minimal-driver`
  已随 external-clients 批次删除，这两条保留为当时的验证记录。）
  第十一个（读取侧）：`boot/turn` 的 preset route 回退读 `json-object-field`
  （provider/model），turn 30 checks 0/0。
- **C1.5 `define-harness-error`**——已落地（2026-11-07）：`llm/llm/src/error.lisp`
  新增宏与 `harness-error-registrations` 注册表（defstruct，不用 plist，故
  `llm/` 棘轮不涨）。宏要求每个具体类给出 `:code`，或显式 `:abstract t` /
  `:no-outcome t`，否则在宏展开期报错；缺省 report 统一成
  message → code 的回退，家族不必再各写一份。试点迁移 `goal/goal` 的 9 个
  具体类 + 基类与 `jobs/tool-jobs` 的 2 个类，随后迁移 `web/tool-web`（2）、
  `todo/tool-todo`（2）、`deliverables/tool-present`（3）与
  `goal/tool-goal`（7）四族；`check-error-codes.py` 已能读
  `define-harness-error` 形式。goal 套件新增一条遍历 `goal-error` 子类的
  运行时断言（每个类都注册、code 为 SCREAMING_SNAKE），goal 233 checks 0/0；
  四族套件 236 / 61 / 43 / 184 checks 全绿；`subagent` 的私有
  `define-subagent-failure` 也改为薄封装，不再保留第二份 report 模板，
  subagent 1087 checks 0/0。收口后继续：`fs/tool-fs-search` 的两个裸 `error`
  族也迁到宏，`invalid-search-argument-error` 得 `INVALID_ARGS`、
  `invalid-config-value-error` 得 `TOOL_FS_SEARCH_CONFIG_ERROR`，369 checks 0/0。
  随后宏支持 `:dynamic-code`（code 在构造期给定、类覆盖一组 code），
  `search-error` / `rg-not-found-error` 与 core/tools 的三个预置 typed
  failure（`tool-not-found-error` / `tool-output-error` /
  `code-run-failed-error`）迁入注册表。
- **C1.6 `defconfig`**——已落地（2026-11-07）；2026-11-16 宏移到 `settings.config`，
  `settings` 重新导出，旧调用点不变。原始落地记录：`settings` 新增 `defconfig` 宏，
  从槽表生成配置类、`<name>-p` 谓词与 `make-<name>` 构造器；构造器对 object/plist
  都走 `json-object-field`，槽可用 `:key` 改名、`:default` 给缺省回退。迁移
  7 个手写视图：跨模块的 `bash-local-config`、`selection-config`、
  `agent-loop-settings`（`:agents` 缺省 `#()`）、`subagent-config`、
  `terminal-bash-config`（为此 terminal-bash 增加对 settings 的依赖），以及
  settings 内部的 `settings-hooks`、`provider-config`；套件 100 / 12 / 2451 /
  1087 / 265 / 984 checks 全绿。宏内部用 `%defconfig-option` 的双键遍历而不是
  `getf`，settings 的 plist 棘轮保持 1 getf / 16 plist。`validate-config` 仍由
  schemastery 在文档/校验边界执行，不在本宏里重复。schema 也可由同一槽表生成：
  `(:schema +config-schema+)` + 槽的 `:type` / `:schema-default` / `:min` /
  `:max` / `:step`、`:required t`（或直接 `:schema` 表达式），
  `:schema :none` 可把视图专用槽排除在 schema 之外，`:schema-documentation`
  可覆盖生成变量的 docstring；已试点 6 处：`bash-local`、`agent-loop`
  （`:schema` 表达 array-of-object）、`agent-default-model`（effort 用
  `:schema :none` 排除）、`terminal-bash`（const/array 用 `:schema` 表达式）、
  settings 内部的 `provider-config`、`subagent-config`。
  生成的 schema 与手写版一致：bash-local 120000/600000/64000/67108864/3000，
  agent-loop 10/#()/180，subagent 1/8，agent-default-model 仅 provider/model
  且均为 required。六套件 100 / 2451 / 12 / 265 / 1087 / 984 checks 0/0；
  settings 另加 `defconfig` 单元测试（view / :key 重映射 / 生成的 schema /
  required / :schema :none），settings 265 checks。
- **切片 3 余账**（2026-11-07）：typed message 落地后，goal 的
  `apply-goal-projection` 与 `apply-goal-event` 还在对事件 data 用 `getf` 读
  `:source`，`goal-source` 会拿到 message 对象而炸；改走
  `message-source` / `message-source-kind`，goal 195 checks 全绿（新增断言前）。
- **C3 跨仓输入**：`tools/export-capabilities.lisp` 从标准树导出全部 21 个工具的
  name/safety/approval/description/parameters 到 `docs/capabilities.sexp`；
  safety 由导出的显式表声明（`:read` / `:write` / `:execute` / `:network`），
  approval 统一为 `:deployment`（由 permission preset 决定）；
  `tools/check-capability-manifest.py` 校验计数、唯一性、成员与这两个字段，并已接入
  `check-lispification-stage.py`。eikonal 侧同形导出 14 条 agent-callable 命令
  （`documentation/capabilities.sexp`），`check-capability-parity.py` 对同名能力
  比较 safety/approval；当前两侧尚无同名能力，脚本显式报告 overlap 0。
  settings 265 checks 0/0。
  棘轮收紧（2026-11-07）：core/tools 171/134、web/tool-web 12/12、
  fs/tool-fs 141/81、core/session 155/40、llm 845/340、core/agent-loop 152/108
  全部按当前实际值锁定；之后只降不升。
- **C2 settings 消费者**——已完成（2026-11-07）：`boot` 侧 11 个消费者已改
  accessor；`plugin-manager` / `plugin-compatibility` 读的是插件市场配置，
  当时在 RETIRE 冻结里、没有 eikonal 消费者，因此不在本片内；两系统随后在
  2026-11-07 的删除批次中移除。
- **C3 outcome 投影**——已完成（2026-11-07）：新增 `core/tools/src/outcome.lisp` 的
  `tool-outcome`，按 `condition-outcome.md` §6 产出
  `(:status :ok/:failed/:cancelled :code :message :value :recoveries :undo-group)`；
  取消优先、失败取 error 的 `:code`（含 abort 的 `:info :code`）、未知失败兜底
  `UNKNOWN`；5 条测试覆盖 ok/failed/cancelled/abort 嵌套 code/裸 plist。
  `notify-result` 在 `tools/result` 之后以 `tools/outcome` 再派发一次，
  观察者可直接拿 outcome；`check-capability-parity` 的跨仓断言仍待接。

## 4. 文件所有权

| 文件 | 动作 |
|---|---|
| `settings/settings/src/object.lisp` | C1 的文档 codec（不改边界模型） |
| `settings/settings/src/index.lisp` | C1 的 resolved config 对象 |
| `settings/settings/src/schema.lisp` | C1/C3 的校验输出 |
| `schemastery/src/*` | 只读，除非 C3 需要 code 化的失败 |
| `tools/check-error-codes.py`（新） | C0 的审计 |
| `core/tools/src/result.lisp` | C3 的 outcome codec |

## 5. 判据

- `check-error-codes.py` 的报告里，生产 `harness.error` 子类无 code 数 = 0；
  slice-owned 目录的裸 `(error "` 只降不升。
- `settings/` 与 `schemastery/` 的 getf 只降不升；配置文档 JSON 逐字节不变。
- `condition-outcome.md` §6 的 outcome 形状有一条 golden test。
- 「内部无 schema 对象」的操作口径（2026-11-07）：配置消费者不读
  `settings-descriptor-schema`，也不把 schema 当配置值；schema 对象只允许留在
  `settings` / `schemastery` 的校验与文档边界（§6 已声明不改 schema 语言）。
  复核：`tools/check-config-boundary.py` 扫生产代码，`settings` / `schemastery`
  之外 0 命中（只有 `shell/bash-local/tests` 读 descriptor 的 ns）；C2 的消费者
  都持有 typed view，现由 `defconfig` 生成 6 个。
- restart 条目 ≥ 5，且与 `condition-outcome.md` §5 的表一致
  （`tools/check-restarts.py`，已进阶段守卫）；当前 2 个 `restart-case` /
  5 条 restart。

## 6. 不做什么

- 不把配置**文档**改成对象：JSON/plist 是它的 wire 形状，和 tool definition 一样。
- 不改 schemastery 的 schema 语言；它是 schema 的对象模型，不是配置对象。
- 不做 `handler-case` 大清理；只处理“用字符串代替 condition”的那部分。
- 不跨仓改 eikonal 的 outcome 词汇；以 `platform-contract.md` 为准。
