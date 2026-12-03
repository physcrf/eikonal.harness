# 切片 1（tools）：typed tool / typed args / `define-tool` 宏

> 2026-12-01：本文所述静态门禁 / 预算已撤销（见 [lispification-status.md](lispification-status.md) §11），以下内容作为迁移期历史记录。

> 状态：2026-11-06 建立；M0（协议）、M1（`web_fetch`）、M2（`read`）、M3（`bash`）已落地；
> Stage B 已收口（B1–B4，当前棘轮 171/134，见
> [`registry-objectification-plan.md`](registry-objectification-plan.md)）。对应
> [`refoundation-roadmap.md`](../../eikonal/documentation/archive/2026-11-refoundation-roadmap.md) §4.4 切片 1，
> 判据见 [`plist-boundary.md`](plist-boundary.md) §5，分类见
> [`lisp-ification-inventory.md`](lisp-ification-inventory.md)。
> 本文只钉这一片的**协议、文件所有权、迁移顺序与出口**，不改四桶分类。

## 0. 一句话

`define-tool` 从「运行时拼 plist 的函数」变成**顶层宏**：生成 tool 类、tool-args 类、
`execute-tool` 方法和 schema；插件 apply 只创建实例；注册表在边界看到的东西**一个字节都不变**。

## 1. 现状与起点

- `core/tools/src/schema.lisp:273` 的 `define-tool` 是**函数**，入参是一整个 plist，返回
  registry 读的 definition plist；45 个生产调用点全部是 `(define-tool (list …))`。
- 这些调用点在插件的 apply 函数**内部**、每次激活重建一次定义（`%fetch-tool` 就是例子）。
  所以宏不能原地替换：类定义必须提到顶层，运行时只留实例。
- 工具结果已经是对象：`core/tools/src/result.lisp` 的 `tool-result` 带 presence 标志和
  `source` 快照；`web/tool-web/src/fetch.lisp` 的 `fetch-value` / `fetch-body` 也已经是
  struct + `tool-value->json`。**值这一侧不用重做。**
- 缺的是**参数这一侧**：M1 之前 `parse-fetch-args` 仍从 args plist 读
  `(%field args “url”)`；`bash` 现在同样。schema 与 args 读取是两份手工保持一致的真相。
  `web_fetch`（M1）、`read`（M2）、`bash`（M3）都已换成 typed args。
- 静态基线（`tools/check-plist-boundary.py`）：`core/tools/` **getf 258 / plist 136**。
  工具实现所在的 `web/`、`fs/`、`shell/` **不在棘轮前缀里**，所以本片要同时扩前缀（§6）。

## 2. 目标语法

以 `web_fetch` 为例（迁移后的目标形状）：

```lisp
(define-tool web-fetch
    (:name "web_fetch"
     :description "Fetch the content of a specific HTTP(S) URL and return it decoded to text."
     :slots ((runtime) (max-output-chars)))          ; 插件实例的上下文槽
  ((url string :required t :description "The HTTP(S) URL to fetch."))
  (let* ((result (web-runtime-fetch (web-fetch-tool-runtime tool)
                                    (make-web-fetch-request :url (web-fetch-args-url args))
                                    (getf exec :signal))))
    (make-fetch-value …)))
```

- 第一段是定义选项：name / description / timeout-ms / retryable / is-concurrency-safe，
  以及 `:slots` 声明的插件上下文槽。**函数值仍可写 `#'foo`。**
- 第二段是参数表：`(名字 类型 &key :required :default :description :title)`。
- 第三段是 `execute-tool` 的方法体：`args` 是生成的 args 类实例，`tool` 是生成的 tool 实例
  （上下文槽可读），`exec` 仍是 registry 的 execution plist（`getf exec :signal` 属于出口内
  的 wire 读取；参数不再从 plist 读）。
- 插件 apply 从「拼 definition plist」变成「建实例」：

```lisp
(defun %fetch-tool (ctx timeout-ms max-output-chars)
  (make-web-fetch-tool
   :runtime (cordis:context-get ctx +web-service-name+)
   :max-output-chars max-output-chars
   :timeout-ms timeout-ms
   :output (list :schema (%fetch-output-schema) :render … :presentation-meta …)
   :present-call #'present-fetch-call
   :present-result (lambda (args result) (present-fetch-result args result))))
```

- 迁移期保留旧形状：`(define-tool (list …))` / `(define-tool (append …))` 展开为
  `(make-tool-definition …)`，45 个调用点不动也能编；旧形状清零后再删分支。

