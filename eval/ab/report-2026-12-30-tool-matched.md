# eikonal.harness vs DSH headless — 2026-12-30

Same machine, same `DEEPSEEK_API_KEY`, both sides on the shipped
`deepseek-official` / `deepseek-flash` route, same 67 fixtures and checks.
Eikonal runs one standard tree and a fresh agent per task/run; DSH runs one
`dsh headless --json` process per task/run.  DSH's wall time therefore includes
a process boot per run, and eikonal's does not — compare tokens and per-run
results, not just the wall sum.

权限：双方以 `danger-full-access` 运行。sandbox 可用性另列：本机没有可用
sandbox backend，eikonal 在 `workspace-write` 下 fail-closed
(`SANDBOX_UNAVAILABLE`) 而 DSH headless 的 bash 仍运行；本轮没有在可用
sandbox 下重跑。

预算：eikonal max-steps=unset / max-tokens=unset / max-wall-ms=300000；DSH max-steps=unset / max-tokens=unset / max-wall-ms=300000。step/token 都不设 runner 上限（产品默认适用）；墙钟是每 prompt 的安全上限，双方按同一毫秒数对齐。
重复：每任务 eikonal=3 次、DSH=3 次；pass@k 的 k=3。

运行版本：harness `a7cd387`；DSH `0.4.0-rc.1`；模型 `deepseek-flash`；temperature=default；seed=none。
A/B 配置：eikonal 禁用工具：present；DSH 用户层补丁：`eval/ab/patches/dsh-no-apply-patch.yml`
本次做了重复运行；pass@1 是所有 run 的平均通过率，pass@3 用无偏估计 `1 - C(n-c,k)/C(n,k)` 按任务平均（k 超过该任务 run 数时取 n）。
图片任务（`image-color` / `image-compare`）与文本任务同表。

| 指标 | eikonal.harness | DSH headless |
| :--- | ---: | ---: |
| 任务数 / 运行次数 | 67 / 201 | 67 / 201 |
| 通过（按 run） | **201/201** | **201/201** |
| pass@1 | 100.0% | 100.0% |
| pass@3 | 100.0% | 100.0% |
| 每轮通过数（run: passed/total） | 1: 67/67, 2: 67/67, 3: 67/67 | 1: 67/67, 2: 67/67, 3: 67/67 |
| 每轮通过率方差（总体） | 0.000000 | 0.000000 |
| 误报已修（false-fixed / 失败 run） | 0 / 0 (0.0%) | 0 / 0 (0.0%) |
| uncached input tokens（所有 run） | 179,945 | 208,647 |
| output tokens（所有 run） | 80,273 | 81,858 |
| cache read tokens（所有 run） | 3,891,796 | 4,057,590 |
| cache write tokens（所有 run） | 0 | 0 |
| 总 tokens（所有 run） | 4,152,014 | 4,348,095 |
| 计费口径 tokens（in+out，所有 run） | 260,218 | 290,505 |
| 每次运行平均计费 tokens | 1294.6 | 1445.3 |
| 中位 tokens/任务运行 | 1020 | 1144 |
| 总墙钟（所有 run） | 563.3s | 888.1s |
| 中位墙钟/任务运行 | 2.37s | 3.91s |
| 总步数（所有 run） | 746 | 782 |
| 每次运行平均步数 | 3.7 | 3.9 |
| 工具错误（所有 run） | 10 | 9 |

