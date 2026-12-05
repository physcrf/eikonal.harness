# Image 部署与热更新（P6）

> 状态：P6 已交付（2026-12-03），P7 已完成；2026-12-04 把“门禁”措辞改为探针。本文对应
> [`native-architecture.md`](native-architecture.md) 的 I6「部署是 image」与
> [`native-roadmap.md`](native-roadmap.md) 的 P6，记录 prod/dev image 的构建与
> 启动、命令行、配置文件和热更新契约。
>
> 先读 [`architecture.md`](architecture.md) §1 的当前结构：host（`native/host`）、
> service（`native/service`）、config（`native/config`）、loader（host 的
> `mount-tree`）与 image（`boot/delivery`）各是什么，再回到本文看部署细节。
>
> 目标：prod image 用 `save-lisp-and-die` 生成，启动不读 ASDF、不编译；dev
> image 带 Slynk（构建机有时）；插件 `reload-service` 时显式状态迁移，live
> session 不掉会话。

## 0. 交付物

| 位置 | 作用 |
|---|---|
| `boot/delivery/` | `EIKONAL.HARNESS.BOOT.DELIVERY`：image 入口、CLI、配置文件、构建函数 |
| `tools/build-image.sh` | 构建 prod/dev image 的包装（`--prod` / `--dev` / `--output` / `--compression`） |
| `tools/build-image.lisp` | SBCL 侧的构建脚本；唯一走 ASDF 的步骤 |
| `tools/smoke-image.sh` | 构建并启动 prod image，断言 `0 inactive`、`inactive=0`、启动不访问 `.asd`/`.fasl` |
| `tools/gate-image.sh` | image 构造探针（历史名保留）：构建 prod image、最小配置启动、断言 `inactive=0` 且启动/体积在预算内；`CI_SKIP_IMAGE=1` 可跳过 |
| `tools/smoke-reload.lisp` | 在真实标准树上跑一次 `CONTEXT-RELOAD`，断言 session/agent 状态不丢 |
| `boot/delivery/tests/` | CLI/配置文件、replaced-definition reload、live session reload 的断言 |

入口系统是 `EIKONAL.HARNESS.BOOT.DELIVERY`，它依赖
`EIKONAL.HARNESS.BOOT.STANDARD-DRIVER`；image 的 toplevel 是
`EIKONAL.HARNESS.BOOT.DELIVERY:ENTRY-POINT`，启动时直接调用 driver 已编译好的
`START` / `REPORT` / `STOP`，**不调用 `asdf:load-system`，也不调用
`compile`/`compile-file`**。

## 1. 构建

```sh
# prod：build/eikonal-harness
tools/build-image.sh --prod

# dev：build/eikonal-harness-dev；构建机装了 Slynk 就一并装进 image
tools/build-image.sh --dev

# 指定输出
tools/build-image.sh --prod --output /tmp/eikonal-harness
```

构建本身是 `sbcl --non-interactive --load tools/build-image.lisp`，会 quickload
`eikonal.harness.boot.delivery` 及其全部依赖，然后
`sb-ext:save-lisp-and-die :executable t :toplevel #'entry-point`。默认不压缩
core（`--compression` 才压缩），因为 P6 的基线是冷启动时间；压缩省体积但拖慢
启动。

构建机没有 Slynk 时，`--dev` 照样成功，只在构建日志里写
`slynk is not installed; dev image built without it`；运行时 `--slynk` 会再报
一次并继续。

## 2. prod：命令行与配置文件

