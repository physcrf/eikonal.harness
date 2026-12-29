;;;; state.lisp --- baseline session state and the version cache
;;;;
;;;; The state unit of agent-instructions.spec.ts: `baselineInstructionState',
;;;; the retained/applied version updates, and the session isolation of the cache.
;;;; `reconcileInstructionContext's own provider-driven cases live in the spec's
;;;; `dynamic nested workspace context injection' block; those that need the
;;;; agent-loop testkit are ported in `nested.lisp', and the rest of that block's
;;;; reconciliation cases are reached here through the plugin's pre-step injection
;;;; cases (see injection.lisp).

(in-package #:eikonal.harness.native.agent-instructions/tests)

(in-suite agent-instructions-suite)

(test baseline-instruction-state-builds-changes-and-version-entries
  (let* ((files (list (make-loaded-instruction-file
                       :absolute-path "/repo/AGENTS.md" :display-path "AGENTS.md"
                       :content "root" :version "v1")
                      (make-loaded-instruction-file
                       :absolute-path "/repo/pkg/AGENTS.md"
                       :display-path "pkg/AGENTS.md"
                       :content "leaf")))
         (state (baseline-instruction-state files)))
    (is (equal (list (candidate-scope-key "." "AGENTS.md")
                     (candidate-scope-key "pkg" "AGENTS.md"))
               (instruction-baseline-state-changes-order state)))
    (let ((change (gethash (candidate-scope-key "." "AGENTS.md")
                           (instruction-baseline-state-changes state))))
      (is (eq :set (instruction-change-action change)))
      (is (equal "AGENTS.md" (instruction-change-path change)))
      (is (equal (instruction-content-sha1 "root")
                 (instruction-change-digest change))))
    (let ((version (gethash (candidate-scope-key "." "AGENTS.md")
                            (instruction-baseline-state-versions state))))
      (is (string= "v1" (instruction-version-state-version version)))
      (is (equal (instruction-content-sha1 "root")
                 (instruction-version-state-digest version)))
      (is (equal (trimmed-instruction-digest "root")
                 (instruction-version-state-trimmed-digest version))))
    (is (null (gethash (candidate-scope-key "pkg" "AGENTS.md")
                       (instruction-baseline-state-versions state))))))

(test retains-only-cache-updates-a-rendered-change-represents
  (let* ((change-a (make-instruction-change
                    :action :set :scope "a" :path "p" :digest "d"))
         (change-b (make-instruction-change
                    :action :set :scope "b" :path "q" :digest "e"))
         (updates (list (make-instruction-version-update
                         :change change-a
                         :state (make-instruction-version-state :path "p"))
                        (make-instruction-version-update
                         :change change-b
                         :state (make-instruction-version-state :path "q"))))
         (retained (retained-instruction-version-updates updates (list change-a))))
    (is (= 1 (length retained)))
    (is (eq change-a (instruction-version-update-change (first retained))))))

(test apply-instruction-version-updates-sets-then-deletes-and-drops-an-empty-cache
  (let* ((agent (make-agent "/x"))
         (session (agent-session agent))
         (cache (instruction-version-cache))
         (change (make-instruction-change
                  :action :set :scope "s" :path "p" :digest "d")))
    (apply-instruction-version-updates
     session
     (list (make-instruction-version-update
            :change change
            :state (make-instruction-version-state :path "p")))
     cache)
    (is (hash-table-p (gethash session cache)))
    (is (= 1 (hash-table-count (gethash session cache))))
    (apply-instruction-version-updates
     session (list (make-instruction-version-update :change change)) cache)
    (is (null (gethash session cache)))))

(test a-version-cache-is-session-isolated
  (let* ((first (agent-session (make-agent "/x")))
         (second (agent-session (make-agent "/y")))
         (cache (instruction-version-cache))
         (change (make-instruction-change
                  :action :set :scope "s" :path "p" :digest "d")))
    (apply-instruction-version-updates
     first
     (list (make-instruction-version-update
            :change change
            :state (make-instruction-version-state :path "p")))
     cache)
    (is (hash-table-p (gethash first cache)))
    (is (null (gethash second cache)))))
