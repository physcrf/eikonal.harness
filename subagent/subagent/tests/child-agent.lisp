;;;; child-agent.lisp --- the resolved child Agent options
;;;;
;;;; Port of `packages/subagent/subagent/tests/child-agent.spec.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   An option set is a keyword-keyed plist
;;;;     `{ provider: 'parent-provider', … }' is
;;;;     `(:provider "parent-provider" …)', and the case compares whole plists, so
;;;;     the port's member order is part of the expectation — which is the same
;;;;     order the original's object literal states.
;;;;   `ReasoningEffortId(…)' is the identity
;;;;     The brand is a type-level device with no runtime counterpart, so an effort
;;;;     is the string the caller named.
;;;;   The latest request header is appended as a real header payload
;;;;     The original appends `{ header: { config: { … } }, reason: 'initial' }'
;;;;     through the session's own `append', and the port appends the same plist —
;;;;     the fold that resolves it is EIKONAL.HARNESS.CORE.SESSION's FOLD-REQUEST-HEADER.

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

(defun parent-agent ()
  "A parent agent carrying the route, effort, and token limit a child inherits."
  (let ((session (session-create "parent")))
    (make-instance 'agent
                   :id "parent"
                   :session session
                   :inbox nil
                   :ctx nil
                   :options (list :provider "parent-provider"
                                  :model "parent-model"
                                  :reasoning-effort "high"
                                  :max-tokens 512))))

(test inherits-the-parent-effort-while-the-exact-route-is-unchanged
  (is (equal (list :provider "parent-provider"
                   :model "parent-model"
                   :reasoning-effort "high"
                   :max-tokens 512
                   :subagent-depth 1)
             (resolve-child-agent-options (parent-agent) nil 1))))

(test clears-an-inherited-effort-when-the-child-route-changes
  (is (equal (list :provider "parent-provider"
                   :model "child-model"
                   :max-tokens 512
                   :subagent-depth 1)
             (resolve-child-agent-options (parent-agent)
                                          (list :model "child-model")
                                          1))))

(test keeps-an-explicit-child-effort-when-the-child-route-changes
  (is (equal (list :provider "child-provider"
                   :model "child-model"
                   :reasoning-effort "max"
                   :max-tokens 512
                   :subagent-depth 1)
             (resolve-child-agent-options
              (parent-agent)
              (list :provider "child-provider"
                    :model "child-model"
                    :reasoning-effort "max")
              1))))

(test inherits-the-latest-logged-request-selection-over-creation-time-values
  (let ((parent (parent-agent)))
    (session-append (agent-session parent) :request/header
                    (list :header (list :config (list :provider "current-provider"
                                                      :model "current-model"
                                                      :reasoning-effort "low"))
                          :reason :initial))
    (is (equal (list :provider "current-provider"
                     :model "current-model"
                     :reasoning-effort "low"
                     :max-tokens 512
                     :subagent-depth 1)
               (resolve-child-agent-options parent nil 1)))))
