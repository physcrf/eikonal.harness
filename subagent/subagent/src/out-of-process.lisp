;;;; out-of-process.lisp --- the provider-side vocabulary for remote backends
;;;;
;;;; Port of `packages/subagent/subagent/src/out-of-process.ts'.  The pieces
;;;; that enforce this seam's own contracts around a child in another process:
;;;; the no-capabilities advertisement, timing-bound validation, child
;;;; working-directory resolution, the never-reject result settlement, and the
;;;; standard run-handle publication.  Backends compose these with their own
;;;; wire drivers; the process machinery itself belongs to
;;;; `eikonal.harness.subprocess.subprocess'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `ERROR` IS `OUT-OF-PROCESS-ERROR'
;;;;     Every throw in this file is a bare `Error' carrying an already
;;;;     interpolated sentence, which is what OUT-OF-PROCESS-ERROR keeps whole.
;;;;   A diagnostic is limited by its UTF-8 octets
;;;;     `TextEncoder'/'TextDecoder' are SB-EXT:STRING-TO-OCTETS and
;;;;     SB-EXT:OCTETS-TO-STRING over UTF-8, the two calls the rest of this port
;;;;     makes at a byte boundary.
;;;;   An enterable directory is a directory plus X_OK
;;;;     `statSync(path).isDirectory()' is UIOP:DIRECTORY-EXISTS-P and
;;;;     `accessSync(path, X_OK)' is SB-POSIX:ACCESS with SB-POSIX:X-OK, the
;;;;     idiom EIKONAL.HARNESS.SANDBOX.SANDBOX and EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS-LOCAL already
;;;;     use.
;;;;   `resolve' is NORMALIZE-PATH
;;;;     `path.resolve' makes a relative path absolute against the launch
;;;;     directory with `.` and `..` resolved.
;;;;   A promise is a JOB-COMPLETION
;;;;     `attempt' answers a completion that settles with the terminal result,
;;;;     and `settleRunResult' answers a completion that settles with it too and
;;;;     never rejects — the same never-reject contract over the port's one
;;;;     asynchronous primitive.
;;;;   `dispose' is synchronous and memoized
;;;;     There is no microtask queue here, so the handle's DISPOSE runs the
;;;;     backend's teardown on first call and answers that same answer
;;;;     afterwards, which is the idempotence the original's memoized promise
;;;;     buys.

(in-package #:eikonal.harness.subagent.subagent)

(defconstant +max-subagent-diagnostic-bytes+ 4096
  "Maximum UTF-8 size of a subagent result's `diagnostic' member.")

(defparameter +diagnostic-truncation-suffix+ (format nil "~%[diagnostic truncated]")
  "The marker appended to a diagnostic that had to be shortened.")

(defun %utf8-octets (text)
  "TEXT encoded as UTF-8 octets."
  (sb-ext:string-to-octets text :external-format :utf-8))