```text
eikonal-harness [options]

  --config PATH           从 PATH 读启动配置（一个 plist，见下）
  --workspace DIR         工作区（默认当前目录）
  --home DIR              harness home（默认 $DSH_HOME 或 ~/.dsh）
  --permission-mode MODE  read-only | workspace-write | danger-full-access
  --provider NAME         默认 deepseek-official
  --model NAME            默认 deepseek-flash
  --api-key-env NAME      默认 DEEPSEEK_API_KEY
  --base-url URL          默认 $DEEPSEEK_BASE_URL
  --extra-root DIR        工作区之外可写的绝对目录（可重复；替换配置文件里的列表）
  --print-config          启动前打印解析后的配置
  --debug                 调试策略；失败进入 debugger（dev image 默认）
  --prod                  生产策略；失败打印并以非零退出
  --hold                  启动成功后保持进程存活
  --once                  报告后退出（dev image 默认 hold，可这样覆盖）
  --slynk                 在 4005 起 Slynk（dev image）
  --slynk-port PORT       在 PORT 起 Slynk（dev image）
  --no-slynk              不启动 image 自己的 Slynk（P4 policy 打开时仍可能起）
  --version               打印 image 种类与构建版本
  -h, --help              打印帮助
```

配置文件的**唯一**内容是单个 plist，读取时 `*read-eval*` 为 NIL，绝不 `load`：

```lisp
(:workspace "/home/crf/work"
 :home "/home/crf/.dsh"
 :permission-mode "workspace-write"
 :extra-roots ("/home/crf/.quicklisp/local-projects"))
```

允许的键就是 driver `RESOLVE-CONFIG` 认识的键（`+CONFIG-FILE-KEYS+`）：
`:workspace :home :permission-mode :provider :model :api-key-env :base-url
:persona-prefix :extra-roots :config-overrides`。未知键、非 keyword 键、奇数个
成员、第二个 form、`#.` 都是启动错误，而不是被忽略。

优先级：**命令行 > 配置文件 > 环境变量**。`config-options` 把命令行 plist 放
在文件 plist 之前，`RESOLVE-CONFIG` 的 `getf` 读第一个出现者。

两个**程序内**部署策略键放在 `:config-overrides` 里（不写进配置文件）：
`:compaction-policy`（`compaction-basic` 的 `:threshold-ratio` / `:retain-tokens`
/ `:headroom-tokens` …）与 `:tool-result-pruner-policy`（`:threshold-chars` /
`:head-chars` / `:tail-chars`）。标准驱动的 `agent-rows` 把它们分别交给
`compaction-basic` 与 `tool-result-pruner` 两行的 `:config`；键缺失时两行仍用服务自身默认值，
行为与上游相同（只是多一个 `:config NIL`）。agent face 是**独立的 preset 树**，按 id 的
patch 到不了里面，所以部署要调这两行只能走这里。

退出码：

| 码 | 含义 |
|---|---|
| 0 | 全部行激活（`0 inactive`） |
| 1 | 有行未激活，或 boot 失败 |
| 2 | 命令行/配置文件错误 |

启动输出的关键两行与 driver 自己的 `MAIN` 相同：

```text
standard driver: 76 rows declared, 0 inactive
eikonal-harness: booted image=prod policy=prod rows=76 inactive=0
```

`REPORT` 是 `BOOT.STANDARD-DRIVER` 新增的唯一入口变化：`MAIN` 和 image 入口
共用它，所以 image 不会用另一种格式描述同一棵树。

## 3. 启动不编译：证据与数字

`tools/smoke-image.sh` 在 strace 可用时会把 image 再跑一次：

```sh
strace -f -e trace=openat,open,write -o trace ./build/eikonal-harness --config ...
grep -E '\.(asd|fasl)' trace   # 必须为空
```

实测为空：启动路径没有打开任何 `.asd` 或 `.fasl`，也就没有 ASDF 的
system 查找、没有 `compile-file`。唯一的 `.lisp` 读是标准树自己的数据文件
（`WRITE-TREE-FILE` 写到临时目录、随后被 `READ-TREE-FILE` 读回），它是数据，
不是代码。

同机（AMD Ryzen Threadripper 3990X，SBCL 2.6.0.debian，Linux
7.0.0-44-generic）实测，配置相同、都挂 76 行、`0 inactive`：

