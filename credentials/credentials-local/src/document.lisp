;;;; document.lisp --- the credentials document: parsing, validation, rendering
;;;;
;;;; Port of the parse, validation, and edit half of
;;;; `packages/credentials/credentials-local/src/index.ts`.
;;;;
;;;; The document is a strict, versioned map with two sections, `refs' over
;;;; POSIX-identifier names and `records' over `<scope>/<id>' addresses.  It is
;;;; parsed with everything rejected rather than skipped, because this file holds
;;;; nothing but credentials and a silently ignored entry reads as "the
;;;; credential I stored has no effect".
;;;;
;;;; Two differences from the original, both forced by this port's format:
;;;;
;;;;   The document is JSON, not YAML
;;;;     The original reads and writes YAML with `yaml''s comment-preserving
;;;;     Document, and patches one entry as a leaf-level diff so comments and the
;;;;     formatting of every untouched entry survive.  This port has no YAML
;;;;     library, so the document is JSON (the same boundary and the same
;;;;     reasoning EIKONAL.HARNESS.SETTINGS.SETTINGS-FILE records) and an entry is patched by
;;;;     replacing its value in the parsed document.  Every untouched entry
;;;;     survives by value; comments, blank lines, quoting, and block scalars do
;;;;     not, because JSON has none of them.  An empty `env' mapping and an absent
;;;;     one are likewise the same fact here — no environment values — so a write
;;;;     normalizes the empty mapping away.
;;;;
;;;;   A parse failure names a character, never the source line
;;;;     The original's YAML parser embeds the offending line in its message, so
;;;;     it needed a rule forbidding `error.message' from leaving the module.  The
;;;;     JSON reader this port has carries only a message and a character offset,
;;;;     so a secret on the offending line cannot reach a diagnostic in the first
;;;;     place.  A duplicate key is the one refusal this loses: the reader keeps a
;;;;     repeated key's last value and reports nothing, and JSON has no cheap way
;;;;     to notice one without a second scanner.  The flat-layout migration is the
;;;;     one place that makes the loss destructive: a flat document with a repeated
;;;;     key is rewritten with the last value, where the original declines the
;;;;     recognition and lets the ordinary parse refuse the document.

(in-package #:eikonal.harness.credentials.credentials-local)

;;; ---------------------------------------------------------------------------
;;; The layout
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +credentials-document-name+ ".credentials.json"
  :test #'equalp
  :documentation "Basename of the credentials document inside the harness home.

`settings.json' is the sibling provider's default and this is the same choice for
the same reason: the port reads JSON, so the name says so.  A DEFPARAMETER rather
than a DEFCONSTANT because the value is a string, and SBCL compares a redefined
constant by EQL while two equal strings never are.")

