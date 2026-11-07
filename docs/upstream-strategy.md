# 上游策略：冻结同步，Lisp 树成为唯一真源

> 状态：decided（2026-11-07）。回答 `eikonal/documentation/refoundation-roadmap.md`
> §4.6 P2 的第一条：「冻结上游」还是「保留同步 + 差分测试」。
> 相关：[`upstream-drift-checklist.md`](upstream-drift-checklist.md)（冻结为历史）、
> [`upstream-upgrade-guides.md`](upstream-upgrade-guides.md)、
> [`lispification-status.md`](lispification-status.md)。

## 0. 决定

**冻结上游。** 本仓的 Lisp 树是唯一真源；不再逐版跟随 `dsh`（TypeScript）的
行为与文件结构。`dsh-0.2.2-alpha.2-351` 是最后一个被跟踪的上游版本。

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

## 2. 冻结意味着什么

保留：

- **wire 兼容**：上游格式的读写、`*-from-wire` / `*-to-wire` 编解码器、回放逐字节
  一致。这是与外部世界（旧会话文件、provider、宿主）的契约，不随上游代码变。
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
| wire 格式（JSON 键、JSONL 行、provider 响应） | 跟 | 新格式版本 + 迁移 codec + 往返测试 |
| 安全修复（路径穿越、注入、权限） | 跟 | 手工移植 + 针对性测试 |
| 内部重构、命名、模块拆分、plist → 对象 | 不跟 | 本仓已按 Lisp 习惯重写 |
| 新 provider / 新工具 | 按需 | 作为本仓的新能力写，不照抄上游 |

## 4. 复跑与证据

冻结之后，「一致性」由本仓自己的门禁保证，不再有跨仓 diff：

```sh
python3 tools/check-lispification-stage.py   # 11 个静态守卫
./check-warnings.sh                          # 空缓存全伞构建
./run-tests.sh                               # 全部 /tests system
```

上游清单只作为历史记录保留：`upstream-drift-checklist.md` 与
`upstream-upgrade-guides.md` 不再更新。
