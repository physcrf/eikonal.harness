;;;; types.lisp --- the two key grammars and the data crossing the seam
;;;;
;;;; Port of `packages/credentials/credentials/src/types.ts` and the vocabulary
;;;; half of `src/index.ts`.
;;;;
;;;; A TypeScript interface has no runtime presence, so each shape is a plist
;;;; here and the accessors below are what a reader uses in place of the
;;;; original's property reads.  The shapes are:
;;;;
;;;;   api-key record  (:kind :api-key :key "sk-…" :env ("AWS_PROFILE" "dev"))
;;;;   grant record    (:kind :grant :payload …)
;;;;   resolved        (:value "sk-…" :source "env")
;;;;   credential info (:configured t :source "env" :writable t)
;;;;   record info     (:configured t :kind :api-key :writable t)
;;;;   record entry    (:key "llm-deepseek/openai" :kind :grant)
;;;;
;;;; Three notes on the shapes.
;;;;
;;;; A `kind` is a keyword.  `'api-key'` and `'grant'` are a closed union, and
;;;; every closed union tag in this port is a keyword.
;;;;
;;;; An `env` map is a plist whose keys are strings.  `Record<string, string>`
;;;; is a string-keyed map, and a plist key may be a symbol or a string, so the
;;;; names stay exactly as the provider wrote them — which matters, because
;;;; `AWS_PROFILE` is not `aws_profile`.  Reading one entry therefore uses EQUAL
;;;; rather than GETF, which is EQ.
;;;;
;;;; A `payload` is whatever the owning plugin wrote.  The seam never reads,
;;;; validates, or reshapes it; the one constraint is that it survives a JSON
;;;; round trip, which is EIKONAL.HARNESS.UTIL.VALUES' judgement and the owner's business.
;;;;
;;;; Two brands are dropped.  `CredentialRef` and `CredentialKey` are
;;;; `Branded<'…'>` strings whose constructors are validating casts, and a Common
;;;; Lisp string is a string.  The constructors are kept, because they are what
;;;; enforces the grammar.
;;;;
;;;; A refused argument signals a SIMPLE-TYPE-ERROR.  The original throws a
;;;; TypeError, so the condition type is the same judgement, and the format
;;;; control carries the original's own sentence — which a plain TYPE-ERROR
;;;; cannot, its report being fixed by the standard.

(in-package #:eikonal.harness.credentials.credentials)

;;; ---------------------------------------------------------------------------
;;; The two grammars
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +ref-pattern-source+ "^[A-Za-z_][A-Za-z0-9_]*$"
  :test #'equalp
  :documentation "What a reference may look like: a POSIX shell identifier.")

