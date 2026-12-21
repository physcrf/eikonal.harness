# Benchmark 基线

> §3 的三条数字由 `tools/bench.lisp` 的输出誊入，不要手改；§6–§7 来自
> `bench-native` 与 image 探针。重跑：
> `HOME=$PWD/.scratch-home sbcl --non-interactive --load tools/bench.lisp`
> （冷启动前先装 Quicklisp；产物位置见 `tools/ci-setup.lisp`。）
>
> 基线日期 2026-12-01，SBCL 2.6.0.debian，Linux 7.0.0-44-generic x86_64，
> AMD Ryzen Threadripper 3990X。数字是**单线程、无 I/O、预编译 fasl** 的每调用
> 耗时，不是端到端延迟。

## 1. 三条用例

| 用例 | 覆盖什么 |
|---|---|
| `tool-dispatch` | registry 查找 → scheduler → 原生 executor → result plumbing |
| `event-codec` | `encode-event` / `decode-event` 往返（user message） |
| `tool-result-codec` | `tool-result-to-plist` / `tool-result-from-plist` 往返 |

P0 当时未进基线的是 **turn step**（需 fake provider）与 **JSONL append**（需
session store）；P5 的 `bench-native` 后来覆盖 JSONL encode、session append/seq
等热路径，turn step 仍由端到端套件覆盖。§1 只代表单次调用成本。

## 2. 方法

每用例先预热一次，再按 0.5 秒目标自动扩大迭代数（1 ms 时钟在亚微秒调用上测不出
时倍增到可测）。每用例独立运行，不复用上一个用例的堆状态。只报 `per-call-us`；
`total-ms` 与 `iterations` 一起给出，便于判断时钟分辨率。同机同 fasl 缓存可复现到
±2% 以内。

## 3. 2026-12-01 实测

| 用例 | 每调用（µs） | 判读 |
|---|---:|---|
| tool-dispatch | ~26.1 | 含协议 waterfall、参数快照与结果物化；迁移后变化超 ±20% 必须解释 |
| event-codec | ~0.33 | 纯数据往返；变慢说明多了拷贝 |
| tool-result-codec | ~0.20 | 同上；`source` 快速路径应保持零拷贝 |

## 4. 怎么用

切片 PR 贴新数字；没有回归就不改本文件。P5 起预算输入是 `tools/bench-native.lisp`
的相应用例（相对基线回退超过预算即报失败；是证据，不是合并门禁）；本文件三条行为
基线仍是人工对照，不阻断构建。换机器先在同一台机重跑基线，再比较改动前后。

## 5. 局限

- 微基准测“一次调用”，不覆盖调度、线程、文件和 PTY；那些留给回放与端到端套件。
- 没有统计学意义上的方差分析；两次连跑的差值就是噪声上界。
- 数字依赖 fasl 缓存与 SBCL 版本，`HEADER` 行就是为此记录的。

## 6. P5 类型/性能切片（2026-12-03）

`tools/bench-native.lisp` 的热路径（P5 时 9 条；2026-12-09 加入 `event-decode` 后
共 10 条）进入可失败预算探针，是 `tools/ci-test.sh` 在 wire fixtures 之后的步骤，
失败即 `CI-TESTS-FAILED benchmarks`。方法、类型约定与清单见
[`type-conventions.md`](type-conventions.md)。每用例预热一次 → 倍增探针到
≥10 ms → 全 GC → 按 0.5 s 定迭代数计时，**三个独立 run 取 median**；`RESULT` 行
同时给 median/min/max 与预算。

| 用例 | Before (µs/op) | After (µs/op) | 变化 | 预算 |
|---|---:|---:|---:|---:|
| `event-dispatch-100` | 0.8570 | 0.6573 | **−23.3%** | 0.84 |
| `session-append+seq` | 2.4216 | 1.6252 | **−32.9%** | 2.35 |
| `tool-lookup` | 8.8749 | 2.0642 | **−76.7%** | 2.9 |
| `tool-runtime-get` | 13.4417 | 6.0509 | **−55.0%** | 8.5 |
| `jsonl-encode`（对照） | 3.6142 | 3.5885 | −0.7%（噪声） | 4.5 |
| `tool-call-conversion` | 0.5876 | 0.5938 | +1.1%（噪声） | 3.0 |
| `message-conversion` | 0.0873 | 0.0919 | +5.3%（boundary check） | 2.0 |

其余 event-dispatch-1/10 与对照在噪声带内。`tool-lookup` 与 `tool-runtime-get`
预算低于 before median，干净 `HEAD` 上重跑会 `BENCH-FAILED
over-budget=tool-lookup,tool-runtime-get`。`message-conversion` 的 +4.6 ns 是
`DECODE-MESSAGE` 的边界 `check-type`，不是回归。P5 后 `bench.lisp` 3 条 +
`bench-native` 10 条（含 `event-decode`）共 13 条，audit I7 计数。

预算相对值可覆盖：

```sh
BENCH_BUDGET_SCALE=2.0 sbcl --non-interactive --load tools/bench-native.lisp
BENCH_BUDGETS="session-append+seq=3.0;tool-lookup=20" \
  sbcl --non-interactive --load tools/bench-native.lisp
```

## 7. P6 image 基线（2026-12-03）

同一配置、同一棵树（76 行、`0 inactive`），源码启动与 image 启动的墙钟对比。
构建见 [`image-deployment.md`](image-deployment.md)，复跑：

```sh
tools/build-image.sh --prod
tools/smoke-image.sh --no-build   # 输出 SMOKE-IMAGE-OK start_ms=...
```

| 路径 | 墙钟 | min / max | 备注 |
|---|---:|---:|---|
| 源码启动（warm fasl） | 6.73 s | 6743 / 6732 ms | 不含空缓存时的编译 |
| 源码启动（空 fasl 缓存） | 39.5 s | — | 含依赖图编译；构建成本，不是启动成本 |
| prod image 启动 | **232 ms** | 226 / 239 ms | ≈29× 快于源码路径（10 次） |

image 体积 84,488,632 bytes（80.6 MiB，未压缩 core）；dev 84,455,856 bytes
（80.6 MiB）。构建时间（warm fasl）约 7.2 s。启动路径无 `.asd`/`.fasl` 访问。
更换 SBCL/机器后先在同一台机上重跑，再比较。
