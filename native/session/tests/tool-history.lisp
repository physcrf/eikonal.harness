;;;; tool-history.lisp --- the session-folded tool history

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

(defun tools (&rest names)
  (coerce (loop for name in names
                collect (list :name name :description name :parameters nil))
          'vector))

(defun header-event (seq &key (tools (tools "echo")) (reason :change) starts-series)
  (list :type :request/header :seq seq
        :data (append (list :header (append (list :tools tools) ; see below
                                            nil))
                      (list :reason reason)
                      (when starts-series (list :starts-series t)))))

(defun fixed-header-event (seq &key (tools (tools "echo")) (reason :change) starts-series)
  (list :type :request/header :seq seq
        :data (append (list :header (list :tools tools :other '()))
                      (list :reason reason)
                      (when starts-series (list :starts-series t)))))

(defun developer-event (seq message-id header-seq &rest block-args)
  (list :type :developer/message :seq seq
        :data (append (list :message (list :id message-id
                                           :role :developer
                                           :content (coerce block-args 'vector)))
                      (when header-seq (list :header-seq header-seq)))))

(defun addition (name) (list :type :tool-addition :tool-name name))
(defun removal (name) (list :type :tool-removal :tool-name name))

(test an-empty-projection-reports-no-declarations
  (let ((snapshot (tool-history-snapshot (make-tool-history-projection))))
    (is (= 0 (length (getf snapshot :tools))))
    (is (= 0 (length (getf snapshot :updates))))))

(test the-baseline-series-records-the-first-headers-declarations
  (let ((projection (make-tool-history-projection)))
    (tool-history-apply projection (fixed-header-event 1 :tools (tools "echo" "read") :reason :initial))
    (let ((snapshot (tool-history-snapshot projection)))
      (is (= 2 (length (getf snapshot :tools))))
      (is (= 0 (length (getf snapshot :updates)))))))

(test a-developer-message-resolves-its-addition-from-the-cited-header
  (let ((projection (make-tool-history-projection)))
    (tool-history-apply projection (fixed-header-event 1 :tools (tools "echo" "lazy") :reason :initial))
    (tool-history-apply projection (developer-event 2 "d1" 1 (addition "lazy")))
    (let ((snapshot (tool-history-snapshot projection)))
      (is (= 1 (length (getf snapshot :updates))))
      (let ((update (aref (getf snapshot :updates) 0)))
        (is (equal "d1" (getf update :message-id)))
        (is (= 1 (length (getf update :additions))))
        (is (equal "lazy" (getf (aref (getf update :additions) 0) :name)))))))

(test an-addition-with-no-definition-in-the-cited-header-is-refused
  (let ((projection (make-tool-history-projection)))
    (tool-history-apply projection (fixed-header-event 1 :tools (tools "echo")))
    (signals error (tool-history-apply projection (developer-event 2 "d1" 1 (addition "missing"))))
    ;; Without a cited header, no definitions exist to resolve against.
    (signals error (tool-history-apply projection (developer-event 2 "d1" nil (addition "echo"))))))

(test a-series-event-resets-the-baseline-and-the-updates
  (let ((projection (make-tool-history-projection)))
    (tool-history-apply projection (fixed-header-event 1 :tools (tools "echo" "lazy") :reason :initial))
    (tool-history-apply projection (developer-event 2 "d1" 1 (addition "lazy")))
    (tool-history-apply projection (fixed-header-event 3 :tools (tools "echo") :reason :series))
    (let ((snapshot (tool-history-snapshot projection)))
      (is (= 1 (length (getf snapshot :tools))))
      (is (= 0 (length (getf snapshot :updates)))))))

(test a-redeclared-tool-starts-a-new-series
  (let ((projection (make-tool-history-projection)))
    (tool-history-apply projection (fixed-header-event 1 :tools (tools "echo") :reason :initial))
    ;; A change header that carries a different definition for a retained name.
    (let ((changed (list :name "echo" :description "changed" :parameters nil)))
      (tool-history-apply projection (fixed-header-event 2 :tools (vector changed)
                                                         :reason :change))
      (let ((snapshot (tool-history-snapshot projection)))
        (is (equal "changed" (getf (aref (getf snapshot :tools) 0) :description)))
        (is (= 0 (length (getf snapshot :updates))))))))

(test a-header-without-matching-updates-reports-active-declarations-only
  ;; A session written before tool-update emission: the header adds "lazy", no
  ;; developer message records it, so the reconstructed names disagree.
  (let ((projection (make-tool-history-projection)))
    (tool-history-apply projection (fixed-header-event 1 :tools (tools "echo") :reason :initial))
    (tool-history-apply projection (fixed-header-event 2 :tools (tools "echo" "lazy") :reason :change))
    (let ((snapshot (tool-history-snapshot projection)))
      (is (= 2 (length (getf snapshot :tools))))
      (is (= 0 (length (getf snapshot :updates)))))))

(test a-removal-makes-the-names-disagree
  (let ((projection (make-tool-history-projection)))
    (tool-history-apply projection (fixed-header-event 1 :tools (tools "echo") :reason :initial))
    (tool-history-apply projection (developer-event 2 "d1" 1 (removal "echo")))
    ;; The active set still names echo, but the reconstruction no longer offers it.
    (let ((snapshot (tool-history-snapshot projection)))
      (is (= 1 (length (getf snapshot :tools))))
      (is (= 0 (length (getf snapshot :updates)))))))

(defun run-tests-helper () nil)