| 路径 | 墙钟 | 说明 |
|---|---:|---|
| 源码启动，warm fasl（3 次：6743/6727/6732 ms） | **6.73 s** | `sbcl --load tools/bootstrap.lisp` + `asdf:load-system` + `MAIN` |
| 源码启动，空 fasl 缓存（1 次，含整图编译） | **39.5 s** | `HARNESS_FASL_DIR` 指向空目录；这是构建成本，不是启动成本 |
| prod image 冷启动（10 次） | **232 ms**（min 226，max 239） | `./build/eikonal-harness --config ...` |
| 比例 | **≈29×** | image 启动 = 进程加载 + 挂树；不含加载系统 |

源码路径在空 fasl 缓存时还要加上整个依赖图的编译时间（这是构建成本，不是
启动成本）；image 路径把编译固定在 `build-image.sh` 这一步。

严格说，prod 路径完全不调用 ASDF；dev image 的 P4 debug policy 在打开时会用
`asdf:find-system` 探测 Slynk 是否存在（见
[`debug-policy.md`](debug-policy.md) §2），只做存在性判断，不
`asdf:load-system`、不编译。实测 dev image 的 `openat/open` trace 里同样没有
`.asd`/`.fasl`。

image 体积（2026-12-03，未压缩 core）：

| image | 字节 | 人类可读 |
|---|---:|---:|
| `build/eikonal-harness`（prod） | 84,488,632 | 80.6 MiB |
| `build/eikonal-harness-dev`（dev） | 84,455,856 | 80.6 MiB |

构建时间（warm fasl）：prod/dev 均约 7.2 s。

## 4. dev image、Slynk 与 debug policy

dev image 与 prod image 是**同一次构建 + 一个 kind**：

- 构建时若 `asdf:find-system "slynk"` 成功，就 `asdf:load-system "slynk"` 再
  save；`:SLYNK` 记录进 `*image-build-info*`。
- 启动默认 `policy=debug` 且 **hold**，即进程保持存活，方便 attach；`--once`
  让它像 prod 一样报告后退出。
- `--slynk`（默认端口 4005）或 `--slynk-port PORT` 起 image 自己的服务器；
  `--no-slynk` 关掉这条显式路径（P4 policy 打开时仍可能自行起一个）。
  Slynk 不在 image 里时只警告，不阻止 boot。

```sh
tools/build-image.sh --dev
./build/eikonal-harness-dev --config /tmp/dev-config.lisp     # debug + hold
# 另一个终端：sly 里 M-x sly-connect RET 127.0.0.1 RET 4005
./build/eikonal-harness-dev --config ... --once               # smoke 用
```

### 4.1 debug policy 的接口契约

策略本身由 P4 的 `EIKONAL.HARNESS.UTIL.DEBUG-POLICY` 实现，见
[`debug-policy.md`](debug-policy.md)。P6 的 image 只负责选择模式并保证
prod 默认 fail closed，**不实现** P4 的条件判断。

- 契约的调用点是 profile driver，而不是 delivery：
  `BOOT.STANDARD-DRIVER:START` 和 `BOOT.MINIMAL:BOOT-TREE` 在 mount 之前调用
  `(install-debug-policy)`。它读 `DSH_DEBUG`（或 `*DEBUG-POLICY*`：`T` 开、
  `NIL` 关、`:auto` 读环境），装上 `*DEBUGGER-HOOK*`；关时原样委托给安装前的
  hook。放在 mount 之前，所以 boot 失败本身也能进 debugger。
- image 的 `--debug` / `--prod` 选择的是 **P4 hook 关掉时委托到的那个 hook**：
  `:prod` 是打印 `fatal: ...` 并以 1 退出的 fail-closed hook；`:debug` 是
  SBCL 默认的交互 debugger（`*debugger-hook*` 为 NIL）。因此：
  - dev image 默认 `--debug`：`DSH_DEBUG` 未设置时委托到 NIL → 进默认 debugger；
  - prod image 默认 `--prod`：未设置时委托到 abort hook → 非零退出；
  - `DSH_DEBUG=1` 是 P4 的显式覆盖，无论 image kind 都会让未处理条件进
    debugger（这是文档化的 P4 开关，不是 P6 的行为）。
