;;; RH1 evaluation tasks.  See eval/README.md for the (not yet implemented)
;;; record/replay runner.  Each entry is (:ID :PROMPT :ALLOW :EXPECT).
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
           (:turn-status :complete))))
