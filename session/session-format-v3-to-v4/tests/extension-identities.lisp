;;;; extension-identities.lisp --- opaque namespacing and the fixed V3 vocabulary

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(test namespaces-only-unknown-ignorable-events
  (let ((unknown (append (event :external/event (list :anything t))
                         (list :ignorable t))))
    (is (eq (intern "PLUGIN:EXTERNAL/EVENT" :keyword)
            (getf (namespace-v3-opaque-event unknown) :type)))
    (is (eq t (getf (namespace-v3-opaque-event unknown) :ignorable))))
  ;; A known ignorable event keeps its type.
  (let ((known (append (event :tool/result (list :message nil))
                       (list :ignorable t))))
    (is (eq known (namespace-v3-opaque-event known))))
  ;; A non-ignorable unknown event is not namespaced here.
  (let ((required (event :external/event (list :anything t))))
    (is (eq required (namespace-v3-opaque-event required)))))

(test the-historical-vocabulary-is-a-fixed-set
  (is (gethash :turn/start +released-v3-event-types+))
  (is (gethash :tool/result +released-v3-event-types+))
  (is (not (gethash :developer/message +released-v3-event-types+)))
  (is (not (gethash :working-directory/change +released-v3-event-types+))))
