;;;; vocabulary.lisp --- the shapes crossing the seam
;;;;
;;;; Port of the shapes declared in tests/service.spec.ts: a spec's readers, the
;;;; collect-mode test that tells an output disposition's two shapes apart, the
;;;; terminal signal vocabulary, and the members the base classes refuse.
;;;;
;;;; The original's `StubSubprocessRuntime' is exercised in service.lisp, where
;;;; the service is; what is here is the vocabulary both sides read.

(in-package #:eikonal.harness.subprocess.subprocess/tests)

(in-suite subprocess-suite)

;;; ---------------------------------------------------------------------------
;;; One spawn request
;;; ---------------------------------------------------------------------------

(defun sample-spec ()
  "A fully specified spawn request, spelled the way the original's helpers spell one."
  (list :argv #("bash" "-c" "true")
        :cwd "/stub"
        :stdio (list :stdin :ignore
                     :stdout (list :max-bytes 1024
                                   :spill (list :max-bytes 4096))
                     :stderr :inherit)
        :grace-ms 1000))

(test a-spec-answers-every-member-it-carries
  (let ((spec (sample-spec)))
    (is (equalp #("bash" "-c" "true") (spawn-spec-argv spec)))
    (is (string= "/stub" (spawn-spec-cwd spec)))
    (is (= 1000 (spawn-spec-grace-ms spec)))
    (is (equal (list :stdin :ignore
                     :stdout (list :max-bytes 1024
                                   :spill (list :max-bytes 4096))
                     :stderr :inherit)
               (spawn-spec-stdio spec)))
    ;; Absent members are absent, not defaulted: this seam applies none.
    (is (null (spawn-spec-signal spec)))
    (is (null (spawn-spec-env spec)))))

(test the-per-stream-dispositions-are-read-separately
  (let ((stdio (spawn-spec-stdio (sample-spec))))
    (is (eq :ignore (stdio-stdin stdio)))
    (is (eq :inherit (stdio-stderr stdio)))
    ;; No control channel was requested, and omission creates none.
    (is (null (stdio-control stdio)))))

(test the-collect-shape-is-told-from-the-two-keywords
  (let ((stdio (spawn-spec-stdio (sample-spec))))
    (is (collect-mode-p (stdio-stdout stdio)))
    (is (not (collect-mode-p (stdio-stderr stdio))))
    (is (not (collect-mode-p (stdio-stdin stdio))))
    (is (= 1024 (collect-max-bytes (stdio-stdout stdio))))
    (is (= 4096 (collect-spill-max-bytes (stdio-stdout stdio))))))

(test a-collect-without-a-spill-keeps-only-the-tail
  ;; The diagnostic-tail shape: a language server's stderr, where the head of a
  ;; long stream is not recoverable and nothing claims it is.
  (let ((mode (list :max-bytes 512)))
    (is (collect-mode-p mode))
    (is (= 512 (collect-max-bytes mode)))
    (is (null (collect-spill-max-bytes mode)))))

;;; ---------------------------------------------------------------------------
;;; An environment with tombstones
;;; ---------------------------------------------------------------------------

(test a-spec-environment-carries-a-tombstone-as-a-null-value
  (let ((spec (list :env '(("PATH" . "/usr/bin") ("DEEPSEEK_API_KEY" . nil)))))
    (is (equal '(("PATH" . "/usr/bin") ("DEEPSEEK_API_KEY" . nil))
               (spawn-spec-env spec)))))

;;; ---------------------------------------------------------------------------
;;; The base handles refuse their members
;;; ---------------------------------------------------------------------------

(test the-base-handle-implements-nothing
  ;; The stand-in for an abstract member: a provider that forgets to implement one
  ;; says so at the call.
  (let ((handle (make-instance 'subprocess-handle)))
    (is (null (subprocess-handle-stdin handle)))
    (is (null (subprocess-handle-stdout handle)))
    (is (null (subprocess-handle-stderr handle)))
    (is (null (subprocess-handle-control handle)))
    (is (null (subprocess-handle-collected handle)))
    (is (signalled-with "does not implement"
                        (lambda () (subprocess-handle-done handle))))
    (is (signalled-with "does not implement"
                        (lambda () (subprocess-handle-terminate handle))))
    (is (signalled-with "does not implement"
                        (lambda () (subprocess-handle-wait-for-exit handle))))))

(test the-base-output-reader-implements-nothing
  (is (signalled-with "does not implement"
                      (lambda ()
                        (subprocess-output-reader-read-from
                         (make-instance 'subprocess-output-reader) 0)))))

(test the-unimplemented-refusal-names-the-class-and-the-member
  ;; The member's name is spelled the way the original spells the member, so the
  ;; report reads as the original's does once the class name is upper-cased.
  (handler-case (subprocess-handle-done (make-instance 'subprocess-handle))
    (unimplemented-operation-error (condition)
      (is (eq 'subprocess-handle
              (unimplemented-operation-error-object-class condition)))
      (is (string= "DONE"
                   (symbol-name (unimplemented-operation-error-operation condition))))
      (is (search "SUBPROCESS-HANDLE DOES NOT IMPLEMENT DONE"
                  (string-upcase (princ-to-string condition)))))))

(test the-lookup-refusal-names-the-program-and-which-lookup-missed
  ;; The two sentences differ by whether the program came in as a path or as a
  ;; bare name, which is what a caller reading the log needs told apart.
  (is (string= "subprocess-local: command \"x\" is not an executable file"
               (princ-to-string
                (make-condition 'subprocess-executable-not-found-error
                                :command "x" :absolute t))))
  (is (string= "subprocess-local: command \"x\" was not found on PATH"
               (princ-to-string
                (make-condition 'subprocess-executable-not-found-error
                                :command "x"))))
  (is (eq :executable-not-found
          (subprocess-error-code
           (make-condition 'subprocess-executable-not-found-error
                           :command "x")))))

;;; ---------------------------------------------------------------------------
;;; The terminal vocabulary
;;; ---------------------------------------------------------------------------

(test the-terminal-signals-are-one-member-equal-closed-set
  ;; Kept member-identical to the terminal seam's own vocabulary without a
  ;; cross-seam dependency; the two must change together.
  (is (equal '(:sigint :sigterm :sigkill :sigtstp :sighup) +terminal-signals+))
  (dolist (signal +terminal-signals+)
    (is (terminal-signal-p signal)))
  (is (not (terminal-signal-p :sigusr1)))
  (is (not (terminal-signal-p nil))))

(test a-terminal-spawn-answers-every-member-it-carries
  (let ((spec (list :argv #("/bin/bash" "-l")
                    :cwd "/stub"
                    :rows 24
                    :cols 80
                    :terminal-type "xterm-256color"
                    :grace-ms 5000)))
    (is (equalp #("/bin/bash" "-l") (spawn-terminal-spec-argv spec)))
    (is (string= "/stub" (spawn-terminal-spec-cwd spec)))
    (is (= 24 (spawn-terminal-spec-rows spec)))
    (is (= 80 (spawn-terminal-spec-cols spec)))
    (is (string= "xterm-256color" (spawn-terminal-spec-terminal-type spec)))
    (is (= 5000 (spawn-terminal-spec-grace-ms spec)))
    ;; Absent members are absent; activity observation is opt-in, and an
    ;; unsupported launch reports unknown rather than refusing.
    (is (null (spawn-terminal-spec-shell-activity spec)))
    (is (null (spawn-terminal-spec-env spec)))
    (is (null (spawn-terminal-spec-signal spec)))))

(test the-base-terminal-handle-implements-nothing
  (let ((handle (make-instance 'subprocess-terminal-handle :pid 4321
                                                             :output nil)))
    (is (= 4321 (subprocess-terminal-pid handle)))
    (is (null (subprocess-terminal-output handle)))
    (is (signalled-with "does not implement"
                        (lambda () (subprocess-terminal-done handle))))
    (is (signalled-with "does not implement"
                        (lambda () (subprocess-terminal-write handle "hi"))))
    (is (signalled-with "does not implement"
                        (lambda () (subprocess-terminal-resize handle 100 30))))
    (is (signalled-with "does not implement"
                        (lambda () (subprocess-terminal-inspect-foreground handle))))
    (is (signalled-with "does not implement"
                        (lambda () (subprocess-terminal-inspect-activity handle))))
    (is (signalled-with "does not implement"
                        (lambda () (subprocess-terminal-signal-foreground
                                    handle :sigterm))))
    (is (signalled-with "does not implement"
                        (lambda () (subprocess-terminal-terminate handle))))))

;;; ---------------------------------------------------------------------------
;;; The environment namespace
;;; ---------------------------------------------------------------------------

(test the-managed-namespace-is-recognized-without-regard-to-case
  (is (eikonal.harness.environment-name-p "DSH_SESSION_ID"))
  (is (eikonal.harness.environment-name-p "dsh_session_id"))
  ;; The prefix alone is a name in the namespace, and a shorter name is not.
  (is (eikonal.harness.environment-name-p +dsh-env-prefix+))
  (is (not (eikonal.harness.environment-name-p "DS")))
  (is (not (eikonal.harness.environment-name-p "PATH"))))
