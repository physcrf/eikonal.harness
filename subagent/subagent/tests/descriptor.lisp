;;;; descriptor.lisp --- the durable child descriptor
;;;;
;;;; Port of the `subagent descriptors' describe in
;;;; `packages/subagent/subagent/tests/service.spec.ts'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A payload is a keyword-keyed plist and its refusals name kebab-case members
;;;;     `{ version: 3, mode: 'continuable', agentProvider: 7 }' is
;;;;     `(:version 3 :mode :continuable :agent-provider 7)', and the sentence the
;;;;     port raises names the member the way the port spells it, so
;;;;     `agentProvider must be a string' is `agent-provider must be a string'.
;;;;   A JSON array is a vector
;;;;     `{ allow: ['read'] }' is `(:allow #(\"read\"))'.  A snapshot keeps the vector,
;;;;     because the JSON value model's array is a vector, while the fold answers the
;;;;     list PARSED-TOOL-FILTER rebuilds.
;;;;   An empty object is +EMPTY-OBJECT+
;;;;     `{}' is the marker this port's JSON model spells an empty object with, since
;;;;     NIL would be `false'.
;;;;   A non-JSON value is a symbol outside the boolean vocabulary
;;;;     `Symbol(\"not-json\")' is an ordinary symbol: the model admits T, NIL, and the
;;;;     null sentinel, so any other symbol is not losslessly serializable.

(in-package #:eikonal.harness.subagent.subagent/tests)

(in-suite subagent-suite)

;;; ---------------------------------------------------------------------------
;;; Snapshot and fold
;;; ---------------------------------------------------------------------------

(test the-descriptor-omits-absent-members-and-recovers-a-complete-payload
  (is (null (fold-subagent-descriptor (vector))))
  (let ((minimal (snapshot-subagent-descriptor (list :mode :one-shot
                                                     :provider "spawn"))))
    (is (equalp (list :version +subagent-descriptor-version+
                     :mode :one-shot
                     :provider "spawn")
               minimal))
    (is (equalp minimal (fold-subagent-descriptor
                        (vector (descriptor-event minimal))))))
  (is (equalp (list :version +subagent-descriptor-version+
                   :mode :one-shot
                   :provider "spawn"
                   :label "child work")
             (snapshot-subagent-descriptor (list :mode :one-shot
                                                 :provider "spawn"
                                                 :label "child work"))))
  (let ((complete (list :version +subagent-descriptor-version+
                        :mode :continuable
                        :provider "spawn"
                        :label "complete child"
                        :agent-provider "deepseek"
                        :agent-model "chat"
                        :agent-reasoning-effort "high"
                        :persona "reviewer"
                        ;; The snapshot keeps the array as a vector.
                        :tool-filter (list :allow (vector "read")
                                           :deny (vector "bash")))))
    (is (equalp complete
               (snapshot-subagent-descriptor
                (list :mode :continuable
                      :provider "spawn"
                      :label "complete child"
                      :agent-provider "deepseek"
                      :agent-model "chat"
                      :agent-reasoning-effort "high"
                      :persona "reviewer"
                      :tool-filter (list :allow (vector "read")
                                         :deny (vector "bash"))))))
    ;; The fold rebuilds the tool filter as lists.
    (is (equalp (list :version +subagent-descriptor-version+
                     :mode :continuable
                     :provider "spawn"
                     :label "complete child"
                     :agent-provider "deepseek"
                     :agent-model "chat"
                     :agent-reasoning-effort "high"
                     :persona "reviewer"
                     :tool-filter (list :allow '("read") :deny '("bash")))
               (fold-subagent-descriptor (vector (descriptor-event complete))))))
  (is (equalp (list :tool-filter (list :allow '("read")))
             (let ((descriptor
                     (fold-subagent-descriptor
                      (vector (descriptor-event
                               (list :version +subagent-descriptor-version+
                                     :mode :continuable
                                     :provider "spawn"
                                     :label "l"
                                     :tool-filter (list :allow (vector "read"))))))))
               (list :tool-filter (subagent-descriptor-tool-filter descriptor)))))
  (is (equalp (list :tool-filter (list :deny '("bash")))
             (let ((descriptor
                     (fold-subagent-descriptor
                      (vector (descriptor-event
                               (list :version +subagent-descriptor-version+
                                     :mode :continuable
                                     :provider "spawn"
                                     :label "l"
                                     :tool-filter (list :deny (vector "bash"))))))))
               (list :tool-filter (subagent-descriptor-tool-filter descriptor)))))
  (is (null (fold-subagent-descriptor
             (vector (descriptor-event (list :version (1+ +subagent-descriptor-version+)
                                             :provider "spawn"))))))
  (is (eq t (signalled-with
             "not losslessly JSON-serializable"
             (lambda ()
               (snapshot-subagent-descriptor
                (list :mode :continuable
                      :provider "spawn"
                      :label "bad"
                      :tool-filter (list :deny (vector 'not-json)))))))))

;;; ---------------------------------------------------------------------------
;;; Malformed persisted payloads
;;; ---------------------------------------------------------------------------

(defun descriptor-refusal (payload)
  "The sentence the fold raises for PAYLOAD, or NIL when it accepts it."
  (handler-case
      (progn (fold-subagent-descriptor (vector (descriptor-event payload))) nil)
    (error (condition) (princ-to-string condition))))

(defun refuses-descriptor-p (label payload detail)
  "Whether PAYLOAD is refused with DETAIL, reporting LABEL when it is not."
  (let ((refusal (descriptor-refusal payload)))
    (or (and refusal (search detail refusal) t)
        (progn
          (format *error-output* "~&~a: expected ~s, got ~s~%" label detail refusal)
          nil))))

(test rejects-malformed-persisted-descriptors
  (dolist (case
           (list
            (list "string payload" "invalid" "payload must be an object")
            (list "null payload" nil "payload must be an object")
            (list "array payload" (vector) "payload must be an object")
            (list "missing version" (list :provider "spawn") "version must be a number")
            (list "string version" (list :version "1" :provider "spawn")
                  "version must be a number")
            (list "missing mode" (list :version +subagent-descriptor-version+)
                  "mode must be \"one-shot\" or \"continuable\"")
            (list "invalid mode" (list :version +subagent-descriptor-version+
                                       :mode :later)
                  "mode must be \"one-shot\" or \"continuable\"")
            (list "unknown one-shot field"
                  (list :version +subagent-descriptor-version+ :mode :one-shot
                        :provider "spawn" :label "l" :persona "reviewer")
                  "payload has unknown field \"persona\"")
            (list "invalid one-shot label"
                  (list :version +subagent-descriptor-version+ :mode :one-shot
                        :provider "spawn" :label 7)
                  "label must be a string")
            (list "unknown payload field"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :extra t)
                  "payload has unknown field \"extra\"")
            (list "missing provider"
                  (list :version +subagent-descriptor-version+ :mode :continuable)
                  "provider must be a string")
            (list "missing label"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn")
                  "label must be a string")
            (list "invalid label"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :label 7)
                  "label must be a string")
            (list "invalid provider"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider 7)
                  "provider must be a string")
            (list "invalid agent provider"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :label "l" :agent-provider 7)
                  "agent-provider must be a string")
            (list "invalid agent model"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :label "l" :agent-model (vector))
                  "agent-model must be a string")
            (list "invalid agent reasoning effort"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :label "l" :agent-reasoning-effort 7)
                  "agent-reasoning-effort must be a string")
            (list "invalid persona"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :label "l" :persona +empty-object+)
                  "persona must be a string")
            (list "non-object tool filter"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :label "l" :tool-filter (vector))
                  "toolFilter must be an object")
            (list "unknown tool-filter field"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :label "l"
                        :tool-filter (list :except (vector "bash")))
                  "toolFilter has unknown field \"except\"")
            (list "empty tool filter"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :label "l" :tool-filter +empty-object+)
                  "toolFilter must declare allow and/or deny")
            (list "non-array allow list"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :label "l"
                        :tool-filter (list :allow "read"))
                  "toolFilter.allow must be an array of strings")
            (list "non-string deny item"
                  (list :version +subagent-descriptor-version+ :mode :continuable
                        :provider "spawn" :label "l"
                        :tool-filter (list :deny (vector 7)))
                  "toolFilter.deny must be an array of strings")))
    (destructuring-bind (label payload detail) case
      (is (refuses-descriptor-p label payload detail)))))

(test an-explicit-preset-survives-the-descriptor-round-trip
  (let* ((snapshot (snapshot-subagent-descriptor
                    (list :mode :continuable
                          :provider "spawn"
                          :label "focused child"
                          :agent-preset "focused")))
         (folded (fold-subagent-descriptor (vector (descriptor-event snapshot)))))
    (is (string= "focused" (subagent-descriptor-agent-preset snapshot)))
    (is (string= "focused" (subagent-descriptor-agent-preset folded)))
    ;; A descriptor that never recorded one keeps the member absent, so the child
    ;; inherits from its parent instead.
    (let ((inherited (snapshot-subagent-descriptor
                      (list :mode :continuable :provider "spawn" :label "plain"))))
      (is (not (member :agent-preset inherited)))
      (is (null (subagent-descriptor-agent-preset inherited))))))
