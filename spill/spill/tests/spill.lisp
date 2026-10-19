;;;; spill.lisp --- the seam contract

(in-package #:eikonal.harness.spill.spill/tests)

(in-suite spill-suite)

;;; Minimal concrete backend: records the last request, returns a fixed ref.

(cordis:defservice stub-store (spill-store)
    ((last :initform nil :accessor stub-store-last)))

(defmethod save-text ((store stub-store) input)
  (setf (stub-store-last store) input)
  (list :locator (spill-locator (format nil "/stub/~a"
                                        (save-text-spill-suggested-name input)))
        :bytes (length (sb-ext:string-to-octets (save-text-spill-content input)
                                                :external-format :utf-8))
        :retrieval-hint "Use the stub reader."))

(defun request (content)
  "A save request for CONTENT, spelled the way the original's helper spells it."
  (list :owner (list :session-id "s1")
        :source (list :kind :tool :tool-name "web_fetch" :call-id "c1"
                      :label "result")
        :suggested-name "web_fetch.txt"
        :content content))

(test a-concrete-backend-registers-and-saves-text
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'stub-store)))
    (is (eq :active (cordis:fiber-state fiber)))
    (let* ((store (cordis:context-get ctx 'spill-store))
           (ref (save-text store (request "hello"))))
      (is (typep store 'stub-store))
      (is (equal (list :locator "/stub/web_fetch.txt" :bytes 5
                       :retrieval-hint "Use the stub reader.")
                 ref))
      (is (string= "hello" (save-text-spill-content (stub-store-last store))))
      (is (string= "s1" (spill-owner-session-id
                         (save-text-spill-owner (stub-store-last store))))))))

(test a-second-implementation-is-refused
  ;; One implementation per context.  The original's `ctx.plugin` rejects; here
  ;; the framework reports a failed load on the fiber instead of signalling, so
  ;; the failure is read back from the fiber's state.
  (let ((ctx (cordis:make-context)))
    (is (eq :active (cordis:fiber-state (cordis:context-plugin ctx 'stub-store))))
    (is (eq :failed (cordis:fiber-state (cordis:context-plugin ctx 'stub-store))))
    ;; the first implementation is still the one registered
    (is (typep (cordis:context-get ctx 'spill-store) 'stub-store))))

(test disposal-releases-the-service
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'stub-store)))
    (is (typep (cordis:context-get ctx 'spill-store) 'stub-store))
    (cordis:fiber-dispose fiber)
    (is (null (cordis:context-get ctx 'spill-store)))))

(test the-base-service-implements-nothing
  ;; The stand-in for `abstract saveText`: a backend that forgets to implement it
  ;; says so at the call.
  (let* ((ctx (cordis:make-context))
         (fiber (cordis:context-plugin ctx 'spill-store)))
    (is (eq :active (cordis:fiber-state fiber)))
    (signals error (save-text (cordis:context-get ctx 'spill-store)
                              (request "hello")))))
