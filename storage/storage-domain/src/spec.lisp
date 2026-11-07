;;;; spec.lisp --- the domain declaration and its projection
;;;;
;;;; Port of packages/storage/storage-domain/src/spec.ts.
;;;;
;;;; A spec is the single source of a domain's identity, layout, and record
;;;; schemas: the owning package declares it once with DOMAIN-DEFINE, and both
;;;; validation and the descriptor the backend sees are derived from it.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A spec is a plist
;;;;     `DomainSpec' is a plain object and a table declaration is
;;;;     `{valueSchema}'.  This port spells JSON objects as plists, so a spec
;;;;     reads
;;;;       (:name "demo" :version 1
;;;;        :global (:schema SCHEMA :initial VALUE)
;;;;        :tables ("items" (:value-schema SCHEMA)))
;;;;     and the table names are strings because they are the keys a snapshot and
;;;;     a backend's medium use.  An EQUAL-keyed read is therefore what reaches
;;;;     an entry, not GETF; COSMOKIT:PLIST-VALUE is the one this file and
;;;;     `index.lisp' use.
;;;;   Record schemas are schemastery, not zod
;;;;     `spec.ts' takes `ZodType' for both the global and every record, while
;;;;     the plugin's `Config' stays schemastery.  This port has one validation
;;;;     library, so a domain's schemas are schemastery schemas and there is no
;;;;     second implementation to drift from.  The `z.infer' convenience that
;;;;     keeps a record type and its schema in step has no counterpart: a CLOS
;;;;     type and a schema are declared separately either way.
;;;;   The phantom key type is gone
;;;;     `DomainTableSpec.__key' is a compile-time carrier for the key type and
;;;;     is never present at runtime.  There is nothing to carry it here.
;;;;   The name-collision rename
;;;;     `domainTable' (the declaration factory) and `domain.table' (the runtime
;;;;     accessor) live in different JavaScript namespaces.  One function
;;;;     namespace here means the factory is MAKE-DOMAIN-TABLE and the accessor
;;;;     keeps the member's spelling, DOMAIN-TABLE.
;;;;   A declared-but-empty list is still declared
;;;;     `compatibleVersions: []' is present in the original's descriptor.
;;;;     NIL is the empty list here, so the projection asks whether the spec
;;;;     states the key rather than whether its value is non-NIL, and answers an
;;;;     empty vector rather than leaving the key out.
;;;;   `null' is the sentinel symbol
;;;;     The original refuses a global schema for which `safeParse(null)'
;;;;     succeeds.  The medium's never-written sentinel here is the symbol
;;;;     `CL:NULL', and that is the value the schema is asked to accept.

(in-package #:eikonal.harness.storage.storage-domain)

;;; ---------------------------------------------------------------------------
;;; Declaring a table
;;; ---------------------------------------------------------------------------

(defun make-domain-table (schema)
  "Declare one table whose every stored record SCHEMA validates.

SCHEMA is the counterpart of the original's `valueSchema' zod schema.  The
declaration is a plist so that a future member can join `:value-schema' without
changing the shape a spec states."
  (list :value-schema schema))

(defun domain-table-schema (declaration)
  "The schema every stored record of DECLARATION must satisfy."
  (getf declaration :value-schema))

;;; ---------------------------------------------------------------------------
;;; Reading the opt-in members
;;; ---------------------------------------------------------------------------

(defun %spec-has-key-p (spec key)
  "Whether the spec plist SPEC states KEY at all.

The key's presence is what says an optional member was declared, because NIL
carries both the empty list and the absent value.  The walk reads the keys alone,
so a member whose value happens to equal some key cannot be mistaken for one."
  (loop for (candidate) on spec by #'cddr
        thereis (eq candidate key)))

(defun %schema-accepts-p (schema value)
  "Whether SCHEMA accepts VALUE, judging by SCHEMA-VALIDATE's issues.

SCHEMA-VALIDATE answers (VALUES OUTPUT ISSUES), so an absent ISSUES list is
acceptance.  A loose schema answers its default rather than issues, so it reads
as accepting here — the original's `safeParse' reports success for one too."
  (null (nth-value 1 (schemastery:schema-validate schema value))))

;;; ---------------------------------------------------------------------------
;;; Declaring a domain
;;; ---------------------------------------------------------------------------

(defun domain-define (spec)
  "Validate SPEC and answer it unchanged.

Misconfiguration fails loud where the spec is written, before any medium is
touched: a domain or table name outside the hub's unit-name shape, a version that
is not a non-negative integer, a `compatibleVersions' entry that is not a
non-negative integer below the version, a layout or policy outside its closed
vocabulary, or a global schema that accepts the null sentinel."
  (let ((name (getf spec :name))
        (version (getf spec :version)))
    (unless (unit-name-p name)
      (error 'domain-name-error :name name :value name))
    (unless (and (integerp version) (not (minusp version)))
      (error 'domain-version-error :name name :value version))
    (when (%spec-has-key-p spec :compatible-versions)
      (dolist (entry (getf spec :compatible-versions))
        (unless (and (integerp entry) (not (minusp entry)) (< entry version))
          (error 'domain-compatible-versions-error
                 :name name :value entry :version version))))
    (when (%spec-has-key-p spec :layout)
      (unless (member (getf spec :layout) '(:single :per-record))
        (error 'domain-layout-error :name name :value (getf spec :layout))))
    (when (%spec-has-key-p spec :invalid-records)
      (unless (eq (getf spec :invalid-records) :backup-and-skip)
        (error 'domain-invalid-records-error
               :name name :value (getf spec :invalid-records))))
    (loop for (table) on (getf spec :tables) by #'cddr
          unless (unit-name-p table)
            do (error 'domain-table-name-error :name name :value table))
    (let ((global (getf spec :global)))
      (when (and global
                 (%schema-accepts-p (getf global :schema) 'null))
        (error 'domain-nullable-global-error
               :name name :value (getf global :schema))))
    spec))

;;; ---------------------------------------------------------------------------
;;; Projecting the spec onto a unit descriptor
;;; ---------------------------------------------------------------------------

(defun domain-descriptor (spec)
  "SPEC projected onto the backend-facing unit descriptor.

Answers the plist KV-OPEN-UNIT takes, in the original's member order: name,
version, table names, the global flag, then `:layout' and `:compatible-versions'
only when the spec states them — the hub's accessors read an absent layout as
`:single' and an absent version set as none, so absence is stated as absence."
  (let ((name (getf spec :name))
        (version (getf spec :version))
        (tables (getf spec :tables))
        (global (getf spec :global)))
    (list* :name name
           :version version
           :tables (coerce (loop for (table) on tables by #'cddr collect table) 'vector)
           :has-global (not (null global))
           (append (when (%spec-has-key-p spec :layout)
                     (list :layout (getf spec :layout)))
                   (when (%spec-has-key-p spec :compatible-versions)
                     (list :compatible-versions
                           (coerce (getf spec :compatible-versions) 'vector)))))))
