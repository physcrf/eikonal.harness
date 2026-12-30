# Image 部署与热更新（P6）

> 状态：P6 已交付（2026-12-03），P7 已完成；2026-12-04 把“门禁”措辞改为探针；2026-12-30 复核 `:config-overrides` 措辞。
> 对应 [`native-architecture.md`](native-architecture.md) 的 I6 与
> [`native-roadmap.md`](native-roadmap.md) 的 P6；先读
> [`architecture.md`](architecture.md) §1。目标：prod image 用 `save-lisp-and-die` 生成，
> 启动不读 ASDF、不编译；dev image 带 Slynk（构建机有时）；插件 `reload-service` 时
> 显式状态迁移，live session 不掉会话。

## 0. 交付物

| 位置 | 作用 |
|---|---|
| `boot/delivery/` | `EIKONAL.HARNESS.BOOT.DELIVERY`：image 入口、CLI、配置文件、构建函数 |
| `tools/build-image.sh` / `tools/build-image.lisp` | 构建 prod/dev image 的包装与 SBCL 构建脚本（唯一走 ASDF 的步骤） |
| `tools/smoke-image.sh` / `tools/gate-image.sh` | 启动断言与 image 构建探针（预算；`CI_SKIP_IMAGE=1` 可跳过） |
| `tools/smoke-reload.lisp`、`boot/delivery/tests/` | 真实标准树上的 `CONTEXT-RELOAD`、CLI/配置与 reload 断言 |

入口系统是 `EIKONAL.HARNESS.BOOT.DELIVERY`，依赖
`EIKONAL.HARNESS.BOOT.STANDARD-DRIVER`；toplevel 是
`EIKONAL.HARNESS.BOOT.DELIVERY:ENTRY-POINT`，直接调用 driver 已编译好的 `START` /
`REPORT` / `STOP`，**不调用 `asdf:load-system`，也不调用 `compile`/`compile-file`**。

## 1. 构建与命令行

```sh
tools/build-image.sh --prod             # build/eikonal-harness
tools/build-image.sh --dev              # build/eikonal-harness-dev；有 Slynk 就装入
tools/build-image.sh --prod --output /tmp/eikonal-harness   # 可加 --compression
```

构建是 `sbcl --non-interactive --load tools/build-image.lisp`，quickload
`eikonal.harness.boot.delivery` 及其依赖，然后
`sb-ext:save-lisp-and-die :executable t :toplevel #'entry-point`。默认不压缩 core，因为
基线是冷启动时间。构建机没有 Slynk 时 `--dev` 照样成功，只写日志
`slynk is not installed; dev image built without it`。

```text
eikonal-harness [options]

  --config PATH           从 PATH 读启动配置（一个 plist）
  --workspace DIR         工作区（默认当前目录）
  --home DIR              harness home（默认 $DSH_HOME 或 ~/.dsh）
  --permission-mode MODE  read-only | workspace-write | danger-full-access
  --provider NAME         默认 deepseek-official
  --model NAME            默认 deepseek-flash
  --api-key-env NAME      默认 DEEPSEEK_API_KEY
  --base-url URL          默认 $DEEPSEEK_BASE_URL
  --extra-root DIR        工作区之外可写的绝对目录（可重复；替换配置文件里的列表）
  --print-config          启动前打印解析后的配置
  --debug / --prod        调试策略 / 生产策略（后者失败打印并以非零退出）
  --hold / --once         保持存活 / 报告后退出（dev 默认 hold）
  --slynk / --slynk-port / --no-slynk   Slynk 开关（dev image）
  --version / -h, --help  版本 / 帮助
```

配置文件的**唯一**内容是单个 plist，读取时 `*read-eval*` 为 NIL，绝不 `load`：

```lisp
(:workspace "/home/crf/work"
 :home "/home/crf/.dsh"
 :permission-mode "workspace-write"
 :extra-roots ("/home/crf/.quicklisp/local-projects"))
```

