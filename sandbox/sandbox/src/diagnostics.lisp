;;;; diagnostics.lisp --- runner-failure and denial classification
;;;;
;;;; Port of @deepseek-ai/dsh-sandbox/diagnostics (src/diagnostics.ts).
;;;;
;;;; Classify observed sandbox runner failures and file-effect denials, so a
;;;; consumer can tell "the command never ran" from "confinement worked and blocked
;;;; it" — a distinction no exit status alone can make.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   The Node spawn error object is a plist
;;;;     `error.code', `error.path', and `error.syscall' are `:CODE', `:PATH', and
;;;;     `:SYSCALL' here, and "the property is absent" is "the key is absent" — which
;;;;     is what `(member :path failure)' asks.  A NIL value under a present key is a
;;;;     present property holding null, exactly as upstream.
;;;;
;;;;   The workdir probe is UIOP plus SB-POSIX
;;;;     `statSync(path).isDirectory()' is UIOP:DIRECTORY-EXISTS-P and
;;;;     `accessSync(path, X_OK)' is SB-POSIX:ACCESS with SB-POSIX:X-OK.  Both sit
;;;;     under one guard, so a missing or unreadable workdir is unusable rather than
;;;;     fatal.
;;;;
;;;;   `null' and `undefined' are both NIL
;;;;     A null exit code (signal termination) and a missing exit code are one value
;;;;     here, as are "no matching fatal line" and a detail of NIL.
;;;;
;;;;   The stderr splitter is hand-written
;;;;     `stderr.split(/\\r?\\n/)' becomes a splitter over #\\Newline that steps back
;;;;     over a preceding #\\Return.  It is the only regular expression in this file,
;;;;     and CL-PPCRE is not a dependency of this package for it.  The splitter's
;;;;     answer is a list, because nothing outside this file sees it; every vector
;;;;     below is a shape the original declares as an array.
;;;;
;;;;   The spawn-code set is a list plus a STRING= membership test
;;;;     `EXECUTABLE_SPAWN_CODES.has(code)' is a `member' with STRING=, because two
;;;;     equal strings are never EQL and the default test would answer NIL for every
;;;;     code in the set.
;;;;
;;;;   `trim()' is STRING-TRIM over the ASCII whitespace set
;;;;     See escalation.lisp's header for the difference.  The outcome here is the
;;;;     same: an empty or blank fatal signature is not evidence.

(in-package #:eikonal.harness.sandbox.sandbox)

;;; ---------------------------------------------------------------------------
;;; Spawn attribution
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +executable-spawn-codes+ '("EACCES" "ENOENT")
  :test #'equalp
  :documentation "Node-local spawn codes proven to identify executable resolution or permission
failure.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(defun %usable-workdir-p (path)
  "Whether the caller-owned spawn cwd can be entered."
  (handler-case
      (and (uiop:directory-exists-p path)
           (progn (sb-posix:access path sb-posix:x-ok) t))
    (error () nil)))

(defun is-runner-spawn-failure (failure runner-program workdir)
  "Whether FAILURE carries executable-specific evidence for RUNNER-PROGRAM.

Attributes only Node ENOENT/EACCES failures whose error path equals argv[0] after
independently ruling out the caller-owned cwd.  A supplied error path must exactly
identify the runner; without one, the syscall must.  With a usable cwd, these codes
describe resolution or execute permission for that argv[0] or its shebang
interpreter.

FAILURE is the original spawn rejection as a plist (:CODE TEXT :PATH TEXT :SYSCALL
TEXT), RUNNER-PROGRAM is the provider's argv[0] — the executable that establishes
confinement — and WORKDIR is the caller-owned spawn cwd, checked independently for
usability.  The workdir is checked at classification time, not atomically with
spawn; concurrent path replacement may change attribution but cannot permit an
unconfined execution.

Answers whether the rejection has executable-specific runner evidence."
  (when (or (null runner-program) (not (%usable-workdir-p workdir)))
    (return-from is-runner-spawn-failure nil))
  (unless (consp failure)
    (return-from is-runner-spawn-failure nil))
  (let ((code (getf failure :code))
        (syscall (getf failure :syscall))
        (path-present (not (null (member :path failure))))
        (path (getf failure :path)))
    (unless (and (stringp code)
                 (member code +executable-spawn-codes+ :test #'string=))
      (return-from is-runner-spawn-failure nil))
    (unless (stringp syscall)
      (return-from is-runner-spawn-failure nil))
    (let ((exact-syscall (concatenate 'string "spawn " runner-program)))
      (if path-present
          (and (stringp path)
               (plusp (length path))
               (string= path runner-program)
               (or (string= syscall "spawn")
                   (string= syscall exact-syscall)))
          (string= syscall exact-syscall)))))

;;; ---------------------------------------------------------------------------
;;; Runner-failure classification
;;; ---------------------------------------------------------------------------

(defun %split-lines (text)
  "TEXT split on line boundaries, the way `split(/\\r?\\n/)' does it.

