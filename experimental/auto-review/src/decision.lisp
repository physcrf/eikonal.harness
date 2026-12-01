;;;; decision.lisp --- the reviewer's closed risk/decision protocol
;;;;
;;;; Port of `parseDecision' and `topLevelMemberCount' in
;;;; `packages/experimental/auto-review/src/index.ts': the reviewer answers one JSON
;;;; object and nothing else, and only six shapes are valid.  A response outside
;;;; them is refused rather than interpreted, because a confused reviewer must not
;;;; authorize anything.
;;;;
;;;; Differences from the original:
;;;;   Decisions are structs
;;;;     `AUTO-REVIEW-DECISION' holds the risk, the decision, and the optional
;;;;     reason; the original's discriminated union is the same three facts.
;;;;   The JSON is a wire object
;;;;     `JSON-PARSE' keeps members as string-keyed plist entries, so a repeated
;;;;     member is invisible in the parsed result — which is why the raw text is
;;;;     counted separately, exactly as the original does.

(in-package #:eikonal.harness.experimental.auto-review)

(alexandria:define-constant +auto-review-denied-error-name+ "AutoReviewDeniedError"
  :test #'equalp
  :documentation "The structured error name a final reviewer denial persists.")

(alexandria:define-constant +auto-review-denied-code+ "AUTO_REVIEW_DENIED"
  :test #'equalp
  :documentation "The structured error code a final reviewer denial persists.")

(defstruct (auto-review-decision (:constructor make-auto-review-decision
                                   (&key risk decision reason)))
  "A parsed reviewer classification: its risk, decision, and optional reason."
  (risk nil)
  (decision nil)
  (reason nil))

(defun top-level-member-count (text)
  "Count the members of TEXT's top-level JSON object.

The string bodies are removed first so a brace or colon inside a member value
cannot be mistaken for structure, then every colon at depth one is a member."
  (let ((syntax (ppcre:regex-replace-all "\"(?:\\\\.|[^\"\\\\])*\"" text ""))
        (depth 0)
        (count 0))
    (loop for char across syntax
          do (cond
               ((member char '(#\{ #\[)) (incf depth))
               ((member char '(#\} #\])) (decf depth))
               ((and (char= char #\:) (= depth 1)) (incf count))))
    count))

(defun %reviewer-error (message)
  (error "auto-review: ~a" message))

(defun parse-decision (text)
  "Parse TEXT into an AUTO-REVIEW-DECISION under the closed protocol.

Signals for anything outside the six valid shapes: not one object, a repeated
member, a forbidden risk/decision combination, or a reason on an allow."
  (let ((value (handler-case (json-parse text)
                 (error () (values nil :parse-error)))))
    (when (eq value :parse-error)
      (%reviewer-error "reviewer output must be one JSON object"))
    (unless (json-object-p value)
      (%reviewer-error "reviewer output must be one JSON object"))
    (let* ((keys (loop for (name nil) on value by #'cddr collect name))
           (risk (json-object-field value "risk"))
           (decision (json-object-field value "decision"))
           (reason (json-object-field value "reason")))
      (when (/= (top-level-member-count text) (length keys))
        (%reviewer-error "reviewer output repeats a JSON member"))
      (cond
        ;; An allow never carries a reason.
        ((and (= (length keys) 2)
              (equal decision "allow")
              (member risk '("low" "medium") :test #'equal))
         (make-auto-review-decision :risk risk :decision decision))
        ((and (= (length keys) 2)
              (equal decision "deny")
              (member risk '("medium" "high") :test #'equal))
         (make-auto-review-decision :risk risk :decision decision))
        ((and (equal decision "deny")
              (member risk '("medium" "high") :test #'equal)
              (= (length keys) 3)
              (not (null (member "reason" keys :test #'equal)))
              (stringp reason))
         (make-auto-review-decision :risk risk :decision decision :reason reason))
        (t
         (%reviewer-error "reviewer output does not match the risk/decision protocol"))))))

(defun auto-review-denial (decision)
  "The error a final reviewer denial raises, as a plist a caller can persist.

Answers `(:name NAME :code CODE [:reason TEXT])'."
  (append (list :name +auto-review-denied-error-name+
                :code +auto-review-denied-code+)
          (when (auto-review-decision-reason decision)
            (list :reason (auto-review-decision-reason decision)))))