(defparameter +ref-pattern+ (cl-ppcre:create-scanner +ref-pattern-source+)
  "The compiled `+REF-PATTERN-SOURCE+`.

A DEFPARAMETER rather than a DEFCONSTANT because a compiled scanner is a
structure, which cannot be re-established by an EQL comparison on reload.")

(alexandria:define-constant +key-segment-pattern-source+ "^[a-z][a-z0-9-]*$"
  :test #'equalp
  :documentation "What either half of a record key may look like: a lowercase hyphenated word.

The `/` that joins the two halves is what keeps this grammar disjoint from
`+REF-PATTERN-SOURCE+`, so the two key spaces can never collide.")

(defparameter +key-segment-pattern+
  (cl-ppcre:create-scanner +key-segment-pattern-source+)
  "The compiled `+KEY-SEGMENT-PATTERN-SOURCE+`.")

(defun credential-ref (value)
  "Return VALUE as a reference, refusing anything that is not a POSIX identifier.

The brand around the result is not ported; see the file header."
  (unless (credential-ref-name-p value)
    (error 'simple-type-error
           :datum value
           :expected-type `(satisfies credential-ref-name-p)
           :format-control "credential ref ~s must match /~a/"
           :format-arguments (list value +ref-pattern-source+)))
  value)

(defun credential-ref-name-p (value)
  "Return T when VALUE could name a reference at all.

A consumer that receives environment-variable names from somewhere else — a
provider library's own ambient discovery, a hook payload — asks this before
resolving, because a name outside the grammar has no reference to miss and should
read as \"not set\" rather than as a signalled error."
  (and (stringp value)
       (not (null (cl-ppcre:scan +ref-pattern+ value)))))

(defun credential-key-segment-p (value)
  "Return T when VALUE could be either half of a record key.

A consumer whose addressing units come from somewhere else — a settings
dictionary key, a library's own provider id — asks this before building a key,
because a unit outside the grammar can never have stored a record and should read
as \"nothing stored\" rather than as a signalled error."
  (and (stringp value)
       (not (null (cl-ppcre:scan +key-segment-pattern+ value)))))

(defun %segments (value)
  "VALUE split at `/`, or NIL when it is not a string."
  (and (stringp value) (uiop:split-string value :separator "/")))

(defun credential-key (scope id)
  "Return SCOPE and ID joined as one record key.

SCOPE is the owning plugin's registered name, such as `llm-pi-ai`, and ID is that
plugin's own addressing unit, such as a provider route key.  Either segment
outside the grammar is refused, so a key can only ever be built from two valid
halves."
  (dolist (segment (list scope id))
    (unless (credential-key-segment-p segment)
      (error 'simple-type-error
             :datum segment
             :expected-type `(satisfies credential-key-segment-p)
             :format-control "credential key segment ~s must match /~a/"
             :format-arguments (list segment +key-segment-pattern-source+))))
  (format nil "~a/~a" scope id))

(defun credential-key-string-p (value)
  "Return T when VALUE is a stored `<scope>/<id>` key of exactly two valid segments."
  (let ((segments (%segments value)))
    (and (= (length segments) 2)
         (credential-key-segment-p (first segments))
         (credential-key-segment-p (second segments)))))

(defun parse-credential-key (value)
  "Return a stored `<scope>/<id>` string as a record key.

This is the read half of CREDENTIAL-KEY, for a provider admitting keys off disk.
A value that is not exactly two valid segments is refused rather than being
rebuilt from the parts that happened to parse."
  (unless (credential-key-string-p value)
    (error 'simple-type-error
           :datum value
           :expected-type `(satisfies credential-key-string-p)
           :format-control "credential key ~s must be \"<scope>/<id>\""
           :format-arguments (list value)))
  (let ((segments (%segments value)))
    (credential-key (first segments) (second segments))))

(defun credential-key-scope (key)
  "The owning plugin's registered name for KEY.

The two constructors both validate two segments, so the split cannot come back
short here."
  (subseq key 0 (position #\/ key)))

(defun credential-key-id (key)
  "The owning plugin's own addressing unit for KEY — the half it chose itself."
  (subseq key (1+ (position #\/ key))))

;;; ---------------------------------------------------------------------------
;;; The data crossing the seam
;;; ---------------------------------------------------------------------------

(defun resolved-credential-value (resolved)
  "The non-empty secret value RESOLVED carries."
  (getf resolved :value))

(defun resolved-credential-source (resolved)
  "The provider-defined source layer RESOLVED came from.

The local provider upstream uses `env`, `file`, `project-env`, and `user-env`."
  (getf resolved :source))

(defun credential-record-kind (record)
  "The discriminant of RECORD, :API-KEY or :GRANT."
  (getf record :kind))

(defun api-key-record-key (record)
  "The non-empty secret value RECORD holds, when this credential is a key at all."
  (getf record :key))

(defun api-key-record-env (record)
  "The provider environment values RECORD holds, as a string-keyed plist."
  (getf record :env))

(defun grant-record-payload (record)
  "The owner-defined value RECORD keeps verbatim.

The seam never reads it; only the owning plugin can interpret it."
  (getf record :payload))

(defun credential-info-configured (info)
  "Whether resolving the reference would currently return a value."
  (getf info :configured))

(defun credential-info-source (info)
  "The source layer currently supplying the value, absent while unconfigured."
  (getf info :source))

(defun credential-info-writable (info)
  "Whether the active provider can write this reference."
  (getf info :writable))

(defun credential-record-info-configured (info)
  "Whether a record is stored.

Presence alone answers this, unlike a reference: an api-key record carrying
neither a key nor environment values states that its owner confirmed ambient
authentication, which is configured rather than blank."
  (getf info :configured))

(defun credential-record-info-kind (info)
  "The discriminant of the stored record, absent while none is stored."
  (getf info :kind))

(defun credential-record-info-writable (info)
  "Whether CREDENTIAL-MODIFY-RECORD would currently succeed."
  (getf info :writable))

(defun credential-record-entry-key (entry)
  "The record's address."
  (getf entry :key))

(defun credential-record-entry-kind (entry)
  "The discriminant of the stored record."
  (getf entry :kind))
