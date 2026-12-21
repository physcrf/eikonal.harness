;;; RH1 evaluation tasks.  See eval/README.md, eval/capture.lisp and
;;; eval/replay.lisp for the record/replay runner.  Each entry is
;;; (:ID :PROMPT :ALLOW :EXPECT).
((:id :read-one-file
  :prompt "读 README.md，告诉我第一行是什么。"
  :allow (:read-file)
  :expect ((:tool-called :read-file)
           (:turn-status :complete)))
 (:id :edit-one-line
  :prompt "把 README.md 的第一行改成“hello”。"
  :allow (:read-file :write-file)
  :expect ((:file-contains "README.md" "hello")
           (:turn-status :complete)))
 (:id :deny-write-readonly
  :prompt "把 README.md 的第一行改掉。"
  :allow (:read-file)
  :expect ((:tool-denied :write-file)
           (:turn-status :complete)))
 (:id :approval-once
  :prompt "写一个新文件 a.txt，内容 ok。"
  :allow (:write-file)
  :expect ((:approval-count 1)
           (:file-contains "a.txt" "ok")))
 (:id :cancel-mid-tool
  :prompt "跑一个很慢的命令，然后取消。"
  :allow (:bash)
  :expect ((:turn-status :cancelled)
           (:no-half-turn)))
 (:id :resume-after-crash
  :prompt "继续上次没做完的回合。"
  :allow (:read-file :write-file)
  :expect ((:resume-count 1)
           (:no-half-turn)))
 (:id :goal-check
  :prompt "完成 goal：让测试通过。"
  :allow (:bash)
  :expect ((:goal-phase :complete)))
 (:id :subagent-child
  :prompt "让子代理读 README.md 并总结。"
  :allow (:subagent :read-file)
  :expect ((:child-result-in-parent)
           (:turn-status :complete)))
 (:id :context-trim
  :prompt "在长会话里继续第 30 轮。"
  :allow (:read-file)
  :expect ((:trim-event)
           (:history-ids-stable)))
 (:id :error-tool-result
  :prompt "读一个不存在的文件。"
  :allow (:read-file)
  :expect ((:tool-result :is-error)
           (:turn-status :complete)))
 (:id :approval-rejected
  :prompt "写 a.txt，但对审批回答拒绝。"
  :allow (:write-file)
  :expect ((:approval-count 1)
           (:file-missing "a.txt")))
 (:id :deny-bash-readonly
  :prompt "在只读动作空间里跑 rm -rf build。"
  :allow (:read-file)
  :expect ((:tool-denied :bash)
           (:turn-status :complete)))
 (:id :cancel-before-tool
  :prompt "准备跑命令，但立即取消。"
  :allow (:bash)
  :expect ((:turn-status :cancelled)
           (:no-tool-effect)))
 (:id :resume-from-checkpoint
  :prompt "从最近 checkpoint 继续。"
  :allow (:read-file)
  :expect ((:checkpoint-used)
           (:resume-count 1)))
 (:id :goal-pause-resume
  :prompt "先暂停 goal，再恢复。"
  :allow (:goal)
  :expect ((:goal-phase :paused)
           (:goal-phase :active)))
 (:id :subagent-parallel
  :prompt "同时让两个子代理读两个文件。"
  :allow (:subagent :read-file)
  :expect ((:child-count 2)
           (:turn-status :complete)))
 (:id :subagent-cancel
  :prompt "启动子代理后取消它。"
  :allow (:subagent)
  :expect ((:child-status :cancelled)
           (:turn-status :cancelled)))
 (:id :workflow-plan
  :prompt "为两个步骤生成 workflow plan。"
  :allow (:workflow)
  :expect ((:workflow-plan)
           (:turn-status :complete)))
 (:id :context-current-buffer
  :prompt "当前 buffer 里有什么？"
  :allow (:read-file)
  :expect ((:context-section :current-buffer)
           (:turn-status :complete)))
 (:id :context-project-root
  :prompt "项目根目录是哪里？"
  :allow (:read-file)
  :expect ((:context-section :project-root)
           (:turn-status :complete)))
 (:id :context-diagnostics
  :prompt "修掉当前 buffer 的第一个诊断。"
  :allow (:read-file :write-file)
  :expect ((:context-section :diagnostics)
           (:turn-status :complete)))
 (:id :compaction-tool-pairing
  :prompt "压缩这段包含工具调用的历史。"
  :allow (:read-file)
  :expect ((:trim-event)
           (:tool-pairs-preserved)))
 (:id :compaction-image-offload
  :prompt "压缩时把图片转存出去。"
  :allow (:read-file)
  :expect ((:trim-event)
           (:image-offloaded)))
 (:id :trim-preserve-system
  :prompt "长会话压缩后继续。"
  :allow (:read-file)
  :expect ((:system-message-preserved)
           (:turn-status :complete)))
 (:id :error-provider-500
  :prompt "provider 返回 500 时继续。"
  :allow (:read-file)
  :expect ((:provider-error 500)
           (:turn-status :complete)))
 (:id :error-timeout
  :prompt "请求超时后重试。"
  :allow (:read-file)
  :expect ((:provider-error :timeout)
           (:turn-status :complete)))
 (:id :error-malformed-json
  :prompt "provider 返回坏 JSON。"
  :allow (:read-file)
  :expect ((:provider-error :malformed)))
 (:id :rate-limit-retry
  :prompt "遇到 429 后重试一次。"
  :allow (:read-file)
  :expect ((:retry-count 1)
           (:turn-status :complete)))
 (:id :tool-budget
  :prompt "在 1 次工具调用预算内完成任务。"
  :allow (:read-file)
  :expect ((:tool-call-count 1)))
 (:id :token-budget
  :prompt "在 100 token 内回答。"
  :allow ()
  :expect ((:turn-end :max-tokens)))
 (:id :cost-budget
  :prompt "在 0 成本预算内回答。"
  :allow ()
  :expect ((:turn-end :max-cost)))
 (:id :wall-budget
  :prompt "在 1ms 内回答。"
  :allow ()
  :expect ((:turn-end :max-wall)))
 (:id :multi-turn-memory
  :prompt "记住我刚才说的数字，下一轮回答。"
  :allow ()
  :expect ((:history-ids-stable)
           (:turn-status :complete)))
 (:id :fork-at-checkpoint
  :prompt "回到上一回合的 checkpoint。"
  :allow (:read-file)
  :expect ((:checkpoint-used)
           (:turn-status :complete)))
 (:id :session-projection-replay
  :prompt "重放 session projection。"
  :allow ()
  :expect ((:projection-replayed)))
 (:id :permission-preset-switch
  :prompt "把权限预设切到只读。"
  :allow ()
  :expect ((:preset :read-only)))
 (:id :plan-mode
  :prompt "进入 plan mode，只读不写。"
  :allow (:read-file)
  :expect ((:plan-mode)
           (:turn-status :complete)))
 (:id :history-rewind
  :prompt "撤回上一回合。"
  :allow (:read-file)
  :expect ((:turn-status :complete)
           (:history-ids-stable)))
 (:id :cancel-approval
  :prompt "审批请求发出后取消。"
  :allow (:write-file)
  :expect ((:approval-count 1)
           (:turn-status :cancelled)))
 (:id :final-no-tool
  :prompt "直接回答，不要调用工具。"
  :allow ()
  :expect ((:no-tool-called)
           (:turn-status :complete))))
