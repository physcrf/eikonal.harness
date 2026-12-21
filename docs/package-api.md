# 包 API：生产只用导出符号，测试可白盒

> 状态：current（2026-11-07 建立，2026-12-03 复核；2026-12-21 重数生产内部引用）。
> `check-package-internals.py` 及其 allow/budget 已随静态门禁撤销；R1–R4 保留为
> 评审准则。规模以 [`facts.sexp`](facts.sexp) 为准（61 个源系统 / 119 个测试系统、
> 163 个生产包、6,670 个导出）；这些数字由 `tools/report.lisp` 生成，本文不手写。

## 0. 结论

**生产代码的包边界是基本干净的**：163 个生产包里，跨包直接引用内部符号（`pkg::sym`）
有 **3 处**，都是符号传递或薄转发：

- `native/tools/src/dispatch-pool.lisp` 把 `native.agent::*initiator-scope*` 作为
  动态变量名字放进 carrier 列表，不是读取它的值；
- `native/tool-bundle/src/tool-skill-index.lisp` 把
  `native.skill::+skill-resource-base-kinds+` 作为符号传给 closed-set 分派；
- `api/values/src/values.lisp` 的 `tool-set-definitions` 薄转发
  `native.tools::resolved-tool-set-definitions`。

真正用内部名字的是**测试**。测试是白盒的，不构成对外契约；用评审控制范围，
不再维护只降不升的预算。

## 1. 怎么量的

```sh
grep -rn 'eikonal\.harness\.[a-z.-]*::' --include='*.lisp' native boot util session core test-support api
```

`PKG::SYM` 只统计自家包（`eikonal.*`）之间的引用；`sb-posix::`、`chunga::` 这类
第三方内部符号不算。生产范围是 `tests/` 之外的 `.lisp`；注释与字符串不算；
测试目录里的 `PKG::SYM` 是白盒，单独看待。`eval/` 的 2 处（`scenario.lisp`、
`turn-bench.lisp` 写 `test-support.scenario::*bwrap-ok-p*`）属评测/测试白盒，
不计入生产；`tools/` 是维护脚本，也不在 ASDF 生产系统范围内。

## 2. 规则

- **R1 生产只用导出符号**：跨包引用写 `pkg:sym`；写 `pkg::sym` 前先问“它该不该
  导出”，该导出就加 `:export`。
- **R2 例外要登记**：确有理由（属性键、动态变量符号、与第三方结构绑定）时在评审
  记录里写明；当前例外是 §0 的三处。
- **R3 测试可以白盒**：测试直接驱动内部函数是允许的，范围靠评审，不再计预算。
- **R4 导出即承诺**：导出签名不收裸 plist。

## 3. 为什么不做 `-internal` 包拆分

生产侧只有 3 处且都是符号传递/薄转发，拆分不会让真实调用点变安全；把 163 个包、6,670 个导出
与全部 `:import-from` 重排成本远大于收益；真要限制测试，评审比包拆分更便宜。将来若
出现**下游**（不是测试）依赖内部符号，再按 R1 导出对应符号。

## 4. 当前数字（2026-12-15 生成，`tools/report.lisp`；2026-12-21 复核）

| 项 | 数量 |
| --- | --- |
| 生产包（`defpackage`） | 163 |
| 导出符号（按 `defpackage` 的 `:export` 统计） | 6,670 |
| 生产跨包内部引用 | **3**（已登记：动态变量 carrier、closed-set 关键字表符号、api 薄转发） |
| 测试跨包内部引用 | 白盒，允许；不再设预算 |