- `DELIVERY:*DEBUG-POLICY-INSTALLER*` 是 image 构建方额外挂策略的扩展点，可选；
  P4 的真实实现不依赖它，delivery 也不猜 P4 的函数名。
- Slynk：dev image 构建时若构建机有 Slynk 就装进去；`--slynk` /
  `--slynk-port` 是 image 的显式启动路径；P4 policy 打开时也可能自行
  `maybe-start-slynk`（`*DEBUG-SLYNK-PORT*`，默认 4005）。两条路径都允许失败，
  都不会阻断 boot。
- **Slynk fallback 冒烟（CI-safe）**：`util/debug-policy` 套件的
  `maybe-start-slynk-loads-it-when-asdf-can-find-it` 只用
  `asdf:find-system`/`asdf:load-system` 判断，不装 Quicklisp 包、不联网、不连
  客户端。没有 Slynk 时断言 `maybe-start-slynk` 回答 NIL 且 `:slynk` 包仍不
  存在；ASDF 能发现时用 `:port 0`（让内核选端口）加载，断言包已就位；起
  server 失败仍允许，因为 debugger hook 不依赖监听器。本机（无 Slynk）走
  NIL 分支。
- **故障注入端到端**：`boot/delivery/tests/debug-policy.lisp` 用
  `DELIVERY:*START-FUNCTION*` 注入一次会先装 P4 hook、再 signal 的 boot 失败。
  `--prod` 断言入口打印 `boot failed` 并返回 1、stub 一次也没被调用；
  `--debug` 断言同一注入条件到达 `install-debug-policy` 的 `:invoke` 桩（桩记录
  后 `throw` 出 debugger，不等真实交互），此时 `*DEBUG-POLICY*` 为 T、hook 已
  安装。两个用例都在 `unwind-protect` 里恢复全局 hook、policy 与
  `*debug-policy-previous-hook*`，所以同一进程里后续套件看到的初始状态不变。

`*debug-policy*` / `(debug-policy)` 暴露 delivery 选择的 `:prod`/`:debug`；
`IMAGE-KIND` 暴露 `:prod`/`:dev`。image 不复制 P4 的策略表。

## 5. 热更新与状态迁移

`reload-service` 是 `native.service` 的协议泛函：

```text
deactivate SERVICE → migrate-state SERVICE → activate SERVICE
```

对象身份保持不变（`service` 实例不换），依赖者捕获的实例继续有效；
`CONTEXT-RELOAD` 是 host 的入口，服务未激活时拒绝，失败时把服务标记为
inactive、把 condition 记录在 scope fiber 上并原样重抛。

### 5.1 有没有服务需要 migrate-state？

- **session store 不需要**：`native/session/src/store.lisp` 的 `activate` /
  `deactivate` 刻意不清 live table，也不清 projection 列表；注释写明
  “a session entered through another object's fiber stays published across a
  `RELOAD-SERVICE`”。所以 reload `:sessions` 后 session 对象、事件、agent 的
  `agent-session` 链接都还在。这是 P6 的 exit 证据。
- **需要迁移的新服务**：在类上实现

  ```lisp
  (defmethod eikonal.harness.native.host:migrate-state ((service my-service))
    ...)
  ```

  它在 `deactivate` 与 `activate` 之间调用，所以新行为看得到旧槽位；迁移应只
  搬“活状态”（计数、缓存、未落盘队列），不要重新从 `service-config` 构造。
  本轮没有现存服务需要新增迁移方法；协议路径本身由
  `native/host/tests/lifecycle.lisp` 的 `reload-keeps-identity-and-runs-the-migration`
  和本系统的 `reload-runs-a-replaced-definition-and-migrates-state` 覆盖。