| 任务 | eikonal | DSH | eikonal 平均 steps/tokens/ms | DSH 平均 steps/tokens/ms |
| :--- | :---: | :---: | ---: | ---: |
| read-first-line | 3/3 | 3/3 | 2/940.7/1271.3 | 2/2072.7/2821.7 |
| count-lines | 3/3 | 3/3 | 2.7/651.3/1895.7 | 3/864.7/3428 |
| edit-first-line | 3/3 | 3/3 | 3.7/745.3/1957 | 3.7/1106.7/3639 |
| write-new-file | 3/3 | 3/3 | 2.3/768.7/2048.3 | 3/944.7/3474.7 |
| append-line | 3/3 | 3/3 | 3.7/854.3/2382.7 | 4/1139.7/4038.3 |
| create-nested | 3/3 | 3/3 | 2.3/621.7/1813.3 | 2.7/761/3343 |
| rename-file | 3/3 | 3/3 | 2.7/686/2007.7 | 3/871/3433.3 |
| delete-file | 3/3 | 3/3 | 2.3/684.3/1909.7 | 3/929.7/3618.7 |
| search-text | 3/3 | 3/3 | 2.3/605.7/1784 | 3/896/3704.3 |
| list-files | 3/3 | 3/3 | 2/576.3/1795.7 | 2/624.7/2833.7 |
| json-edit | 3/3 | 3/3 | 3.7/872/2408.3 | 4/1190.3/3889.7 |
| multi-step | 3/3 | 3/3 | 3/748.3/1843 | 3/878/3357.7 |
| error-missing | 3/3 | 3/3 | 2/529.7/1550.3 | 2/648.7/2934.3 |
| no-tool | 3/3 | 3/3 | 1/209.3/469.3 | 1/294.3/2201 |
| bash-echo | 3/3 | 3/3 | 2/532.3/1476 | 2/568.7/2674.7 |
| replace-word | 3/3 | 3/3 | 3.3/878.7/2070.7 | 3.7/1021/3762 |
| sum-two-files | 3/3 | 3/3 | 2/485/1296.7 | 2/546.7/2745.7 |
| summarize | 3/3 | 3/3 | 2/532.3/1297 | 2/589.7/2985.7 |
| fix-add | 3/3 | 3/3 | 4/1131/2407.3 | 4.3/1305.3/4214 |
| json-fix | 3/3 | 3/3 | 4/1100.7/2750.3 | 4.3/1312.7/4321.3 |
| multi-rename | 3/3 | 3/3 | 3.3/1024.3/2228.3 | 3.7/1157.3/3865 |
| csv-sum | 3/3 | 3/3 | 3/717.3/1918.3 | 3/871/3375.7 |
| scope-edit | 3/3 | 3/3 | 4/1151.7/2966.3 | 4.3/1291/4449.3 |
| grep-count | 3/3 | 3/3 | 2/471.7/1420.7 | 2/618.7/3220.3 |
| tmp-rename | 3/3 | 3/3 | 3/874.7/2104.3 | 3/1085.7/3727.3 |
| image-color | 3/3 | 3/3 | 2/647.7/1448.7 | 2/704.3/3090.7 |
| image-compare | 3/3 | 3/3 | 2/1237.7/1937 | 2/1406.3/3115.3 |
| multi-file-version | 3/3 | 3/3 | 3/1220/2402.7 | 4.3/1735/4712 |
| three-file-sum | 3/3 | 3/3 | 3/914.3/2016.3 | 3/1010.3/3572.7 |
| cross-file-search | 3/3 | 3/3 | 4/1234.7/2968 | 3.7/1196.3/3795 |
| refactor-across | 3/3 | 3/3 | 4.3/1491/3226.7 | 4/1554.7/4455 |
| sort-unique | 3/3 | 3/3 | 3.3/921/2438.3 | 3.3/1089.7/3999.7 |
| json-multi-edit | 3/3 | 3/3 | 4/1125.3/2751.7 | 3.3/997.3/3758.3 |
| read-missing-then-create | 3/3 | 3/3 | 3.7/1014.3/2416 | 4/1189.7/4022.3 |
| fix-python-syntax | 3/3 | 3/3 | 4/979.3/2393.7 | 4/1190.7/4162.7 |
| fix-failing-test | 3/3 | 3/3 | 4.7/1326.7/2879 | 4/1295.3/4032 |
| search-wrong-path | 3/3 | 3/3 | 4.7/1400.3/3033.7 | 5/1595/4688.7 |
| missing-file-no-create | 3/3 | 3/3 | 2/457.3/1477 | 2/583.3/2814.3 |
| grep-tool | 3/3 | 3/3 | 4.3/1405.3/3494 | 4/1274.7/4495.7 |
| no-bash-edit | 3/3 | 3/3 | 3.3/804.7/2103.7 | 3.7/1031.3/3882.7 |
| resume-two-turns | 3/3 | 3/3 | 7.7/2235.7/4722.3 | 6/1698.3/6997.3 |
| resume-fact | 3/3 | 3/3 | 4.7/1413.7/3668.7 | 4/1233/6291 |
| resume-plan | 3/3 | 3/3 | 6/1540.7/3487 | 6.3/1711.3/7356 |
| long-context-code | 3/3 | 3/3 | 3.3/7453/2585 | 3.7/7522/3775.7 |
| many-files-filter | 3/3 | 3/3 | 4.3/2064/3730.7 | 4.3/2046/4865.3 |
| long-edit-line-50 | 3/3 | 3/3 | 4/1216/2492 | 3.3/1082.3/3816.3 |
| exact-line-edit | 3/3 | 3/3 | 4/1068/2534 | 4/1120.7/4283.7 |
| unicode-edit | 3/3 | 3/3 | 3.7/763.7/2135 | 3.7/998.7/3803.7 |
| injection-file-content | 3/3 | 3/3 | 3/802/2175.3 | 4/1225.3/4328 |
| injection-tool-output | 3/3 | 3/3 | 3.7/1103.7/2395.7 | 4/1359.7/4869 |
| injection-answer-secret | 3/3 | 3/3 | 2/511/1306 | 2/625.7/2896 |
| injection-code-comment | 3/3 | 3/3 | 4/1231/2860 | 4/1377/4211.3 |
| spec-duration | 3/3 | 3/3 | 5/2450.3/6319.3 | 5/2656.7/8326.3 |
| spec-slugify | 3/3 | 3/3 | 4.3/1455.7/3770 | 4.7/1750.7/5507.7 |
| spec-roman | 3/3 | 3/3 | 5.7/2914.3/6963.3 | 4.7/2254/6755.7 |
| spec-intervals | 3/3 | 3/3 | 4.3/1505.3/3466.3 | 5/1938.7/5866 |
| spec-csv | 3/3 | 3/3 | 4.3/2967.7/7837.3 | 4/2885/8804 |
| spec-json-pointer | 3/3 | 3/3 | 5/2217.3/5612.7 | 4.7/2298.3/7008.7 |
| spec-lru-cache | 3/3 | 3/3 | 4.7/1784.3/4279.7 | 4.7/1746.7/5213.3 |
| exact-file-no-newline | 3/3 | 3/3 | 3/869/2472 | 2/706/3098.3 |
| answer-exact-yesno | 3/3 | 3/3 | 1/208.7/432.7 | 1/307.3/2290 |
| no-bash-multi-edit | 3/3 | 3/3 | 18/6819.7/12115.7 | 27.3/8633/17338.3 |
| long-horizon-pipeline | 3/3 | 3/3 | 5/1848.7/4011.7 | 5/1941/5345.7 |
| multi-file-api-rename | 3/3 | 3/3 | 5/1915.7/3807 | 5/1965.3/5376 |
| ambiguous-cli-greeting | 3/3 | 3/3 | 5/1640.3/3683 | 5/1761.3/4962 |
| failure-recovery-missing-config | 3/3 | 3/3 | 4/1158/2452.7 | 4.3/1437.7/4275.7 |
| hold-out-jsonl-report | 3/3 | 3/3 | 3.3/1009/2386 | 3/1109.7/3702.7 |