(defconstant +document-version+ 1
  "The document layout this build reads and writes.

A document carrying no version at all is the pre-release flat layout, which the
boot migration upgrades in place; a document carrying another version is refused,
because reading a later layout as this one would silently misread it.")

(defparameter *document-lock-wait-seconds* 30
  "How long a writer of the document waits for the cross-process writer lock.

A record mutation runs its caller's decision while holding the lock, and for the
operation the record half exists to serve — an owner refreshing an expired token
— that decision includes a network round trip.  The file-work default would fail
every other writer of this document for its duration.  Like the retry cadence in
EIKONAL.HARNESS.UTIL.ATOMIC-WRITE this is a robustness bound of the write protocol rather
than a configuration key, but the tests rebind it to exercise the lock bound, so it
is a special variable rather than a constant.")

;;; ---------------------------------------------------------------------------
;;; The JSON object model this document is one of
;;; ---------------------------------------------------------------------------
;;; The helpers below are local because the sibling provider's OBJECT-ENTRIES and
;;; OBJECT-SET live in the settings seam, and a credentials provider that depended
;;; on that seam for two list operations would couple two unrelated services.

(defun %plist (object)
  "OBJECT as a plist, the empty object being the empty list."
  (if (eq object +empty-object+) nil object))

(defun %object-keys (object)
  "Every key OBJECT states, in the order it states them."
  (loop for (key) on (%plist object) by #'cddr collect key))

(defun %field (object name)
  "Return two values: the value NAME holds in OBJECT, and whether it states one."
  (json-object-field object name))

(defun %field-present-p (object name)
  "Whether OBJECT states an entry named NAME."
  (nth-value 1 (%field object name)))

(defun %set-field (object name value)
  "OBJECT with NAME bound to VALUE, replacing or appending one entry in order."
  (let ((entries '())
        (found nil))
    (loop for (key item) on (%plist object) by #'cddr
          do (if (equal key name)
                 (progn (setf found t)
                        (push key entries)
                        (push value entries))
                 (progn (push key entries)
                        (push item entries))))
    (unless found
      (push name entries)
      (push value entries))
    (nreverse entries)))

(defun %remove-field (object name)
  "OBJECT without its NAME entry, if it had one."
  (loop for (key item) on (%plist object) by #'cddr
        unless (equal key name)
          append (list key item)))

(defun %empty-object-p (object)
  "Whether OBJECT states no entry at all."
  (null (%object-keys object)))

;;; ---------------------------------------------------------------------------
;;; Building a document refusal
;;; ---------------------------------------------------------------------------

(defun %document-refusal (filename control &rest arguments)
  "Signal a DOCUMENT-SHAPE-ERROR whose sentence is CONTROL applied to ARGUMENTS.

CONTROL never carries a value read from the document: every call site names the
entry under judgement — a key, a field, a version — and never what the entry
holds."
  (error 'document-shape-error
         :file filename
         :detail (apply #'format nil control arguments)))

;;; ---------------------------------------------------------------------------
;;; The reference half of the document
;;; ---------------------------------------------------------------------------

(defun %parse-refs (section filename)
  "Admit a `refs' section: POSIX-identifier keys over non-empty string values.

The key name is quoted in a diagnostic, never the value: a wrong-typed entry is
still a secret the user meant to store."
  (let ((entries '()))
    (loop for (key value) on (%plist section) by #'cddr
          do ;; CREDENTIAL-REF signals on anything that is not a POSIX identifier,
             ;; which is exactly the constraint a stored reference must satisfy to
             ;; be addressable through the seam.
             (credential-ref key)
             (unless (stringp value)
               (%document-refusal filename
                                  "the value for ~s in ~a must be a string"
                                  key filename))
             (when (zerop (length value))
               (%document-refusal filename
                                  "the value for ~s in ~a is empty; remove the key instead"
                                  key filename))
          (setf entries (append entries (list (cons key value)))))
    entries))

;;; ---------------------------------------------------------------------------
;;; The record half of the document
;;; ---------------------------------------------------------------------------

(defun %record-field (record keyword)
  "Return two values: the value RECORD holds for KEYWORD, and whether it states one."
  (loop for (key value) on record by #'cddr
        when (eq key keyword)
          return (values value t)
        finally (return (values nil nil))))

(defun %record-statement (filename key tail)
  "The sentence naming record KEY and, when FILENAME is given, its document.

A read-path refusal names the document; a write-path refusal has no document to
name, because the record has not been rendered yet.  One builder keeps the two
spellings from drifting."
  (if filename
      (format nil "record ~s in ~a ~a" key filename tail)
      (format nil "record ~s ~a" key tail)))

(defun %refuse-record (filename key tail)
  "Signal the record refusal TAIL, on the read path when FILENAME is given.

The condition class follows the path: a document being read is a
DOCUMENT-SHAPE-ERROR, a record about to be written is a RECORD-WRITE-ERROR."
  (let ((detail (%record-statement filename key tail)))
    (if filename
        (error 'document-shape-error :file filename :detail detail)
        (error 'record-write-error :key key :detail detail))))

(defun %refuse-record-env (filename key name tail)
  "Signal the environment refusal TAIL for NAME, in KEY's record.

The environment name sits before the document's path, which is the order the
original interpolated its sentence in."
  (let ((detail (if filename
                    (format nil "record ~s env ~s in ~a ~a" key name filename tail)
                    (format nil "record ~s env ~s ~a" key name tail))))
    (if filename
        (error 'document-shape-error :file filename :detail detail)
        (error 'record-write-error :key key :detail detail))))

(defun %assert-allowed-fields (filename key fields allowed)
  "Refuse a field FIELDS states that the record's tag does not define.

FIELDS is the JSON object on the read path and the record plist on the write
path, so ALLOWED is compared with EQUAL against whichever key type the caller
holds."
  (loop for (field) on (%plist fields) by #'cddr
        unless (member field allowed :test #'equal)
          do (%refuse-record filename key (format nil "has unknown field ~s" field))))

(defun %parse-record-env (filename key env)
  "Admit an api-key record's provider environment: POSIX names over non-empty strings."
  (unless (json-object-p env)
    (%refuse-record filename key "has a non-mapping env"))
  (let ((entries '()))
    (loop for (name value) on (%plist env) by #'cddr
          do (credential-ref name)
             (unless (and (stringp value) (plusp (length value)))
               (%refuse-record-env filename key name "must be a non-empty string"))
          (setf entries (append entries (list name value))))
    entries))

(defun %parse-api-key-record (filename key value)
  "Admit the fields of a JSON `api-key' record object VALUE."
  (%assert-allowed-fields filename key value '("kind" "key" "env"))
  (let ((record (list :kind :api-key)))
    (multiple-value-bind (secret present) (%field value "key")
      (when present
        (unless (and (stringp secret) (plusp (length secret)))
          (%refuse-record filename key "has a non-string or empty key"))
        (setf record (append record (list :key secret)))))
    (multiple-value-bind (env present) (%field value "env")
      (when present
        (let ((entries (%parse-record-env filename key env)))
          ;; An empty `env' mapping and an absent one are the same fact here, so
          ;; the empty mapping is dropped rather than kept as a member no
          ;; consumer can tell from absence.
          (when entries
            (setf record (append record (list :env entries)))))))
    record))

(defun %parse-grant-record (filename key value)
  "Admit the fields of a JSON `grant' record object VALUE.

The payload is admitted with the same walk a write uses, so a value this
document could not read back is refused on the way in too."
  (%assert-allowed-fields filename key value '("kind" "payload"))
  (multiple-value-bind (payload present) (%field value "payload")
    (unless present
      (%refuse-record filename key "has no payload"))
    (unless (is-json-value payload)
      (%refuse-record filename key "payload holds a value JSON cannot represent"))
    (list :kind :grant :payload payload)))

(defun %parse-record (filename key value)
  "Admit one record entry, rejecting an unknown tag or field rather than dropping it."
  (unless (json-object-p value)
    (%refuse-record filename key "must be a mapping"))
  (multiple-value-bind (kind present) (%field value "kind")
    (unless present
      (%refuse-record filename key "has no kind"))
    (cond ((equal kind "api-key") (%parse-api-key-record filename key value))
          ((equal kind "grant") (%parse-grant-record filename key value))
          (t (%refuse-record filename key
                             (format nil "has unknown kind ~a" (json-stringify kind)))))))

(defun %parse-records (section filename)
  "Admit a `records' section: `<scope>/<id>' keys over tagged record mappings."
  (let ((entries '()))
    (loop for (key value) on (%plist section) by #'cddr
          do ;; PARSE-CREDENTIAL-KEY signals on a key that is not exactly two
             ;; valid segments, which is what makes a stored key addressable.
             (parse-credential-key key)
          (setf entries (append entries (list (cons key (%parse-record filename key value))))))
    entries))

;;; ---------------------------------------------------------------------------
;;; Reading a document
;;; ---------------------------------------------------------------------------

(defun %document-root (text filename)
  "The document TEXT parses to, or the empty object while TEXT is absent or blank.

TEXT only ever caches content that parsed successfully, so a re-parse for a
mutable tree cannot fail; the failure path here is the boot read."
  (cond ((null text) +empty-object+)
        ((blank-p text) +empty-object+)
        (t (handler-case (json-parse text)
             (json-error (condition)
               ;; The reader's own message carries no source text, so the
               ;; offending line — which holds a secret — cannot reach this
               ;; diagnostic.  The position survives; the line's contents do not.
               (%document-refusal filename
                                  "invalid document at ~a: ~a~@[ at character ~d~]"
                                  filename
                                  (json-error-message condition)
                                  (json-error-position condition)))))))

(defun %section (root name filename)
  "The `refs' or `records' section of ROOT, absent and null both meaning empty."
  (multiple-value-bind (section present) (%field root name)
    (cond ((or (not present) (json-null-p section)) +empty-object+)
          ((json-object-p section) section)
          (t (%document-refusal filename "\"~a\" in ~a must be a mapping" name filename)))))

(defun parse-credentials-document (text filename)
  "Parse TEXT into two alists: the reference entries and the record entries.

Everything is rejected rather than skipped — an unversioned root, an unknown
top-level key, a key that is not addressable, a wrong-typed value, an unknown
record tag or field — because this file holds nothing but credentials.  An empty
(or blank) document is an empty store and needs no version: there is nothing in
it a later layout could have meant.

Answers `(values REFS RECORDS)', each an alist keyed by string and in document
order."
  (let ((root (%document-root text filename)))
    (unless (json-object-p root)
      (%document-refusal filename "~a must be a mapping" filename))
    (let ((keys (%object-keys root)))
      (when (null keys)
        (return-from parse-credentials-document (values nil nil)))
      (unless (%field-present-p root "version")
        (%document-refusal filename
                           "~a uses the pre-release flat layout. Add `version: ~d` and nest the existing ~d ~:[entries~;entry~] under `refs:`. No values need to change."
                           filename +document-version+ (length keys) (= 1 (length keys))))
      (let ((version (%field root "version")))
        (unless (and (numberp version) (= version +document-version+))
          (%document-refusal filename
                             "~a declares version ~a; this build reads version ~d"
                             filename (json-stringify version) +document-version+)))
      (dolist (key keys)
        (unless (member key '("version" "refs" "records") :test #'equal)
          (%document-refusal filename "unknown top-level key ~s in ~a" key filename)))
      (values (%parse-refs (%section root "refs" filename) filename)
              (%parse-records (%section root "records" filename) filename)))))

;;; ---------------------------------------------------------------------------
;;; The pre-release flat layout
;;; ---------------------------------------------------------------------------

(defun render-flat-layout-migration (text)
  "The version-1 document for a pre-release flat document, or NIL for anything else.

The flat layout is recognized exactly — a non-empty top-level object of
addressable reference names over non-empty string values, with no `version' key —
and the rewrite nests the original entries under `refs:'.  Anything the
recognizer declines keeps PARSE-CREDENTIALS-DOCUMENT's loud rejection: a document
this build cannot prove it understands is never rewritten.

The original carries the original lines over byte for byte, because YAML has
comments and blank lines worth preserving; a JSON document has neither, so this
renders the entries through the JSON writer and the values are what survive."
  (block migration
    (let ((root (handler-case
                    (cond ((blank-p text) +empty-object+)
                          (t (json-parse text)))
                  (json-error () (return-from migration nil)))))
      (when (or (not (json-object-p root))
                (%empty-object-p root)
                (%field-present-p root "version"))
        (return-from migration nil))
      (dolist (key (%object-keys root))
        ;; CREDENTIAL-REF's rejection of a non-POSIX name is what declines the
        ;; layout; the flat reader refused such a key too, so the loud rejection
        ;; stands rather than this rewrite.
        (handler-case (credential-ref key)
          (error () (return-from migration nil)))
        (let ((value (%field root key)))
          (when (or (not (stringp value)) (zerop (length value)))
            (return-from migration nil))))
      (json-stringify (%set-field (%set-field +empty-object+
                                             "version" +document-version+)
                                 "refs" root)))))

;;; ---------------------------------------------------------------------------
;;; Rendering an edit
;;; ---------------------------------------------------------------------------

(defun %set-section-entry (root section key value filename)
  "ROOT with SECTION's KEY bound to VALUE, or KEY removed while VALUE is NIL.

An emptied section is written as `{}' rather than as the empty plist, which the
JSON writer spells as false."
  (let* ((current (%section root section filename))
         (next (if value
                   (%set-field current key value)
                   (%remove-field current key))))
    (%set-field root section (if (null next) +empty-object+ next))))

(defun %stamped-root (text filename)
  "The mutable document TEXT denotes, carrying this build's version stamp.

Stamped on every edit so a document this provider creates is readable by the same
parser that admitted the one it edits; an existing stamp is rewritten to the
identical value."
  (%set-field (%document-root text filename) "version" +document-version+))

(defun render-ref (text ref value filename)
  "The next document text with REF set to VALUE, or deleted while VALUE is NIL."
  (json-stringify (%set-section-entry (%stamped-root text filename) "refs" ref value filename)))

(defun render-record (text key record filename)
  "The next document text with KEY's RECORD written, or the entry deleted while NIL.

The record is stored wholesale rather than edited field by field: records are
machine-written, so there is no hand formatting inside one to preserve."
  (json-stringify (%set-section-entry (%stamped-root text filename) "records" key record filename)))

;;; ---------------------------------------------------------------------------
;;; Admitting a record a mutation returned
;;; ---------------------------------------------------------------------------

(defun %assert-storable-env (key env)
  "Refuse an api-key record's environment values this document could not read back."
  (unless (json-object-p env)
    (%refuse-record nil key "has a non-mapping env"))
  (loop for (name value) on (%plist env) by #'cddr
        do (credential-ref name)
           (unless (and (stringp value) (plusp (length value)))
             (%refuse-record-env nil key name "must be a non-empty string"))))

(defun assert-storable-record (key record)
  "Refuse a record a mutation returned that this document could not read back.

The same admission rule the read path applies, run before the record is rendered:
an api-key record with an empty key, an environment name outside the reference
grammar, an empty environment value, an unknown tag or field, or a grant payload
JSON cannot carry is refused here, so this process can never report a success the
next one refuses to load.  The original checked only the api-key key, environment,
and payload; the tag and field whitelist is enforced here too, because the read
path already refuses them and a record that cannot be read back is not a record
that was stored.

Answers the record as the document writes it: an empty `env' mapping is dropped,
because this format cannot tell it from an absent one."
  (let ((kind (%record-field record :kind)))
    (cond
      ((null kind)
       (%refuse-record nil key "has no kind"))
      ((eq kind :api-key)
       (%assert-allowed-fields nil key record '(:kind :key :env))
       (let ((cleaned (list :kind :api-key)))
         (multiple-value-bind (secret present) (%record-field record :key)
           (when present
             (cond ((not (stringp secret))
                    (%refuse-record nil key "has a non-string or empty key"))
                   ((zerop (length secret))
                    (%refuse-record nil key "has an empty key; omit the field instead")))
             (setf cleaned (append cleaned (list :key secret)))))
         (multiple-value-bind (env present) (%record-field record :env)
           ;; An empty env mapping is dropped, as the docstring says: `+EMPTY-
           ;; OBJECT+' is not NIL, so the emptiness is judged on its plist — and
           ;; `copy-list' must never see the keyword the JSON model spells `{}'
           ;; with, which is what a caller re-storing a parsed record hands over.
           (let ((entries (and present (%plist env))))
             (when entries
               (%assert-storable-env key env)
               (setf cleaned (append cleaned (list :env (copy-list entries)))))))
         cleaned))
      ((eq kind :grant)
       (%assert-allowed-fields nil key record '(:kind :payload))
       (multiple-value-bind (payload present) (%record-field record :payload)
         (unless (and present (is-json-value payload))
           (%refuse-record nil key "payload holds a value JSON cannot represent"))
         (list :kind :grant :payload payload)))
      (t (%refuse-record nil key (format nil "has unknown kind ~a" (%kind-spelling kind)))))))

(defun %kind-spelling (kind)
  "KIND as a write-path diagnostic spells it.

A keyword is its downcased name, which is how the JSON writer would spell it; any
other symbol is printed as it stands.  The point is that a caller who forgot the
colon gets this package's refusal rather than a JSON-writer error escaping the
diagnostic path."
  (if (keywordp kind)
      (string-downcase (symbol-name kind))
      (princ-to-string kind)))
