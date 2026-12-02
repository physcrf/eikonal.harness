;;;; result.lisp --- the typed view of one tool result
;;;;
;;;; The registry answers a result as the plist the durable log and
;;;; `tools/result' observers expect.  Internally, the staged scheduler now
;;;; returns this object and TOOL-RUNTIME-EXECUTE converts it back once at the
;;;; public boundary, so every phase after the final materialization speaks the
;;;; accessors while a plugin still receives the wire shape.
;;;;
;;;; META, ADDITIONAL-CONTEXTS, VALUE, and ERROR each carry an explicit presence
;;;; flag: NIL is a legal value for all four, and an absent entry also reads as
;;;; NIL.  Without the flag a stated `false' would be indistinguishable from an
;;;; omission.

(in-package #:eikonal.harness.native.tools)

(defstruct (tool-result
             (:constructor make-tool-result
                 (&key content is-error value value-present-p
                       error error-present-p meta meta-present-p
                       additional-contexts additional-contexts-present-p
                       concludes-turn source)))
  "One tool call's outcome.

CONTENT is the vector of content blocks, IS-ERROR whether the call failed, VALUE
the canonical successful value, and ERROR the structured failure plist.  META is
the tool-owned presentation payload.  Each optional field's presence is recorded
separately because NIL is a legal value for it.

SOURCE is the wire plist this view was read from, kept so TOOL-RESULT-TO-PLIST at
the public boundary can answer it byte-for-byte, key order included.  A view built
by hand has no source and reconstructs its fields instead."
  (content #() :read-only t)
  (is-error nil :read-only t :type boolean)
  (value nil :read-only t)
  (value-present-p nil :read-only t :type boolean)
  (error nil :read-only t)
  (error-present-p nil :read-only t :type boolean)
  (meta nil :read-only t)
  (meta-present-p nil :read-only t :type boolean)
  (additional-contexts nil :read-only t)
  (additional-contexts-present-p nil :read-only t :type boolean)
  (concludes-turn nil :read-only t :type boolean)
  (source nil :read-only t))

(defun tool-result-from-plist (result)
  "Read wire RESULT into a TOOL-RESULT, answering RESULT unchanged when typed."
  (if (tool-result-p result)
      result
      (multiple-value-bind (value value-present-p)
          (json-object-field result :value)
        (multiple-value-bind (error error-present-p)
            (json-object-field result :error)
          (multiple-value-bind (meta meta-present-p)
              (json-object-field result :meta)
            (multiple-value-bind (contexts contexts-present-p)
                (json-object-field result :additional-contexts)
              (make-tool-result
               :content (getf result :content)
               :is-error (getf result :is-error)
               :value value
               :value-present-p value-present-p
               :error error
               :error-present-p error-present-p
               :meta meta
               :meta-present-p meta-present-p
               :additional-contexts contexts
               :additional-contexts-present-p contexts-present-p
               :concludes-turn (eq (getf result :concludes-turn) t)
               :source result)))))))

(defun tool-result-to-plist (result)
  "Answer RESULT as the wire plist, or RESULT unchanged when already a plist.

A view read from a plist answers that exact plist, so key order and every stated
entry survive the round trip.  A view built by hand reconstructs the fields in the
codec's own order."
  (if (not (tool-result-p result))
      result
      (or (tool-result-source result)
          (append (list :content (tool-result-content result)
                        :is-error (tool-result-is-error-p result))
                  (when (tool-result-error-present-p result)
                    (list :error (tool-result-error result)))
                  (when (tool-result-meta-present-p result)
                    (list :meta (tool-result-meta result)))
                  (when (tool-result-additional-contexts-present-p result)
                    (list :additional-contexts
                          (tool-result-additional-contexts result)))
                  (when (tool-result-value-present-p result)
                    (list :value (tool-result-value result)))
                  (when (tool-result-concludes-turn-p result)
                    (list :concludes-turn t))))))

(defun tool-result-is-error-p (result)
  "Whether RESULT failed, as a truth value rather than the wire's T/NIL."
  (tool-result-is-error result))

(defun tool-result-concludes-turn-p (result)
  "Whether RESULT asked the agent loop to conclude the turn."
  (tool-result-concludes-turn result))

(defun tool-result-error-info (result)
  "RESULT's structured `(:NAME ... :CODE ...)' identity, or NIL."
  (getf (tool-result-error result) :info))

;;; ---------------------------------------------------------------------------
;;; Inspection
;;; ---------------------------------------------------------------------------

(defmethod print-object ((result tool-result) stream)
  "Print RESULT as its outcome and block count, not its whole content."
  (print-unreadable-object (result stream :type t :identity t)
    (if (tool-result-is-error-p result)
        (format stream "error~@[ ~a~] blocks=~d"
                (getf (tool-result-error-info result) :code)
                (length (tool-result-content result)))
        (format stream "ok blocks=~d value=~:[no~;yes~]"
                (length (tool-result-content result))
                (tool-result-value-present-p result)))))

(defmethod describe-object ((result tool-result) stream)
  "Describe RESULT's typed fields for the REPL."
  (format stream "~&~a~%  is-error: ~a~%  blocks: ~d~%"
          result
          (tool-result-is-error-p result)
          (length (tool-result-content result)))
  (format stream "  value present: ~a~%  error present: ~a~@[ code: ~a~]~%"
          (tool-result-value-present-p result)
          (tool-result-error-present-p result)
          (getf (tool-result-error-info result) :code))
  (format stream "  meta present: ~a~%  contexts present: ~a~%  concludes turn: ~a~%"
          (tool-result-meta-present-p result)
          (tool-result-additional-contexts-present-p result)
          (tool-result-concludes-turn-p result)))

;;; ---------------------------------------------------------------------------
;;; The staged scheduler's answer
;;; ---------------------------------------------------------------------------
;;; PREPARE and DISPATCH used to answer a plist of :KIND/:EXEC/:RESULT.  The
;;; terminal stages already answer TOOL-RESULT; this closes the other half.

(defstruct (tool-stage (:constructor make-tool-stage (kind &key exec result)))
  "One scheduler step: its KIND, the execution it concerns, and any result.

KIND is :READY, :DISPATCH, :POST-RESULT, or :FINAL-RESULT.  RESULT is the
pipeline's plist at POST-RESULT/FINAL-RESULT; the terminal stages materialize it
and answer a TOOL-RESULT instead."
  (kind :ready :read-only t :type keyword)
  (exec nil :read-only t)
  (result nil :read-only t))

(defmethod print-object ((stage tool-stage) stream)
  "Print STAGE as its kind and whether it carries a result or an execution."
  (print-unreadable-object (stage stream :type t :identity t)
    (format stream "~(~a~) exec=~:[no~;yes~] result=~:[no~;yes~]"
            (tool-stage-kind stage)
            (not (null (tool-stage-exec stage)))
            (not (null (tool-stage-result stage))))))

(defmethod describe-object ((stage tool-stage) stream)
  "Describe STAGE's kind and the presence of its two optional members."
  (format stream "~&~a~%  kind: ~(~a~)~%  exec present: ~a~%  result present: ~a~%"
          stage
          (tool-stage-kind stage)
          (not (null (tool-stage-exec stage)))
          (not (null (tool-stage-result stage)))))