## 3. 协议（Stage A）

Stage A 的目标是「工具体不再读 plist」，**不是**「registry 里没有 plist」；后者是 Stage B。

```text
defclass tool                              ; name/description/parameters/output/args-class/
                                           ; timeout-ms/present-call/present-result/retryable
defclass tool-argument ()                  ; 空基类，只用于分派与断言
defgeneric execute-tool (tool args exec)   ; define-tool 生成一个方法
defun %typed-argument-decoder-pair (spec)  ; 一个参数的 SLOT/PRESENT 对
defun tool-definition-plist (tool)         ; Stage A 的出口：tool → 旧 definition plist
```

M0 的实际落点（2026-11-06）：生成的构造器在**客户包里**组装 initargs 与
definition-options（`:name` / `:description` / `:parameters` / `:execute` + 调用方传入的
`:output`、预算、presenter、上下文槽），`tool-definition-plist` 只做缓存和
`(make-tool-definition definition-options)`。因此 `core/tools` 的 plist 棘轮保持
**258 / 136 不动**；没有新增内部 plist 读取。

- `define-tool` 在顶层展开为：

  ```lisp
  (progn
    (defclass web-fetch-args (tool-argument) …)      ; 槽 + :initarg + reader
    (defclass web-fetch-tool (tool) (… :slots …))    ; 插件上下文槽
    (defmethod execute-tool ((tool web-fetch-tool) (args web-fetch-args) exec) …)
    (defun make-web-fetch-tool (&rest initargs) …))  ; 建实例
  ```

- 生成的构造器在 `definition-options` 里放现有 `:execute` 闭包：解码 wire args →
  `execute-tool`；schema 校验仍由 `make-tool-definition` 的 wrapper 先跑。因此 plugin、registry、
  `skill/tool-skill` 对 definition 的比较全部零改动。
- Stage B 才把 `tool-runtime-register` 改成接受 `tool`，在入口调用 `tool-definition-plist`。

### 3.1 schema 投影

| 参数写法 | 生成的 property |
|---|---|
| `string` / `number` / `integer` / `boolean` | `(“type” “string”)` … |
| `(enum “a” “b”)` | `(“type” “string” “enum” #(“a” “b”))` |
| `(array string)` | `(“type” “array” “items” …)` |
| `:required t` | 根 `required` 向量加名字 |
| `:default v` | `(“default” v)`；decode 使用它 |
| `:description` / `:title` | 同名 annotation |
| `:wire “file_path”` | property 名；缺省是 slot 名 downcase |

投影结果必须与今天手写的 `:parameters` plist **逐字节相等**；迁移 `web_fetch` 时用一条
「新旧 schema `equalp`」测试锁住。类型编译器不做通用 JSON Schema：只认这张表，超出即作者错误。
数值 bound 不在 enforced subset 里（`core/tools/tests/json-schema.lisp` 把 `minimum`
列为拒绝），所以 `(integer 1 N)` 这种写法本片不支持，bound 仍由工具体校验。

### 3.2 decode 与 presence

- 槽名是符号 `url`，wire 键是字符串 `“url”`；decode 用 `%stated-p` 判 presence。
- `:required t` 缺值应已由 schema 校验拦住；decode 仍断言，防止绕过校验的内部调用。
- `:default` 在省略时填默认值；没有默认的可选参数槽值为 `nil`，另给
  `<slot>-present-p` 访问器（与 `tool-result` 的 presence 约定一致）。
- **未知键**不进 args 实例；工具体需要时显式读 `exec`，不回头读 `args`。

## 4. 文件所有权

| 文件 | 动作 |
|---|---|
| `core/tools/src/tool.lisp`（新） | `tool` / `tool-argument` / `execute-tool` / decode / `tool-definition-plist` |
| `core/tools/src/schema.lisp` | 旧函数改名 `make-tool-definition`；新 `define-tool` 宏（旧形状兼容） |
| `core/tools/src/package.lisp` | 导出新符号；`define-tool` 保持导出 |
| `core/tools/src/index.lisp` | Stage A 不动；Stage B 才加 `tool` 入口归一 |
| `web/tool-web/src/fetch.lisp` | 第一个迁移：`%fetch-tool` 改成建实例 |
| `fs/tool-fs/src/read.lisp`、`shell/tool-bash/src/index.lisp` | 第二、第三个迁移 |
| `core/tools/tests/` | schema 等价、decode 往返、`execute-tool` 分派 |

同一窗口只动一行；`core/tools/src/schema.lisp` 与 `index.lisp` 不同时改。

