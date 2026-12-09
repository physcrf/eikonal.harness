# 包 API：生产只用导出符号，测试可白盒

> 状态：current（2026-11-07 建立，2026-12-03 复核）。回答
> `eikonal/documentation/archive/2026-11-refoundation-roadmap.md` §4.6 P2 的第二条：生产代码的
> 包边界是否干净、测试直接驱动内部名字算不算债。
>
> 2026-12-01 起 `check-package-internals.py` 及其 allow/budget 随静态门禁撤销；
> 本文的 R1–R4 保留为评审准则。当前规模以 [`facts.sexp`](facts.sexp) 为准
> （60 个源系统 / 118 个测试系统、161 个生产包、6,612 个导出）；这些数字由
> `tools/report.lisp` 生成，本文不再手写系统计数。

## 0. 结论

**生产代码的包边界是干净的**：161 个生产包里，跨包（自家代码之间）直接引用内部符号
（`pkg::sym`）只有 **1 处**，而且是有意的符号传递
（`native/tools/src/dispatch-pool.lisp` 把 `native.agent::*initiator-scope*` 作为
动态变量名字放进 carrier 列表，不是读取它的值）。

真正用内部名字的是**测试**。测试是白盒的，不构成对外契约；用评审控制范围，
不再维护只降不升的预算。

## 1. 怎么量的

```sh
grep -rn 'eikonal\.harness\.[a-z.-]*::' --include='*.lisp' native boot util session core test-support
```

`PKG::SYM` 只统计**自家包**之间（`eikonal.*`）的引用；`sb-posix::`、
`chunga::` 这类第三方内部符号不算——它们没有可导出的替代。口径：

- 生产范围是 `tests/` 之外的 `.lisp`；
- 注释与字符串里的示例不算（`util/test-support` 的文件头说明里出现过一次
  `util.test-support::run`，是注释，不是引用）；
- 测试目录里的 `PKG::SYM` 是白盒，单独看待。

## 2. 规则

- **R1 生产只用导出符号**：跨包引用写 `pkg:sym`；写 `pkg::sym` 前先问「它该不该
  导出」，该导出就加 `:export`。
- **R2 例外要登记**：确有理由（属性键、动态变量符号、与第三方结构绑定）时在评审
  记录里写明，不要顺手复制到新文件。当前唯一例外是 §0 的 carrier 符号。
- **R3 测试可以白盒**：测试直接驱动内部函数是允许的；白盒范围靠评审，不再计预算。
- **R4 导出即承诺**：导出签名不收裸 plist（原 `check-exported-signatures.py`
  的规则；脚本已随静态门禁撤销）。

## 3. 为什么不做 `-internal` 包拆分

roadmap 原来的设想是「至少把 `-internal` 包 / 导出分层」。测量之后这个前提不成立：

- 生产侧只有 1 处，且是符号传递；拆分不会让任何真实调用点变安全；
- 把 161 个包、6,612 个导出与全部 `:import-from` 重排，成本远大于收益；
- 真要限制测试，评审比包拆分更便宜，也更诚实。

如果将来出现**下游**（不是测试）依赖内部符号，再按 R1 导出对应符号；不要为
假设中的下游先拆包。

## 4. 当前数字（2026-12-08，`tools/report.lisp`）

| 项 | 数量 |
| --- | --- |
| 生产包（`defpackage`） | 161 |
| 导出符号（按 `defpackage` 的 `:export` 统计） | 6,612 |
| 生产跨包内部引用 | **1**（已登记：动态变量 carrier 符号） |
| 测试跨包内部引用 | 白盒，允许；不再设预算 |