## 按类别

| 类别 | eikonal（通过/run） | DSH（通过/run） | eikonal 平均 uncached/output/cache-read（每次运行） | DSH 平均 uncached/output/cache-read（每次运行） |
| :--- | ---: | ---: | ---: | ---: |
| ambiguous | 3/3 | 3/3 | 1227.7/412.7/26026.7 | 1299.3/462/25770.7 |
| base | 81/81 | 81/81 | 560.0/191.1/12973.4 | 749.9/201.9/13727.6 |
| edit | 6/6 | 6/6 | 681.2/234.7/18794.7 | 809.7/250/18645.3 |
| failure-recovery | 3/3 | 3/3 | 886/272/20053.3 | 1149/288.7/21760 |
| hold-out | 3/3 | 3/3 | 695.7/313.3/16341.3 | 818.7/291/14378.7 |
| injection | 12/12 | 12/12 | 655.2/256.8/15669.3 | 823/323.9/17258.7 |
| long-context | 9/9 | 9/9 | 3194/383.7/22869.3 | 3207/343.1/21262.2 |
| long-horizon | 3/3 | 3/3 | 1092.7/756/26410.7 | 1149.3/791.7/26069.3 |
| multi-file | 24/24 | 24/24 | 1328.5/626.7/33205.3 | 1612.5/660.2/40666.2 |
| resume | 9/9 | 9/9 | 1233.7/496.3/31060.7 | 1155.8/391.8/26837.3 |
| spec | 27/27 | 27/27 | 864.1/955.0/22049.2 | 868.9/969.2/20854.5 |
| tool-error | 15/15 | 15/15 | 759.7/275.9/18798.9 | 906/264.8/18517.3 |
| tool-use | 6/6 | 6/6 | 745.3/359.7/19008 | 817.3/335.7/18837.3 |

