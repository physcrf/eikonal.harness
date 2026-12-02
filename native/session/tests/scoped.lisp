;;;; scoped.lisp --- scope-filtered dispatch through the captured carrier

(in-package #:eikonal.harness.native.session/tests)

(in-suite session-suite)

(defun event-label (prefix event)
  "PREFIX with EVENT's type spelled the way the original's message spells it."
  (format nil "~a:~a" prefix (string-downcase (string (event-type event)))))

(test a-session-entered-through-a-scoped-context-dispatches-in-that-scope
  (multiple-value-bind (ctx store) (mount-store)
    (let* ((owner (mint-scope ctx (list :name "owner")))
           (other (mint-scope ctx (list :name "other")))
           (heard '()))
      (context-on ctx 'session/event
                  (lambda (session event)
                    (declare (ignore session))
                    (push (event-label "global" event) heard)))
      (context-on (scope-ctx owner) 'session/event
                  (lambda (session event)
                    (declare (ignore session))
                    (push (event-label "owner" event) heard)))
      (context-on (scope-ctx other) 'session/event
                  (lambda (session event)
                    (declare (ignore session))
                    (push (event-label "other" event) heard)))
      (context-on (scope-ctx owner) 'session/created
                  (lambda (session) (push (format nil "owner-created:~a" (session-id session)) heard)))
      (context-on (scope-ctx other) 'session/created
                  (lambda (session) (push (format nil "other-created:~a" (session-id session)) heard)))
      (let ((session (session-store-create store (scope-ctx owner))))
        (session-append session :turn/start (list :turn 1))
        (is (equal (list (format nil "owner-created:~a" (session-id session))
                         "global:turn/start"
                         "owner:turn/start")
                   (reverse heard)))))))

(test a-bare-session-dispatches-without-a-scope
  ;; A session entered through an unscoped context has no routing key, so a
  ;; scoped listener never hears it — events flow up the scope chain, never down.
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore store))
    (let* ((owner (mint-scope ctx (list :name "owner")))
           (heard '()))
      (context-on ctx 'session/event
                  (lambda (session event)
                    (declare (ignore session))
                    (push (event-label "global" event) heard)))
      (context-on (scope-ctx owner) 'session/event
                  (lambda (session event)
                    (declare (ignore session))
                    (push (event-label "owner" event) heard)))
      (let ((bare (create-session ctx)))
        (session-append bare :turn/start (list :turn 1))
        (is (equal '("global:turn/start") (reverse heard)))))))

(test reuses-the-captured-owner-carrier-for-the-paired-disposal
  (multiple-value-bind (ctx store) (mount-store)
    (let* ((owner (mint-scope ctx (list :name "owner")))
           (other (mint-scope ctx (list :name "other")))
           (heard '()))
      (context-on ctx 'session/disposed
                  (lambda (session) (push (format nil "global:~a" (session-id session)) heard)))
      (context-on (scope-ctx owner) 'session/disposed
                  (lambda (session) (push (format nil "owner:~a" (session-id session)) heard)))
      (context-on (scope-ctx other) 'session/disposed
                  (lambda (session) (push (format nil "other:~a" (session-id session)) heard)))
      (let* ((session (session-store-prepare store))
             (detach (session-store-enter store (scope-ctx owner) session)))
        (session-store-announce store session)
        (funcall detach)
        (is (equal (list (format nil "global:~a" (session-id session))
                         (format nil "owner:~a" (session-id session)))
                   (reverse heard)))))))

(test flush-dispatches-through-the-owning-carrier
  (multiple-value-bind (ctx store) (mount-store)
    (let* ((owner (mint-scope ctx (list :name "owner")))
           (flushed '()))
      (context-on ctx 'session/flush
                  (lambda (session) (push (format nil "global:~a" (session-id session)) flushed)))
      (context-on (scope-ctx owner) 'session/flush
                  (lambda (session) (push (format nil "owner:~a" (session-id session)) flushed)))
      (let ((owned (session-store-create store (scope-ctx owner)))
            (bare (create-session ctx)))
        (is (session-store-flush store owned))
        (is (equal (list (format nil "global:~a" (session-id owned))
                         (format nil "owner:~a" (session-id owned)))
                   (sort (copy-list flushed) #'string<)))
        (setf flushed '())
        (is (session-store-flush store bare))
        (is (equal (list (format nil "global:~a" (session-id bare))) flushed))))))

(test distinct-scopes-carry-distinct-keys
  (multiple-value-bind (ctx store) (mount-store)
    (declare (ignore store))
    (let ((a (mint-scope ctx (list :name "a")))
          (b (mint-scope ctx (list :name "b"))))
      (is (not (eq (scope-key-of a) (scope-key-of b)))))))
