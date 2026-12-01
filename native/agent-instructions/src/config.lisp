;;;; config.lisp --- configuration normalization for discovery and rendering
;;;;
;;;; Port of @deepseek-ai/dsh-agent-instructions (src/config.ts).
;;;;
;;;; Differences from the original:
;;;;
;;;;   A config is a plist keyed by the schema's own keywords
;;;;     `resolveConfig(config)' reads properties; here the resolved schema is a
;;;;     plist and GETF reads it.  An array is a general vector, so the candidate
;;;;     lists are vectors here.
;;;;   `?? [...default]` is a presence-or-nil fallback
;;;;     `config.projectRootMarkers ?? [...]' falls back only on `undefined', and
;;;;     NIL is also this model's empty list.  The schema declares the same default
;;;;     the original declares, so a real load fills every key; the fallback serves
;;;;     the programmatic path, and an explicitly stated empty array survives
;;;;     because a zero-length vector is not NIL.
;;;;   `relative(cwd, projectRoot)' is a segment walk
;;;;     `node:path.relative' has no port helper; the identity only compares two
;;;;     spellings of the same relation, so a segment-wise relative is computed.
;;;;   The identity's key names are lowercased
;;;;     `JSON.stringify' writes the original's camelCase keys; the port's writer
;;;;     spells a keyword key as its lowercase name.  The identity is only ever
;;;;     compared with another computed by the same function, so the spelling is
;;;;     internal.

(in-package #:eikonal.harness.native.agent-instructions)

;;; ---------------------------------------------------------------------------
;;; The defaults and the vocabulary
;;; ---------------------------------------------------------------------------

(defparameter +default-project-root-markers+ (vector ".git")
  "Directory entries that identify a project root while walking upward.")

(defparameter +default-instruction-file-candidates+ (vector "AGENTS.md" "CLAUDE.md")
  "The default same-directory project candidates, in load order.")

(defparameter +default-local-instruction-file-candidates+
  (vector "AGENTS.local.md" "CLAUDE.local.md")
  "The default same-directory local-overlay candidates, loaded after the base files.")

(alexandria:define-constant +default-max-source-bytes+ 1048576
  :test #'equalp
  :documentation "The default UTF-8 byte cap for one instruction file.")

(alexandria:define-constant +reserved-path-segments+ '("" "." "..")
  :test #'equalp
  :documentation "Directory spellings a same-directory candidate may not be.")

;;; ---------------------------------------------------------------------------
;;; The schema
;;; ---------------------------------------------------------------------------

(defparameter +config-schema+
  (schemastery:schema-object
   (list :dsh-home (schemastery:schema-string)
         :project-root-markers
         (schemastery:schema-default
          (schemastery:schema-array (schemastery:schema-string))
          (vector ".git"))
         :max-bytes (schemastery:schema-required (schemastery:schema-number))
         :max-source-bytes
         (schemastery:schema-default
          (schemastery:schema-step (schemastery:schema-min (schemastery:schema-number) 1) 1)
          +default-max-source-bytes+)
         :instruction-file-candidates
         (schemastery:schema-default
          (schemastery:schema-array (schemastery:schema-string))
          (vector "AGENTS.md" "CLAUDE.md"))
         :local-instruction-file-candidates
         (schemastery:schema-default
          (schemastery:schema-array (schemastery:schema-string))
          (vector "AGENTS.local.md" "CLAUDE.local.md"))))
  "The plugin's configuration shape, for the plugin's CONFIG slot.

`:MAX-BYTES' is required; `:MAX-SOURCE-BYTES' declares the 1 MiB default, is an
integer step of one and at least one; the three lists declare the same defaults
the original declares, and a stated empty array stays empty.")

(defun validate-config (config)
  "Validate CONFIG against the plugin's schema, for the plugin's CONFIG slot."
  (schemastery:schema-validate +config-schema+ config))

;;; ---------------------------------------------------------------------------
;;; Paths
;;; ---------------------------------------------------------------------------

(defun %relative-path (base target)
  "TARGET expressed relative to BASE, both normalized, the original's `relative'."
  (let ((base (normalize-path base))
        (target (normalize-path target)))
    (if (string= base target)
        ""
        (let ((base-segments (uiop:split-string base :separator "/"))
              (target-segments (uiop:split-string target :separator "/"))
              (common 0))
          (loop while (and (< common (length base-segments))
                           (< common (length target-segments))
                           (string= (nth common base-segments) (nth common target-segments)))
                do (incf common))
          (format nil "~{~a~^/~}"
                  (append (make-list (- (length base-segments) common) :initial-element "..")
                          (nthcdr common target-segments)))))))

(defun %same-directory-candidate-p (candidate)
  "Return T when CANDIDATE is a usable same-directory file name."
  (and (stringp candidate)
       (not (member candidate +reserved-path-segments+ :test #'string=))
       (not (find-if (lambda (character) (or (char= character #\/) (char= character #\\)))
                     candidate))))

(defun %resolve-candidates (candidates fallback)
  "CANDIDATES with its reserved or nested spellings removed, or FALLBACK when omitted."
  (let ((source (if candidates (coerce candidates 'list) (coerce fallback 'list))))
    (coerce (remove-if-not #'%same-directory-candidate-p source) 'vector)))

;;; ---------------------------------------------------------------------------
;;; Resolution
;;; ---------------------------------------------------------------------------

(defun resolve-discovery-config (config)
  "Resolve the subset of configuration used before instruction content is rendered."
  (list :dsh-home (resolve-dsh-home (getf config :dsh-home))
        :project-root-markers (or (getf config :project-root-markers)
                                  +default-project-root-markers+)
        :instruction-file-candidates
        (%resolve-candidates (getf config :instruction-file-candidates)
                             +default-instruction-file-candidates+)
        :local-instruction-file-candidates
        (%resolve-candidates (getf config :local-instruction-file-candidates)
                             +default-local-instruction-file-candidates+)))

(defun resolve-config (config)
  "Resolve defaults, the harness home, and valid same-directory candidates."
  (list* :max-bytes (getf config :max-bytes)
         :max-source-bytes (or (getf config :max-source-bytes)
                               +default-max-source-bytes+)
         (resolve-discovery-config config)))

(defun resolve-service-config (config)
  "Validate CONFIG through the row's schema and answer its resolved plist.

This is the native service's entry point, the counterpart of the plugin's `CONFIG'
channel: the schema fills the declared defaults, and an issue set (a missing
required `MAX-BYTES' above all) refuses before ACTIVATE registers anything."
  (multiple-value-bind (value issues) (validate-config (or config '()))
    (when issues
      (error 'cordis:validation-error :issues issues))
    (resolve-config value)))

(defun workspace-baseline-identity (config cwd project-root)
  "Identify the discovery, precedence, and budget semantics of one baseline.

Answers a stable serialized identity for compatibility checks on resume."
  (eikonal.harness.util.json:json-stringify
   (list :project-root (%relative-path cwd project-root)
         :project-root-markers (getf config :project-root-markers)
         :max-bytes (getf config :max-bytes)
         :max-source-bytes (getf config :max-source-bytes)
         :instruction-file-candidates (getf config :instruction-file-candidates)
         :local-instruction-file-candidates
         (getf config :local-instruction-file-candidates))))