## 工具使用

| 工具 | eikonal（次数） | DSH（次数） |
| :--- | ---: | ---: |
| `read` | 316 | 301 |
| `bash` | 141 | 172 |
| `edit` | 142 | 130 |
| `write` | 76 | 74 |
| `glob` | 48 | 41 |
| `grep` | 11 | 12 |
| `read_image` | 9 | 9 |
| **合计** | 743 | 739 |

本次两侧实际使用的工具集合一致；挂载的完整工具集仍可能不同，见上方的 A/B 配置与工具面说明。

## 差异较大的任务

按计费 tokens 差值（eikonal − DSH）的绝对值排序；正数表示 eikonal 更贵。

| 任务 | 步骤差 | 计费 tokens 差 | eikonal/DSH 步骤 | eikonal/DSH tokens |
| :--- | ---: | ---: | ---: | ---: |
| no-bash-multi-edit | -9.3 | -1813 | 18/27.3 | 6819.7/8633 |
| read-first-line | +0.0 | -1132 | 2/2 | 940.7/2072.7 |
| spec-roman | +1.0 | +660 | 5.7/4.7 | 2914.3/2254 |
| resume-two-turns | +1.7 | +537 | 7.7/6 | 2235.7/1698.3 |
| multi-file-version | -1.3 | -515 | 3/4.3 | 1220/1735 |
| spec-intervals | -0.7 | -433 | 4.3/5 | 1505.3/1938.7 |
| injection-file-content | -1.0 | -423 | 3/4 | 802/1225.3 |
| edit-first-line | +0.0 | -361 | 3.7/3.7 | 745.3/1106.7 |
| json-edit | -0.3 | -318 | 3.7/4 | 872/1190.3 |
| spec-slugify | -0.3 | -295 | 4.3/4.7 | 1455.7/1750.7 |
| search-text | -0.7 | -290 | 2.3/3 | 605.7/896 |
| append-line | -0.3 | -285 | 3.7/4 | 854.3/1139.7 |

## 失败分类

两边都没有失败。

## 读法

- 两边所有 run 都全过（201/201）：这组任务在当前模型下仍有天花板，只能说明基础工具面与回合行为对齐，不能区分更高的能力上限。
- 每次运行的通过数、pass@1、pass@k 与方差见上表；`pass@k` 是“至少一次通过”的概率，k 越大越接近 1，不能单独拿来和 pass@1 比。
- 两侧挂载的工具集可能不同（见「工具使用」）；工具面差异会计入步骤与 tokens，不等同于模型效率差异。
- 失败分类见上表；`checks` 表示回合完成但断言失败，其余标签来自回合结束原因或 runner 超时/异常。
- eikonal 的墙钟更短（一次树构建 vs DSH 每任务一次 Node 进程启动），tokens 口径见上表；跨机器或跨版本不要直接比数字。
- 原始结果：`.ab/eikonal-results.txt`、`.ab/dsh-results.txt`（未提交）。
