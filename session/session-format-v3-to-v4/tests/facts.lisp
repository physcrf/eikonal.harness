;;;; facts.lisp --- child catalog evidence

(in-package #:eikonal.harness.session.session-format-v3-to-v4/tests)

(in-suite session-format-v3-to-v4-suite)

(defun catalog-value (&rest overrides)
  (append overrides (list :version 0 :child-id "c" :child-created-at 1
                          :mode :continuable :label "child")))

(test accepts-supported-versioned-catalog-facts
  (is (not (null (catalog-fact (catalog-value)))))
  (is (not (null (catalog-fact (list :version 1 :child-id "c" :child-created-at 1
                                     :mode :one-shot)))))
  (is (not (null (catalog-fact (list :version 2 :child-id "c" :child-created-at 1
                                     :mode :external))))))

(test refuses-unsupported-catalog-facts
  (dolist (value (list (catalog-value :version 3)
                       (catalog-value :child-id 1)
                       (catalog-value :mode :queued)
                       (catalog-value :version 2 :mode :continuable)
                       (catalog-value :version 0 :mode :unknown)
                       (catalog-value :label nil)
                       (catalog-value :child-created-at -1)))
    (is (refused-p (lambda () (catalog-fact value))))))

(test validates-supplemental-child-evidence
  (is (not (null
            (child-catalog-source
             (list :child-id "c" :child-created-at 1 :descriptor-count 1
                   :descriptor (list :version 2 :provider "p" :mode :one-shot))))))
  (is (signalled-with "requires historical child identity"
                      (lambda ()
                        (child-catalog-source (list :child-id "c" :child-created-at 1
                                                    :descriptor-count 0)))))
  (is (refused-p (lambda ()
                   (child-catalog-source (list :child-id "c" :child-created-at 1
                                               :descriptor-count -1 :descriptor nil))))))

(test projects-only-one-known-descriptor-into-a-fact
  (let ((source (list :child-id "c" :child-created-at 1 :descriptor-count 1
                      :descriptor (list :version 2 :provider "p" :mode :one-shot
                                        :label "kid"))))
    (is (same (list :version 0 :child-id "c" :child-created-at 1
                    :mode :one-shot :label "kid")
              (child-catalog-fact source))))
  ;; V1 described only continuable children and carried no mode.
  (is (eq :continuable
          (getf (child-catalog-fact
                 (list :child-id "c" :child-created-at 1 :descriptor-count 1
                       :descriptor (list :version 1 :provider "p" :label "kid")))
                :mode)))
  ;; No single known descriptor means no fact.
  (is (null (child-catalog-fact
             (list :child-id "c" :child-created-at 1 :descriptor-count 2
                   :descriptor (list :version 2 :provider "p" :mode :one-shot)))))
  (is (null (child-catalog-fact
             (list :child-id "c" :child-created-at 1 :descriptor-count 1
                   :descriptor (list :version 9 :provider "p"))))))

(test refuses-an-invalid-provider-or-mode
  (is (signalled-with "invalid subagent descriptor provider"
                      (lambda ()
                        (child-catalog-fact
                         (list :child-id "c" :child-created-at 1 :descriptor-count 1
                               :descriptor (list :version 2 :provider 7
                                                 :mode :one-shot))))))
  (is (signalled-with "invalid subagent descriptor mode"
                      (lambda ()
                        (child-catalog-fact
                         (list :child-id "c" :child-created-at 1 :descriptor-count 1
                               :descriptor (list :version 2 :provider "p"
                                                 :mode :weird)))))))

(test collects-a-subagent-childs-own-descriptor
  (let ((artifact (list :header (list :id "child" :created-at 1
                                      :origin :subagent :parent-session "parent")
                        :inherited-event-count 1
                        :events (vector (list :type :subagent/descriptor :seq 0
                                              :data (list :version 2 :provider "inherited"
                                                          :mode :one-shot))
                                        (list :type :subagent/descriptor :seq 1
                                              :data (list :version 2 :provider "own"
                                                          :mode :one-shot))))))
    (let ((source (historical-child-catalog-source artifact)))
      (is (equal "child" (getf source :child-id)))
      (is (eql 1 (getf source :descriptor-count)))
      (is (equal "own" (getf (getf source :descriptor) :provider)))))
  (is (signalled-with "requires a subagent child"
                      (lambda ()
                        (historical-child-catalog-source
                         (list :header (list :id "x" :created-at 1 :origin :user)
                               :inherited-event-count 0 :events (vector))))))
  (is (signalled-with "requires a subagent child"
                      (lambda ()
                        (historical-child-catalog-source
                         (list :header (list :id "x" :created-at 1 :origin :subagent)
                               :inherited-event-count 0 :events (vector)))))))
