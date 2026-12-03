# plist 边界：内部对象，四个出口可以吐 plist

> 状态：2026-11-06 建立。对应 roadmap §4.1「四个 plist → 对象」与 §4.4 的切片出口，
> 把「内部跨模块 plist → 0」从口号变成可判定的规则。
> 2026-12-01：`check-plist-boundary.py` 与预算表已随静态门禁撤销。R1–R5 仍是
> 评审准则，但不再有脚本统计与阻断。

## 0. 一句话

模块之间传**对象**；`plist` 与 JSON 只允许在四个具名出口出现，其余位置由评审挡住。
原棘轮预算与注册表一致性检查已于 2026-12-01 撤销（§11），R1–R5 仍是评审准则。

## 1. 现状

- 全仓生产代码 `getf` **8168** 处、plist 字面量 **3066** 处（2026-11-06，978 个文件 / 18.2 万行）。
- 工具边界其实已经有对象：`core/tools/src/result.lisp` 的 `tool-result` 结构带 presence 标志，
  并且**保留 source plist 以便逐字节回放**。这是切片 1 的起点，不是障碍。
- 问题在于这个对象只覆盖工具结果一层，其余（事件、消息、配置、插件描述）仍然全程 plist。

## 2. 规则

| # | 规则 | 反例 |
|---|---|---|
| R1 | 跨模块**传对象**，不传 plist | 函数返回 `(list :status :ok …)` 让调用方 `getf` |
| R2 | plist 只出现在四个出口，且出口函数必须具名、有测试 | 工具执行器里就地拼 `:error` plist |
| R3 | 对象 ↔ plist 的转换只允许在出口的 codec 里做，**双向都要有** | 只写 encode、decode 靠 `getf` 猜 |
| R4 | 内部对象不带 `source` 之外的 wire 概念（不改 key 顺序、不保留未知键） | 把上游 JSON 的键名塞进对象的槽名 |
| R5 | 新代码要 plist 时，先问「这是第几个出口」；不是出口就不要 plist | 为了省一个 `defclass` 用 plist 当记录 |

R4 的例外只有 `tool-result` 的 `source` 槽：它存在的理由是上游快照要逐字节一致，
切片 2 之后由 `encode-event` 统一承担这个职责，`source` 就该退场。

## 3. 四个出口

| 出口 | 入口函数 | 形状 | 什么时候允许 |
|---|---|---|---|
| **工具结果** | `tool-runtime-execute` → `tool-result-to-plist` / `tool-result-from-plist` | 上游 wire plist（`content`/`is-error`/`error`/`meta`） | 每次工具调用返回；**这是唯一允许工具 plist 穿过的地方** |
| **会话日志** | `session-persistence-jsonl` 的读 / 写 | 事件 JSON 行 | 落盘与回放；切片 2 后由 `encode-event`/`decode-event` 承担 |
| **LLM wire** | `llm-deepseek` 的 messages / chat adapter | provider JSON | 请求与流式响应；provider 之间不共享 plist 形状 |
| **配置** | `settings` / `boot` 的读入与 `--dump-config` | JSON / plist | host 与 UI 边界；仓内一律配置对象 |

四个出口都在 PORTED 桶里，KEEP 桶只在被它们调用时间接接触 plist（例如 `fs.fs-local` 收一个
路径字符串，不收 plist）。

## 4. 检查

### 4.1 静态棘轮（已撤销，2026-12-01）

预算表与脚本已删除，理由见
[`lispification-status.md`](lispification-status.md) §11。原脚本对六个切片的十个路径
前缀统计 `getf` / plist 字面量 / `json-object-field`，预算只降不升；这套机制在
「停止 Lisp 化」之后与正常功能增长对立，故撤掉。

计数前先剥掉注释与字符串：写进注释里的 `(getf …)` 不是可迁移的代码，旧口径把它算进去
只会让「在注释里躲计数」变成一种减少预算的假象。`json-object-field` 是同一查找的换名
（wire 对象读取），2026-11-07 P1 起作为第三项计入，所以把 `getf` 改成它不会再让预算
凭空下降。**导出签名检查（2026-11-07 落地，2026-12-01 撤销）**：原脚本检查导出的
`defun`/`defmacro` 的 lambda list 不收裸 `plist`，wire 解码器走 allowlist。脚本与
allowlist 已随静态门禁删除；规则保留为评审准则。

为什么只管这十个前缀：KEEP 桶有合法的 plist 用途（JSON 对象读取、协议栈），对它们做棘轮
只会逼出「把 getf 藏进宏」这种更糟的写法。

### 4.2 运行时一致性（切片 1 起）

静态计数只能证明「plist 变少了」，不能证明「换成了对的类型」。切片 1 的出口加一个 FiveAM
套件，跑在工具注册表上：

1. 每个注册工具都要有 `:result-class`，且该类是 `tool-result` 的子类或实例；
2. `encode-tool-result` 对每个 `:result-class` 都有方法（`compute-applicable-methods` 断言非空）；
3. 反向 `decode-tool-result` 对已知 wire 形状能往返（property test，用 `cl-quickcheck` 的既有依赖）；
4. 任何工具返回值经出口后，`getf` 不再出现在调用方的源码里（这条只能靠 4.1 的计数看趋势）。

切片 2、3、6 各加一条同形状的断言（`encode-event`/`decode-event`、`encode-message`/`decode-message`、
`validate-config`）。

### 4.3 接线（历史）

原接线规则（提交信息附预算表、`--changed` 只跑受影响前缀、预算与代码同提交）
随脚本一并撤销；保留为迁移期的记录。

## 5. 判据（已撤销）

预算与切片出口的数值判据（`getf` 只降不升、`core/tools` ≤ 129、
`core/agent-loop` + `core/agent` ≤ 115 等）随脚本一并于 2026-12-01 撤销；保留下来的
规则是 §2 的 R1–R5。本文的数值只作迁移期记录。

## 6. 不做什么

- **不写 Lisp 解析器**：正则计数够用，解析器会变成第二个项目，而且第一个 bug 就在它自己身上。
- **不追求 `getf` 归零**：JSON 对象读取、HTTP 头、schema 投影都需要它。
- **不用宏把 `getf` 藏起来**：棘轮统计的是文本，藏起来只会让预算失真；要减就真减。
- **不在切片外改边界**：KEEP 桶的 codec 只在对应切片开工时才加。