(defun limit-subagent-diagnostic (diagnostic)
  "Limit provider-authored failure detail without splitting a UTF-8 sequence.

Answers DIAGNOSTIC unchanged when it is within the byte bound, and a visibly
truncated value otherwise."
  (let ((bytes (%utf8-octets diagnostic)))
    (if (<= (length bytes) +max-subagent-diagnostic-bytes+)
        diagnostic
        (let* ((suffix (%utf8-octets +diagnostic-truncation-suffix+))
               (prefix (- +max-subagent-diagnostic-bytes+ (length suffix))))
          ;; A byte whose top two bits are `10' continues a sequence, so stepping
          ;; back over them lands on a character boundary.
          (loop while (and (> prefix 0) (= (logand (aref bytes prefix) #xc0) #x80))
                do (decf prefix))
          (concatenate 'string
                       (sb-ext:octets-to-string (subseq bytes 0 prefix)
                                                :external-format :utf-8)
                       +diagnostic-truncation-suffix+)))))

(defun %normalize-subagent-diagnostic (result)
  "RESULT with a provider-returned diagnostic brought within its byte limit."
  (if (subagent-result-diagnostic-p result)
      (let ((copy (copy-list result)))
        (setf (getf copy :diagnostic)
              (limit-subagent-diagnostic (subagent-result-diagnostic result)))
        copy)
      result))

(defparameter no-start-capabilities
  (make-subagent-capabilities)
  "The capability advertisement of an out-of-process backend: none.

A child in another process cannot honor parent-enforced start features, so the
service rejects a request needing any of them before `start' runs — never
accepted-then-ignored.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defun %positive-finite-p (value)
  "Whether VALUE is a real number greater than zero with no infinity and no NaN.

The two float tests come first because SBCL traps those comparisons rather than
answering them."
  (and (realp value)
       (if (floatp value)
           (and (not (sb-ext:float-nan-p value))
                (not (sb-ext:float-infinity-p value))
                (plusp value))
           (plusp value))))

(defun assert-positive-finite (prefix name value)
  "Assert a configured timing bound is a positive finite number.

It bounds a teardown or shutdown wait, so zero, negative, or NaN would skip or
wedge it.  PREFIX is the consuming plugin's diagnostic prefix and NAME the
config field name."
  (unless (%positive-finite-p value)
    (error 'out-of-process-error
           :message (format nil "~a: ~a must be a positive finite number" prefix name)))
  value)

(defun %enterable-directory-p (path)
  "Whether PATH names an existing directory the harness can ENTER.

The search-permission probe matters: a directory without `X_OK' exists but
cannot serve as a subprocess working directory."
  (handler-case
      (and (uiop:directory-exists-p path)
           (progn (sb-posix:access path sb-posix:x-ok) t))
    (error () nil)))

(defun assert-usable-cwd (prefix label cwd)
  "Assert CWD can actually host the child.

Absolute, because it doubles as the child's workspace identity and a relative
path would be re-anchored to the server process's launch directory; and an
existing enterable directory, so the failure lands here rather than as an
ambiguous spawn ENOENT.  PREFIX is the plugin's diagnostic prefix and LABEL
which source supplied the value."
  (unless (absolute-path-p cwd)
    (error 'out-of-process-error
           :message (format nil "~a: ~a must be an absolute path: ~a" prefix label cwd)))
  (unless (%enterable-directory-p cwd)
    (error 'out-of-process-error
           :message (format nil "~a: ~a is not an accessible directory: ~a" prefix label cwd)))
  cwd)

(defun validate-configured-cwd (prefix cwd)
  "Validate a configured `cwd' override ONCE, at plugin load.

Rejects the empty string, because `path.resolve('')' is the process working
directory and would silently reintroduce the launch-directory fallback this
resolution removes; interprets a relative path against the launch directory; and
requires an enterable directory.  Answers the validated absolute override, or NIL
when the config omitted it."
  (when cwd
    (when (string= cwd "")
      (error 'out-of-process-error
             :message (format nil
                              "~a: config cwd must not be empty — omit the key to inherit the parent session cwd"
                              prefix)))
    (assert-usable-cwd prefix "config cwd" (normalize-path cwd))))

(defun resolve-child-cwd (prefix configured parent-cwd)
  "Resolve the child's working directory at start.

The deployment override when configured (already validated at load), else the
parent session's workspace cwd, validated here at its earliest resolvable point.
Fails loud when neither exists — falling back to the harness process working
directory would silently bind the child to the server's launch directory instead
of the delegating session's workspace, and one server process serves many
sessions, each with its own cwd."
  (cond
    (configured configured)
    ((null parent-cwd)
     (error 'out-of-process-error
            :message
            (format nil
                    "~a: no working directory for the child — configure `cwd` or delegate from a parent session that has one"
                    prefix)))
    (t (assert-usable-cwd prefix "parent session cwd" parent-cwd))))

;;; ---------------------------------------------------------------------------
;;; Settling one remote run
;;; ---------------------------------------------------------------------------

(defun settle-run-result (parts)
  "Settle an out-of-process run result under the seam contract.

PARTS is a plist carrying `:ATTEMPT' (the completion that settles with the
terminal result), `:COLLECT-OUTPUT', `:COLLECT-DIAGNOSTIC' (optional),
`:CANCELLED', `:ON-ERROR' (optional), and `:ON-ABORT' (the unsubscribe returned
by the abort listener registered at start, which is where the original's
`signal' is folded in — the unsubscribe already closes over the signal).

The answer is a completion that settles exactly once and never rejects.  A
normally completed or failed attempt settles as `:ABORTED' when cancellation
already settled locally; another failure is flattened to `stop-reason :error'
through the contained diagnostic sink.  Provider-returned diagnostics use the
same byte limit.  The abort listener is removed on every path, at the settlement
the original's `finally' follows."
  (let ((outcome (make-job-completion)))
    (job-completion-listen
     (getf parts :attempt)
     (lambda (value error)
       (unwind-protect
            (cond
              ((funcall (getf parts :cancelled))
               (job-completion-settle
                outcome (make-subagent-result :output (funcall (getf parts :collect-output))
                                              :stop-reason :aborted)))
              (error
               ;; Flatten post-publication transport failures while preserving diagnostics.
               (handler-case
                   (let ((sink (getf parts :on-error)))
                     (when sink (funcall sink error :error)))
                 (error () nil))
               (let* ((collect (getf parts :collect-diagnostic))
                      (collected (and collect (funcall collect))))
                 (job-completion-settle
                  outcome
                  (apply #'make-subagent-result
                         :output (funcall (getf parts :collect-output))
                         :stop-reason :error
                         (when collected
                           (list :diagnostic (limit-subagent-diagnostic collected)))))))
              (t
               (job-completion-settle outcome (%normalize-subagent-diagnostic value))))
         (funcall (getf parts :on-abort)))))
    outcome))

(defun subprocess-run-handle (parts)
  "Publish the seam run handle for an out-of-process child.

PARTS is a plist carrying `:ID', `:RESULT', `:ON-ABORT' (the unsubscribe returned
by the abort listener registered at start), `:REQUEST-CANCEL', and `:TEARDOWN'.
Disposal is idempotent (one memoized teardown): it removes the abort listener,
settles local cancellation — there is no assumption the child cooperates — and
then runs the backend's teardown to actual exit.  Answers the seam run handle,
whose `local-agent' is NIL for a remote run."
  (let ((disposed nil)
        (disposal nil))
    (make-subagent-run
     :run-id (getf parts :id)
     :local-agent nil
     :result (getf parts :result)
     :dispose (lambda ()
                ;; The flag is set before the teardown runs, so a teardown that
                ;; signals is not retried by a later disposal any more than the
                ;; original's memoized rejected promise would be.
                (unless disposed
                  (setf disposed t)
                  (funcall (getf parts :on-abort))
                  (funcall (getf parts :request-cancel))
                  (setf disposal (funcall (getf parts :teardown))))
                disposal))))
