;;;; suite.lisp --- the remote access decisions

(in-package #:eikonal.harness.api.remote-access/tests)

(def-suite remote-access-suite :description "The remote access decisions.")

(in-suite remote-access-suite)

(defun principal (kind &rest members)
  (append (list :kind kind) members))

(defun resource (kind &optional id)
  (append (list :kind kind) (when id (list :id id))))

(defun binding (&key (resources '()) (actions '()) condition)
  (list :resources resources :actions actions :condition condition))

(test a-principal-compares-through-its-canonical-text
  ;; Member order does not matter.
  (is (equal (canonical-json (list :kind :peer :id "p1"))
             (canonical-json (list :id "p1" :kind :peer))))
  (is (not (equal (canonical-json (list :kind :peer :id "p1"))
                  (canonical-json (list :kind :peer :id "p2")))))
  (is (equal "{\"a\":[1,2]}" (canonical-json (list "a" (vector 1 2))))))

(test the-owner-and-the-follow-action-are-always-allowed
  (is (eq :allow (decide-access (principal :owner) "session/read" (list (resource :session "s1")) '())))
  (is (eq :allow (decide-access (principal :peer) "remoteAccess/follow"
                                (list (resource :global)) '()))))

(test a-peer-needs-an-allowing-binding-per-resource
  (let ((bindings (list (binding :resources (list (resource :session "s1"))
                                 :actions (list "session/read")))))
    ;; The named resource and action pass.
    (is (eq :allow (decide-access (principal :peer) "session/read"
                                  (list (resource :session "s1")) bindings)))
    ;; Another action or resource does not.
    (is (eq :no-allow (decide-access (principal :peer) "session/write"
                                     (list (resource :session "s1")) bindings)))
    (is (eq :no-allow (decide-access (principal :peer) "session/read"
                                     (list (resource :session "s2")) bindings)))
    ;; With no bindings at all the principal is not allowed either.
    (is (eq :no-allow (decide-access (principal :peer) "session/read"
                                     (list (resource :session "s1")) '())))))

(test a-refusing-condition-carries-its-reason
  (let ((bindings (list (binding :resources (list (resource :session "s1"))
                                 :actions (list "session/read")
                                 :condition (lambda (action resource args)
                                              (declare (ignore action resource args))
                                              (list :refuse "expired"))))))
    (let ((decision (decide-access (principal :peer) "session/read"
                                   (list (resource :session "s1")) bindings)))
      (is (eq :refuse (first decision)))
      (is (equal "expired" (second decision)))))
  ;; A condition that agrees allows.
  (let ((bindings (list (binding :resources (list (resource :global))
                                 :actions (list "session/read")
                                 :condition (lambda (action resource args)
                                              (declare (ignore action resource args))
                                              :allow)))))
    (is (eq :allow (decide-access (principal :peer) "session/read"
                                  (list (resource :global)) bindings)))))

(test a-failing-policy-is-a-policy-failure-not-a-denial
  (let ((bindings (list (binding :resources (list (resource :global))
                                 :actions (list "session/read")
                                 :condition (lambda (action resource args)
                                              (declare (ignore action resource args))
                                              (error "boom"))))))
    (is (eq :policy-failed (decide-access (principal :peer) "session/read"
                                          (list (resource :global)) bindings)))))

(test the-opening-snapshot-hides-the-owners-grants
  (is (equal '(:type :baseline :owner t) (snapshot-for (principal :owner) '())))
  (is (equal (list :type :baseline :owner nil :grants '((:resource (:kind :global))))
             (snapshot-for (principal :peer)
                           (list (list :resource (resource :global)))))))

(test a-changed-snapshot-produces-upserts-and-removals
  (let ((grants (list (list :resource (resource :session "s1") :actions '("read"))
                      (list :resource (resource :session "s2") :actions '("read")))))
    (let ((frames (grant-frames grants grants)))
      ;; Nothing changed: nothing is sent.
      (is (null frames)))
    (let ((next (list (list :resource (resource :session "s1") :actions '("read" "write")))))
      (let ((frames (grant-frames grants next)))
        ;; s1's actions changed and s2 disappeared.
        (is (= 2 (length frames)))
        (is (eq :upsert (getf (first frames) :type)))
        (is (eq :remove (getf (second frames) :type)))
        (is (equal "s2" (getf (getf (second frames) :resource) :id)))))))

(defun run-tests ()
  "Run the whole suite and report."
  (let* ((results (run 'remote-access-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: Harness remote access Common Lisp port~%"
            passed)
    (unless passed
      (error "The remote access test suite failed."))
    passed))