允许的键就是 driver `RESOLVE-CONFIG` 认识的键：`:workspace :home :permission-mode
:provider :model :api-key-env :base-url :persona-prefix :extra-roots
:config-overrides`。未知键、非 keyword 键、奇数个成员、第二个 form、`#.` 都是启动错误。
优先级：**命令行 > 配置文件 > 环境变量**（`config-options` 把命令行 plist 放在文件
plist 之前，`RESOLVE-CONFIG` 读第一个出现者）。

两个程序内部部署策略键不作为配置文件顶层键，而是放在 `:config-overrides` 下（配置文件本身允许该键）：
`:compaction-policy` 与 `:tool-result-pruner-policy`。标准驱动的 `agent-rows` 把它们
交给 `compaction-basic` 与 `tool-result-pruner` 两行的 `:config`；键缺失时仍用服务
默认值。agent face 是独立的 preset 树，按 id 的 patch 到不了里面，所以部署要调这两行
只能走这里。

退出码：`0` 全部行激活；`1` 有行未激活或 boot 失败；`2` 命令行/配置文件错误。
启动输出关键两行：`standard driver: 76 rows declared, 0 inactive` 与
`eikonal-harness: booted image=prod policy=prod rows=76 inactive=0`。`REPORT` 是
`BOOT.STANDARD-DRIVER` 新增的唯一入口变化：`MAIN` 和 image 入口共用它。

## 2. 启动不编译：证据与数字

`tools/smoke-image.sh` 在 strace 可用时确认启动路径没有打开任何 `.asd` 或 `.fasl`
（没有 ASDF system 查找、没有 `compile-file`）。唯一的 `.lisp` 读是标准树自己的数据
文件（`WRITE-TREE-FILE` 写到临时目录、随后被 `READ-TREE-FILE` 读回），是数据不是代码。

同机（SBCL 2.6.0.debian，Linux 7.0.0-44-generic x86_64）实测：源码启动 warm fasl
（3 次）**6.73 s**；源码启动空 fasl 缓存（1 次，含整图编译）39.5 s（构建成本）；
prod image 冷启动（10 次）**232 ms**（min 226，max 239，≈29×）。prod 路径完全不调用
ASDF；dev image 的 P4 debug policy 打开时会用 `asdf:find-system` 探测 Slynk，只做
存在性判断。image 体积（未压缩 core）：prod 84,488,632 bytes（80.6 MiB）；dev
84,455,856 bytes（80.6 MiB）；构建时间（warm fasl）约 7.2 s。

## 3. dev image、Slynk 与 debug policy

- dev image 与 prod 是同一次构建 + 一个 kind；构建时若 `asdf:find-system "slynk"`
  成功，就 `load-system` 再 save，`:SLYNK` 记录进 `*image-build-info*`。
- 启动默认 `policy=debug` 且 **hold**；`--once` 让它报告后退出。`--slynk`（默认 4005）
  或 `--slynk-port PORT` 起 image 自己的服务器；`--no-slynk` 关掉这条显式路径（P4 policy
  打开时仍可能自行起一个）。Slynk 不在 image 里时只警告。
- 策略本身由 `EIKONAL.HARNESS.UTIL.DEBUG-POLICY` 实现，见
  [`debug-policy.md`](debug-policy.md)；image 只负责选择模式并保证 prod 默认 fail closed。
- 调用点是 profile driver：`BOOT.STANDARD-DRIVER:START` 与 `BOOT.MINIMAL:BOOT-TREE`
  在 mount 之前调用 `(install-debug-policy)`，读 `DSH_DEBUG`（或 `*DEBUG-POLICY*`），
  装上 `*DEBUGGER-HOOK*`。放在 mount 之前，所以 boot 失败本身也能进 debugger。
- image 的 `--debug` / `--prod` 选择 P4 hook 关掉时委托到的那个 hook：`:prod` 是打印
  `fatal: ...` 并以 1 退出的 fail-closed hook；`:debug` 是 SBCL 默认交互 debugger。
  因此 dev 默认 `--debug`、prod 默认 `--prod`；`DSH_DEBUG=1` 是 P4 的显式覆盖，无论
  image kind 都会让未处理条件进 debugger。`DELIVERY:*DEBUG-POLICY-INSTALLER*` 是可选
  扩展点；delivery 不猜 P4 的函数名。
