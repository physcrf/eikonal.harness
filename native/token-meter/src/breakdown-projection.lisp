;;;; breakdown-projection.lisp --- heuristic composition of the retained surface
;;;;
;;;; Port of `token-meter/src/breakdown-projection.ts'.  Positional entries
;;;; preserve system-prompt classification across replacements without retaining
;;;; historical messages; tools are priced from the latest request header.  No
;;;; route image pricing applies.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A retained node is a plist `(:SEQ :HEURISTIC-TOKENS :SYSTEM)'
;;;;     `{seq, heuristicTokens, system}' is plain-JSON checkpoint state, so it is
;;;;     a plist here; the two internal node generics in surface-fold.lisp read it
;;;;     the same way they read a priced node.
;;;;   The committed nodes vector is rebuilt, not mutated
;;;;     COMMIT-SURFACE-TOKENS answers the next vector, so the state carries that
;;;;     answer instead of an in-place array.

(in-package #:eikonal.harness.native.token-meter)

(alexandria:define-constant +context-breakdown-projection-key+ "contextBreakdown"
  :test #'equalp
  :documentation "The heuristic composition projection key.")

(defun %breakdown-nodes-schema ()
  "The retained-position array schema."
  (schemastery:schema-array
   (schemastery:schema-object
    (list :seq (schemastery:schema-natural)
          :heuristic-tokens (schemastery:schema-natural)
          :system (schemastery:schema-boolean)))))

(defun %breakdown-schema ()
  "The composition object schema."
  (schemastery:schema-object
   (list :system-tokens (schemastery:schema-natural)
         :tools-tokens (schemastery:schema-natural)
         :message-tokens (schemastery:schema-natural))))

(defparameter +context-breakdown-state-schema+
  (schemastery:schema-object
   (list :nodes (%breakdown-nodes-schema)
         :breakdown (%breakdown-schema)))
  "The context-breakdown unit's checkpoint: one compact entry per retained position.")

(defun %breakdown-apply (state event)
  "Fold one committed EVENT into the heuristic composition.

The last nonempty surviving system prompt in surface order is classified as system
tokens; every other visible price is a message price."
  (cond
    ((eq (event-type event) :request/header)
     (let ((tools (estimate-tools-tokens
                   (canonical-header (request-header-event-header event)))))
       (if (eql tools (getf (getf state :breakdown) :tools-tokens))
           state
           (list :nodes (getf state :nodes)
                 :breakdown (%with-key (getf state :breakdown)
                                       :tools-tokens tools)))))
    ((not (is-surface-event event)) state)
    (t
     (let* ((plan (plan-surface-tokens (getf state :nodes) event))
            (node (list :seq (event-seq event)
                        :heuristic-tokens (getf plan :tokens)
                        :system (eq (event-type event) :system/message)))
            (nodes (commit-surface-tokens (getf state :nodes)
                                          (%with-key plan :node node)))
            (system-tokens 0))
       (loop for retained across nodes
             when (and (getf retained :system)
                       (plusp (getf retained :heuristic-tokens)))
               do (setf system-tokens (getf retained :heuristic-tokens)))
       (let* ((old (getf state :breakdown))
              (message-tokens (+ (getf old :system-tokens)
                                 (getf old :message-tokens)
                                 (getf plan :delta-tokens)
                                 (- system-tokens))))
         (if (and (eql system-tokens (getf old :system-tokens))
                  (eql message-tokens (getf old :message-tokens)))
             (list :nodes nodes :breakdown old)
             (list :nodes nodes
                   :breakdown (list :system-tokens system-tokens
                                    :tools-tokens (getf old :tools-tokens)
                                    :message-tokens message-tokens))))))))

(defparameter +context-breakdown-projection-definition+
  (make-projection-definition
   :key +context-breakdown-projection-key+
   :state-schema +context-breakdown-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :nodes #()
                 :breakdown (list :system-tokens 0 :tools-tokens 0 :message-tokens 0)))
   :apply #'%breakdown-apply
   :wire-view-schema (%breakdown-schema)
   :wire-view (lambda (state) (getf state :breakdown))
   :state-version 5)
  "The `contextBreakdown' unit: the next request's heuristic composition.")
