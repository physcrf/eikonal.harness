;;;; api-key.lisp --- what a well-formed provider API key is
;;;;
;;;; Port of @deepseek-ai/dsh-llm (src/api-key.ts).
;;;;
;;;; One definition shared by every adapter that puts a key in an HTTP header, so
;;;; the judgement cannot drift between them.
;;;;
;;;;   verdict  (:ok t :value "sk-abc")   or   (:ok nil :reason :empty)
;;;;
;;;; Two differences from the original:
;;;;
;;;;   Trimming uses JavaScript's whitespace set
;;;;     `String.prototype.trim` strips what `\s` matches, which is wider than
;;;;     ASCII: a credential pasted with a non-breaking space around it is trimmed
;;;;     here too.  See TYPES.LISP for the set.
;;;;
;;;;   The reason is a keyword
;;;;     `'empty' | 'illegalCharacters'` becomes :EMPTY or :ILLEGAL-CHARACTERS,
;;;;     which is how this port spells a closed union tag.
;;;;
;;;; The module stays free of the error condition, which is why it is separate
;;;; from ASSERT-USABLE-API-KEY: that one throws an LLM-ERROR naming the
;;;; credential reference, and it lives beside LLM-ERROR in the original's
;;;; `index.ts`, so it lands with the service in this port.

(in-package #:eikonal.harness.native.llm)

(defun normalize-api-key (raw)
  "Judge one supplied API key RAW, trimming surrounding whitespace first.

Trimming is silent, because a padded key has one unambiguous reading; every other
defect is reported.  The result is a plist carrying :OK and either :VALUE or
:REASON.

Absence is a configuration state this function never sees, since a profile naming
no credential authenticates through the provider's own ambient discovery, so a
caller decides whether a value was supplied before asking.

The legal set is printable ASCII with space excluded.  A key outside it cannot
reach any provider, so this is a transport invariant rather than one provider's
policy.  Latin-1 is excluded deliberately: a header could carry it, but no
provider issues it, and admitting it trades a local explained refusal for an
opaque 401."
  (let ((value (%trim raw)))
    (cond ((zerop (length value)) (list :ok nil :reason :empty))
          ((not (every (lambda (character) (<= #x21 (char-code character) #x7E)) value))
           (list :ok nil :reason :illegal-characters))
          (t (list :ok t :value value)))))
