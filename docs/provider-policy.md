# LLM provider 策略（HA1.3）

> 状态：决策记录（2026-12-29）。**harness 的 shipped route 是 DeepSeek-only**；
> 多 provider 适配器、路由与降级不在当前范围。provider seam 仍是泛型的，但标准树
> 只挂载 `llm-deepseek`。

## 0. 一句话

标准树只注册 DeepSeek adapter，默认路由是 `deepseek-official` / `deepseek-flash`；
上游的 `llm-pi-ai` row 被明确省略。要改变这个决定，必须按 §4 重新评审，而不是在
部署里悄悄加一个 adapter row。

## 1. 决定

- 作者 2026-12-29 确认：模型/provider 策略为 **DeepSeek-only**。
- 默认 `:provider "deepseek-official"`、`:model "deepseek-flash"`，定义在标准
  driver 的 deployment 配置中。
- 不新增 OpenAI-compatible 或本地 adapter，不做跨 provider 路由/降级，也不按
  provider 探测自动切换模型。
- 这是对 **shipped tree** 的决定。`native/llm` 的 adapter 协议与注册表仍是泛型的；
  外部部署可以自行挂载 adapter，但那不是标准树的承诺，也不继承这里的测试与 A/B
  结论。

## 2. 落点

- `native/llm`：adapter 协议、注册表、模型解析、重试/超时与 wire codec。
- `native/llm-deepseek`：唯一 shipped adapter；Chat Completions 与 Messages 两条
  线路、模型信息、重试策略、图片与 wire fixture 都在这套系统内。
- `boot/standard-driver`：host face 挂载 `llm-deepseek`；`llm-pi-ai` 在
  `+omitted-host-rows+` 中，理由写明“llm-deepseek is the shipped route”。
- 回归：`boot/standard-driver/tests/tree.lisp` 的
  `the-shipped-llm-route-is-deepseek-only` 断言 host face 只挂载 `llm-deepseek`
  且 `llm-pi-ai` 被省略。

## 3. 证据

- 2026-12-30 A/B：[`eval/ab/report-2026-12-30.md`](../eval/ab/report-2026-12-30.md)
  在 `deepseek-official` / `deepseek-flash` 上跑 67 条任务、每任务 3 次，双方均
  201/201（pass@3 100%）；2026-12-29 的 62 条单次（双方 62/62）是上一份证据。
- 真实模型 smoke 的运行方式与历史记录见
  [`eval/README.md`](../eval/README.md) §0.3；本切片没有改变默认 provider/model，
  因此没有重跑它，也没有重跑 A/B。
- 本切片没有新增 multi-provider fixture：决定是 DeepSeek-only，跨 provider 一致性
  不是当前交付物；shipped-route 断言只固定“标准树只挂一个 adapter”这一件事。

## 4. 若以后改变决定

至少同时完成：

1. 新增一个 adapter（OpenAI-compatible 或本地），以及它自己的模型信息、重试、
   图片/工具 schema 与 wire fixture；
2. 一个 provider 一致性 fixture，证明同一请求在两条 provider 线上的边界行为一致；
3. 明确路由与降级策略（何时选哪个 provider、失败是否切换、如何记录到会话）；
4. 真实模型 smoke，并重跑 HA1.0/HA1.1 的 A/B（默认模型变化会影响基线）。

在此之前，标准树不增加第二个 provider row，也不把 provider 选择暴露成未承诺的
产品参数。
