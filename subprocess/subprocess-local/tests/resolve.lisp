;;;; resolve.lisp --- executable lookup in the local execution world
;;;;
;;;; Port of the `resolveExecutable' specs in
;;;; `subprocess/subprocess-local/tests'.  The lookup is answered against the
;;;; process's own PATH unless a case supplies one through the spec's explicit
;;;; environment, and every refusal is a condition of this backend's own.

(in-package #:eikonal.harness.subprocess.subprocess-local/tests)

(in-suite subprocess-local-suite)

(test an-absolute-executable-path-is-verified-and-answered-as-it-stands
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (is (string= "/bin/sh" (subprocess-resolve-executable runtime "/bin/sh")))))

(test a-bare-name-is-searched-through-path
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((resolved (subprocess-resolve-executable runtime "sh")))
      (is (char= #\/ (char resolved 0)))
      (is (string= "/sh" (subseq resolved (- (length resolved) 3))))
      ;; the resolved path must be the executable itself, not merely a name that
      ;; happens to look like one
      (is (x-ok-p resolved)))))

(test a-root-path-entry-resolves-against-the-root
  ;; `path.resolve(cwd, "/", command)' is `/command'; only an empty entry means
  ;; the working directory, so the root entry is not folded back onto the cwd.
  (is (string= "/tool"
               (eikonal.harness.subprocess.subprocess-local::%resolve-candidate "/" "tool")))
  (is (string= "/usr/bin/tool"
               (eikonal.harness.subprocess.subprocess-local::%resolve-candidate "/usr/bin" "tool")))
  (let ((here (eikonal.harness.subprocess.subprocess-local::%resolve-candidate "" "tool")))
    (is (> (length here) 5))
    (is (string= "/tool" (subseq here (- (length here) 5))))))

(test a-missing-absolute-path-is-refused-as-a-verification-miss
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((condition (signaled-condition
                      (lambda ()
                        (subprocess-resolve-executable runtime "/no/such/program-xyz")))))
      (is (typep condition 'subprocess-executable-not-found-error))
      (is (eq :executable-not-found (subprocess-error-code condition)))
      (is (subprocess-executable-not-found-error-absolute-p condition))
      (is (signalled-with "is not an executable file"
                          (lambda ()
                            (subprocess-resolve-executable runtime "/no/such/program-xyz")))))))

(test a-missing-bare-name-is-refused-as-a-search-miss
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((condition (signaled-condition
                      (lambda ()
                        (subprocess-resolve-executable runtime "no-such-program-xyz")))))
      (is (typep condition 'subprocess-executable-not-found-error))
      (is (not (subprocess-executable-not-found-error-absolute-p condition)))
      (is (signalled-with "was not found on PATH"
                          (lambda ()
                            (subprocess-resolve-executable runtime "no-such-program-xyz")))))))

(test the-empty-command-is-refused-before-the-environment-is-read
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((condition (signaled-condition
                      (lambda () (subprocess-resolve-executable runtime "")))))
      (is (typep condition 'empty-executable-command-error))
      (is (eq :empty-executable-command (subprocess-local-error-code condition)))
      (is (signalled-with "executable must be non-empty"
                          (lambda () (subprocess-resolve-executable runtime "")))))))

(test a-relative-command-with-a-separator-is-refused-rather-than-guessed-at
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((condition (signaled-condition
                      (lambda ()
                        (subprocess-resolve-executable runtime "./bin/sh")))))
      (is (typep condition 'relative-executable-command-error))
      (is (eq :relative-executable-command (subprocess-local-error-code condition)))
      (is (string= "./bin/sh" (relative-executable-command-error-command condition)))
      (is (signalled-with "is a relative path"
                          (lambda ()
                            (subprocess-resolve-executable runtime "./bin/sh")))))))

(test a-directory-is-not-an-executable-file
  (let ((directory (make-scratch-dir)))
    (with-runtime (runtime :spill-dir directory)
      (is (signals-p (lambda () (subprocess-resolve-executable runtime directory)))))))

(test a-file-without-the-execute-bit-is-not-an-executable-file
  (let* ((directory (make-scratch-dir))
         (file (write-file (join directory "tool") "#!/bin/sh" :mode #o644)))
    (with-runtime (runtime :spill-dir directory)
      (is (signals-p (lambda () (subprocess-resolve-executable runtime file)))))))

(test an-aborted-signal-refuses-the-lookup
  (with-runtime (runtime :spill-dir (make-scratch-dir))
    (let ((signal (make-abort-signal)))
      (abort-signal-abort signal "lookup cancelled")
      (is (signalled-with "lookup cancelled"
                          (lambda ()
                            (subprocess-resolve-executable runtime "sh" nil signal)))))))

(test the-explicit-environment-supplies-the-search-path
  "A bare name is searched through the scrubbed parent PATH with the spec's own
entries merged over it, so an explicit PATH replaces what the lookup sees."
  (let* ((directory (make-scratch-dir))
         (bin (progn (sb-posix:mkdir (join directory "bin") #o700)
                     (join directory "bin")))
         (tool (write-file (join bin "only-here") "#!/bin/sh" :mode #o755))
         (env (list (cons "PATH" bin))))
    (with-runtime (runtime :spill-dir directory)
      (is (string= (realpath tool)
                   (subprocess-resolve-executable runtime "only-here" env)))
      ;; the same environment hides the system paths, so a name that resolves
      ;; without it no longer does
      (is (signals-p (lambda () (subprocess-resolve-executable runtime "sh" env)))))))

(test the-scrubbed-child-environment-drops-credential-and-dsh-names
  "The base every child starts from keeps ordinary variables and drops both the
credential-shaped names and the harness's own namespace."
  (sb-posix:setenv "DSH_SUBPROCESS_TEST_SECRET_TOKEN" "leak" 1)
  (sb-posix:setenv "DSH_SUBPROCESS_TEST_FACT" "ambient" 1)
  (unwind-protect
       (let ((scrubbed (scrubbed-parent-env)))
         (is (null (assoc "DSH_SUBPROCESS_TEST_SECRET_TOKEN" scrubbed
                          :test #'string=)))
         (is (null (assoc "DSH_SUBPROCESS_TEST_FACT" scrubbed :test #'string=)))
         ;; an ordinary name survives the scrub
         (is (assoc "PATH" scrubbed :test #'string=)))
    (sb-posix:unsetenv "DSH_SUBPROCESS_TEST_SECRET_TOKEN")
    (sb-posix:unsetenv "DSH_SUBPROCESS_TEST_FACT")))

(test a-tombstone-removes-an-ambient-entry-from-the-child-environment
  (sb-posix:setenv "DSH_SUBPROCESS_TEST_FACT" "ambient" 1)
  (unwind-protect
       (progn
         (is (null (assoc "DSH_SUBPROCESS_TEST_FACT" (child-env nil) :test #'string=)))
         ;; a string value is a deliberate opt-in and restores the name
         (is (string= "explicit"
                      (cdr (assoc "DSH_SUBPROCESS_TEST_FACT"
                                  (child-env (list (cons "DSH_SUBPROCESS_TEST_FACT"
                                                         "explicit")))
                                  :test #'string=)))))
    (sb-posix:unsetenv "DSH_SUBPROCESS_TEST_FACT")))

(test a-tombstone-removes-an-ordinary-ambient-entry
  (let ((environment (child-env (list (cons "PATH" nil)))))
    (is (null (assoc "PATH" environment :test #'string=)))))
