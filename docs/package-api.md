# 包 API：生产已经收口，测试走棘轮

> 状态：measured（2026-11-07）。回答 `eikonal/documentation/refoundation-roadmap.md`
> §4.6 P2 的第二条（「168 个包导出 6,025 个符号，测试直接驱动内部名字」）。
> 配套：[`../tools/check-package-internals.py`](../tools/check-package-internals.py)、
> [`../tools/package-internals.allow`](../tools/package-internals.allow)、
> [`../tools/package-internals.budget`](../tools/package-internals.budget)。

## 0. 结论

**生产代码的包边界已经是干净的**：168 个包里，跨包（自家代码之间）直接引用
内部符号（`pkg::sym`）只有 **1 处**，而且是有意的属性键
（`cordis-loader/config::eikonal.harness.home-path`，`context-provide` 与测试共用
同一个键符号）。

真正用内部名字的是**测试**：126 处。它们是白盒的，不构成对外契约；用棘轮
（只降不升）挡住增长，而不是花 8–12 个窗口把 168 个包重排成 `-internal` 分层。

## 1. 怎么量的

```sh
python3 tools/check-package-internals.py --report      # 生产违规逐条
python3 tools/check-package-internals.py --production  # 门禁：生产必须为 0（除 allowlist）
python3 tools/check-package-internals.py --tests       # 门禁：测试计数 ≤ 预算
```

脚本按文件里的 `(in-package ...)` 跟踪当前包，抓 `PKG::SYM`，只统计**自家包**
之间（`eikonal.*`、`cordis`、`schemastery`、`cordis-loader/*`）的引用；
`sb-posix::`、`chunga::` 这类第三方内部符号不算——它们没有可导出的替代。

## 2. 规则

- **R1 生产只用导出符号**：跨包引用写 `pkg:sym`；写 `pkg::sym` 前先问「它该不该
  导出」，该导出就加 `:export`。
- **R2 例外要登记**：确有理由（属性键、与第三方结构绑定）时进
  `package-internals.allow`，写清理由；条目 stale 也判失败。
- **R3 测试可以白盒**：测试直接驱动内部函数是允许的，但总数进
  `package-internals.budget`，只降不升。
- **R4 导出即承诺**：`check-exported-signatures.py` 同时要求导出签名不收裸
  plist；两者一起构成「什么算公共面」。

## 3. 为什么不做 `-internal` 包拆分

roadmap 原来的设想是「至少把 `-internal` 包 / 导出分层」。measure 之后这个
前提不成立：

- 生产侧已经是 1 处（且是键符号），拆分不会让任何真实调用点变安全；
- 拆 168 个包、改 6,025 个导出与全部 `:import-from`，成本是 8–12 个窗口，
  收益只是「测试不能顺手用内部名」——而测试本来就该能白盒；
- 真要限制测试，棘轮预算比包拆分更便宜，也更诚实。

如果将来出现**下游**（不是测试）依赖内部符号，再按 R1 导出对应符号；不要为
假设中的下游先拆包。

## 4. 当前数字

| 项 | 数量 |
| --- | --- |
| 导出符号（168 包） | 6,025 |
| 生产跨包内部引用 | **1**（已登记：属性键） |
| 测试跨包内部引用 | **126**（预算 126，只降不升） |
