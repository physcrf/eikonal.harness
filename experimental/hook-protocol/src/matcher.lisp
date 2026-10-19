;;;; matcher.lisp --- dialect-specific matcher interpretation
;;;;
;;;; Port of `matcher.ts': Claude treats a purely word-and-pipe pattern as literal
;;;; alternatives and everything else as a regex; Codex treats every pattern as an
;;;; unanchored regex; missing, empty, and `*` match all.
;;;;
;;;; Differences from the original:
;;;;   Regular expressions are CL-PPCRE scanners
;;;;     A pattern is scanned unanchored with `PPCRE:SCAN'; an invalid pattern is
;;;;     contained as a non-match at runtime and refused up front by
;;;;     MATCHER-DIAGNOSTIC, exactly the original's split.
;;;;   The dialect is a keyword
;;;;     `:claude-code' or `:codex'.

(in-package #:eikonal.harness.experimental.hook-protocol)

(defparameter +claude-literal-scanner+
  (ppcre:create-scanner "^[A-Za-z0-9_|]+$")
  "The regex-vs-literal discriminator for a Claude matcher.")

(defun +match-all-p+ (matcher)
  "Whether MATCHER is absent, empty, or `*' — the match-all sentinels."
  (or (null matcher) (equal matcher "") (equal matcher "*")))

(defun matcher-literals-p (matcher mode)
  "Whether MATCHER is a Claude literal pattern under MODE."
  (and (eq mode :claude-code)
       (stringp matcher)
       (ppcre:scan +claude-literal-scanner+ matcher)))

(defun %compile (pattern)
  "PATTERN as an unanchored scanner, or NIL when it is not a valid one."
  (handler-case (ppcre:create-scanner pattern)
    (error () nil)))

(defun matcher-diagnostic (matcher mode)
  "NIL for a valid MATCHER, otherwise a stable diagnostic string."
  (if (+match-all-p+ matcher)
      nil
      (if (matcher-literals-p matcher mode)
          nil
          (unless (%compile matcher)
            (format nil "invalid ~(~a~) regex matcher ~s" mode matcher)))))

(defun matches-matcher (matcher query mode)
  "Whether MATCHER selects QUERY under MODE.

A Claude literal pattern exact-matches its pipe-separated alternatives; every
other pattern is an unanchored regex.  An invalid regex is a non-match."
  (cond
    ((+match-all-p+ matcher) t)
    ((matcher-literals-p matcher mode)
     (member query (uiop:split-string matcher :separator "|") :test #'equal))
    (t
     (let ((scanner (%compile matcher)))
       (and scanner (ppcre:scan scanner query) t)))))

(defun select-hook-groups (groups query mode)
  "The GROUPS that have hooks and whose matcher selects QUERY, in order."
  (remove-if-not (lambda (group)
                   (and (matcher-group-hooks group)
                        (matches-matcher (matcher-group-matcher group) query mode)))
                 groups))
