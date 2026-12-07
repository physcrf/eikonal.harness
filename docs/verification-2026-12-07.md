# 验证记录 · 2026-12-07

> 本页只记**实际跑过**的命令与数字；不是门禁。RH1 计划见
> [`replan-2026-12.md`](replan-2026-12.md)。

## 全量

```
HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=113 passed=113 failed=0 ===
```

（在 event-name/API/context-service 改动之后复跑；合并 test-support 后测试系统合并，selected 从 160 降到 120（全绿），仍全绿。API/context/registry 的合并套件按
`asdf:test-system` 单独跑。）

退出 0。包含生产系统 + 各 `/tests` 套件；不含 image 构建、bench-native。
真 bwrap 红队 `tools/red-team-sandbox.sh` 在本机 **SKIP**（无法创建 user
namespace）；argv 由 sandbox-local/tests 钉住。

## RH1 切片

| 切片 | 证据 |
| :--- | :--- |
| RH1.0 定标 | 初始 `usage-report --check` 184 系统；doc-drift OK；tag `port-freeze-2026-12` |
| RH1.1 预算 | boot.turn/tests 68 checks；agent-loop/tests 2542 checks（四类零预算、100 回合 fuzz、abort/cancel 已有套件） |
| RH1.1 deadline | util.timeout 88 / timeout-policy 12 / native.tools 2235 checks；600s+20s 单一预算 |
| RH1.1 chaos | 挂死 dispatch body 组超时用例；100 回合 fuzz；fork 回滚 |
| RH1.2 事件名 | native.host/tests 189 checks；字符串事件名 type error |
| RH1.2 API | api/tests **155 + 10** checks；eikonal `code/chat/harness` 全走 API（`make api-only`）；system **78** |
| RH1.3 协议 | context-provider 测试并入 api/tests（10 checks）；编辑器 7 providers、`context-providers` 12/0 |
| RH1.4 边界 | sandbox-local/tests 91 checks；两档 bwrap 均 `--unshare-net`，无 `--share-net` |
| RH1.3 eval | 40 条真实录制；before 7/30/3、after 6/31/3；压缩 1650→338 |

## 已知 limits

- RH1.1：原地截断回滚不做（append-only，fork 回滚已可用）；OOM/子 agent 未单列混沌。
- RH1.3：3 条 `:context-section` 在标准树没有编辑器 context provider，保留 SKIP。
- RH1.4：真 bwrap 红队在本机 namespace 限制下 SKIP；approval 策略文档见 `docs/approval-policy.md`。


## RH1 收口快照（2026-12-07，system 78）

- `HOME=/home/crf ./run-tests.sh`：`selected=113 passed=113 failed=0`
- `eval/check-tasks.py`：`TASKS-OK: 40 unique tasks`
- `eval/replay.lisp`：before `7/30/3`，after `6/31/3`（40 条真实录制）
- 压缩保真：`before=1650 after=338 messages=20->4`
- `usage-report --check`：78 systems
- `check-doc-drift`：OK
