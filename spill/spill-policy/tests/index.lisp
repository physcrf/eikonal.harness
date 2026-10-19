;;;; index.lisp --- the plugin's post-execute hook

(in-package #:eikonal.harness.spill.spill-policy/tests)

(in-suite spill-policy-suite)

(defclass fake-spill-store (spill-store)
  ((saved :initform '() :accessor fake-store-saved)))

(defmethod save-text ((store fake-spill-store) input)
  "Record INPUT and answer a ref the notice can render."
  (push input (fake-store-saved store))
  (list :locator "spill://tool-result.txt"
        :retrieval-hint "Use read to view the saved result."))

(defclass fake-agent ()
  ((session :initarg :session :reader agent-session)))

(defun policy-context (&key (max-inline-tokens 20) (store t))
  "A fresh context with the plugin mounted and STORE provided when asked.

The plugin injects `tools', so a token value stands in for the tool runtime; the
hook only needs the waterfall, which any context can run."
  (let ((ctx (cordis:make-context)))
    (cordis:context-provide ctx +tool-runtime-service-name+ t)
    (when store
      ;; The service class registers itself under the spill package's name when
      ;; constructed with a context, so no explicit provide is needed.
      (make-instance 'fake-spill-store :ctx ctx))
    (cordis:context-plugin ctx 'spill-policy
                           (when (member :max-inline-tokens (list :max-inline-tokens))
                             (list :max-inline-tokens max-inline-tokens)))
    ctx))

(defun post-execute (ctx exec result)
  "Drive the `tools/post-execute' waterfall through the plugin's hook."
  (cordis:context-waterfall
   ctx 'tools/post-execute exec result
   (lambda (exec result next)
     (declare (ignore exec result next))
     (list :kind :accept))))

(defun exec-for (name &key parent)
  (list :name name :call-id "call-1" :parent parent
        :agent (make-instance 'fake-agent
                              :session (session-create "spill-policy-session"))))

(test a-negative-budget-is-refused
  ;; A config failure leaves the fiber failed; awaiting it reports why.  The
  ;; `tools' dependency is satisfied so the failure is the budget, not a wait.
  (dolist (cap (list -1 1.5))
    (let* ((ctx (cordis:make-context)))
      (cordis:context-provide ctx +tool-runtime-service-name+ t)
      (let ((fiber (cordis:context-plugin ctx 'spill-policy
                                          (list :max-inline-tokens cap))))
        (is (eq :failed (cordis:fiber-state fiber)))
        (signals error (cordis:fiber-await fiber))))))

(test the-plugin-registers-no-hook-when-the-budget-is-omitted
  (let* ((ctx (cordis:make-context))
         (exec (exec-for "bash"))
         (result (list :content (vector (text "hello"))))
         (decision (post-execute ctx exec result)))
    (is (eq :accept (getf decision :kind)))
    (is (null (getf decision :content)))))

(test a-result-within-the-budget-is-left-alone
  (let* ((ctx (policy-context :max-inline-tokens 100))
         (exec (exec-for "bash"))
         (result (list :content (vector (text "hello"))))
         (decision (post-execute ctx exec result)))
    (is (eq :accept (getf decision :kind)))
    (is (null (getf decision :content)))))

(test an-over-budget-result-is-retained-behind-a-spill-notice
  ;; The budget must still fit the worst notice, so a real spill needs room for
  ;; the notice text plus the retained ends; 2000 characters against 200 tokens
  ;; leaves both.
  (let* ((ctx (policy-context :max-inline-tokens 200))
         (exec (exec-for "bash"))
         (result (list :content (vector (text (make-string 2000 :initial-element #\a)))))
         (decision (post-execute ctx exec result))
         (content (getf decision :content))
         (store (cordis:context-get ctx 'spill-store))
         (rendered (with-output-to-string (out)
                     (loop for block across content
                           do (format out "~a" (getf block :text))))))
    (is (eq :accept (getf decision :kind)))
    (is (not (null content)))
    ;; The full text was saved, and the model sees a shortened preview plus the
    ;; notice that says where the rest went.
    (is (= 1 (length (fake-store-saved store))))
    (is (= 2000 (length (getf (first (fake-store-saved store)) :content))))
    (is (< (length rendered) 2000))
    (is (search "Omitted" rendered))
    (is (search "spill://tool-result.txt" rendered))))

(test a-missing-store-keeps-the-inline-content
  (let* ((ctx (policy-context :max-inline-tokens 20 :store nil))
         (exec (exec-for "bash"))
         (result (list :content (vector (text (make-string 200 :initial-element #\a)))))
         (decision (post-execute ctx exec result)))
    (is (eq :accept (getf decision :kind)))
    (is (null (getf decision :content)))))
