;;;; egress.lisp --- what a child inherits
;;;;
;;;; Port of the parts of tests/egress.spec.ts that do not need a child process.
;;;; The original's five cases spawn a real Node child and watch which route its
;;;; `fetch' takes, which is how it verifies the proxy overlay
;;;; `scrubbedParentEnv' ends with.  That overlay is not ported (see
;;;; src/index.lisp), so what remains is the scrub itself: which names are dropped,
;;;; which survive, and the fact that the answer is a fresh copy rather than a
;;;; window onto the process environment.
;;;;
;;;; The probes are named for this suite and are removed afterwards.  A name the
;;;; test did not set is never touched, which is what lets the cases run in any
;;;; order against a real environment.

(in-package #:eikonal.harness.subprocess.subprocess/tests)

(in-suite subprocess-suite)

(defmacro with-environment (bindings &body body)
  "Run BODY with BINDINGS set, restoring every name's previous state afterwards.

BINDINGS is a list of (NAME VALUE) pairs; a NIL VALUE removes the name.  The
previous state is captured before anything is written, so a name this suite did
not set is restored to exactly what it was."
  (let ((names (gensym "NAMES"))
        (saved (gensym "SAVED"))
        (pair (gensym "PAIR")))
    `(let* ((,names ',(mapcar #'first bindings))
            (,saved (mapcar (lambda (name) (cons name (sb-posix:getenv name)))
                            ,names)))
       (unwind-protect
            (progn
              (dolist (,pair (list ,@(mapcar (lambda (binding)
                                               `(cons ,(first binding)
                                                      ,(second binding)))
                                             bindings)))
                (if (cdr ,pair)
                    (sb-posix:setenv (car ,pair) (cdr ,pair) 1)
                    (sb-posix:unsetenv (car ,pair))))
              ,@body)
         (dolist (,pair ,saved)
           (if (cdr ,pair)
               (sb-posix:setenv (car ,pair) (cdr ,pair) 1)
               (sb-posix:unsetenv (car ,pair))))))))

(test the-credential-heuristic-matches-inside-a-name-and-without-regard-to-case
  ;; The original's pattern is unanchored, so the fragment may sit anywhere in the
  ;; name — `MONKEY' is credential-shaped by this rule and is listed to say so.
  (dolist (name '("DEEPSEEK_API_KEY" "Api_Key" "MY_PASSWORD" "SESSION_SECRET"
                  "AUTH_TOKEN" "MONKEY"))
    (is (sensitive-env-name-p name)))
  (dolist (name '("PATH" "HOME" "LANG" "DSH_SESSION_ID" "TERM"))
    (is (not (sensitive-env-name-p name)))))

(test the-scrub-drops-credential-shaped-and-managed-names-and-keeps-the-rest
  (with-environment (("DSH_SCRUB_PROBE" "stale")
                     ("dsh_scrub_probe_lower" "stale")
                     ("SCRUB_PROBE_TOKEN" "secret")
                     ("SCRUB_PROBE_PASSWORD" "secret")
                     ("SCRUB_PROBE_PLAIN" "visible")
                     ("HTTP_PROXY" "http://proxy.test:1"))
    (let ((environment (scrubbed-parent-env)))
      (flet ((value (name)
               (cdr (assoc name environment :test #'string=))))
        ;; harness identity never leaks implicitly, in either case
        (is (null (value "DSH_SCRUB_PROBE")))
        (is (null (value "dsh_scrub_probe_lower")))
        ;; neither does a secret
        (is (null (value "SCRUB_PROBE_TOKEN")))
        (is (null (value "SCRUB_PROBE_PASSWORD")))
        ;; an ordinary name survives, and so does a child's own routing
        (is (string= "visible" (value "SCRUB_PROBE_PLAIN")))
        (is (string= "http://proxy.test:1" (value "HTTP_PROXY")))
        (is (assoc "PATH" environment :test #'string=)))
      ;; The process environment is read, never written: the probes are still
      ;; there after the scrub, and the answer is a separate alist.
      (is (string= "stale" (sb-posix:getenv "DSH_SCRUB_PROBE")))
      (is (string= "secret" (sb-posix:getenv "SCRUB_PROBE_TOKEN"))))))
