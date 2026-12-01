;;;; filename.lisp --- the canonical raw log basename
;;;;
;;;; Port of packages/session/session-format/src/filename.ts.
;;;;
;;;; One name per format generation, shared by persistence, export, and fixtures:
;;;; version zero keeps the original `session.jsonl' and every later generation
;;;; carries a lowercase numeric `.vN' component before the suffix, so a
;;;; directory listing names each generation without any of them being opened.
;;;;
;;;; One difference from the original.  The canonical grammar is one anchored
;;;; regular expression there; here it is walked by hand, because the grammar is
;;;; fixed text, an optional `.v', and digits — a scanner would be a dependency
;;;; for three string comparisons.  The accepted language is the same, including
;;;; the cases the original refuses: a temporary, uppercase, leading-zero, `.v0',
;;;; or compression-suffixed name is not canonical.

(in-package #:eikonal.harness.session.session-format)

(alexandria:define-constant +log-filename-prefix+ "session"
  :test #'equalp
  :documentation "The fixed head of every canonical raw log basename.")

(alexandria:define-constant +log-filename-suffix+ ".jsonl"
  :test #'equalp
  :documentation "The fixed tail of every canonical raw log basename.")

(defun session-format-log-filename (version)
  "Name the raw JSONL log of one immutable Session format generation.

VERSION is a non-negative safe integer Session format version.  The answer is the
canonical basename without any compression suffix."
  (let ((generation (session-format-version version "Session log generation version")))
    (if (zerop generation)
        "session.jsonl"
        (format nil "session.v~d.jsonl" generation))))

(defun parse-session-format-log-filename (filename)
  "Read the generation named by one raw JSONL log basename, or NIL.

FILENAME is one basename from a Session directory or an archive.  A generation
above the safe-integer bound answers NIL rather than the rounded number a
JavaScript reader would have: a name this build cannot name back is not one it
read."
  (when (stringp filename)
    (let ((prefix-length (length +log-filename-prefix+))
          (suffix-length (length +log-filename-suffix+))
          (length (length filename)))
      (when (and (>= length (+ prefix-length suffix-length))
                 (string= +log-filename-prefix+ filename :end2 prefix-length)
                 (string= +log-filename-suffix+ filename :start2 (- length suffix-length)))
        (let ((middle (subseq filename prefix-length (- length suffix-length))))
          (cond
            ((zerop (length middle)) 0)
            ((and (>= (length middle) 3)
                  (string= ".v" middle :end2 2)
                  ;; A generation is one or more digits with no leading zero, so
                  ;; `.v0' is not a generation and `.v01' is not `.v1'.
                  (not (char= #\0 (char middle 2)))
                  (every #'digit-char-p (subseq middle 2)))
             (let ((generation (parse-integer middle :start 2)))
               (when (<= generation +max-safe-integer+) generation)))
            (t nil)))))))
