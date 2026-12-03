# 上游策略：冻结逐行移植，按 eikonal 模型重写更新

> 状态：decided（2026-11-07）。回答 `eikonal/documentation/refoundation-roadmap.md`
> §4.6 P2 的第一条：「冻结上游」还是「保留同步 + 差分测试」。
> 相关：[`upstream-drift-checklist.md`](upstream-drift-checklist.md)（冻结为历史）、
> [`upstream-upgrade-guides.md`](upstream-upgrade-guides.md)、
> [`lispification-status.md`](lispification-status.md)。

## 0. 决定

> 2026-12-01：§6 取代本文与「上游兼容」相关的条款；§0–§5 保留为历史。

**冻结逐行移植，不冻结上游更新。** 本仓的 Lisp 树是唯一真源；上游（`dsh`，
TypeScript）的变更不再逐文件对照或照抄，而是按 §5 提取语义、按 eikonal 的模型
重写。`dsh-0.2.2-alpha.2-351` 是最后一个被**逐行移植**的版本，不是最后一个
被参考的版本。

## 1. 为什么是现在

- 六片迁移与 RETIRE 清零之后，代码是「Lisp 写的 harness」，不再是「TS 的逐行移植」
  （[`lispification-status.md`](lispification-status.md) §1）。继续逐行比对，
  比的是两套已经分叉的模型。
- 同步的成本一直是**人工**的：`upstream-drift-checklist.md` 约 64KB，靠人逐条
  核对。上游每加一个事件类型或改一个 plist 键，这份清单就多一行；它已经不能
  在可接受的时间内被可靠执行。
- 上游兼容真正承重的地方只有 **wire**：工具结果的 JSON、会话 JSONL、provider
  请求/响应。这些由测试钉住（`run-tests.sh` 的 wire 套件、`core/session` 的
  encode/decode 往返），不需要靠 diff 清单维护。

## 2. 冻结逐行移植意味着什么

保留：

- **本仓自己的 wire 格式**：`*-from-wire` / `*-to-wire` 编解码器与回放往返仍然
  要稳，但服务的是本仓的 durable 格式与 DeepSeek provider API，**不是 dsh 的格式**
  （见 §6）。
- **`Differences from the original` 文件头**：每个文件头记录「与上游不同在哪」，
  这是移植期最有价值的资产，继续保留。
- **上游版本号**：`log.md` 与 `README` 里记的 `dsh-0.2.2-alpha.2-351` 是「分叉点」，
  不是「当前跟随版本」。

不再做：

- 不逐条核对上游的模块拆分、命名、内部 plist 形状；
- 不为「上游改了但我们没改」补 diff 测试；
- 不因为上游新增一个未使用的 experimental 模块而移植它。

需要时再做（手工、单次）：

- 上游若修了**安全或协议**问题，按需 cherry-pick 语义，并补一条 wire 测试；
- 上游若改了 wire 格式（工具结果/会话行/provider JSON），把它当作新协议版本处理，
  写迁移 codec（`session-format-*` 已有先例），不整体同步。

## 3. 怎么判断「该不该跟」

| 变化 | 跟不跟 | 做法 |
| --- | --- | --- |
| dsh 的 wire 格式（JSON 键、JSONL 行） | 不跟（2026-12-01 起） | 本仓格式只按自己的迁移走，见 §6 |
| 安全修复（路径穿越、注入、权限） | 跟 | 手工移植 + 针对性测试 |
| 内部重构、命名、模块拆分、plist → 对象 | 不跟 | 本仓已按 Lisp 习惯重写 |
| 新 provider / 新工具 | 按需 | 作为本仓的新能力写，不照抄上游 |

## 4. 复跑与证据

静态门禁已于 2026-12-01 撤销（见 [`lispification-status.md`](lispification-status.md) §11）。
「一致性」现在只由构建与测试保证，不再有跨仓 diff：

```sh
./check-warnings.sh   # 空缓存全伞构建，生产 WARNING 为 0
./run-tests.sh        # 全部 /tests system（脚本内含 asd-coverage 预检）
```

上游清单只作为历史记录保留：`upstream-drift-checklist.md` 与
`upstream-upgrade-guides.md` 不再更新。

## 5. 2026-11-08 修订：重写，而不是移植

> 状态：supersedes §0 的「冻结」措辞；§2/§3 的 wire 与安全条款不变。

以后收到上游更新，按这五步走，而不是打开 diff 逐文件抄：

1. **先提取行为语义**：用户/agent 可见的变化、wire 变化、安全修复。不先看它的
   模块拆分、命名和内部 plist 形状。
2. **按 eikonal 的模型落地**：session-event 对象、tool/stage 协议、cordis 插件、
   schemastery 配置。不为对齐上游新建系统、不引入第二套内部表示。
3. **本仓格式仍是硬契约**：改了工具结果 / 会话 JSONL / provider JSON，就走
   `session-format-*` 迁移 codec + 往返测试；但只保本仓自己的旧日志与 DeepSeek API，
   不保 dsh 的日志。
4. **测试写 eikonal 的行为**，不抄上游快照；上游测试只作参考。
5. **每个采纳项在 `log.md` 记一行** `adopted` / `reimplemented` / `rejected` + 理由；
   不再维护逐文件 drift 清单。

判据：

- 新文件不再写 `Port of …`，写
  `Adopted from <upstream> <version>, reimplemented for the eikonal model`。
- `Differences from the original` 头保留——它记录的是「为什么不一样」，比重写本身
  更有价值。
- **安全修复走快速通道**：先补回归测试，再按本仓模型修，不因「要重写」拖延。
- **纯内部重构不跟**：没有行为差异的改名、拆文件、plist → 对象，不重写也不记录。

代价与边界：

- 小改动可能比机械移植贵；上游 diff 的可复用性下降。所以只对**有行为差异**的
  更新做重写。
- 判断「有行为差异」以 wire 测试、eikonal 的 `check-chat-harness` 和端到端套件
  为准，不以「上游改了」为准。

## 6. 2026-12-01 修订：不再考虑与上游兼容

本仓不再把「与 dsh 的 wire 兼容」当作目标，以下四条同时生效：

- **不读旧 dsh 会话**：`session-format-*` 只服务本仓自己的历史格式；dsh 的
  `session.v3/v4` 能否解码不在验收范围内。
- **不做逐字节对比**：工具结果、事件行、provider 适配层只钉本仓的
  decode → encode 往返，不再拿 dsh 的输出做 golden fixture。
- **provider 以 DeepSeek API 为准**：请求/响应形状跟随真实 API，不跟随 dsh 的
  适配层；dsh 改了 provider 包装不影响本仓。
- **`Port of` / `Differences from the original` 只是来源记录**，不再是兼容承诺；
  新文件按 §5 写 `Adopted from …` 或不写。

上游代码仍可作为语义与缺陷修复的参考，但不做兼容性验证、不补跨仓 fixture。
