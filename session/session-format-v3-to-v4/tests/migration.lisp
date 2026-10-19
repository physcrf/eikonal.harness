;;;; migration.lisp --- the adjacent V3-to-V4 stage

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun v3-header (&key (id "s") (created-at 1) (seeded nil) parent)
  (append (list :version 3 :id id :created-at created-at :is-seeded seeded
                :delegation-depth 0)
          (when parent (list :parent-session parent))))

(defun source-events (events)
  "EVENTS with their sequence numbers made dense."
  (loop for event in events
        for index from 0
        collect (let ((copy (copy-list event)))
                  (setf (getf copy :seq) index)
                  copy)))

(defun run-conversion (children events &key (seeded nil) (source-cut 0) header)
  (let* ((source (or header (v3-header :seeded seeded)))
         (declaration (create-session-format-v3-to-v4 children))
         (input (list :source-header source
                      :target-header (migrate-v3-header source)
                      :source-inherited-event-count source-cut
                      :source-kind :decoded))
         (stage (funcall (session-format-migration-create-stage declaration) input))
         (collector (make-session-format-event-collector)))
    (dolist (event (source-events events))
      (funcall (session-format-migration-stage-transform-event stage)
               event collector))
    (let ((cut (funcall (session-format-migration-stage-finish stage) collector)))
      (list :cut cut
            :events (coerce (session-format-event-collector-values collector) 'list)))))

;;; ---------------------------------------------------------------------------
;;; The declaration
;;; ---------------------------------------------------------------------------

(test bumps-a-validated-v3-header
  (let ((header (migrate-v3-header (v3-header))))
    (is (eql 4 (getf header :version)))
    (is (equal "s" (getf header :id))))
  (is (refused-p (lambda () (migrate-v3-header (v3-header :created-at -1))))))

(test the-header-only-declaration-refuses-a-stage
  (is (signalled-with "explicit historical child facts"
                      (lambda ()
                        (funcall (session-format-migration-create-stage
                                  session-format-v3-to-v4)
                                 (list :source-header (v3-header)))))))

;;; ---------------------------------------------------------------------------
;;; Converting events
;;; ---------------------------------------------------------------------------

(defun user-row (&rest extra)
  (append (list :type :user/message :time 1
                :data (list :id "u" :role :user
                            :source (list :kind :plugin :plugin "compact")
                            :content (vector (list :type :future))))
          extra))

(test rewrites-sources-lifts-results-and-namespaces-content
  (let* ((tool-row (user-row))
         (events (run-conversion
                  nil
                  (list (list :type :turn/start :time 1 :data (list :turn 1))
                        (list :type :step/start :time 1 :data (list :turn 1 :step 1))
                        tool-row
                        (list :type :tool/result :time 1
                              :surface-op :append
                              :data (list :message
                                          (list :id "m1" :role :user
                                                :source (list :kind :tool :call-id "c1")
                                                :content
                                                (vector (list :type :tool-result
                                                              :tool-call-id "c1"
                                                              :content
                                                              (vector (list :type :text
                                                                            :text "ok")))))))
                        (list :type :step/end :time 1 :data (list :turn 1 :step 1))
                        (list :type :turn/end :time 1 :data (list :turn 1))))))
    (let* ((emitted (getf events :events))
           (user (first (remove-if-not (lambda (event)
                                          (eq (getf event :type) :user/message))
                                        emitted)))
           (result (first (remove-if-not (lambda (event)
                                            (eq (getf event :type) :tool/result))
                                          emitted))))
      (is (eq :compact-checkpoint (getf (getf (getf user :data) :source) :kind)))
      (is (eq (intern "PLUGIN:FUTURE" :keyword)
              (getf (aref (getf (getf user :data) :content) 0) :type)))
      (is (eq :tool (getf (getf (getf result :data) :message) :role)))
      (is (equal "c1" (getf (getf (getf result :data) :message) :tool-call-id)))
      (is (equal "m1" (getf (getf (getf result :data) :message) :id))))))

(test refuses-an-unknown-required-event-and-keeps-unknown-ignorable-opaque
  (is (signalled-with "unknown event type"
                      (lambda ()
                        (run-conversion nil (list (list :type :external/event
                                                        :time 1
                                                        :data (list)))))))
  (let ((events (run-conversion
                 nil
                 (list (append (list :type :external/event :time 1
                                     :data (list :x 1))
                               (list :ignorable t))))))
    (is (eq (intern "PLUGIN:EXTERNAL/EVENT" :keyword)
            (getf (first (getf events :events)) :type)))))

(test refuses-non-dense-source-events
  (let* ((declaration (create-session-format-v3-to-v4 nil))
         (input (list :source-header (v3-header)
                      :target-header (migrate-v3-header (v3-header))
                      :source-inherited-event-count 0
                      :source-kind :decoded))
         (stage (funcall (session-format-migration-create-stage declaration) input))
         (collector (make-session-format-event-collector)))
    (is (signalled-with "must be dense"
                        (lambda ()
                          (funcall (session-format-migration-stage-transform-event stage)
                                   (list :type :turn/start :seq 3 :time 1
                                         :data (list :turn 1))
                                   collector))))))

(test closes-an-interrupted-turn-before-a-spliced-follow-up-turn
  (let* ((events (run-conversion
                  nil
                  (list (list :type :turn/start :time 1 :data (list :turn 1))
                        (list :type :step/start :time 1 :data (list :turn 1 :step 1))
                        (list :type :step/end :time 1 :data (list :turn 1 :step 1))
                        (list :type :agent/inbox/spliced :time 1
                              :data (list :target :next-turn :start 0
                                          :inserted (vector (list :id "u" :role :user
                                                                  :source (list :kind :user)
                                                                  :content (vector)))))
                        (list :type :turn/start :time 2 :data (list :turn 2)))))
         (emitted (getf events :events))
         (interrupted (find-if (lambda (event)
                                 (and (eq (getf event :type) :turn/end)
                                      (eql 1 (getf (getf event :data) :turn))))
                               emitted)))
    (is (not (null interrupted)))
    (is (eq :interrupted (getf (getf (getf interrupted :data) :reason) :kind)))
    ;; The interrupted close precedes the follow-up turn.
    (is (< (position interrupted emitted :test #'eq)
           (position-if (lambda (event)
                          (and (eq (getf event :type) :turn/start)
                               (eql 2 (getf (getf event :data) :turn))))
                        emitted)))))

;;; ---------------------------------------------------------------------------
;;; Child catalog facts
;;; ---------------------------------------------------------------------------

(defun child-evidence (&key (id "c") (created-at 2) (mode :one-shot) (label nil))
  (append (list :child-id id :child-created-at created-at
                :descriptor-count 1
                :descriptor (append (list :version 2 :provider "p" :mode mode)
                                    (when label (list :label label))))))

(test appends-a-catalog-fact-for-each-historical-child
  (let* ((events (run-conversion
                  (list (child-evidence))
                  (list (list :type :turn/start :time 1 :data (list :turn 1))
                        (list :type :turn/end :time 1 :data (list :turn 1)))))
         (catalog (find-if (lambda (event)
                             (eq (getf event :type) :subagent/catalog))
                           (getf events :events))))
    (is (not (null catalog)))
    (is (equal "c" (getf (getf catalog :data) :child-id)))
    (is (eq :one-shot (getf (getf catalog :data) :mode)))))

(test refuses-a-child-that-conflicts-with-the-parents-own-catalog
  (let ((catalog-row (list :type :subagent/catalog :time 1
                           :data (list :version 1 :child-id "c"
                                       :child-created-at 2 :mode :unknown))))
    (is (signalled-with "conflicts with its parent catalog"
                        (lambda ()
                          (run-conversion
                           (list (child-evidence :mode :one-shot))
                           (list catalog-row)))))))
