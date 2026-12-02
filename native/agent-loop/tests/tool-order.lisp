;;;; tool-order.lisp --- the loop-level canonical tool order
;;;;
;;;; One test per upstream `it' in `tool-order.spec.ts'.  The claim is that the
;;;; request/header event, and therefore the request the adapter receives, carries
;;;; the assembly's canonical tool order — the prompt registry's configured
;;;; `toolOrder', or lexicographic name order — whatever order the tool plugins
;;;; happened to register in.  Registration order is a concurrent loading artifact
;;;; and must not leak downstream.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A frozen request has no counterpart here
;;;;     The first and third cases also assert `Object.isFrozen(requests[0])', the
;;;;     marker the reconstruction invariant keys on.  `deepFreeze' is the identity
;;;;     function in this port, so nothing in it can be frozen and no case can say
;;;;     that it is; the order assertions, which are what the cases are about, are
;;;;     kept in full.
;;;;
;;;;   No `waitForIdle'
;;;;     `followup' drives its turn to the end before it answers, so a case reads
;;;;     the log as soon as the send returns and the idle waiter the original spins
;;;;     has nothing to wait for.

(in-package #:eikonal.harness.native.agent-loop/tests)

(in-suite agent-loop-suite)

(defun register-named (ctx name)
  "Register one content tool named NAME through CTX's tool registry."
  (tool-runtime-register
   (tools-of ctx) ctx
   (define-content-tool-fixture
     (list :name name
           :description (format nil "the ~a tool" name)
           :parameters +empty-object+
           :execute (lambda (args exec)
                      (declare (ignore args exec))
                      (vector (list :type :text :text name)))))))

(defun header-of (agent)
  "The request/header AGENT's session last logged, or NIL."
  (fold-request-header (session-events (agent-session agent) 0 nil :decode nil)))

(defun header-tool-names (agent)
  "The tool names AGENT's logged request/header carries, in order."
  (map 'list (lambda (tool) (getf tool :name)) (getf (header-of agent) :tools)))

(defun request-tool-names (adapter)
  "The tool names the request ADAPTER first served carries, in order."
  (map 'list (lambda (tool) (getf tool :name))
       (getf (first-request adapter) :tools)))

(defun run-turn (registration-order &optional tool-order)
  "Register tools in REGISTRATION-ORDER, run one text-only turn, answer the three.

TOOL-ORDER, when supplied, is the prompt registry's configured order."
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "done"))))
         (ctx (plugin-ctx :system-prompt-config
                          (when tool-order (list :tool-order tool-order)))))
    (dolist (name registration-order) (register-named ctx name))
    (let ((agent (plugin-agent ctx "a1" adapter)))
      (agent-followup agent (user-text "go"))
      (values ctx agent adapter))))

;;; ---------------------------------------------------------------------------
;;; Canonical order
;;; ---------------------------------------------------------------------------

(test logs-the-request-header-with-tools-in-canonical-order-not-registration-order
  (multiple-value-bind (ctx agent adapter) (run-turn (list "zulu" "alpha" "mike"))
    (declare (ignore ctx))
    ;; The dispatched request is built FROM the logged header, whose tools the
    ;; assembly has already canonicalized.
    (is (same '("alpha" "mike" "zulu") (header-tool-names agent)))
    (is (same '("alpha" "mike" "zulu") (request-tool-names adapter)))
    (is (equal (session-id (agent-session agent))
               (getf (first-request adapter) :session-id)))))

(test produces-the-same-header-order-for-any-registration-order
  (multiple-value-bind (ctx first) (run-turn (list "alpha" "mike" "zulu"))
    (declare (ignore ctx))
    (multiple-value-bind (ctx second) (run-turn (list "zulu" "mike" "alpha"))
      (declare (ignore ctx))
      (is (same '("alpha" "mike" "zulu") (header-tool-names first)))
      (is (same (header-tool-names first) (header-tool-names second))))))

(test honors-a-configured-tool-order-in-the-logged-header-and-the-dispatched-request
  (multiple-value-bind (ctx agent adapter)
      (run-turn (list "alpha" "zulu" "mike") (vector "zulu" +tool-order-rest+))
    (declare (ignore ctx))
    (is (same '("zulu" "alpha" "mike") (header-tool-names agent)))
    (is (same '("zulu" "alpha" "mike") (request-tool-names adapter)))))

(test closes-a-no-step-turn-when-tool-order-names-an-unregistered-tool
  ;; The assembly refuses an order naming a tool nobody registered, so the turn
  ;; opens and closes without ever reaching a step.
  (let* ((adapter (make-instance 'mock-adapter :script (list (text-response "never sent"))))
         (ctx (plugin-ctx :system-prompt-config
                          (list :tool-order (vector "ghost" +tool-order-rest+)))))
    (register-named ctx "alpha")
    (let* ((agent (agent-loop-create (loop-service ctx) "a1"
                                     (list :provider "mock" :model "mock")))
           (types (progn (agent-followup agent (user-text "go"))
                         (event-types (agent-session agent)))))
      (is (zerop (length (mock-adapter-requests adapter))))
      (is (null (header-of agent)))
      (is (find :turn/start types))
      (is (find :turn/end types))
      (is (null (find :step/start types)))
      (is (null (find :step/end types))))))
