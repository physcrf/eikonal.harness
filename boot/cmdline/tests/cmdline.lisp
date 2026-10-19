;;;; cmdline.lisp --- the handoff a launcher publishes and a row reads back

(in-package #:eikonal.harness.boot.cmdline/tests)

(in-suite cmdline-suite)

;;; ---------------------------------------------------------------------------
;;; The arguments
;;; ---------------------------------------------------------------------------

(test the-arguments-are-a-snapshot-the-caller-cannot-change
  (let ((args (list "--resume" "abc")))
    (let ((ctx (a-launcher :args args)))
      ;; the launcher's list is copied, so appending to it afterwards cannot
      ;; reach the tree that reads the handoff
      (nconc args (list "--tampered"))
      (is (equal '("--resume" "abc") (cmdline-args ctx)))
      (is (equal 3 (length args))))))

(test one-snapshot-answers-every-call
  (let ((ctx (a-launcher :args '("--port" "8080"))))
    ;; two readers cannot disagree, and the list is not rebuilt per call
    (is (eq (cmdline-args ctx) (cmdline-args ctx)))
    (is (equal '("--port" "8080") (cmdline-args ctx)))))

(test an-invocation-that-carried-no-arguments-has-none
  (is (null (cmdline-args (a-launcher)))))

(test a-plugin-reads-the-handoff-from-the-context-it-runs-in
  ;; the handoff exists so that any row can inject it, so the test mounts one
  (let ((ctx (a-launcher :args '("--port" "8080")))
        (seen :unread))
    (context-plugin ctx (lambda (plugin-ctx config)
                          (declare (ignore config))
                          (setf seen (cmdline-args plugin-ctx))))
    (is (equal '("--port" "8080") seen))))

;;; ---------------------------------------------------------------------------
;;; The exit request
;;; ---------------------------------------------------------------------------

(test the-exit-request-reaches-the-launcher
  (let ((codes '()))
    (let ((ctx (a-launcher :exit (lambda (code) (push code codes)))))
      (app-exit ctx 0)
      (app-exit ctx 1)
      (is (equal '(1 0) codes)))))

;;; ---------------------------------------------------------------------------
;;; The startup signal
;;; ---------------------------------------------------------------------------

(test a-launcher-without-a-startup-signal-provides-none
  (let ((ctx (a-launcher)))
    ;; an app checks before subscribing, and a missing service reads as NIL on
    ;; the root context
    (is (null (context-get ctx +app-ready-key+)))))

(test a-startup-listener-is-subscribed-and-its-disposer-cancels-it
  (let ((committed nil)
        (cancelled nil)
        (commit nil))
    (let ((ctx (a-launcher :ready (lambda (listener)
                                    (setf commit listener)
                                    (lambda () (setf cancelled t))))))
      (let ((disposer (app-ready ctx (lambda () (setf committed t)))))
        ;; the launcher's own implementation is what runs the listener, and what
        ;; it answers is what the app holds to cancel
        (is (null committed))
        (funcall commit)
        (is (eq t committed))
        (funcall disposer)
        (is (eq t cancelled))))))
