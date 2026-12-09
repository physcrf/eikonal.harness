# 系统合并审计（RH1.2 删除项）

<!-- doc-drift: frozen-snapshot -->

> 2026-12-08，RF1.3。**只审计：** `e0a07d1^`（测试支撑合并之前，142 个源系统）
> 到当前 checkout（80 个源系统）之间消失的 64 个源系统名，是否还有活消费者。
> 这是删除证据，不是门禁；结论以本表的命令为准。

## 方法

```sh
git rev-parse e0a07d1^            # 73b3c0d1：8 个合并提交之前的树
git grep -h -E '\(defsystem\s+"' <rev> -- '*.asd'   # 旧系统名
# 当前树里所有 *.asd 的 (defsystem "…")；两者相减；只保留非 /tests/.tests 名
```

对每个消失的名字查三件事：

1. 当前**活** `.asd` 的 `:depends-on` 是否还列它（会直接找不到系统）；
2. 当前脚本（`*.lisp` / `*.sh` / `*.py`）的 `load-system` / `quickload` /
   `require-system` 是否还指向它；
3. 兄弟 checkout（`../eikonal*`）里是否还有引用（外部消费者）。

包名保留是合并的约定，所以「旧系统的包现在在哪个 asd 下」可以精确定位：
搜 `(defpackage #:<old-name>` 所在文件，向上找最近的 `.asd`。

## 结论

- 64 个消失的源系统**全部是合并**（包仍在，文件在 owner 系统的 `src/` 下），
  没有一个是误删：活 `.asd` 的 `:depends-on` 引用 **0** 个；兄弟 checkout 引用 **0** 个。
- 唯一的活引用是 `tools/bench-native.lisp` 的两行 `asdf:load-system`：
  `eikonal.harness.test-support.system-prompt-testkit` 与
  `…tools-testkit` 这两个**系统名**已并入 `eikonal.harness.test-support`
  （包名没变）。已改成合并后的系统名并复跑全量套件。
- 50 个旧 `/tests` 系统名消失：45 个改名为 `.tests`（同一份测试、同一批
  文件，`run-tests.sh` 两种后缀都收），5 个（jobs/shell/spill/web/workspace）
  目录在但 `.asd` 条目在合并中丢了，RF1.2 已补回。
- `native/bash-local/` 这类只剩 `tests/` 的目录是**活的**：它的
  `.tests.asd` 还在，源码已并入 `native.shell`，套件仍在 selected 列表里。

## 旧名 → 现在所属的 asd（64 项）

### `native/fs/eikonal.harness.native.fs.asd`

- `eikonal.harness.fs.fs-patch`
- `eikonal.harness.native.fs-observation`

### `native/shell/eikonal.harness.native.shell.asd`

- `eikonal.harness.native.bash-local`
- `eikonal.harness.native.bash-sandbox`
- `eikonal.harness.native.shell-env`
- `eikonal.harness.native.terminal`
- `eikonal.harness.native.terminal-bash`

### `native/commands/eikonal.harness.native.commands.asd`

- `eikonal.harness.native.checkpoint-policy`
- `eikonal.harness.native.command-compact`
- `eikonal.harness.native.command-goal`
- `eikonal.harness.native.repeat-tool-reminder`

### `native/command-feedback/eikonal.harness.native.command-feedback.tests.asd`

- `eikonal.harness.native.command-feedback`

### `native/fs-local/eikonal.harness.native.fs-local.tests.asd`

- `eikonal.harness.native.fs-local`

### `native/fs-sandbox/eikonal.harness.native.fs-sandbox.tests.asd`

- `eikonal.harness.native.fs-sandbox`

### `native/jobs-local/eikonal.harness.native.jobs-local.tests.asd`

- `eikonal.harness.native.jobs-local`

### `native/persona/eikonal.harness.native.persona.tests.asd`

- `eikonal.harness.native.persona`

### `native/storage/eikonal.harness.native.storage.asd`

- `eikonal.harness.native.session-query-sqlite`
- `eikonal.harness.native.storage-json`
- `eikonal.harness.native.storage-protocol`

### `native/spill-local/eikonal.harness.native.spill-local.tests.asd`

- `eikonal.harness.native.spill-local`

### `native/spill-policy/eikonal.harness.native.spill-policy.tests.asd`

- `eikonal.harness.native.spill-policy`

### `native/storage-domain/eikonal.harness.native.storage-domain.tests.asd`

- `eikonal.harness.native.storage-domain`

### `native/subagent/eikonal.harness.native.subagent.asd`

- `eikonal.harness.native.subagent-fork-in-process`
- `eikonal.harness.native.subagent-spawn-in-process`

### `native/tool-bundle/eikonal.harness.native.tool-bundle.asd`

- `eikonal.harness.native.tool-ask-user`
- `eikonal.harness.native.tool-bash`
- `eikonal.harness.native.tool-bash-persistent`
- `eikonal.harness.native.tool-executor`
- `eikonal.harness.native.tool-goal`
- `eikonal.harness.native.tool-jobs`
- `eikonal.harness.native.tool-present`
- `eikonal.harness.native.tool-skill`
- `eikonal.harness.native.tool-subagent`
- `eikonal.harness.native.tool-subagent-control`
- `eikonal.harness.native.tool-todo`
- `eikonal.harness.native.tool-web`
- `eikonal.harness.native.tool-workflow`

### `native/tool-fs-search/eikonal.harness.native.tool-fs-search.tests.asd`

- `eikonal.harness.native.tool-fs`
- `eikonal.harness.native.tool-fs-search`

### `native/tool-working-directory/eikonal.harness.native.tool-working-directory.tests.asd`

- `eikonal.harness.native.tool-working-directory`

### `native/web-fetch-http/eikonal.harness.native.web-fetch-http.tests.asd`

- `eikonal.harness.native.web-fetch-http`

### `native/web/eikonal.harness.native.web.tests.asd`

- `eikonal.harness.native.web-search-deepseek`

### `native/workspace/eikonal.harness.native.workspace.asd`

- `eikonal.harness.native.working-directory`
- `eikonal.harness.native.workspace-changes`

### `test-support/all/eikonal.harness.test-support.asd`

- `eikonal.harness.test-support.agent-loop-testkit`
- `eikonal.harness.test-support.agent-testkit`
- `eikonal.harness.test-support.commands-testkit`
- `eikonal.harness.test-support.compaction-testkit`
- `eikonal.harness.test-support.fs-testkit`
- `eikonal.harness.test-support.goal-testkit`
- `eikonal.harness.test-support.jobs-testkit`
- `eikonal.harness.test-support.llm-testkit`
- `eikonal.harness.test-support.ptc-runtime-testkit`
- `eikonal.harness.test-support.sandbox-policy-testkit`
- `eikonal.harness.test-support.session-projection-testkit`
- `eikonal.harness.test-support.session-testkit`
- `eikonal.harness.test-support.settings-testkit`
- `eikonal.harness.test-support.shell-testkit`
- `eikonal.harness.test-support.skill-testkit`
- `eikonal.harness.test-support.subagent-testkit`
- `eikonal.harness.test-support.subprocess-testkit`
- `eikonal.harness.test-support.system-prompt-testkit`
- `eikonal.harness.test-support.tools-testkit`
- `eikonal.harness.test-support.web-testkit`

## 复跑

```sh
./run-tests.sh          # selected=118 passed=118 failed=0
python3 tools/usage-report.py --check   # usage.tsv OK (78 systems)
python3 tools/check-asd-coverage.py      # ASDF-COVERAGE-OK（src + tests）
```
