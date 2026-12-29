;;;; tools.lisp --- the registry, its projections, and its execution pipeline
;;;;
;;;; One test per upstream `it' in `tools.spec.ts' that has a counterpart here.
;;;; That spec is 2827 lines and one hundred and forty-three cases, and three
;;;; families of them do not survive the port:
;;;;
;;;;   The cancellation races.
;;;;     About twenty cases abort a signal while a listener's promise is pending
;;;;     and assert which of the two won.  There is no event loop here — an abort
;;;;     can only be observed before a stage begins, or while that stage's own
;;;;     synchronous work runs (see INDEX.LISP's header) — so the races have no
;;;;     event to describe.  The canonical outcomes they pin are covered by the
;;;;     cases at the end of this file.
;;;;
;;;;   The object-model probes.
;;;;     A freezing assertion, an accessor that counts its reads, a `Map' or a
;;;;     class instance as arguments, a hostile thrown object whose `toString'
;;;;     traps, and `structuredClone''s nesting limit all describe JavaScript.  A
;;;;     plist has no getter, no freeze, and no prototype; the cases that WRITE
;;;;     such a value survive as the lossless-JSON cases below, and the ones that
;;;;     only observe the mechanism are named where they stood.
;;;;
;;;;   The type-level cases.
;;;;     `expectTypeOf' and `@ts-expect-error' assert what TypeScript infers from
;;;;     a literal; this port has no compile-time inference over one.
;;;;
;;;; The cases that remain are grouped as the spec groups them: the projections
;;;; and one plain call, the output contract and its projectors, the post-execute
;;;; decisions, the five waterfalls, the registration refusals, the definition
;;;; builder, and the canonical cancellations.

(in-package #:eikonal.harness.native.tools/tests)

(in-suite tools-suite)

;;; ---------------------------------------------------------------------------
;;; Fixtures
;;; ---------------------------------------------------------------------------

(defun echo-definition ()
  "The upstream `echoTool' fixture: one optional text parameter, one text block."
  (define-tool
    (list :name "echo"
          :description "echo arguments back"
          :parameters (list "text" (list "type" "string"))
          :output (list :schema (list "type" "string")
                        :render (lambda (args value)
                                  (declare (ignore args))
                                  (vector (list :type :text :text value))))
          :execute (lambda (args exec)
                     (declare (ignore exec))
                     (or (field args "text") "")))))

(defun echo-with (&key meta render output-schema execute finalize-content project-content)
  "The echo fixture with the named members replaced."
  (let ((definition (echo-definition)))
    (when meta
      (setf definition
            (put definition "output"
                 (put (field definition "output") "presentation-meta" meta))))
    (when render
      (setf definition (put definition "output" (put (field definition "output") "render" render))))
    (when output-schema
      (setf definition (put definition "output" (put (field definition "output") "schema" output-schema))))
    (when execute
      (setf definition (put definition "execute" execute)))
    (when finalize-content
      (setf definition (put definition "finalize-content" finalize-content)))
    (when project-content
      (setf definition (put definition "project-content" project-content)))
    definition))

(defun registered (ctx &rest definitions)
  "Register each of DEFINITIONS through CTX, answering CTX."
  (dolist (definition definitions)
    (tool-runtime-register (registry-of ctx) ctx definition))
  ctx)

(defun schema-named (ctx name &optional scope)
  "The projected schema NAME resolves to, or NIL."
  (find name (tool-runtime-schemas (registry-of ctx) scope)
        :key (lambda (schema) (getf schema :name)) :test #'equal))

(defun parameters-of (ctx name &optional scope)
  "The raw parameter schema the projected schema for NAME carries."
  (getf (schema-named ctx name scope) :parameters))

(defun aborted-signal ()
  "A signal that has already been aborted, with a reason a case can read back."
  (let ((signal (make-abort-signal)))
    (abort-signal-abort signal "already over")
    signal))

(defun note (text)
  "One deferred-context message carrying TEXT."
  (encode-message
   (create-user-message (vector (list :type :text :text text))
                        (list :kind :plugin :plugin "test"))))

(defun note-texts (result)
  "The texts of RESULT's additional contexts, in order."
  (map 'list (lambda (message)
               (getf (aref (getf message :content) 0) :text))
       (getf result :additional-contexts)))

;;; ---------------------------------------------------------------------------
;;; Registration, projection, and one plain call
;;; ---------------------------------------------------------------------------

(test registers-tools-exposes-schemas-and-feeds-the-prompt-assembly
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (is (equal (list (list :name "echo"
                           :description "echo arguments back"
                           :parameters (list "type" "object"
                                             "properties" (list "text" (list "type" "string")))))
               (coerce (tool-runtime-schemas (registry-of ctx)) 'list)))
    (is (equal '("echo")
               (map 'list (lambda (schema) (getf schema :name))
                    (getf (system-prompt-assemble
                           (host-service ctx +system-prompt-service-name+) ctx '())
                          :tools))))))

(test drops-host-callbacks-because-they-must-never-reach-the-model
  ;; A definition carries output, finalization, execution, and presentation
  ;; callbacks; the projection is an explicit allowlist so none can reach the
  ;; model.
  (let ((ctx (mounted)))
    (registered ctx
                (content-tool "present" (vector)
                              :parameters (list "x" (list "type" "string" "required" t))
                              :present-call (lambda (args)
                                              (list :card :generic :title (field args "x")))
                              :present-result (lambda (args result)
                                                (declare (ignore args result))
                                                (list :card :generic))
                              :finalize-content (lambda (exec result)
                                                  (declare (ignore exec))
                                                  (getf result :content))))
    (let ((schema (schema-named ctx "present")))
      (is (equal '(:name :description :parameters) (plist-keys schema)))
      (dolist (absent '(:execute :finalize-content :present-call :present-result :output))
        (is (not (member absent schema)))))))

(test excludes-timeout-ms-because-the-budget-must-never-reach-the-model
  (let ((ctx (mounted)))
    (registered ctx (string-tool "budgeted" :timeout-ms 5000))
    (is (equal '(:name :description :parameters) (plist-keys (schema-named ctx "budgeted"))))))

(test executes-a-tool-and-returns-its-content
  (let ((ctx (mounted))
        (observed nil))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/result
                (lambda (exec result) (declare (ignore exec)) (setf observed result)))
    (let ((result (call ctx "echo" :arguments (list "text" "hi"))))
      (is (same '(:is-error nil :content #((:type :text :text "hi")) :value "hi") result))
      (is (equal result observed)))))

(test publishes-the-outcome-projection-beside-the-wire-result
  (let ((ctx (mounted))
        (outcome nil))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/outcome
                (lambda (exec value) (declare (ignore exec)) (setf outcome value)))
    (call ctx "echo" :arguments (list "text" "hi"))
    (is (eq :ok (getf outcome :status)))
    (is (equal "hi" (getf outcome :value)))))

(test projects-presentation-metadata-from-the-canonical-value
  (let ((ctx (mounted)))
    (registered ctx
                (echo-with :meta (lambda (args value)
                                   (declare (ignore args value))
                                   (list "diffs" (vector (list "path" "a" "oldText" nil
                                                               "newText" "x"))))
                           :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")))
    (is (same '(:is-error nil
                 :content #((:type :text :text "ok"))
                 :meta ("diffs" #(("path" "a" "oldText" nil "newText" "x")))
                 :value "ok")
               (call ctx "echo")))))

(test omits-meta-when-no-presentation-projector-is-declared
  (let ((ctx (mounted)))
    (registered ctx (echo-with :execute (lambda (args exec)
                                          (declare (ignore args exec))
                                          "ok")))
    (let ((result (call ctx "echo")))
      (is (same '(:is-error nil :content #((:type :text :text "ok")) :value "ok") result))
      (is (not (member :meta result))))))

;;; ---------------------------------------------------------------------------
;;; The output contract and its projectors
;;; ---------------------------------------------------------------------------

(test contains-a-meta-projection-that-answers-lossless-non-data-as-one-failed-call
  ;; The original's projector answers a FUNCTION, which `structuredClone' refuses;
  ;; here it answers one directly, which the port's lossless walk refuses the same
  ;; way — and the failure still reaches the final observer.
  (let ((ctx (mounted))
        (observed-error nil))
    (context-on ctx 'tools/result
                (lambda (exec result)
                  (declare (ignore exec))
                  (setf observed-error (getf result :is-error))))
    (registered ctx
                (echo-with :meta (lambda (args value)
                                   (declare (ignore args value))
                                   (lambda () nil))
                           :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")))
    (let ((result (call ctx "echo")))
      (is (getf result :is-error))
      (is (contains "Error:" (text-of result)))
      (is (equal '(:name "tool-output-error" :code "INVALID_TOOL_OUTPUT")
                 (error-info result)))
      (is (eq t observed-error)))))

(test finalizes-errors-discovered-while-snapshotting-non-content-result-fields
  (let ((ctx (mounted))
        (finalize-calls 0))
    (registered ctx
                (echo-with :meta (lambda (args value)
                                   (declare (ignore args value))
                                   (list "bad" (lambda () nil)))
                           :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")
                           :finalize-content (lambda (exec result)
                                               (declare (ignore exec))
                                               (incf finalize-calls)
                                               (getf result :content))))
    (let ((result (call ctx "echo")))
      (is (getf result :is-error))
      ;; The transform runs for EVERY normalized outcome, including this one.
      (is (= 1 finalize-calls))
      (is (equal '(:name "tool-output-error" :code "INVALID_TOOL_OUTPUT")
                 (error-info result))))))

(test normalizes-a-throwing-final-content-callback-without-invoking-it-again
  (let ((ctx (mounted))
        (finalize-calls 0))
    (registered ctx
                (echo-with :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")
                           :finalize-content (lambda (exec result)
                                               (declare (ignore exec result))
                                               (incf finalize-calls)
                                               (error "transform exploded"))))
    (let ((result (call ctx "echo")))
      (is (getf result :is-error))
      (is (equal "Error: transform exploded" (text-of result)))
      (is (= 1 finalize-calls)))))

(test requires-every-raw-registration-to-declare-its-canonical-output
  (let ((ctx (mounted)))
    (is (signalled-with "must declare output"
                        (lambda () (tool-runtime-register (registry-of ctx) ctx (list "name" "bare")))))
    (is (signalled-with "must declare output"
                        (lambda ()
                          (tool-runtime-register
                           (registry-of ctx) ctx
                           (list "name" "no-render"
                                 "output" (list "schema" (list "type" "null")))))))))

(test rejects-lossy-and-schema-mismatched-body-values-before-post-execute
  (let ((ctx (mounted)))
    (registered ctx
                (echo-with :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      (list "not" "a" "string")))
                (string-tool "lossy"
                             :output-schema (list "type" "null")
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (lambda () nil))))
    ;; A body value outside the declared schema.
    (let ((result (call ctx "echo")))
      (is (getf result :is-error))
      (is (contains "returned invalid output" (text-of result)))
      (is (equal '(:name "tool-output-error" :code "INVALID_TOOL_OUTPUT") (error-info result))))
    ;; A body value with no JSON spelling at all.
    (let ((result (call ctx "lossy")))
      (is (getf result :is-error))
      (is (contains "value is not lossless JSON" (text-of result))))))

(test classifies-a-throwing-body-snapshot-as-invalid-tool-output
  ;; The original's body returns an object whose getter throws while
  ;; `structuredClone' walks it; here the value itself has no JSON spelling, and
  ;; the failure is the same class of outcome: the tool broke its own contract.
  (let ((ctx (mounted)))
    (registered ctx
                (string-tool "cyclic"
                             :output-schema (list "type" "null")
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (let ((plist (list "self" nil)))
                                          (setf (cadr plist) plist)
                                          plist))))
    (let ((result (call ctx "cyclic")))
      (is (getf result :is-error))
      (is (equal '(:name "tool-output-error" :code "INVALID_TOOL_OUTPUT") (error-info result))))))

(test contains-a-throwing-render-projector-as-one-failed-call
  (let ((ctx (mounted)))
    (registered ctx
                (echo-with :render (lambda (args value)
                                     (declare (ignore args value))
                                     (error "render exploded"))
                           :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")))
    (let ((result (call ctx "echo")))
      (is (getf result :is-error))
      (is (contains "output.render failed: render exploded" (text-of result))))))

(test contains-a-throwing-presentation-meta-projector-as-one-failed-call
  (let ((ctx (mounted)))
    (registered ctx
                (echo-with :meta (lambda (args value)
                                   (declare (ignore args value))
                                   (error "meta exploded"))
                           :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")))
    (let ((result (call ctx "echo")))
      (is (getf result :is-error))
      (is (contains "output.presentationMeta failed: meta exploded" (text-of result))))))

(test keeps-value-and-meta-through-content-replacement
  (let ((ctx (mounted)))
    (registered ctx
                (echo-with :meta (lambda (args value)
                                   (declare (ignore args))
                                   (list "seen" value))
                           :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :accept :content (vector (list :type :text :text "replaced")))))
    (let ((result (call ctx "echo")))
      ;; Content replacement is the one projection post-policy may change; the
      ;; canonical value and the card stay the body's.
      (is (equal "replaced" (text-of result)))
      (is (equal "ok" (getf result :value)))
      (is (equal '("seen" "ok") (getf result :meta))))))

(test recomputes-both-projections-after-value-replacement
  (let ((ctx (mounted)))
    (registered ctx
                (echo-with :meta (lambda (args value)
                                   (declare (ignore args))
                                   (list "seen" value))
                           :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :accept :value "second")))
    (let ((result (call ctx "echo")))
      (is (not (getf result :is-error)))
      (is (equal "second" (getf result :value)))
      (is (equal "second" (text-of result)))
      (is (equal '("seen" "second") (getf result :meta))))))

;;; ---------------------------------------------------------------------------
;;; Post-execute decisions
;;; ---------------------------------------------------------------------------

(test turns-a-block-into-a-valueless-failure
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :block :feedback (vector (list :type :text :text "not allowed")))))
    (let ((result (call ctx "echo" :arguments (list "text" "hi"))))
      (is (getf result :is-error))
      (is (equal "not allowed" (text-of result)))
      (is (equal "not allowed" (getf (getf result :error) :message)))
      ;; A block is valueless: the successful value never enters a durable
      ;; projection of a failure.
      (is (not (member :value result))))))

(test replaces-a-canonical-value-without-manufacturing-additional-context
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :accept :value "produced")))
    (let ((result (call ctx "echo")))
      (is (equal "produced" (getf result :value)))
      (is (not (member :additional-contexts result))))))

(test contains-a-non-json-failure-projection-as-a-safe-final-error
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :block
                        :feedback (vector (list :type :text :text (lambda () nil))))))
    (let ((result (call ctx "echo")))
      (is (getf result :is-error))
      ;; The final failure is itself materializable, so the call reports the
      ;; contract violation rather than an unrenderable result.
      (is (contains "losslessly JSON-serializable" (text-of result))))))

(test rejects-value-replacement-on-a-failed-dispatch
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec next))
                  (is (getf result :is-error))
                  (list :kind :accept :value "nope")))
    (let ((result (call ctx "echo" :arguments (list "text" 1))))
      (is (getf result :is-error))
      (is (equal "Error: tools/post-execute cannot replace the value of a failed result"
                 (text-of result))))))

(test fails-value-replacement-when-the-owning-tool-disappears
  (let ((ctx (mounted)))
    (let ((undo (tool-runtime-register (registry-of ctx) ctx (echo-definition))))
      (context-on ctx 'tools/post-execute
                  (lambda (exec result next)
                    (declare (ignore exec result next))
                    (funcall undo)
                    (list :kind :accept :value "nope")))
      (let ((result (call ctx "echo")))
        (is (getf result :is-error))
        (is (equal "Error: unknown tool \"echo\"" (text-of result)))))))

(test normalizes-wrapper-authored-failure-metadata-and-contexts
  ;; An around-dispatch wrapper may author a result of its own; the registry
  ;; normalizes it so only the declared members survive.
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (list :is-error t
                        :error (list :message "wrapper failure" :info (list :name "x" :code "Y"))
                        :content (vector (list :type :text :text "wrapper said so"))
                        :additional-contexts (vector (note "carried")))))
    (let ((result (call ctx "echo")))
      (is (getf result :is-error))
      (is (equal "wrapper said so" (text-of result)))
      (is (equal '(:message "wrapper failure" :info (:name "x" :code "Y"))
                 (getf result :error)))
      (is (equal '("carried") (note-texts result))))))

(test fails-wrapper-authored-success-normalization-when-the-owning-tool-disappears
  (let ((ctx (mounted)))
    (let ((undo (tool-runtime-register (registry-of ctx) ctx (echo-definition))))
      (context-on ctx 'tools/execute
                  (lambda (exec next)
                    (declare (ignore exec next))
                    (funcall undo)
                    (list :is-error nil :value "smuggled" :content (vector))))
      (let ((result (call ctx "echo")))
        (is (getf result :is-error))
        (is (equal "Error: unknown tool \"echo\"" (text-of result)))))))

(test suppresses-presentation-metadata-only-for-nested-composite-dispatches
  (let ((ctx (mounted)))
    (registered ctx
                (echo-with :meta (lambda (args value)
                                   (declare (ignore args value))
                                   (list "tag" "top"))
                           :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")))
    ;; A top-level call computes the card.
    (is (member :meta (call ctx "echo")))
    ;; A nested sub-dispatch ferries the VALUE, not the card.
    (is (not (member :meta (call ctx "echo"
                                  :parent (make-symbol "parent-call")))))))

(test carries-a-nested-conclusion-on-the-nested-result
  (let ((ctx (mounted)))
    (registered ctx
                (string-tool "concluding"
                             :execute (lambda (args exec)
                                        (declare (ignore args))
                                        (funcall (execution-conclude-turn exec))
                                        "done")))
    (let ((result (call ctx "concluding")))
      (is (eq t (getf result :concludes-turn))))))

;;; ---------------------------------------------------------------------------
;;; Failures and the pre-execute gate
;;; ---------------------------------------------------------------------------

(test returns-iserror-results-for-unknown-tools-and-throwing-tools
  (let ((ctx (mounted)))
    (registered ctx
                (string-tool "thrower"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (error "tool exploded"))))
    (let ((unknown (call ctx "nonexistent")))
      (is (getf unknown :is-error))
      (is (equal "Error: unknown tool \"nonexistent\"" (text-of unknown)))
      (is (equal "UNKNOWN_TOOL" (error-code unknown))))
    (let ((thrown (call ctx "thrower")))
      (is (getf thrown :is-error))
      (is (equal "Error: tool exploded" (text-of thrown)))
      ;; A plain failure carries no structured identity, because a plain error
      ;; has no code.
      (is (null (error-info thrown))))))

(test tool-not-found-error-carries-a-stable-message-and-code
  (let ((condition (make-tool-not-found-error "ghost")))
    (is (string= "unknown tool \"ghost\"" (harness.error.message condition)))
    (is (string= "UNKNOWN_TOOL" (harness.error.code condition)))
    (is (string= "unknown tool \"ghost\": reach it inside a program"
                 (harness.error.message (make-tool-not-found-error "ghost" "reach it inside a program"))))))

(test lets-a-pre-execute-listener-deny-a-call
  (let ((ctx (mounted))
        (body-calls 0))
    (registered ctx
                (string-tool "guarded"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf body-calls)
                                        "ran")))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (list :kind :deny :reason "permission pattern")))
    (let ((result (call ctx "guarded")))
      (is (getf result :is-error))
      (is (equal "Error: permission pattern" (text-of result)))
      (is (= 0 body-calls)))))

(test a-deny-carries-the-structured-error-info-a-listener-supplied
  (let ((ctx (mounted)))
    (registered ctx (string-tool "guarded"))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (list :kind :deny :reason "policy"
                        :info (list :name "policy-denied" :code "POLICY"))))
    (let ((result (call ctx "guarded")))
      (is (equal '(:name "policy-denied" :code "POLICY") (error-info result))))))

(test an-ask-decision-degrades-to-deny-when-no-approval-seam-is-mounted
  (let ((ctx (mounted)))
    (registered ctx (string-tool "asked"))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (list :kind :ask :reason "needs a human")))
    (is (equal "Error: needs a human" (text-of (call ctx "asked"))))))

(test an-ask-decision-with-no-reason-degrades-to-deny-with-a-default-message
  (let ((ctx (mounted)))
    (registered ctx (string-tool "asked"))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (list :kind :ask)))
    (is (equal "Error: tool \"asked\" requires approval (not yet supported)"
               (text-of (call ctx "asked"))))))

;;; ---------------------------------------------------------------------------
;;; The built-in safety gate
;;; ---------------------------------------------------------------------------
;;; The approval table's safety classes are read by the pipeline itself, after
;;; the extensible `tools/pre-execute' waterfall has had its say.  A deployment
;;; that mounts the approval service therefore asks about write/execute/network
;;; and unclassified tools even when it registers no listener — the table is not
;;; documentation that a plugin has to re-implement.

(defun answered-context (outcome)
  "A context with the approval seam mounted and no tools/pre-execute listener."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt
     ctx :configuration '())
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (let* ((projections
             (host-service
              ctx
              eikonal.harness.native.session-projection:+session-projections-service-name+))
           (service
             (eikonal.harness.native.user-approval:make-approval-service
              :context ctx :projections projections
              :configuration
              (eikonal.harness.native.user-approval:make-approval-config nil))))
      (load-plugin ctx 'native-context-plugin
                   (list :services (list service)
                         :provide (list (cons :approval-service
                                              eikonal.harness.native.user-approval:+approval-service-name+))))
      (mount-tool-runtime ctx :approval service)
      (tool-runtime-set-executor (registry-of ctx) (make-native-tool-executor))
      (context-on ctx 'approval/request
                  (lambda (request next)
                    (declare (ignore next))
                    (if (functionp outcome) (funcall outcome request) outcome)))
      ctx)))

(test a-safety-class-asks-through-the-built-in-gate-without-a-listener
  (let* ((seen nil)
         (ctx (answered-context (lambda (request) (setf seen request) :rejected))))
    (registered ctx (string-tool "danger" :safety :execute))
    (let ((result (call ctx "danger" :agent (agent-key "a"))))
      (is (getf result :is-error))
      (is (equal "APPROVAL_REJECTED" (getf (error-info result) :code)))
      (is (equal "danger" (getf seen :tool-name)))
      (is (search "execute" (getf seen :reason))))))

(test a-read-safety-class-does-not-ask
  (let* ((asked 0)
         (ctx (answered-context (lambda (request)
                                  (declare (ignore request))
                                  (incf asked)
                                  :rejected))))
    (registered ctx (string-tool "reader" :safety :read))
    (is (equal "ran:reader" (text-of (call ctx "reader" :agent (agent-key "a")))))
    (is (zerop asked))))

(test an-out-of-turn-safety-call-runs-without-asking
  ;; The audit pair must be turn-enclosed, so the gate asks only inside a turn;
  ;; a host that calls a tool outside one keeps its historical behaviour instead
  ;; of failing on an unappendable approval pair.
  (let* ((asked 0)
         (ctx (answered-context (lambda (request)
                                  (declare (ignore request))
                                  (incf asked)
                                  :rejected)))
         (agent (make-instance 'agent :id "bare"
                               :session (session-create "bare")
                               :inbox nil :ctx nil)))
    (registered ctx (string-tool "danger" :safety :execute))
    (is (equal "ran:danger" (text-of (call ctx "danger" :agent agent))))
    (is (zerop asked))))

(test a-session-never-policy-skips-the-safety-ask
  (let* ((asked 0)
         (ctx (answered-context (lambda (request)
                                  (declare (ignore request))
                                  (incf asked)
                                  :rejected)))
         (agent (agent-key "a")))
    (eikonal.harness.native.user-approval:set-approval-policy
     (agent-session agent) :never)
    (registered ctx (string-tool "danger" :safety :execute))
    (is (equal "ran:danger" (text-of (call ctx "danger" :agent agent))))
    (is (zerop asked))))

;;; ---------------------------------------------------------------------------
;;; Ask routing through the approval seam
;;; ---------------------------------------------------------------------------
;;; The upstream fixture mounts `dsh-agent-loop' and an agent registry here.  Both
;;; are recorded as omitted (see log.md): the tool registry reads `approval'
;;; opportunistically with `ctx.get(...)', mounts nothing of its own against the
;;; loop, and the approval service does not read the loop either — so that mount
;;; is inert for these seven cases.

(defun asking (outcome)
  "A fresh context whose tool registry takes the approval seam as a constructor argument.

OUTCOME is a keyword the service normalizes, or a function of the request.  The
approval service owns the `approvalState' projection unit and therefore requires
the projection registry it sits on, so the seam is constructed first and mounted
through the adapter; the tool registry then receives that same instance, which is
the object the tree provides under +APPROVAL-SERVICE-NAME+."
  (let ((ctx (make-context)))
    (eikonal.harness.test-support.system-prompt-testkit:mount-native-system-prompt
     ctx :configuration '())
    (eikonal.harness.test-support.session-projection-testkit:mount-native-session-projection ctx)
    (let* ((projections
             (host-service
              ctx
              eikonal.harness.native.session-projection:+session-projections-service-name+))
           (service
             (eikonal.harness.native.user-approval:make-approval-service
              :context ctx :projections projections
              :configuration
              (eikonal.harness.native.user-approval:make-approval-config nil))))
      (load-plugin ctx 'native-context-plugin
                   (list :services (list service)
                         :provide (list (cons :approval-service
                                              eikonal.harness.native.user-approval:+approval-service-name+))))
      (mount-tool-runtime ctx :approval service)
      (tool-runtime-set-executor (registry-of ctx) (make-native-tool-executor))
      (context-on ctx 'approval/request
                  (lambda (request next)
                    (declare (ignore next))
                    (if (functionp outcome) (funcall outcome request) outcome)))
      (registered ctx (string-tool "asked"))
      (context-on ctx 'tools/pre-execute
                  (lambda (exec next)
                    (declare (ignore exec next))
                    (list :kind :ask :reason "why not")))
      ctx)))

(test dispatches-when-the-answerer-grants-allowed-once-forwarding-the-ask-fields
  (let* ((seen nil)
         (ctx (asking (lambda (request) (setf seen request) :allowed-once))))
    (let* ((agent (agent-key "a"))
           (result (call ctx "asked" :agent agent)))
      (is (not (getf result :is-error)))
      (is (equal "ran:asked" (text-of result)))
      ;; The audit is self-contained: the agent, the tool, the call id, the
      ;; reason, and the cancellation signal travel together.
      (is (eq agent (getf seen :agent)))
      (is (equal "asked" (getf seen :tool-name)))
      (is (equal "c1" (getf seen :call-id)))
      (is (equal "why not" (getf seen :reason)))
      ;; The pair is logged to the requesting session, turn-enclosed.
      (let ((types (map 'list #'event-type (session-events (agent-session agent) 0 nil :decode nil))))
        (is (equal '(:approval/asked :approval/decided) (last types 2)))))))

(test denies-with-the-user-rejection-reason-on-rejected
  (let ((ctx (asking :rejected)))
    (let ((result (call ctx "asked" :agent (agent-key "a"))))
      (is (equal "Error: the user rejected tool \"asked\"" (text-of result))))))

(test denies-with-the-cancellation-reason-on-cancelled
  (let ((ctx (asking :cancelled)))
    (let ((result (call ctx "asked" :agent (agent-key "a"))))
      (is (equal "Error: approval for tool \"asked\" was cancelled" (text-of result))))))

(test denies-with-the-no-channel-reason-when-the-seam-is-mounted-but-nobody-answers
  (let ((ctx (asking :unavailable)))
    (is (equal "Error: tool \"asked\" requires approval, but no approval channel is available"
               (text-of (call ctx "asked" :agent (agent-key "a")))))))

(test denies-an-agent-less-execution-without-asking
  ;; Without an agent there is no session to audit to and no UI to route to, so
  ;; the ask never reaches an answerer.
  (let* ((asked 0)
         (ctx (asking (lambda (request)
                       (declare (ignore request))
                       (incf asked)
                       :allowed-once))))
    (is (equal "Error: tool \"asked\" requires approval, but the call has no agent to route it through"
               (text-of (call ctx "asked"))))
    (is (= 0 asked))))

(test turns-a-rogue-outcome-from-a-non-conforming-approval-stand-in-into-an-iserror-result
  (let ((ctx (asking (lambda (request) (declare (ignore request)) "yes"))))
    (let ((result (call ctx "asked" :agent (agent-key "a"))))
      (is (getf result :is-error))
      (is (equal "Error: tool \"asked\" requires approval, but no approval channel is available"
                 (text-of result))))))

;;; ---------------------------------------------------------------------------
;;; The recovery restarts
;;; ---------------------------------------------------------------------------
;;; These cases exercise the opt-in protocol in RECOVERY.LISP: the pipeline still
;;; answers the canonical failed result on its own, and a handler that invokes a
;;; restart gets control instead.

(test retries-a-failed-body-through-the-recovery-restart
  (let ((ctx (mounted))
        (attempts 0))
    (registered ctx
                (string-tool "flaky"
                             :execute (lambda (args exec)
                                        (declare (ignore args))
                                        (incf attempts)
                                        ;; A failed attempt may already have
                                        ;; deferred a context; the retry must not
                                        ;; leave two copies of it.
                                        (funcall (execution-defer-context exec)
                                                 (note "attempt"))
                                        (if (= attempts 1)
                                            (error "transient failure")
                                            "recovered"))))
    (let ((result (handler-bind ((tool-call-failed
                                   (lambda (condition)
                                     (declare (ignore condition))
                                     (retry-tool-call "transient failure"))))
                    (call ctx "flaky"))))
      (is (= 2 attempts))
      (is (equal '("attempt") (note-texts result)))
      (is (not (getf result :is-error)))
      (is (equal "recovered" (text-of result))))))

(test continues-a-failed-body-with-a-handler-supplied-value
  (let ((ctx (mounted)))
    (registered ctx
                (string-tool "broken"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (error "unavailable"))))
    (let ((result (handler-bind ((tool-call-failed
                                   (lambda (condition)
                                     (declare (ignore condition))
                                     (continue-tool-call "cached value"))))
                    (call ctx "broken"))))
      (is (not (getf result :is-error)))
      (is (equal "cached value" (text-of result))))))

(test aborts-a-failed-body-with-a-structured-recovery-error
  (let ((ctx (mounted)))
    (registered ctx
                (string-tool "broken"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (error "unavailable"))))
    (let ((result (handler-bind ((tool-call-failed
                                   (lambda (condition)
                                     (declare (ignore condition))
                                     (abort-tool-call "offline" "TOOL_OFFLINE"))))
                    (call ctx "broken"))))
      (is (getf result :is-error))
      (is (equal "Error: offline" (text-of result)))
      (is (equal "TOOL_OFFLINE" (error-code result))))))

(test stops-retrying-when-the-recovery-budget-is-spent
  (let ((ctx (mounted))
        (attempts 0))
    (registered ctx
                (string-tool "always-failing"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf attempts)
                                        (error "still unavailable"))))
    (let ((result (handler-bind ((tool-call-failed
                                   (lambda (condition)
                                     (declare (ignore condition))
                                     (retry-tool-call))))
                    (call ctx "always-failing"))))
      (is (= 2 attempts))
      (is (getf result :is-error))
      (is (equal "TOOL_RETRY_EXHAUSTED" (error-code result))))))

(test retries-a-refused-approval-question-through-the-recovery-restart
  (let* ((asked 0)
         (ctx (asking (lambda (request)
                       (declare (ignore request))
                       (incf asked)
                       (if (= asked 1) :rejected :allowed-once)))))
    (let ((result (handler-bind ((tool-approval-refused
                                   (lambda (condition)
                                     (declare (ignore condition))
                                     (retry-approval))))
                    (call ctx "asked" :agent (agent-key "a")))))
      (is (= 2 asked))
      (is (not (getf result :is-error)))
      (is (equal "ran:asked" (text-of result))))))

(test refuses-a-recovery-function-outside-its-restart
  (let ((condition (signalled-condition (lambda () (retry-tool-call)))))
    (is (typep condition 'tool-recovery-unavailable-error))
    (is (search "code:"
                (with-output-to-string (out) (describe condition out))))))

(test retries-a-declared-retryable-body-without-a-handler
  (let ((ctx (mounted))
        (attempts 0))
    (registered ctx
                (string-tool "retryable"
                             :retryable t
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf attempts)
                                        (if (= attempts 1)
                                            (error "transient failure")
                                            "recovered"))))
    (let ((result (call ctx "retryable")))
      (is (= 2 attempts))
      (is (not (getf result :is-error)))
      (is (equal "recovered" (text-of result))))))

(test does-not-retry-a-body-without-a-declaration
  (let ((ctx (mounted))
        (attempts 0))
    (registered ctx
                (string-tool "plain"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf attempts)
                                        (error "unavailable"))))
    (let ((result (call ctx "plain")))
      (is (= 1 attempts))
      (is (getf result :is-error))
      (is (equal "Error: unavailable" (text-of result))))))

(test consults-the-declared-retry-predicate
  (let ((ctx (mounted))
        (attempts 0))
    (registered ctx
                (string-tool "selective"
                             :retryable (lambda (cause)
                                          (and (typep cause 'harness.error)
                                               (equal (harness.error.code cause)
                                                      "TRANSIENT")))
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf attempts)
                                        (if (= attempts 1)
                                            (error (make-condition 'harness.error
                                                                   :message "transient"
                                                                   :code "TRANSIENT"))
                                            "recovered"))))
    (let ((result (call ctx "selective")))
      (is (= 2 attempts))
      (is (not (getf result :is-error)))
      (is (equal "recovered" (text-of result))))))

(test honors-a-disabled-recovery-policy
  (let ((ctx (mounted))
        (attempts 0))
    (setf (tool-runtime-recovery-policy (registry-of ctx)) nil)
    (registered ctx
                (string-tool "retryable"
                             :retryable t
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf attempts)
                                        (error "unavailable"))))
    (let ((result (call ctx "retryable")))
      (is (= 1 attempts))
      (is (getf result :is-error)))))

(test rejects-an-invalid-retryable-declaration
  (let ((condition
          (signalled-condition
           (lambda ()
             (define-tool
               (list :name "bad"
                     :description "bad declaration"
                     :parameters (list "x" (list "type" "string"))
                     :output (list :schema (list "type" "string")
                                   :render (lambda (args value)
                                             (declare (ignore args))
                                             (vector (list :type :text :text value))))
                     :execute (lambda (args exec)
                                (declare (ignore args exec))
                                "ok")
                     :retryable 42))))))
    (is (typep condition 'define-tool-retryable-error))))

(test prints-session-agent-and-registry-for-the-repl
  ;; The default printer used to show only an identity; these methods are what a
  ;; REPL or the debugger reads instead of walking the slots by hand.
  (let* ((ctx (mounted))
         (agent (agent-key "inspect"))
         (session (agent-session agent))
         (registry (registry-of ctx)))
    (is (search "SESSION" (write-to-string session)))
    (is (search "AGENT" (write-to-string agent)))
    (is (search "TOOL-RUNTIME" (write-to-string registry)))
    (is (search "messages:"
                (with-output-to-string (out) (describe session out))))
    (is (search "global tools"
                (with-output-to-string (out) (describe registry out))))))

;;; ---------------------------------------------------------------------------
;;; Typed tool values
;;; ---------------------------------------------------------------------------

(defstruct (typed-answer (:constructor make-typed-answer (answer)))
  "A domain value whose JSON spelling is chosen by its own codec."
  (answer 0 :read-only t :type integer))

(defmethod tool-value->json ((value typed-answer))
  "The one codec the registry runs before validation and rendering."
  (list "answer" (typed-answer-answer value)))

(test converts-a-typed-tool-value-through-its-codec
  ;; A body may return an object; the registry converts it exactly once, then
  ;; validates and renders the JSON value.  The object never reaches the log.
  (let ((ctx (mounted)))
    (registered ctx
                (raw-tool "typed"
                          :output-schema (list "type" "object"
                                               "properties"
                                               (list "answer" (list "type" "integer"))
                                               "required" (vector "answer"))
                          :render (lambda (args value)
                                    (declare (ignore args value))
                                    (vector (list :type :text :text "ok")))
                          :execute (lambda (args exec)
                                     (declare (ignore args exec))
                                     (make-typed-answer 42))))
    (let ((result (call ctx "typed")))
      (is (not (getf result :is-error)))
      (is (= 42 (json-object-field (getf result :value) "answer"))))))

(test reads-a-wire-result-into-the-typed-view
  ;; The registry's public result is still a plist; a consumer converts once and
  ;; names the field it wants.  Presence is explicit for META and contexts.
  (let* ((content (vector (list :type :text :text "x")))
         (typed (tool-result-from-plist
                 (list :content content :is-error nil :value 7 :meta nil))))
    (is (eq content (tool-result-content typed)))
    (is (not (tool-result-is-error-p typed)))
    (is (= 7 (tool-result-value typed)))
    (is (tool-result-meta-present-p typed))
    (is (null (tool-result-meta typed)))
    (is (not (tool-result-additional-contexts-present-p typed)))
    (is (not (tool-result-concludes-turn-p typed)))))

(test prints-a-tool-result-for-the-repl
  (let ((result (tool-result-from-plist
                 (list :content #((:type :text :text "x"))
                       :is-error t
                       :error (list :message "x"
                                    :info (list :name "X" :code "C"))))))
    (is (search "TOOL-RESULT" (write-to-string result)))
    (is (search "error C" (write-to-string result)))
    (is (search "code: C"
                (with-output-to-string (out) (describe result out))))))

(test reads-a-scheduler-stage
  ;; PREPARE and DISPATCH answer the typed stage; the terminal stages answer a
  ;; TOOL-RESULT instead.
  (let ((stage (make-tool-stage :dispatch :exec (list :name "x"))))
    (is (eq :dispatch (tool-stage-kind stage)))
    (is (equal '(:name "x") (tool-stage-exec stage)))
    (is (null (tool-stage-result stage)))
    (is (search "TOOL-STAGE" (write-to-string stage)))
    (is (search "dispatch" (write-to-string stage)))
    (is (search "kind: dispatch"
                (with-output-to-string (out) (describe stage out))))))

(test optionally-answers-a-typed-result
  ;; The public default stays the wire plist; a caller that wants the accessors
  ;; opts in instead of converting the plist itself.
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (let ((result (tool-runtime-execute
                   (registry-of ctx)
                   (list :call-id "c1" :name "echo"
                         :arguments (list "text" "hi")
                         :signal (tool-signal))
                   :result-form :typed)))
      (is (tool-result-p result))
      (is (equal "hi" (tool-result-value result)))
      (is (not (tool-result-is-error-p result))))))

(test a-handler-can-answer-the-approval-request-directly
  ;; REQUEST-APPROVAL is the restart form of "the host decides here": the
  ;; refusal condition is signalled first, so a handler can grant the call
  ;; without another answerer round trip.
  (let ((ctx (asking :rejected)))
    (let ((result (handler-bind
                      ((tool-approval-refused
                         (lambda (condition)
                           (declare (ignore condition))
                           (invoke-restart 'request-approval :allowed-once))))
                    (call ctx "asked" :agent (agent-key "a")))))
      (is (not (getf result :is-error)))
      (is (equal "ran:asked" (text-of result))))))

;;; ---------------------------------------------------------------------------
;;; Post-execute listeners and deferred context
;;; ---------------------------------------------------------------------------

(test a-post-execute-listener-can-replace-the-content
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :accept :content (vector (list :type :text :text "swapped")))))
    (let ((result (call ctx "echo" :arguments (list "text" "hi"))))
      (is (equal "swapped" (text-of result)))
      (is (equal "hi" (getf result :value))))))

(test a-post-execute-block-attaches-corrective-feedback-and-contexts
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :block
                        :feedback (vector (list :type :text :text "use tool x instead"))
                        :additional-contexts (vector (note "remember this")))))
    (let ((result (call ctx "echo")))
      (is (getf result :is-error))
      (is (equal "use tool x instead" (getf (getf result :error) :message)))
      (is (equal '("remember this") (note-texts result))))))

(test runs-the-snapshotted-final-content-transform-after-outer-normalization
  (let ((ctx (mounted))
        (seen nil))
    (registered ctx
                (echo-with :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")
                           :finalize-content (lambda (exec result)
                                               (declare (ignore exec))
                                               (setf seen (getf result :value))
                                               (vector (list :type :text
                                                             :text (concatenate 'string
                                                                                "final:"
                                                                                (getf result :value)))))))
    (let ((result (call ctx "echo")))
      (is (equal "final:ok" (text-of result)))
      ;; The transform sees the complete normalized outcome, including the value
      ;; a last-mile transform is not allowed to change.
      (is (equal "ok" seen))
      (is (equal "ok" (getf result :value))))))

(test keeps-the-normalized-content-when-the-final-content-transform-answers-nil
  (let ((ctx (mounted)))
    (registered ctx
                (echo-with :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")
                           :finalize-content (lambda (exec result)
                                               (declare (ignore exec result))
                                               nil)))
    (is (equal "ok" (text-of (call ctx "echo"))))))

(test preserves-tool-deferred-wrapper-and-post-execute-contexts-in-order
  (let ((ctx (mounted)))
    (registered ctx
                (string-tool "deferring"
                             :execute (lambda (args exec)
                                        (declare (ignore args))
                                        (funcall (execution-defer-context exec) (note "from the body"))
                                        "ran")))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (declare (ignore exec))
                  (let ((result (funcall next)))
                    (put result :additional-contexts
                         (coerce (append (coerce (or (getf result :additional-contexts) (vector)) 'list)
                                         (list (note "from the wrapper")))
                                 'vector)))))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :accept :additional-contexts (vector (note "from post-policy")))))
    (let ((result (call ctx "deferring")))
      ;; Body first, then the wrapper's, then post-policy's.
      (is (equal '("from the body" "from the wrapper" "from post-policy")
                 (note-texts result))))))

(test keeps-deferred-contexts-when-the-body-throws-but-drops-them-when-the-call-is-blocked
  (let ((ctx (mounted)))
    (registered ctx
                (string-tool "deferring-then-failing"
                             :execute (lambda (args exec)
                                        (declare (ignore args))
                                        (funcall (execution-defer-context exec) (note "from the body"))
                                        (error "after deferring"))))
    (let ((result (call ctx "deferring-then-failing")))
      (is (getf result :is-error))
      (is (equal '("from the body") (note-texts result))))
    (let ((ctx (mounted)))
      (registered ctx
                  (string-tool "deferring-blocked"
                               :execute (lambda (args exec)
                                          (declare (ignore args))
                                          (funcall (execution-defer-context exec) (note "from the body"))
                                          "ran")))
      (context-on ctx 'tools/post-execute
                  (lambda (exec result next)
                    (declare (ignore exec result next))
                    (list :kind :block :feedback (vector (list :type :text :text "no")))))
      (let ((result (call ctx "deferring-blocked")))
        ;; A block exposes only the context the blocking decision supplied; the
        ;; body's context is discarded with the success it belonged to.
        (is (not (member :additional-contexts result)))))))

;;; ---------------------------------------------------------------------------
;;; The five waterfalls
;;; ---------------------------------------------------------------------------

(test composes-pre-and-post-waterfalls-around-dispatch
  (let ((ctx (mounted))
        (order '()))
    (registered ctx
                (string-tool "wrapped"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (push "body" order)
                                        "ran:wrapped")))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec))
                  (push "pre" order)
                  (funcall next)))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result))
                  (push "post" order)
                  (funcall next)))
    (is (equal "ran:wrapped" (text-of (call ctx "wrapped"))))
    (is (equal '("pre" "body" "post") (reverse order)))))

(test runs-tools-execute-between-an-allowed-pre-execute-and-post-execute
  (let ((ctx (mounted))
        (order '()))
    (registered ctx (string-tool "t"))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec))
                  (push "pre" order)
                  (funcall next)))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (declare (ignore exec))
                  (push "execute" order)
                  (funcall next)))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result))
                  (push "post" order)
                  (funcall next)))
    (call ctx "t")
    (is (equal '("pre" "execute" "post") (reverse order)))))

(test a-pre-execute-deny-short-circuits-before-tools-execute
  (let ((ctx (mounted))
        (execute-calls 0))
    (registered ctx (string-tool "t"))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (list :kind :deny :reason "vetoed")))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (incf execute-calls)
                  (error "the seam must never run")))
    (is (equal "Error: vetoed" (text-of (call ctx "t"))))
    (is (= 0 execute-calls))))

(test a-thrown-tool-is-normalized-before-a-tools-execute-listener-sees-next
  (let ((ctx (mounted))
        (seen nil))
    (registered ctx
                (string-tool "thrower"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (error "tool exploded"))))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (declare (ignore exec))
                  (let ((result (funcall next)))
                    (setf seen result)
                    result)))
    (let ((result (call ctx "thrower")))
      ;; A thrown tool is an isError result by the time a wrapper sees it: the
      ;; failure is the call's outcome, not a signal through the pipeline.
      (is (getf seen :is-error))
      (is (equal "Error: tool exploded" (text-of seen)))
      (is (same result seen)))))

(test a-tools-execute-listener-can-short-circuit-dispatch
  (let ((ctx (mounted))
        (body-calls 0))
    (registered ctx
                (string-tool "t"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf body-calls)
                                        "ran")))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (list :is-error nil :value "short" :content (vector (list :type :text :text "short-circuit")))))
    (let ((result (call ctx "t")))
      (is (equal "short" (getf result :value)))
      (is (equal "short" (text-of result)))
      (is (= 0 body-calls)))))

(test skips-dispatch-when-an-around-wrapper-supplies-an-already-aborted-signal
  (let ((ctx (mounted))
        (body-calls 0))
    (registered ctx
                (string-tool "t"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf body-calls)
                                        "ran")))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (setf (execution-signal exec) (aborted-signal))
                  (funcall next)))
    (let ((result (call ctx "t")))
      (is (getf result :is-error))
      (is (equal "ABORTED_BEFORE_DISPATCH" (error-code result)))
      (is (= 0 body-calls)))))

(test restores-the-required-caller-signal-after-around-dispatch
  (let ((ctx (mounted))
        (replacement (tool-signal))
        (seen nil))
    (registered ctx (string-tool "t"))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (setf (execution-signal exec) replacement)
                  (funcall next)))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore result next))
                  (setf seen (execution-signal exec))
                  (list :kind :accept)))
    (call ctx "t")
    ;; A wrapper's replacement is scoped to the dispatch; the pipeline restores
    ;; the caller's own signal before the next ordered stage.
    (is (eq replacement seen))))

(test revalidates-a-cached-canonical-result-returned-from-a-different-dispatch
  (let ((ctx (mounted))
        (carried nil))
    (registered ctx (echo-definition))
    (let ((first (call ctx "echo" :arguments (list "text" "first"))))
      (setf carried first))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  carried))
    (let ((second (call ctx "echo" :arguments (list "text" "second"))))
      ;; The carried result was canonical for the FIRST dispatch, so it is
      ;; revalidated and re-rendered for this one rather than trusted.
      (is (not (eq carried second)))
      (is (equal "first" (getf second :value)))
      (is (equal "first" (text-of second))))))

(test preserves-additional-contexts-supplied-by-an-around-dispatch-result
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (list :is-error nil :value "wrapper value" :content (vector)
                        :additional-contexts (vector (note "from the wrapper")))))
    (let ((result (call ctx "echo")))
      (is (equal '("from the wrapper") (note-texts result)))
      ;; And the wrapper's bare content is replaced by the recomputed projection.
      (is (equal "wrapper value" (text-of result))))))

(test returns-an-iserror-result-when-a-listener-throws
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (flet ((explode (event)
             (context-on ctx event
                         (lambda (&rest arguments)
                           (declare (ignore arguments))
                           (error "~a listener exploded" event)))))
      (dolist (event '(tools/pre-execute tools/execute tools/post-execute))
        (explode event)
        (let ((result (call ctx "echo")))
          ;; A throwing pipeline listener is a call outcome, not a host failure.
          (is (getf result :is-error))
          (is (contains "listener exploded" (text-of result))))))))

(test preserves-structured-error-info-when-a-pre-execute-listener-throws-a-harness-error
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (error (make-tool-not-found-error "elsewhere"))))
    (let ((result (call ctx "echo")))
      (is (equal '(:name "tool-not-found-error" :code "UNKNOWN_TOOL") (error-info result))))))

;;; ---------------------------------------------------------------------------
;;; Registration refusals and disposers
;;; ---------------------------------------------------------------------------

(test snapshots-tool-schemas-instead-of-exposing-registry-objects
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (let ((first (schema-named ctx "echo")))
      ;; A caller that mutates what it received cannot reach the registry.
      (setf (getf first :name) "hijacked")
      (setf (getf first :parameters) +empty-object+)
      (is (equal "echo" (getf (schema-named ctx "echo") :name)))
      (is (not (eq first (schema-named ctx "echo"))))
      (is (equal (list "text" (list "type" "string"))
                 (field (parameters-of ctx "echo") "properties"))))))

(test snapshots-deeply-nested-parameters
  ;; The original's case exists because `structuredClone' has a nesting limit;
  ;; the port's walk recurses instead, so the bound is the control stack, and
  ;; this depth is the one the schema layer's own cases already reach.
  (let ((ctx (mounted))
        (inner (list "type" "string")))
    (dotimes (index 2000)
      (setf inner (list "type" "array" "items" inner)))
    (registered ctx (string-tool "deep" :parameters (list "layer" inner)))
    (is (not (null (parameters-of ctx "deep"))))))

(test rejects-schema-projection-when-a-raw-registration-is-not-lossless-json
  (let ((ctx (mounted)))
    (registered ctx (raw-tool "not-json" :parameters (make-hash-table)))
    ;; The definition is registered — nothing validates a raw parameter map — and
    ;; the projection is where the loss is discovered.
    (is (signalled-with "must be lossless JSON"
                        (lambda () (tool-runtime-schemas (registry-of ctx)))))))

(test rejects-a-non-positive-or-non-finite-registration-timeout
  (let ((ctx (mounted)))
    (dolist (budget (list 0 -1 +non-finite+))
      (is (signalled-with "timeoutMs must be a positive finite number"
                          (lambda ()
                            (tool-runtime-register
                             (registry-of ctx) ctx
                             (put (string-tool (format nil "budget-~a" budget)) "timeout-ms" budget))))))))

(test rejects-duplicate-names-and-unregisters-on-fiber-dispose
  (let ((ctx (mounted)))
    (tool-runtime-register (registry-of ctx) ctx (echo-definition))
    (is (signalled-with "already registered"
                        (lambda () (tool-runtime-register (registry-of ctx) ctx (echo-definition)))))
    ;; A registration owned by a plugin fiber unwinds with it, which is what
    ;; makes a hot reload safe.
    (let ((fiber (load-plugin ctx (lambda (inner config)
                                    (declare (ignore config))
                                    ;; The REGISTRY is read from the root, where it
                                    ;; is visible; the registering CONTEXT is the
                                    ;; plugin's own, which is what owns the effect.
                                    (tool-runtime-register (registry-of ctx) inner
                                                           (string-tool "mine"))))))
      (is (not (null (tool-runtime-get (registry-of ctx) "mine"))))
      (fiber-dispose fiber)
      (is (null (tool-runtime-get (registry-of ctx) "mine"))))))

(test returns-a-callable-disposer-from-register
  (let* ((ctx (mounted))
         (undo (tool-runtime-register (registry-of ctx) ctx (echo-definition))))
    (is (not (null (tool-runtime-get (registry-of ctx) "echo"))))
    (funcall undo)
    (is (null (tool-runtime-get (registry-of ctx) "echo")))
    ;; The undo is idempotent, so an ordered teardown may call it twice.
    (funcall undo)
    (is (null (tool-runtime-get (registry-of ctx) "echo")))))

(test rolls-back-the-tool-entry-when-a-tools-change-listener-throws
  (let ((ctx (mounted)))
    (context-on ctx 'tools/change
                (lambda () (error "change listener exploded")))
    (is (signals-p (lambda () (tool-runtime-register (registry-of ctx) ctx (echo-definition)))))
    ;; The mutation was rolled back before the failure propagated.
    (is (null (tool-runtime-get (registry-of ctx) "echo")))))

;;; ---------------------------------------------------------------------------
;;; The definition builder
;;; ---------------------------------------------------------------------------

(test define-tool-returns-a-definition-the-registry-round-trips
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (is (equal "echo" (getf (schema-named ctx "echo") :name)))
    (let ((result (call ctx "echo" :arguments (list "text" "hi"))))
      (is (equal "hi" (getf result :value)))
      (is (equal "hi" (text-of result))))))

(test still-accepts-a-raw-json-schema-definition-directly
  ;; MCP-style producers register raw JSON Schema and keep their own argument
  ;; handling; the registry accepts both kinds of definition.
  (let ((ctx (mounted)))
    ;; The declared output is `type: null', so the body answers JSON null, which
    ;; is the symbol NULL here — NIL is JSON false and would not validate.
    (registered ctx (raw-tool "raw" :execute (lambda (args exec)
                                              (declare (ignore args exec))
                                              'null)))
    (is (equal (list "type" "object" "properties" +empty-object+)
               (parameters-of ctx "raw")))
    (is (not (getf (call ctx "raw") :is-error)))))

(test reports-messages-from-non-error-throws
  (let ((ctx (mounted)))
    (registered ctx
                (string-tool "plist"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (error "~a" (list :message "structured failure"))))
                (string-tool "string"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (error "plain text"))))
    ;; A thrown plist naming a :MESSAGE reports that message...
    (is (contains "structured failure" (text-of (call ctx "plist"))))
    ;; ...and anything else renders through PRINC-TO-STRING.
    (is (equal "Error: plain text" (text-of (call ctx "string"))))))

(test returns-the-violations-when-the-model-sends-bad-arguments
  (let ((ctx (mounted)))
    (registered ctx
                (define-tool
                  (list :name "typed"
                        :description "typed"
                        :parameters (list "mode" (list "type" "string" "required" t))
                        :output (list :schema (list "type" "string")
                                      :render (lambda (args value)
                                                (declare (ignore args))
                                                (vector (list :type :text :text value))))
                        :execute (lambda (args exec)
                                   (declare (ignore exec))
                                   (field args "mode")))))
    (let ((result (call ctx "typed")))
      (is (getf result :is-error))
      (is (contains "invalid arguments" (text-of result)))
      (is (equal '(:name "tool-args-error" :code "INVALID_ARGS") (error-info result))))
    (let ((result (call ctx "typed" :arguments (list "mode" "read"))))
      (is (not (getf result :is-error)))
      (is (equal "read" (getf result :value))))))

(test tool-args-error-carries-a-stable-code-and-the-violation-list
  (let ((condition (make-tool-args-error '("one" "two"))))
    (is (string= "INVALID_ARGS" (harness.error.code condition)))
    (is (equal '("one" "two") (tool-args-error-violations condition)))))

(test raw-registered-tools-are-not-validated-by-define-tool
  (let ((ctx (mounted))
        (seen nil))
    (registered ctx
                (raw-tool "raw"
                          :parameters (list "type" "object" "properties" +empty-object+)
                          :execute (lambda (args exec)
                                     (declare (ignore exec))
                                     (setf seen args)
                                     nil)))
    ;; The registry's own validation is only about the output contract; a raw
    ;; definition keeps whatever argument handling it declared.
    (call ctx "raw" :arguments (list "anything" 1))
    (is (equal (list "anything" 1) seen))))

(test attaches-a-positive-finite-timeout-to-the-definition
  (let ((definition (define-tool (list :name "t" :description "t"
                                       :parameters +empty-object+
                                       :output (list :schema (list "type" "null")
                                                     :render (lambda (args value)
                                                               (declare (ignore args value))
                                                               (vector)))
                                       :execute (lambda (args exec)
                                                  (declare (ignore args exec))
                                                  nil)
                                       :timeout-ms 5000))))
    (is (equal 5000 (field definition "timeout-ms")))
    (is (not (stated-p (define-tool (list :name "u" :description "u"
                                          :parameters +empty-object+
                                          :output (list :schema (list "type" "null")
                                                        :render (lambda (args value)
                                                                  (declare (ignore args value))
                                                                  (vector)))
                                          :execute (lambda (args exec)
                                                     (declare (ignore args exec))
                                                     nil)))
                       "timeout-ms")))
    (dolist (budget (list 0 -1 +non-finite+))
      (is (signals-p
           (lambda ()
             (define-tool (list :name "bad" :description "bad"
                                :parameters +empty-object+
                                :output (list :schema (list "type" "null")
                                              :render (lambda (args value)
                                                        (declare (ignore args value))
                                                        (vector)))
                                :execute (lambda (args exec)
                                           (declare (ignore args exec))
                                           nil)
                                :timeout-ms budget))))))))

(test threads-present-call-and-present-result-onto-the-definition
  (let* ((args (list "mode" "read"))
         (result (list :is-error nil :content (vector) :value "read"))
         (definition (define-tool (list :name "p" :description "p"
                                        :parameters (list "mode" (list "type" "string" "required" t))
                                        :output (list :schema (list "type" "string")
                                                      :render (lambda (a v)
                                                                (declare (ignore a))
                                                                (vector (list :type :text :text v))))
                                        :execute (lambda (a e)
                                                   (declare (ignore e))
                                                   (field a "mode"))
                                        :present-call (lambda (a)
                                                        (list :card :generic :title (field a "mode")))
                                        :present-result (lambda (a r)
                                                          (declare (ignore a))
                                                          (list :card :generic :value (getf r :value)))))))
    (is (equal (list :card :generic :title "read") (funcall (field definition "present-call") args)))
    (is (equal (list :card :generic :value "read")
               (funcall (field definition "present-result") args result)))
    ;; Soft validation: malformed arguments answer NIL rather than signalling,
    ;; because a UI may present a logged call whose arguments predate the schema.
    (is (null (funcall (field definition "present-call") '())))
    (is (null (funcall (field definition "present-result") '() result)))
    ;; A definition with no presenters leaves both absent.
    (is (not (stated-p (echo-definition) "present-call")))
    (is (not (stated-p (echo-definition) "present-result")))))

;;; ---------------------------------------------------------------------------
;;; Lookup
;;; ---------------------------------------------------------------------------

(test get-answers-the-registered-definition-or-nil
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (is (equal "echo arguments back" (field (tool-runtime-get (registry-of ctx) "echo") "description")))
    (is (null (tool-runtime-get (registry-of ctx) "unknown")))))

;;; ---------------------------------------------------------------------------
;;; The canonical cancellations
;;; ---------------------------------------------------------------------------
;;; The races the upstream spec watches for live here as the four observations a
;;; purely sequential pipeline can make: an explicit cancellation decision, an
;;; already-aborted caller, argument materialization failing first, and a
;;; tool-owned failure that survives its own cancellation.

(test maps-an-explicit-pre-execute-cancellation-to-the-before-dispatch-result
  (let ((ctx (mounted))
        (body-calls 0))
    (registered ctx
                (string-tool "t"
                             :execute (lambda (args exec)
                                        (declare (ignore args exec))
                                        (incf body-calls)
                                        "ran")))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (list :kind :cancel)))
    (let ((result (call ctx "t")))
      (is (same '(:is-error t
                   :error (:message "tool call aborted before dispatch"
                           :info (:name "AbortError" :code "ABORTED_BEFORE_DISPATCH"))
                   :content #((:type :text :text "Error: tool call aborted before dispatch")))
                 result))
      (is (= 0 body-calls)))))

(test materializes-a-pre-aborted-call-without-entering-the-pipeline
  (let ((ctx (mounted))
        (policy-calls 0)
        (observed 0))
    (registered ctx (echo-definition))
    (context-on ctx 'tools/pre-execute
                (lambda (exec next)
                  (declare (ignore exec next))
                  (incf policy-calls)
                  (list :kind :allow)))
    (context-on ctx 'tools/result (lambda (exec result) (declare (ignore exec result)) (incf observed)))
    (let ((result (call ctx "echo" :tool-signal (aborted-signal))))
      (is (equal "ABORTED_BEFORE_DISPATCH" (error-code result)))
      ;; Neither the extensible policy stage nor the dispatch ran, and exactly one
      ;; final outcome was published.
      (is (= 0 policy-calls))
      (is (= 1 observed)))))

(test lets-argument-materialization-failure-win-over-a-pre-aborted-signal
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (let ((result (call ctx "echo" :arguments (lambda () nil) :tool-signal (aborted-signal))))
      ;; A snapshot failure is discovered while the call is being materialized,
      ;; which is before the cancellation of an unmaterialized call can be
      ;; decided.
      (is (getf result :is-error))
      (is (contains "losslessly JSON-serializable" (text-of result))))))

(test keeps-a-tool-owned-failure-when-the-body-observes-a-cancellation
  (let ((ctx (mounted)))
    (registered ctx
                (string-tool "uncooperative"
                             :execute (lambda (args exec)
                                        (declare (ignore args))
                                        ;; The body drains its work and reports its
                                        ;; OWN failure, which outranks the
                                        ;; cancellation that arrived during it.
                                        (abort-signal-abort (execution-signal exec) "caller gave up")
                                        (error "the work failed for its own reason"))))
    (let ((result (call ctx "uncooperative")))
      (is (getf result :is-error))
      (is (equal "Error: the work failed for its own reason" (text-of result)))
      (is (null (error-code result))))))
;;; ---------------------------------------------------------------------------
;;; project-content
;;; ---------------------------------------------------------------------------

(defun projected-text (result)
  "The text of RESULT's first content block."
  (getf (aref (getf result :content) 0) :text))

(test project-content-replaces-the-body-content-before-post-execute
  (let* ((ctx (mounted))
         (seen '()))
    (registered ctx
                (echo-with :project-content
                           (lambda (exec result)
                             (declare (ignore exec))
                             (push (getf result :content) seen)
                             (vector (list :type :text :text "projected")))))
    (let ((result (call ctx "echo" :arguments (list "text" "body"))))
      (is (equal "projected" (projected-text result)))
      ;; The projector saw the body's own content.
      (is (equal "body" (getf (aref (first seen) 0) :text))))))

(test a-post-execute-policy-replacement-remains-authoritative
  (let ((ctx (mounted)))
    (registered ctx
                (echo-with :project-content
                           (lambda (exec result)
                             (declare (ignore exec result))
                             (vector (list :type :text :text "projected")))))
    (context-on ctx 'tools/post-execute
                (lambda (exec result next)
                  (declare (ignore exec result next))
                  (list :kind :accept
                        :content (vector (list :type :text :text "policy")))))
    (is (equal "policy" (projected-text (call ctx "echo" :arguments (list "text" "body")))))))

(test a-throwing-project-content-is-contained
  (let ((ctx (mounted)))
    (registered ctx
                (echo-with :project-content
                           (lambda (exec result)
                             (declare (ignore exec result))
                             (error "projector failed"))))
    (is (equal "body" (projected-text (call ctx "echo" :arguments (list "text" "body")))))))

;;; ---------------------------------------------------------------------------
;;; defer-loading
;;; ---------------------------------------------------------------------------

(test a-defer-loading-definition-states-the-flag-in-its-schema
  (let ((ctx (mounted)))
    (registered ctx
                (define-tool
                  (list :name "lazy"
                        :description "deferred definition"
                        :parameters +empty-object+
                        :defer-loading t
                        :output (list :schema (list "type" "string")
                                      :render (lambda (args value)
                                                (declare (ignore args))
                                                (vector (list :type :text :text value))))
                        :execute (lambda (args exec)
                                   (declare (ignore args exec))
                                   "lazy"))))
    (let ((schema (schema-named ctx "lazy")))
      (is (eq t (getf schema :defer-loading)))
      (is (equal '(:name :description :parameters :defer-loading)
                 (plist-keys schema)))))
  ;; A definition that does not ask for it has the three-member shape.
  (let ((ctx (mounted)))
    (registered ctx (echo-definition))
    (is (null (getf (schema-named ctx "echo") :defer-loading)))))

(test only-true-is-a-valid-defer-loading-value
  (signals error
    (define-tool (list :name "bad" :description "bad" :parameters +empty-object+
                       :defer-loading :false
                       :output (list :schema (list "type" "string")
                                     :render (lambda (args value)
                                               (declare (ignore args value))
                                               (vector)))
                       :execute (lambda (args exec) (declare (ignore args exec)) "x")))))

;;; ---------------------------------------------------------------------------
;;; Declared safety classes (RH2.4)
;;; ---------------------------------------------------------------------------

(test a-definition-publishes-its-declared-safety
  (let ((definition (eikonal.harness.native.tools::make-tool-definition
                     (list :name "safety-probe"
                           :description "a probe"
                           :parameters +empty-object+
                           :output (list :schema (list "type" "string")
                                         :render (lambda (args value)
                                                   (declare (ignore args))
                                                   value))
                           :execute (lambda (args exec)
                                      (declare (ignore args exec))
                                      "ok")
                           :safety :read))))
    (is (eq :read
            (getf (eikonal.harness.native.tools::schema-of definition t)
                  :safety)))))

(test an-unknown-safety-class-is-refused-at-definition-time
  (signals error
    (eikonal.harness.native.tools::make-tool-definition
     (list :name "safety-bogus"
           :description "a probe"
           :parameters +empty-object+
           :output (list :schema (list "type" "string")
                         :render (lambda (args value)
                                   (declare (ignore args))
                                   value))
           :execute (lambda (args exec)
                      (declare (ignore args exec))
                      "ok")
           :safety :bogus))))

(test an-unsupported-parameter-type-is-an-expansion-error
  (signals error
    (macroexpand-1 '(define-tool bad-typed-tool
                       (:name "bad_typed_tool" :description "x")
                     ((value uuid))))))