An empty TEXT is one empty line and a trailing newline produces a final empty line,
which is what the original's splitter answers."
  (let ((lines '())
        (start 0))
    (loop for index from 0 below (length text)
          when (char= #\Newline (char text index))
            do (let ((end (if (and (> index 0)
                                   (char= #\Return (char text (1- index))))
                              (1- index)
                              index)))
                 (push (subseq text start end) lines)
                 (setf start (1+ index))))
    (push (subseq text start) lines)
    (nreverse lines)))

(defun %fatal-line (rule lines)
  "The first of LINES matching one of RULE's fatal signatures, or NIL.

RULE is a plist (:ALLOWED-EXIT-CODES #(N…) :FATAL-SIGNATURES #(TEXT…)
:INFORMATIONAL-LINES #(TEXT…)).  Its exit-code gate is the caller's, because a rule
whose gate refuses the exit never reaches a line at all.

An empty or whitespace-only signature is not meaningful runner evidence, so it is
ignored while any valid signature beside it stays active.  Informational lines are
removed by case-insensitive EXACT full-line equality, and the remaining comparisons
are case-insensitive substring matches.  Answers the ORIGINAL line, as the model and
the operator see it."
  (let ((informational (make-hash-table :test #'equal))
        (signatures '()))
    (loop for line across (or (getf rule :informational-lines) #())
          do (setf (gethash (string-downcase line) informational) t))
    (loop for signature across (getf rule :fatal-signatures)
          when (plusp (length (string-trim +whitespace+ signature)))
            do (push (string-downcase signature) signatures))
    (dolist (line lines)
      (let ((lowered (string-downcase line)))
        (unless (gethash lowered informational)
          (when (some (lambda (signature) (search signature lowered)) signatures)
            (return-from %fatal-line line)))))))

(defun classify-runner-failure (exit-code stderr rules)
  "Classify one settled process against the selected backend's RULES.

Each rule requires a nonzero exit, its optional exit-code gate, and a fatal
signature on one stderr line after exact informational lines are excluded.

EXIT-CODE is the process exit code, NIL meaning signal termination.  STDERR is the
collected stderr text, left unchanged.  RULES is the vector of structured
runner-failure rules the active wrap reported (see SANDBOX-CONFINE).

Answers (:DETAIL LINE) for the first matching fatal line — the original line — or
NIL when the evidence is insufficient."
  (when (or (null exit-code) (zerop exit-code))
    (return-from classify-runner-failure nil))
  (let ((lines (%split-lines stderr)))
    (loop for rule across rules
          for allowed = (getf rule :allowed-exit-codes)
          when (or (null allowed) (find exit-code allowed))
            do (let ((hit (%fatal-line rule lines)))
                 (when hit
                   (return-from classify-runner-failure (list :detail hit))))))
  nil)

;;; ---------------------------------------------------------------------------
;;; Denial matching
;;; ---------------------------------------------------------------------------

(defun matches-signature (exit-code stderr signatures)
  "Match a non-zero exit against case-insensitive stderr SIGNATURES.

EXIT-CODE is the process exit code, NIL meaning signal termination.  STDERR is the
collected stderr text.  SIGNATURES is the vector of substrings identifying the
selected backend's denial dialect.

Answers whether this is a non-zero exit whose stderr matches a signature."
  (when (or (null exit-code) (zerop exit-code))
    (return-from matches-signature nil))
  (let ((lowered (string-downcase stderr)))
    (and (loop for signature across signatures
               thereis (search (string-downcase signature) lowered))
         t)))
