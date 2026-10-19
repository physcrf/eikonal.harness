;;;; range.lisp --- SemVer versions and the range grammar plugin manifests use
;;;;
;;;; Port of the version comparison inside `plugin-compatibility.ts', which asks
;;;; node-semver.  The grammar here is the subset a plugin manifest writes:
;;;; comparators (`=`, `<`, `<=`, `>`, `>=`), caret and tilde ranges, the hyphen
;;;; range, `||` alternatives, and `x`/`*` wildcards.  Prereleases participate in
;;;; every range, which is the original's `includePrerelease: true`.
;;;;
;;;; Differences from the original:
;;;;   Versions are plists, not objects
;;;;     `(:MAJOR N :MINOR N :PATCH N [:PRERELEASE "…")' is the same shape
;;;;     EIKONAL.HARNESS.UTIL.PLUGIN-MARKET-INDEX reads, so a caller may reuse either.
;;;;   The range is parsed here
;;;;     node-semver remains the reference implementation; this is the grammar's
;;;;     documented subset, and a range outside it is refused rather than guessed
;;;;     (`NIL' answers "does not satisfy", as node-semver answers false for an
;;;;     invalid range under a caller that does not throw).

(in-package #:eikonal.harness.boot.plugin-compatibility)

(defparameter +version-scanner+
  (ppcre:create-scanner
   "^v?(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)(?:-([0-9A-Za-z.-]+))?(?:\\+[0-9A-Za-z.-]+)?$")
  "An exact SemVer 2.0.0 version, with an optional leading `v' and build metadata.")

(defun parse-version (text)
  "TEXT parsed into `(:MAJOR N :MINOR N :PATCH N [:PRERELEASE \"…\")', or NIL.

Build metadata is ignored for precedence, as the specification says."
  (when (and (stringp text)
             (ppcre:scan +version-scanner+ text))
    (multiple-value-bind (match groups)
        (ppcre:scan-to-strings +version-scanner+ text)
      (declare (ignore match))
      (append (list :major (parse-integer (aref groups 0))
                    :minor (parse-integer (aref groups 1))
                    :patch (parse-integer (aref groups 2)))
              (let ((pre (aref groups 3)))
                (when (and pre (plusp (length pre)))
                  (list :prerelease pre)))))))

(defun version-prerelease (version)
  (let ((pre (getf version :prerelease)))
    (if (and (stringp pre) (plusp (length pre)))
        (uiop:split-string pre :separator ".")
        '())))

(defun %numeric-string-p (text)
  (and (stringp text) (plusp (length text))
       (every #'digit-char-p text)))

(defun %compare-prerelease-identifiers (left right)
  "SemVer precedence for one pair of prerelease identifiers."
  (cond
    ((and (%numeric-string-p left) (%numeric-string-p right))
     (let ((a (parse-integer left)) (b (parse-integer right)))
       (cond ((< a b) -1) ((> a b) 1) (t 0))))
    ((%numeric-string-p left) -1)
    ((%numeric-string-p right) 1)
    (t (cond ((string< left right) -1) ((string> left right) 1) (t 0)))))

(defun %compare-prerelease (left right)
  (let ((a (version-prerelease left))
        (b (version-prerelease right)))
    (cond
      ((and (null a) (null b)) 0)
      ;; A release outranks its prereleases.
      ((null a) 1)
      ((null b) -1)
      (t (loop for x in a
               for y in b
               for order = (%compare-prerelease-identifiers x y)
               when (not (zerop order)) do (return order)
               finally (return (cond ((< (length a) (length b)) -1)
                                     ((> (length a) (length b)) 1)
                                     (t 0))))))))

(defun %compare (left right)
  (or (loop for key in '(:major :minor :patch)
            for a = (getf left key)
            for b = (getf right key)
            when (/= a b) do (return (if (< a b) -1 1)))
      (%compare-prerelease left right)))

(defun version< (left right) (< (%compare left right) 0))
(defun version= (left right) (zerop (%compare left right)))

;;; ---------------------------------------------------------------------------
;;; Comparators
;;; ---------------------------------------------------------------------------

(defstruct (comparator (:constructor %make-comparator (operator version)))
  (operator :eq)
  (version nil))

(defun %wildcard-p (part)
  (or (null part) (equal part "") (equal part "*") (equal part "x") (equal part "X")))

(defun %partial-version (text)
  "TEXT as `(:MAJOR N :MINOR N :PATCH N)' with wildcard members NIL."
  (let* ((clean (if (and (plusp (length text)) (char= (char text 0) #\v))
                    (subseq text 1) text))
         (dash (position #\- clean))
         (core (if dash (subseq clean 0 dash) clean))
         (parts (uiop:split-string core :separator ".")))
    (when (> (length parts) 3) (return-from %partial-version nil))
    (let ((numbers '()))
      (dolist (part parts)
        (cond
          ((%wildcard-p part) (push nil numbers))
          ((%numeric-string-p part) (push (parse-integer part) numbers))
          (t (return-from %partial-version nil))))
      (setf numbers (nreverse numbers))
      (list :major (first numbers)
            :minor (second numbers)
            :patch (third numbers)
            :prerelease (when dash (subseq clean (1+ dash)))))))

(defun %lower-bound (partial)
  "The lowest version PARTIAL names: wildcards are zero."
  (list :major (or (getf partial :major) 0)
        :minor (or (getf partial :minor) 0)
        :patch (or (getf partial :patch) 0)
        :prerelease (getf partial :prerelease)))

(defun %bump (version key)
  "VERSION's KEY incremented and every lower component zeroed.

The next major of 1.2.3 is 2.0.0, and the next minor of 1.2.3 is 1.3.0 — bumping
only the named component would leave a bound the range never meant."
  (let ((copy (copy-list version))
        (order '(:major :minor :patch)))
    (setf (getf copy key) (1+ (getf copy key)))
    (dolist (lower (cdr (member key order :test #'eq)))
      (setf (getf copy lower) 0))
    (remf copy :prerelease)
    copy))

(defun %operator-of (token)
  "TOKEN's comparison operator and the text after it."
  (flet ((starts (prefix) (and (>= (length token) (length prefix))
                               (equal (subseq token 0 (length prefix)) prefix))))
    (cond
      ((starts ">=") (values :gte (subseq token 2)))
      ((starts "<=") (values :lte (subseq token 2)))
      ((starts ">") (values :gt (subseq token 1)))
      ((starts "<") (values :lt (subseq token 1)))
      ((starts "=") (values :eq (subseq token 1)))
      ((starts "^") (values :caret (subseq token 1)))
      ((starts "~") (values :tilde (subseq token 1)))
      (t (values :eq token)))))

(defun %comparators-for-token (token)
  "TOKEN parsed into the comparators it stands for, or NIL when it is not a range."
  (if (member token '("*" "x" "X" "") :test #'equal)
      (list (%make-comparator :eq nil))
      (multiple-value-bind (operator body) (%operator-of token)
        (let ((partial (%partial-version body)))
          (when partial
            (cond
              ((eq operator :caret)
               (let* ((lower (%lower-bound partial))
                      (major (getf partial :major))
                      (minor (getf partial :minor))
                      (upper (cond ((null major) nil)
                                   ((or (null minor) (plusp major)) (%bump lower :major))
                                   ((plusp minor) (%bump lower :minor))
                                   (t (%bump lower :patch)))))
                 (list (%make-comparator :gte lower)
                       (%make-comparator :lt upper))))
              ((eq operator :tilde)
               (let* ((lower (%lower-bound partial))
                      (upper (if (or (null (getf partial :minor))
                                     (null (getf partial :major)))
                                 (%bump lower :major)
                                 (%bump lower :minor))))
                 (list (%make-comparator :gte lower)
                       (%make-comparator :lt upper))))
              (t
               (let ((lower (%lower-bound partial)))
                 (cond
                   ;; A wildcard member widens the comparator into a bounded range:
                   ;; `1.x' is anything below 2.0.0, `1.2.x' anything below 1.3.0.
                   ((and (eq operator :eq) (null (getf partial :patch)))
                    (list (%make-comparator :gte lower)
                          (%make-comparator :lt
                                            (if (null (getf partial :minor))
                                                (%bump lower :major)
                                                (%bump lower :minor)))))
                   (t (list (%make-comparator operator lower))))))))))))

(defun %comparators-for-alternative (alternative)
  "ALTERNATIVE, one space-separated conjunction, as comparators."
  (let ((tokens (remove-if (lambda (token) (zerop (length token)))
                           (uiop:split-string alternative :separator '(#\Space #\Tab)))))
    (if (and (= 3 (length tokens))
             (equal (second tokens) "-"))
        ;; `A - B', the hyphen range.
        (let ((low (%partial-version (first tokens)))
              (high (%partial-version (third tokens))))
          (when (and low high)
            (list (%make-comparator :gte (%lower-bound low))
                  (%make-comparator :lte (%lower-bound high)))))
        (let ((comparators '()))
          (dolist (token tokens)
            (let ((parsed (%comparators-for-token token)))
              (unless parsed (return-from %comparators-for-alternative nil))
              (setf comparators (append comparators parsed))))
          comparators))))

(defun %comparator-satisfied-p (comparator version)
  (let ((target (comparator-version comparator)))
    (case (comparator-operator comparator)
      (:eq (or (null target) (version= version target)))
      (:gt (and target (version< target version)))
      (:gte (and target (not (version< version target))))
      (:lt (and target (version< version target)))
      (:lte (and target (not (version< target version))))
      (t nil))))

(defun satisfies-range (version-text range)
  "Whether VERSION-TEXT satisfies RANGE, with prereleases participating.

Answers NIL for an invalid version or a range outside this module's grammar."
  (let ((version (parse-version version-text)))
    (when (and version (stringp range))
      (let ((alternatives (uiop:split-string range :separator "||")))
        (loop for alternative in alternatives
              for comparators = (%comparators-for-alternative alternative)
              when (and comparators
                        (every (lambda (comparator)
                                 (%comparator-satisfied-p comparator version))
                               comparators))
                do (return t)
              finally (return nil))))))
