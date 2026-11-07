;;;; state.lisp --- baseline session state and the version cache
;;;;
;;;; The state unit of agent-instructions.spec.ts: `baselineInstructionState',
;;;; the retained/applied version updates, and the session isolation of the cache.
;;;; `reconcileInstructionContext's own provider-driven cases live in the spec's
;;;; `dynamic nested workspace context injection' block; those that need the
;;;; agent-loop testkit are ported in `nested.lisp', and the rest of that block's
;;;; reconciliation cases are reached here through the plugin's pre-step injection
;;;; cases (see injection.lisp).

(in-package #:eikonal.harness.context.agent-instructions/tests)

(in-suite agent-instructions-suite)

(test baseline-instruction-state-builds-changes-and-version-entries
  (let* ((files (list (list :absolute-path "/repo/AGENTS.md" :display-path "AGENTS.md"
                            :content "root" :version "v1")
                      (list :absolute-path "/repo/pkg/AGENTS.md" :display-path "pkg/AGENTS.md"
                            :content "leaf")))
         (state (baseline-instruction-state files)))
    (is (equal (list (candidate-scope-key "." "AGENTS.md")
                     (candidate-scope-key "pkg" "AGENTS.md"))
               (getf state :changes-order)))
    (let ((change (gethash (candidate-scope-key "." "AGENTS.md") (getf state :changes))))
      (is (eq :set (getf change :action)))
      (is (equal "AGENTS.md" (getf change :path)))
      (is (equal (instruction-content-sha1 "root") (getf change :digest))))
    (let ((version (gethash (candidate-scope-key "." "AGENTS.md") (getf state :versions))))
      (is (string= "v1" (getf version :version)))
      (is (equal (instruction-content-sha1 "root") (getf version :digest)))
      (is (equal (trimmed-instruction-digest "root") (getf version :trimmed-digest))))
    (is (null (gethash (candidate-scope-key "pkg" "AGENTS.md") (getf state :versions))))))

(test retains-only-cache-updates-a-rendered-change-represents
  (let* ((change-a (list :action :set :scope "a" :path "p" :digest "d"))
         (change-b (list :action :set :scope "b" :path "q" :digest "e"))
         (updates (list (list :change change-a :state (list :path "p"))
                        (list :change change-b :state (list :path "q"))))
         (retained (retained-instruction-version-updates updates (list change-a))))
    (is (= 1 (length retained)))
    (is (eq change-a (getf (first retained) :change)))))

(test apply-instruction-version-updates-sets-then-deletes-and-drops-an-empty-cache
  (let* ((agent (make-agent "/x"))
         (session (agent-session agent))
         (cache (instruction-version-cache))
         (change (list :action :set :scope "s" :path "p" :digest "d")))
    (apply-instruction-version-updates
     session (list (list :change change :state (list :path "p"))) cache)
    (is (hash-table-p (gethash session cache)))
    (is (= 1 (hash-table-count (gethash session cache))))
    (apply-instruction-version-updates session (list (list :change change)) cache)
    (is (null (gethash session cache)))))

(test a-version-cache-is-session-isolated
  (let* ((first (agent-session (make-agent "/x")))
         (second (agent-session (make-agent "/y")))
         (cache (instruction-version-cache))
         (change (list :action :set :scope "s" :path "p" :digest "d")))
    (apply-instruction-version-updates first (list (list :change change :state (list :path "p"))) cache)
    (is (hash-table-p (gethash first cache)))
    (is (null (gethash second cache)))))