- Slynk：`--slynk` / `--slynk-port` 是 image 的显式启动路径；P4 policy 打开时也可能
  自行 `maybe-start-slynk`（`*DEBUG-SLYNK-PORT*`，默认 4005）。两条路径都允许失败，
  都不阻断 boot；Slynk 冒烟只用 ASDF 判断，不装包、不联网。
- **故障注入端到端**：`boot/delivery/tests/debug-policy.lisp` 用
  `DELIVERY:*START-FUNCTION*` 注入一次先装 P4 hook、再 signal 的 boot 失败。`--prod`
  断言入口打印 `boot failed` 并返回 1；`--debug` 断言条件到达 `install-debug-policy`
  的 `:invoke` 桩。`*DEBUG-POLICY*` / `(debug-policy)` 暴露 delivery 选择的
  `:prod`/`:debug`；`IMAGE-KIND` 暴露 `:prod`/`:dev`。

## 4. 热更新与状态迁移

`reload-service` 是 `native.service` 的协议泛函：`deactivate SERVICE → migrate-state
SERVICE → activate SERVICE`。对象身份保持不变（`service` 实例不换）；`CONTEXT-RELOAD`
是 host 的入口，服务未激活时拒绝，失败时把服务标记为 inactive、把 condition 记录在
scope fiber 上并原样重抛。

- **session store 不需要 migrate-state**：`native/session/src/store.lisp` 的
  `session-store` 继承 `disposable-service-mixin`，没有自建的 `activate`/`deactivate`
  方法；继承的实现只重置/清空空的 disposer 列表，不碰 live table 与 projection 列表。
  reload `:sessions` 后 session 对象、事件、agent 的 `agent-session` 链接都还在。
- **需要迁移的新服务**实现
  `(defmethod eikonal.harness.native.host:migrate-state ((service my-service)) ...)`；它在
  `deactivate` 与 `activate` 之间调用，只搬“活状态”（计数、缓存、未落盘队列），不要
  重新从 `service-config` 构造。本轮没有现存服务需要新增迁移方法。
- **证据**：`boot/delivery/tests/reload.lisp` 与 `tools/smoke-reload.lisp` 断言新定义
  生效、`migrate-state` 搬计数器，以及真实标准树上 reload `:sessions` 后 store 实例
  `EQ`、事件与 `agent-session` 链接保留（3 → 4）。

## 5. 验证

```sh
HOME=/home/crf ./tools/ci-test.sh           # suites + wire fixtures + bench-native + image 探针
CI_SKIP_IMAGE=1 HOME=/home/crf ./tools/ci-test.sh
tools/gate-image.sh                         # 单独重跑 image 探针（CI_IMAGE_REUSE=1 复用）
tools/build-image.sh --prod
tools/smoke-image.sh --no-build             # 断言 inactive=0 且不读 .asd/.fasl
HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
```

`tools/gate-image.sh` 在 wire fixtures 与 `bench-native` 之后、打印 `CI-TESTS-OK` 之前
跑，断言：进程退出 0、启动输出含 `inactive=0`、启动墙钟 `<= CI_IMAGE_MAX_MS`（默认
2000 ms）、image 体积 `<= CI_IMAGE_MAX_MIB`（默认 150 MiB）。它每次重新构建 prod
image（约 7.2 s），`CI_IMAGE_REUSE=1` 可复用；`CI_SKIP_IMAGE=1` 时打印
`CI-IMAGE-SKIPPED` 并继续。2026-12-03 同机实测 `CI-IMAGE-OK build_ms=7205
start_ms=234 size_bytes=84488632 size_mib=80.6 cap_mib=150 total_ms=7478`；探针给全量
证据套件增加约 7.5 s。
