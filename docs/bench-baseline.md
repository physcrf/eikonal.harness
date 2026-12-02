# Benchmark 基线（P0）

> 由 `tools/bench.lisp` 生成，不要手改数字。重跑：
> `HOME=$PWD/.scratch-home sbcl --non-interactive --load tools/bench.lisp`
> （冷启动前先装 Quicklisp；产物位置见 `tools/ci-setup.lisp`。）
>
> 基线日期 2026-12-01，SBCL 2.6.0.debian，Linux 7.0.0-44-generic x86_64，
> AMD Ryzen Threadripper 3990X。数字是**单线程、无 I/O、预编译 fasl** 的
> 每调用耗时；不是端到端延迟。

## 1. 三条用例

| 用例 | 覆盖什么 | 为什么选它 |
|---|---|---|
| `tool-dispatch` | registry 查找 → scheduler → 原生 executor → result plumbing | 每次工具调用都走，迁移改动的公共路径 |
| `event-codec` | `encode-event` / `decode-event` 往返（user message） | 四个 wire 出口之一，对象化与框架替换都会碰 |
| `tool-result-codec` | `tool-result-to-plist` / `tool-result-from-plist` 往返 | D1 的对象化边界，值语义的回归会先在这里显形 |

还没进基线：**turn step**（需要 fake provider 与 agent 树）和 **JSONL append**
（需要 session store）。两者随 P2 的回放夹具一起加；在那之前，本表只代表
“单次调用”成本，不代表一回合的成本。

## 2. 方法

- 每个用例先跑一次预热，再按 0.5 秒目标自动扩大迭代数（1 ms 时钟在
  亚微秒调用上测不出，探针会倍增到可测为止）。
- 每个用例独立运行，不复用上一个用例的堆状态。
- 只报 `per-call-us`；`total-ms` 与 `iterations` 一起给出，便于判断时钟分辨率。
- 数字可复现到 ±2% 以内（同一台机器、同一 fasl 缓存）。

## 3. 2026-12-01 实测

两次连跑：

```text
HEADER sbcl=2.6.0.debian date=2026-12-01T21:47:37 clock-cases=3
BENCH tool-dispatch iterations=12820 total-ms=333.02 per-call-us=25.977
BENCH event-codec iterations=1666667 total-ms=555.03 per-call-us=0.333
BENCH tool-result-codec iterations=500000 total-ms=100.01 per-call-us=0.200
---
HEADER sbcl=2.6.0.debian date=2026-12-01T21:47:44 clock-cases=3
BENCH tool-dispatch iterations=12820 total-ms=337.02 per-call-us=26.289
BENCH event-codec iterations=1666667 total-ms=556.03 per-call-us=0.334
BENCH tool-result-codec iterations=2500000 total-ms=506.03 per-call-us=0.202
```

| 用例 | 每调用（µs） | 判读 |
|---|---:|---|
| tool-dispatch | ~26.1 | 这里包含协议 waterfall、参数快照与结果物化；迁移后单项变化超过 ±20% 必须解释 |
| event-codec | ~0.33 | 纯数据往返；对象化不应让它变慢，变慢说明多了拷贝 |
| tool-result-codec | ~0.20 | 同上；`source` 快速路径应保持零拷贝 |

## 4. 怎么用

- **P1/P2 的每个切片**跑一遍，把新数字贴进切片 PR 描述；没有回归就不改本文件。
- **框架替换（P3）**结束后整体重跑；tool-dispatch 是主指标。
- **P5** 起，本表变成门禁输入：同一用例相对基线回退超过 20% 失败，需要写明原因。
- 换机器时不要直接比较：先在同一台机器上重跑基线，再比较改动前后。

## 5. 局限

- 微基准测的是“一次调用”，不覆盖调度、线程、文件和 PTY；那些留给回放与端到端套件。
- 没有统计学意义上的方差分析；两次连跑的差值就是噪声上界。
- 数字依赖 fasl 缓存与 SBCL 版本，`HEADER` 行就是为此记录的。

