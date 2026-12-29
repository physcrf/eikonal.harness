;;;; validation.lisp --- native V4 headers, artifacts, and delivery generations

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun v4-header (&key (id "s") (created-at 1) (seeded nil) (version 4) extra)
  (append (list :version version :id id :created-at created-at
                :is-seeded seeded :delegation-depth 0)
          extra))

(defun known-of (types)
  (let ((table (make-hash-table :test #'eq)))
    (dolist (type types) (setf (gethash type table) t))
    table))

(defun valid-artifact (&key (events (vector (ev :turn/start (list :turn 1))
                                            (ev :turn/end (list :turn 1))))
                            (cut 0) (header (v4-header)))
  (list :header header :inherited-event-count cut
        :events (coerce (loop for event across events
                              for index from 0
                              collect (let ((copy (copy-list event)))
                                        (setf (getf copy :seq) index)
                                        copy))
                        'vector)))

;;; ---------------------------------------------------------------------------
;;; Headers
;;; ---------------------------------------------------------------------------

(test accepts-an-exact-v4-header
  (is (not (null (assert-released-v4-header (v4-header)))))
  (is (not (null (assert-released-v4-header
                  (v4-header :seeded t
                             :extra (list :cwd "/tmp" :parent-session "p"
                                          :origin :subagent :agent-preset "standard")))))))

(test refuses-a-malformed-v4-header
  (dolist (header (list (v4-header :version 3)
                        (v4-header :id 1)
                        (v4-header :created-at -1)
                        (v4-header :seeded :yes)
                        (v4-header :extra (list :cwd "relative"))
                        (v4-header :extra (list :parent-session 1))
                        (v4-header :extra (list :origin :user))
                        (list* :version 4 :id "s" :created-at 1 :is-seeded nil)))
    (is (refused-p (lambda () (assert-released-v4-header header))))))

(test refuses-missing-and-unexpected-header-fields
  (is (signalled-with "lacks required field"
                      (lambda ()
                        (assert-released-v4-header
                         (list :version 4 :id "s" :created-at 1 :is-seeded nil)))))
  (is (signalled-with "unexpected field"
                      (lambda ()
                        (assert-released-v4-header
                         (v4-header :extra (list :surprise t)))))))

(test accepts-an-exact-v5-header-and-refuses-the-old-generation
  (is (not (null (assert-released-v5-header (v4-header :version 5)))))
  (is (signalled-with "expected format v5 header"
                      (lambda () (assert-released-v5-header (v4-header :version 4))))))

;;; ---------------------------------------------------------------------------
;;; Artifacts
;;; ---------------------------------------------------------------------------

(defparameter +artifact-known+ (known-of '(:turn/start :turn/end :user/message)))

(test accepts-a-complete-artifact
  (is (not (null (restore-released-v4-artifact (valid-artifact) +artifact-known+)))))

(test admits-a-v5-artifact-with-the-same-shape-rules
  (is (not (null (restore-released-v5-artifact
                  (valid-artifact :header (v4-header :version 5))
                  +artifact-known+))))
  (is (signalled-with "format v5 contains unknown event type"
                      (lambda ()
                        (restore-released-v5-artifact
                         (valid-artifact :header (v4-header :version 5)
                                         :events (vector (ev :external/event (list))))
                         +artifact-known+)))))

(test refuses-unknown-required-and-malformed-envelopes
      (is (signalled-with "unknown event type"
                      (lambda ()
                        (restore-released-v4-artifact
                         (valid-artifact :events (vector (ev :external/event (list))))
                         +artifact-known+))))
  ;; An unknown ignorable event passes the vocabulary test.
  (is (not (null (restore-released-v4-artifact
                  (valid-artifact :events (vector (append (ev :external/event (list))
                                                         (list :ignorable t))))
                  +artifact-known+))))
  (let ((artifact (valid-artifact)))
    (setf (getf (aref (getf artifact :events) 0) :seq) 3)
    (is (signalled-with "not dense"
                        (lambda () (restore-released-v4-artifact artifact +artifact-known+))))))

(test refuses-inheritance-that-disagrees-with-the-marker
  ;; Unseeded with inherited events.
  (is (signalled-with "has inherited events"
                      (lambda ()
                        (restore-released-v4-artifact (valid-artifact :cut 1)
                                                      +artifact-known+))))
  ;; Seeded without an inherited marker at the cut.
  (is (signalled-with "disagrees with its last inherited end-seed marker"
                      (lambda ()
                        (restore-released-v4-artifact
                         (valid-artifact :cut 1 :header (v4-header :seeded t))
                         +artifact-known+))))
  ;; Seeded with the marker at the cut passes.
  (is (not (null (restore-released-v4-artifact
                  (valid-artifact
                   :cut 1 :header (v4-header :seeded t)
                   :events (vector (append (ev :user/message
                                               (list :role :user
                                                     :source (list :kind :user)
                                                     :content (vector)))
                                           (list :surface-op :append))
                                   (ev :session/end-seed (list :inherited t))))
                  (known-of '(:user/message :session/end-seed)))))))

;;; ---------------------------------------------------------------------------
;;; Delivery
;;; ---------------------------------------------------------------------------

(defun delivery (version through id &optional (seq 5))
  (list :type :session-log-deepseek/delivery-accepted :seq seq :time 1
        :data (append (when version (list :session-format-version version))
                      (list :through-seq through :session-id id))))

(test returns-the-active-generations-session-id
  (is (equal "s" (validate-delivery-accepted (delivery 4 3 "s") 4)))
  ;; Another generation, and another event type, answer nothing.
  (is (null (validate-delivery-accepted (delivery 3 3 "s") 4)))
  (is (null (validate-delivery-accepted (ev :turn/start (list :turn 1)) 4))))

(test refuses-a-malformed-delivery-marker
  (is (signalled-with "must precede its marker"
                      (lambda () (validate-delivery-accepted (delivery 4 6 "s") 4))))
  (is (signalled-with "nonempty Session id"
                      (lambda () (validate-delivery-accepted (delivery 4 3 "") 4))))
  (is (signalled-with "data must be an object"
                      (lambda ()
                        (validate-delivery-accepted
                         (list :type :session-log-deepseek/delivery-accepted
                               :seq 5 :time 1 :data nil) 4)))))

(test reads-the-active-generation-from-the-target-version
  (is (equal "s" (validate-delivery-accepted (delivery 5 3 "s") 5)))
  ;; Each reader answers only for its own generation.
  (is (null (validate-delivery-accepted (delivery 5 3 "s") 4)))
  (is (null (validate-delivery-accepted (delivery 4 3 "s") 5))))

(test v5-relationships-own-the-v5-delivery-generation
  (let ((known (known-of '(:turn/start :session-log-deepseek/delivery-accepted))))
    (let ((v5 (valid-artifact :header (v4-header :version 5)
                              :events (vector (ev :turn/start (list :turn 1))
                                              (delivery 5 0 "other" 1)))))
      (is (signalled-with "names the wrong Session"
                          (lambda () (restore-released-v5-artifact v5 known)))))
    ;; A marker for another generation is inert, not a foreign owner.
    (let ((v4 (valid-artifact :header (v4-header)
                              :events (vector (ev :turn/start (list :turn 1))
                                              (delivery 5 0 "other" 1)))))
      (is (not (null (restore-released-v4-artifact v4 known)))))))
