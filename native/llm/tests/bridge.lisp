;;;; bridge.lisp --- the service key, the adapter protocol, and the disposers
;;;;
;;;; The protocol-swap wave keeps the legacy package loaded while consumers
;;;; move, so the seam has to answer under both spellings: the key a consumer
;;;; resolves must be one symbol, the adapter protocol must dispatch a provider
;;;; from either package, and a context that still provides the legacy service
;;;; must still serve a native consumer's call.

(in-package #:eikonal.harness.native.llm/tests)

(in-suite llm-suite)

;;; ---------------------------------------------------------------------------
;;; The key
;;; ---------------------------------------------------------------------------

(test the-service-key-is-the-legacy-symbol
  ;; The adapter's `:provide' alist maps the native service name onto this
  ;; symbol, and every consumer imports it.  Two packages spelling `llm' intern
  ;; two different symbols, so the identity is what makes the mapping work.
  (is (eq 'eikonal.harness.native.llm:llm
          'eikonal.harness.llm.llm:llm)))

;;; ---------------------------------------------------------------------------
;;; The adapter protocol, both directions
;;; ---------------------------------------------------------------------------

(defclass legacy-only-adapter (eikonal.harness.llm.llm:llm-adapter) ()
  (:documentation "A provider that still specializes the legacy protocol."))

(defmethod eikonal.harness.llm.llm:adapter-provider-info
    ((adapter legacy-only-adapter) provider)
  (declare (ignore adapter))
  (list :id provider :name "legacy-only"))

(defclass native-only-adapter (llm-adapter) ()
  (:documentation "A provider that specializes the native protocol."))

(defmethod adapter-provider-info ((adapter native-only-adapter) provider)
  (declare (ignore adapter))
  (list :id provider :name "native-only"))

(test a-legacy-provider-dispatches-through-the-native-generic
  (is (same (list :id "route" :name "legacy-only")
            (adapter-provider-info (make-instance 'legacy-only-adapter) "route"))))

(test a-native-provider-dispatches-through-the-legacy-generic
  (is (same (list :id "route" :name "native-only")
            (eikonal.harness.llm.llm:adapter-provider-info
             (make-instance 'native-only-adapter) "route"))))

;;; ---------------------------------------------------------------------------
;;; The disposers
;;; ---------------------------------------------------------------------------

(test activate-resets-the-disposer-list-and-deactivate-runs-it-in-reverse
  (let ((service (make-llm-runtime))
        (order '()))
    (eikonal.harness.native.service:activate service)
    (setf (llm-runtime-disposers service)
          (list (lambda () (push :first order))
                (lambda () (push :second order))))
    (eikonal.harness.native.service:deactivate service)
    (is (same (list :first :second) order))
    (is (null (llm-runtime-disposers service)))))

;;; ---------------------------------------------------------------------------
;;; A composition that has not swapped its row
;;; ---------------------------------------------------------------------------

(test a-context-providing-the-legacy-service-still-serves-native-calls
  ;; The tree row is not swapped yet, so boot compositions still provide the
  ;; legacy `llm' service.  The native entry points forward to it instead of
  ;; failing to resolve a native runtime.
  (let ((ctx (cordis:make-context)))
    (cordis:context-plugin ctx 'eikonal.harness.llm.llm:llm-runtime)
    (is (same #() (llm-list-providers ctx)))))
