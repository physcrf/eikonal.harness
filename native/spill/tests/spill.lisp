;;;; spill.lisp --- the seam contract
;;;;
;;;; The source suite loaded each backend as a Cordis plugin and read the store
;;;; back with `context-get' under the base class's pinned `spillStore' name.
;;;; Here every backend is a native service mounted through the compat adapter's
;;;; NATIVE-CONTEXT-PLUGIN with a `:provide' alist mapping its own native name
;;;; onto +SPILL-STORE-SERVICE-NAME+ — the exact symbol a consumer resolves — and
;;;; HOST-SERVICE performs that read.  The checks are the source's.

(in-package #:eikonal.harness.native.spill/tests)

(in-suite spill-suite)

;;; ---------------------------------------------------------------------------
;;; A minimal concrete backend
;;; ---------------------------------------------------------------------------

(defclass stub-store (spill-store)
  ((last :initform nil :accessor stub-store-last))
  (:documentation
   "A deterministic backend: records the last request, answers a fixed ref.

The source declared the same subclass with `cordis:defservice'.  A native backend
is a plain CLOS class, so it is constructed with an explicit :NAME and mounted by
the fixture; the class inherits the seam's ACTIVATE/DEACTIVATE contract."))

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

;;; ---------------------------------------------------------------------------
;;; Mounting
;;; ---------------------------------------------------------------------------

(defun mount-store (ctx store)
  "Mount STORE over CTX under the seam key, answering the adapter's fiber.

The `:provide' alist is the registration the source's base class performed by
pinning its service name; a second mount of the same key is what the tree refuses."
  (cordis:context-plugin
   ctx 'eikonal.harness.native.compat:native-context-plugin
   (list :services (list store)
         :provide (list (cons (eikonal.harness.native.service:service-name store)
                              +spill-store-service-name+)))))

(defun stub-of (ctx)
  "The store CTX provides under the seam's key."
  (eikonal.harness.native.compat:host-service ctx +spill-store-service-name+))

(defun make-stub (&key (name :stub-store))
  "A fresh stub backend registered under the native NAME."
  (make-instance 'stub-store :name name))

;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(test a-concrete-backend-registers-and-saves-text
  (let* ((ctx (cordis:make-context))
         (fiber (mount-store ctx (make-stub))))
    (is (eq :active (cordis:fiber-state fiber)))
    (let* ((store (stub-of ctx))
           (ref (save-text store (request "hello"))))
      (is (typep store 'stub-store))
      (is (equal (list :locator "/stub/web_fetch.txt" :bytes 5
                       :retrieval-hint "Use the stub reader.")
                 ref))
      (is (string= "hello" (save-text-spill-content (stub-store-last store))))
      (is (string= "s1" (spill-owner-session-id
                         (save-text-spill-owner (stub-store-last store))))))))

(test a-second-implementation-is-refused
  ;; One implementation per tree key.  Each native-context-plugin starts its own
  ;; native context, so the native side could hold two backends; what refuses the
  ;; second is the adapter's provide of +SPILL-STORE-SERVICE-NAME+, the same
  ;; one-implementation-per-context rule the source got from Cordis' own guard.
  (let ((ctx (cordis:make-context)))
    (is (eq :active (cordis:fiber-state (mount-store ctx (make-stub)))))
    (is (eq :failed (cordis:fiber-state (mount-store ctx (make-stub)))))
    ;; the first implementation is still the one registered
    (is (typep (stub-of ctx) 'stub-store))))

(test disposal-releases-the-service
  (let* ((ctx (cordis:make-context))
         (fiber (mount-store ctx (make-stub))))
    (is (typep (stub-of ctx) 'stub-store))
    (cordis:fiber-dispose fiber)
    (is (null (stub-of ctx)))))

(test the-base-service-implements-nothing
  ;; The stand-in for `abstract saveText': a backend that forgets to implement it
  ;; says so at the call.
  (let* ((ctx (cordis:make-context))
         (fiber (mount-store ctx (make-instance 'spill-store
                                                :name :base-spill-store))))
    (is (eq :active (cordis:fiber-state fiber)))
    (signals error (save-text (stub-of ctx) (request "hello")))))