### 5.2 证据

`boot/delivery/tests/reload.lisp` 两条断言 + `tools/smoke-reload.lisp`：

```text
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
```

第一条用例在服务挂载后 **重新定义 `activate` 方法**，再 `CONTEXT-RELOAD`，证明
跑的是新定义、`migrate-state` 把计数器搬到 1。第二条在**真实标准树**上创建
agent、追加一个 session event，reload `:sessions`，断言：

- store 实例 `EQ` 不变且仍 active；
- `context-get :sessions` 仍返回同一个 store；
- `agent-session` 仍是同一个 session 对象；
- reload 前后事件数保持（3 → 4，含新追加的一条），追加的 `:test/note` 还在。

## 6. 验证

```sh
HOME=/home/crf ./tools/ci-test.sh           # suites + wire fixtures + bench-native + image gate
CI_SKIP_IMAGE=1 HOME=/home/crf ./tools/ci-test.sh
                                            # 受限机器：跳过 image 探针，其余照跑
python3 tools/check-asd-coverage.py
python3 tools/generate-umbrellas.py --check
HOME=/home/crf ./check-warnings.sh          # project=0
python3 tools/audit-native.py               # I6 的 save-lisp-and-die 计数

tools/gate-image.sh                         # 单独重跑 image 探针
CI_IMAGE_REUSE=1 tools/gate-image.sh        # 已有 image 时只跳过构建
tools/build-image.sh --prod
tools/smoke-image.sh --no-build             # 断言 inactive=0 且不读 .asd/.fasl
HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
```

`tools/gate-image.sh` 在 `wire fixtures` 与 `bench-native` 之后、打印
`CI-TESTS-OK` 之前跑，断言：进程退出 0、启动输出含 `inactive=0`、启动墙钟
`<= CI_IMAGE_MAX_MS`（默认 2000 ms）、image 体积 `<= CI_IMAGE_MAX_MIB`（默认
150 MiB）。它每次重新构建 prod image（构建约 7.2 s，是部署成本，单独计时并打印），
`CI_IMAGE_REUSE=1` 可复用现有 image；总耗时也打印在 `CI-IMAGE-OK` 行里。
`CI_SKIP_IMAGE=1` 时包装器打印 `CI-IMAGE-SKIPPED` 并继续。

2026-12-03 同一台机实测（`HOME=/home/crf ./tools/ci-test.sh`）：

```text
CI-TESTS-OK 166/166 systems, 25,635 checks; WIRE-FIXTURES 8; BENCH-OK 9
CI-IMAGE-OK build_ms=7205 start_ms=234 size_bytes=84488632 size_mib=80.6 cap_mib=150 total_ms=7478
```

即 image 探针给全量证据套件增加约 **7.5 s**（构建 7.2 s + 启动 0.23 s + 临时配置/
统计），启动 234 ms 对 2000 ms 预算、体积 80.6 MiB 对 150 MiB 预算都有约
8.5×/1.9× 余量；同次 warnings 探针 `WARNINGS-OK project=0`。

P6 leftovers 已于 2026-12-03 全部进证据套件：

- Slynk 冒烟：`util/debug-policy` 套件的
  `maybe-start-slynk-loads-it-when-asdf-can-find-it` 只查 ASDF，无网络/Quicklisp
  安装；本机无 Slynk，走 NIL 分支；
- `:debug` 故障注入：`boot/delivery/tests/debug-policy.lisp` 覆盖 `--prod`
  fail-closed（返回 1、不碰 debugger）与 `--debug` 到达 P4 `:invoke` 桩；
- image 数字：`tools/gate-image.sh` 接进 `tools/ci-test.sh`，启动与体积都有预算。

阶段、出口与证据见 [`native-roadmap.md`](native-roadmap.md)。