## 6. P5 类型/性能切片（2026-12-03）

P5 起四条路径进入可失败的门禁。脚本是
[`tools/bench-native.lisp`](../tools/bench-native.lisp)，方法、类型约定与剩余
清单见 [`type-conventions.md`](type-conventions.md)。

```sh
HOME=$PWD/.scratch-home sbcl --non-interactive --load tools/bench-native.lisp
```

方法：每用例预热一次 → 倍增探针到 ≥10 ms → 全 GC → 按 0.5 s 定迭代数计时，
**三个独立 run 取 median**；`RESULT` 行同时给 median/min/max 与预算。
“Before” 是 `git archive HEAD` 的干净树，“after” 是 P5 工作树；同机、同 SBCL、
同 fasl 策略。两次连跑的差值是噪声；下表是三次 run median 的 median。

| 用例 | Before (µs/op) | After (µs/op) | 变化 | 预算 |
|---|---:|---:|---:|---:|
| `event-dispatch-1` | 0.1669 | 0.1631 | −2.3% | 0.22 |
| `event-dispatch-10` | 0.2306 | 0.2205 | −4.4% | 0.28 |
| `event-dispatch-100` | 0.8570 | 0.6573 | **−23.3%** | 0.84 |
| `session-append+seq` | 2.4216 | 1.6252 | **−32.9%** | 2.35 |
| `tool-lookup`（未改动的对照） | 8.8330 | 8.8069 | −0.3%（噪声） | 11.2 |
| `jsonl-encode`（未改动的对照） | 3.5365 | 3.5705 | +1.0%（噪声） | 4.5 |

`tool-lookup` 与 `jsonl-encode` 是**对照组**：P5 只碰 host dispatch 和 session
append/seq，它们不应移动；≤1% 就是本方法的噪声带。

预算相对值可覆盖：

```sh
BENCH_BUDGET_SCALE=2.0 sbcl --non-interactive --load tools/bench-native.lisp
BENCH_BUDGETS="session-append+seq=3.0;tool-lookup=20" \
  sbcl --non-interactive --load tools/bench-native.lisp
```

两个被优化的用例预算低于 before median：在干净 `HEAD` 上重跑会得到
`BENCH-FAILED over-budget=event-dispatch-100,session-append+seq`，即门禁阻止
这次改动被无声回退。`session-next-seq` 不单列：它是 7 ns 的投影，单独的
type check 比工作本身还贵，而 seq 赋值已经在 `session-append+seq` 内。

## 7. P6 image 基线（2026-12-03）

I6 的部署基线：同一个配置、同一棵树（76 行、`0 inactive`），源码启动与保存
image 启动的墙钟对比。image 构建见
[`image-deployment.md`](image-deployment.md)，复跑：

```sh
tools/build-image.sh --prod
tools/smoke-image.sh --no-build   # 输出 SMOKE-IMAGE-OK start_ms=...
```

方法：源码路径 = `sbcl --non-interactive --load tools/bootstrap.lisp` +
`asdf:load-system` + `main`（warm fasl，3 次）；image 路径 =
`./build/eikonal-harness --config ...`（10 次，含进程启动与挂树）。strace 另跑
一次，启动路径无 `.asd`/`.fasl` 访问。

| 路径 | 墙钟 | min / max | 备注 |
|---|---:|---:|---|
| 源码启动（warm fasl） | 6.73 s | 6743 / 6732 ms | 不含空缓存时的编译 |
| 源码启动（空 fasl 缓存） | 39.5 s | — | 含依赖图编译；构建成本，不是启动成本 |
| prod image 启动 | **229 ms** | 226 / 233 ms | ≈29× 快于源码路径 |

image 体积 84,455,856 bytes（81M，未压缩 core）；dev 84,521,408 bytes。构建
时间（warm fasl）约 8.7 s。更换 SBCL/机器后先在同一台机上重跑，再比较。
