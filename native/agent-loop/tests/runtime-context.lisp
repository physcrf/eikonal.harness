;;;; runtime-context.lisp --- the retained runtime-context snapshot
;;;;
;;;; One test per upstream `it' in `runtime-context.spec.ts'.  What the projection
;;;; owes its caller: it restores the newest owned snapshot that still has a
;;;; surface node, it answers a candidate only when the rendered context actually
;;;; differs, and it follows the session it was built for and no other.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

(test restores-the-latest-visible-owned-snapshot-and-ignores-other-sessions
  (let* ((ctx (full-ctx))
         (session (create-session ctx "runtime-context-replay"))
         (retained (session-append session :user/message
                                   (user-text "retained" :kind :runtime-context)
                                   :surface-op :append))
         (shadowed (session-append session :user/message
                                   (user-text "shadowed" :kind :runtime-context)
                                   :surface-op :append)))
    ;; A compaction summary replaces the shadowed owned snapshot: it is no longer
    ;; a surface node, so the restore must skip it and take the surviving one.
    (session-append session :user/message
                    (user-text "summary" :plugin "test-compaction")
                    :surface-op (make-replace-surface-op (event-seq shadowed)
                                                         (event-seq shadowed))
                    :source-event-seqs (vector (event-seq shadowed)))
    (let ((projection (make-runtime-context-projection ctx session)))
      (is (find (event-seq retained)
                (surface-manager-nodes (session-surface session))
                :test #'eql))
      ;; The rendered context still says what the retained snapshot said.
      (is (null (runtime-context-projection-project projection "retained" (vector))))
      (let ((message (runtime-context-projection-project
                      projection "next"
                      (vector (list :name "sandbox:policy" :text "policy")))))
        (is (same (list :kind :runtime-context
                        :form :snapshot
                        :sections (vector (list :name "sandbox:policy" :text "policy")))
                  (message-source message))))
      ;; A later owned message on ANOTHER session must not move this projection.
      (let ((other (create-session ctx "runtime-context-other")))
        (session-append other :user/message
                        (user-text "other" :kind :runtime-context)
                        :surface-op :append)
        (is (null (runtime-context-projection-project projection "retained" (vector))))))))