## 5. 迁移顺序与提交

1. **M0 协议**——已完成（2026-11-06）：`core/tools/src/tool.lisp` + `tool`/`tool-argument` +
   `execute-tool` + 宏 + 旧形状兼容；`core/tools/tests/typed-tool.lisp` 用三个玩具 tool 锁住
   schema 等价、默认值、presence、`:wire`、无参数（空对象）、definition 缓存。生产工具零迁移；
   45 个旧调用点照常编译（web/fs/shell 三套已验证）。
2. **M1 `web_fetch`**——已完成（2026-11-06）：顶层 `define-tool` + `make-web-fetch-tool`；
   `parse-fetch-args` 换成只收 URL 的 `check-fetch-url`，工具体只读
   `web-fetch-args-url` / `web-fetch-tool-runtime`；wire schema 用一条 `same` 锁定。
   工具套件 79 个用例 0 失败。
3. **M2 `read`**——已完成（2026-11-06）：typed args `file-path`（`:wire "file_path"`）、
   `offset`、`limit`；`read-request` 返回 `(values path offset limit)` 并保留正整数 / 上限 /
   非空路径校验；render 的 bytes-truncation 用 `wire-read-limit` 读 wire args（presentation
   出口）。一处有意的 schema 文本变化：`limit` 描述不再内插配置值，改为
   “Defaults to the configured read limit.”（数值仍由 `read-request` 校验）。
   fs 套件 174 个用例 0 失败；棘轮 `fs/tool-fs/` 150/82 → 141/81。
   附带修宏：生成符号按**编译期 `*package*`** intern；工具名 `read` 是 CL 符号，
   按名字符号的包会去锁 `COMMON-LISP`。
4. **M3 `bash`**——已完成（2026-11-06）。前置的「运行期覆盖」先落了：
   构造器的 `:description` / `:parameters` initarg 优先于宏里的静态值
   （`%effective-tool-options`；args 类仍列全部槽，schema 只广告启用的那些）。
   随后 `bash` 用顶层 `define-tool` 列全部参数、`bash-tool` 按挂载配置传
   `:description (bash-description …)` 与 `:parameters (%parameters-spec …)`，所以
   `run_in_background` / `sandbox_permissions` / `justification` 的条件 schema 和
   原文 description **逐字节保持**。`validate-bash-args`、`%background-request`、
   `%execute` 改吃 typed args；presenter 仍读 wire args（presentation 出口）。
   bash 套件 76 个用例 0 失败；棘轮 `shell/tool-bash/` 15/29 未反弹。
5. 每个 M 一个 commit；提交信息附 `check-plist-boundary.py` 的表和 `core/tools` 两项数值。

每个工具套件在自己的 M 之前加入棘轮，且**只加工具目录**（`web-fetch-http` 这类 KEEP
provider 不进来）：`web/tool-web/` 基线 13/13、实测 12/12；`fs/tool-fs/` 基线 150/82、
M2 后 141/81。`shell/tool-bash/` 基线 15/29，M3 后仍 15/29（这一片删的是 `%wire args`，不在这两项
计数里；工具体不再读 plist 由 reviewer 与测试共同保证）。

## 6. 出口（与 roadmap / plist-boundary 对齐）

- 工具套件（`core/tools`、`web/tool-web`、`fs/tool-fs`、`shell/tool-bash` 及各自 tests）全绿；
- `web/tool-web/`、`fs/tool-fs*/`、`shell/tool-bash*/` 的工具目录 `getf` 只降不升；
  `core/tools` 的 **258 → ≤129** 拆到 Stage B 收口（B1 已到 233/131，见
  [`registry-objectification-plan.md`](registry-objectification-plan.md)）；
- 三个迁移过的工具的 **execute 路径**里 `%field args` / `%wire args` / `getf args`
  为 0；presenter 仍读 wire args（presentation 出口，§2 已写明），不算违约；
- 新工具（测试用）用新语法写，body 里不出现参数 plist；
- 旧形状 `(define-tool (list …))` 在 M3 后只剩未迁移的工具；M4 再决定是否一次清零。

## 7. 不做什么

- 不在本片重写 registry 的调度、审批或重试（Stage B 之后）。
- 不引入通用 JSON Schema 编译器；只投影 §3.1 那张表。
- 不解析 Lisp 源码；棘轮仍是文本计数。
- 不为了让计数下降把 `getf` 藏进宏；要减就真减。
- 不动 KEEP 桶的 provider（`web-fetch-http`、`fs-local`），它们继续收字符串/对象。
