;;;; remote.lisp --- the remote filesystem's and sandbox's decisions
;;;;
;;;; Port of the pure half of `packages/ssh/fs-ssh/src/index.ts' (path containment and the error
;;;; vocabulary) and `packages/ssh/sandbox-ssh/src/index.ts' (the confinement facts a remote sandbox
;;;; answers, and how an unavailable sandbox is reported).
;;;;
;;;; Differences from the original:
;;;;   Containment is computed from path segments
;;;;     The original calls `posix.relative' and rejects a result that escapes.  This port walks the
;;;;     segments itself, so the rule is the same and testable without a path library.
;;;;   Facts are a plist
;;;;     A remote sandbox's answer is JSON, so its members are validated before they reach a provider.

(in-package #:eikonal.harness.native.fs-ssh)

(alexandria:define-constant +fs-error-codes+ '("FS_NOT_FOUND" "FS_NOT_DIRECTORY" "FS_NOT_TEXT" "FS_NOT_REGULAR_FILE" "FS_TOO_LARGE"
    "FS_PERMISSION_DENIED" "FS_SANDBOX_DENIED" "FS_IO_ERROR" "FS_STALE_VERSION"
    "FS_NOT_OBSERVED" "FS_AMBIGUOUS_EDIT" "FS_EDIT_NOT_FOUND" "FS_ABORTED")
  :test #'equalp
  :documentation "The filesystem failures a provider may report.

The set is closed on purpose: a remote helper that invents a code would reach a caller that cannot
decide what to do with it.")

(defun fs-error-code-p (code)
  "Whether CODE is a filesystem failure this host knows how to report."
  (member code +fs-error-codes+ :test #'equal))

(defun %segments (path)
  (let ((segments '())
        (start 0))
    (loop
      for slash = (position #\/ path :start start)
      do (let ((segment (subseq path start (or slash (length path)))))
           (unless (or (zerop (length segment)) (equal segment "."))
             (push segment segments)))
      if slash do (setf start (1+ slash)) else do (return))
    (nreverse segments)))

(defun %resolve-segments (segments)
  "SEGMENTS with `..' applied; the answer is the path relative to the start."
  (let ((stack '()))
    (dolist (segment segments (nreverse stack))
      (cond
        ((equal segment "..")
         ;; A `..' at the root stays at the root, which is where POSIX's absolute path lands.
         (when stack (pop stack)))
        (t (push segment stack))))))

(defun remote-contains-p (parent child)
  "Whether CHILD is PARENT or inside it, on the remote's POSIX semantics.

Both paths are absolute.  The answer is about the **resolved** form, so `/w/../etc/passwd' is not
inside `/w' even though it is spelled with the prefix — which is exactly the case a naive prefix test
lets through."
  (let ((parent-segments (%resolve-segments (%segments parent)))
        (child-segments (%resolve-segments (%segments child))))
    (and (<= (length parent-segments) (length child-segments))
         (equal parent-segments (subseq child-segments 0 (length parent-segments))))))

;;; ---------------------------------------------------------------------------
;;; Sandbox confinement facts
;;;;

(defun %fail (format-control &rest arguments)
  (error "~a" (apply #'format nil format-control arguments)))

(defun %string-array (name value)
  (unless (and (vectorp value) (not (stringp value)))
    (%fail "sandbox ~a must be an array" name))
  (let ((items (coerce value 'list)))
    (dolist (item items)
      (unless (stringp item)
        (%fail "sandbox ~a entries must be strings" name)))
    items))

(defun validate-sandbox-facts (facts)
  "FACTS validated as a remote sandbox's confinement answer.

`enforcement' is `full' or `partial': a provider must know whether the kernel enforced the policy or
the wrapper only tried to, because the difference decides whether a denial is trustworthy.  Optional
members are **dropped**, not defaulted, so the answer does not claim a rule the helper never stated."
  (unless (and (consp facts) (stringp (first facts)))
    (%fail "sandbox facts must be an object"))
  (let* ((argv (eikonal.harness.util.json:json-object-field facts "argv"))
         (enforcement (eikonal.harness.util.json:json-object-field facts "enforcement"))
         (signatures (%string-array "denialSignatures"
                                    (eikonal.harness.util.json:json-object-field facts "denialSignatures")))
         (rules (eikonal.harness.util.json:json-object-field facts "runnerFailureRules")))
    (unless (member enforcement '("full" "partial") :test #'equal)
      (%fail "sandbox enforcement must be full or partial"))
    (unless (and (vectorp argv) (not (stringp argv)) (plusp (length argv)))
      (%fail "sandbox argv must be a non-empty array of strings"))
    (dolist (argument (coerce argv 'list))
      (unless (stringp argument)
        (%fail "sandbox argv entries must be strings")))
    (unless (and (vectorp rules) (not (stringp rules)))
      (%fail "sandbox runnerFailureRules must be an array"))
    (list :argv (coerce argv 'list)
          :enforcement enforcement
          :denial-signatures signatures
          :runner-failure-rules
          (loop for rule across rules
                do (unless (and (consp rule) (stringp (first rule)))
                     (%fail "sandbox runner failure rule must be an object"))
                append (list
                        (append (list :fatal-signatures
                                      (%string-array "fatalSignatures"
                                                     (eikonal.harness.util.json:json-object-field rule "fatalSignatures")))
                                (let ((codes (eikonal.harness.util.json:json-object-field rule "allowedExitCodes")))
                                  (when codes
                                    (unless (and (vectorp codes) (not (stringp codes)))
                                      (%fail "sandbox allowedExitCodes must be an array"))
                                    (dolist (code (coerce codes 'list))
                                      (unless (integerp code)
                                        (%fail "sandbox allowedExitCodes entries must be integers")))
                                    (list :allowed-exit-codes (coerce codes 'list))))
                                (let ((lines (eikonal.harness.util.json:json-object-field rule "informationalLines")))
                                  (when lines
                                    (list :informational-lines (%string-array "informationalLines" lines))))))))))

(defun sandbox-unavailable-text (mode message)
  "The text an unavailable remote sandbox reports.

MODE is named because the caller asked for it: a run refused because the remote host has no sandbox
is a different fact from a policy denial, and only the text can tell them apart."
  (format nil "sandbox (~(~a~)) unavailable: ~a" mode message))
