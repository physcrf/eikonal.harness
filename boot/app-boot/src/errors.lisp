;;;; errors.lisp --- the refusals the boot glue authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites across
;;;; packages/boot/app-boot/src.  The original throws an undifferentiated `Error'
;;;; at every one of them, so the only thing a caller can match is the wording.
;;;; Each refusal therefore gets a condition class here, the collection CORDIS
;;;; already performed for property access and CORE/SESSION, CORE/AGENT-LOOP,
;;;; CORE/SYSTEM-PROMPT, CORE/TOOLS, LLM/DEEPSEEK, and LLM/LLM for their own
;;;; modules, and the reports reproduce that wording exactly: the text is what a
;;;; surface renders and what every test in this module matches with `search'.
;;;;
;;;; This file does not touch the two classes that predate it — BOOT-ERROR and
;;;; STARTUP-ERROR.  BOOT-ERROR is the stage-labelled wrapper the top-level BOOT
;;;; builds around whatever failed underneath, carrying a rendered message and the
;;;; cause it wrapped, and STARTUP-ERROR is its subtype for a required entry that
;;;; did not activate.  A reader that walks a failure chain reads those two by
;;;; type — %CAUSE-OF tests `(typep condition 'boot-error)' and takes its cause —
;;;; so what is here is a different kind of refusal: a misconfiguration the boot
;;;; glue rejects before there is a stage to label.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  APP-BOOT-ERROR-CODE is the
;;;;     programmatic tag, on the pattern SESSION-ERROR-CODE and
;;;;     LLM-VOCABULARY-ERROR-CODE already set; no caller parses a report.  The
;;;;     base inherits the bare `error' rather than BOOT-ERROR, for two reasons:
;;;;     a misconfiguration is refused before a stage exists to label it, and
;;;;     BOOT-ERROR's `message' slot is a required constructor argument no site
;;;;     here supplies, and the wrapper's whole point is that its text is already
;;;;     rendered, while these classes render their own from structured slots.
;;;;     The base is named for the module because the shorter BOOT-ERROR name is
;;;;     taken.
;;;;   A report is derived from the condition's own slots
;;;;     Every refusal names a value the caller needs — the offending profile
;;;;     name, the path a file could not be read from, the cause underneath —
;;;;     so that value is a slot and the report is computed from it, which is
;;;;     SESSION-PERSISTENCE's reading: one place a message can be wrong instead
;;;;     of two.
;;;;   Two classes where only the file's own label differs
;;;;     READ-DATA-FILE and PARSE-PATCH-LIST refuse with one sentence each —
;;;;     `~a: failed to read <label> <file>: <cause>' and its `parse' twin — and
;;;;     the label is the only thing that changes between a configuration file, a
;;;;     profile manifest, a patch list, and an overlay.  So the label is a slot,
;;;;     which is LLM-DEEPSEEK's reading of its option names and CORE/TOOLS' of
;;;;     its tables.  Where the sentence itself differs the classes stay apart:
;;;;     a manifest that "cannot be read as data" and a patch list that "must be
;;;;     a top-level list of loader patch entries" are each their own sentence in
;;;;     the text a caller reads.

(in-package #:eikonal.harness.boot.app-boot)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition app-boot-error (error)
  ((code :initarg :code :reader app-boot-error-code))
  (:documentation
   "Base for every refusal this boot glue authors itself, other than the
stage-labelled failures BOOT-ERROR and STARTUP-ERROR already carry.

CODE is the stable machine-readable tag — `:file-read', `:profile-missing' —
and is what a caller routes on.  Every subclass reports the wording the original
threw, so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (app-boot-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Reading configuration data
;;; ---------------------------------------------------------------------------

(define-condition file-read-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader file-read-error-bin-name)
   (label :initarg :label :reader file-read-error-label)
   (file :initarg :file :reader file-read-error-file)
   (cause :initarg :cause :reader file-read-error-cause))
  (:default-initargs :code :file-read)
  (:documentation
   "A file the boot glue reads as configuration data could not be read at all.

One class for the five sites because the sentence is one sentence with the
file's own label in it — the root configuration, a profile manifest, a patch
list, an overlay, and the generic reader READ-DATA-FILE all refuse the same way
— and LABEL is which one.  CAUSE is whatever UIO:READ-FILE-STRING signalled,
printed as it stands the way the original printed its caught exception.")
  (:report (lambda (condition stream)
             (format stream "~a: failed to read ~a ~a: ~a"
                     (file-read-error-bin-name condition)
                     (file-read-error-label condition)
                     (file-read-error-file condition)
                     (file-read-error-cause condition)))))

(define-condition file-parse-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader file-parse-error-bin-name)
   (label :initarg :label :reader file-parse-error-label)
   (file :initarg :file :reader file-parse-error-file)
   (cause :initarg :cause :reader file-parse-error-cause))
  (:default-initargs :code :file-parse)
  (:documentation
   "A file read as configuration data holds no form the reader can parse.

The `parse' twin of FILE-READ-ERROR: same five sites' labels, but the text was
read and only its reading failed.  A configuration that cannot be parsed is a
misconfiguration, never a layer to skip.")
  (:report (lambda (condition stream)
             (format stream "~a: failed to parse ~a ~a: ~a"
                     (file-parse-error-bin-name condition)
                     (file-parse-error-label condition)
                     (file-parse-error-file condition)
                     (file-parse-error-cause condition)))))

(define-condition config-shape-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader config-shape-error-bin-name)
   (file :initarg :file :reader config-shape-error-file))
  (:default-initargs :code :config-shape)
  (:documentation
   "The configuration read back for a dump is not a top-level list of entries.

BIN-NAME prefixes the diagnostic and FILE is the configuration path, whose text
parsed to something other than the list of loader entries the dump composes over.")
  (:report (lambda (condition stream)
             (format stream "~a: config ~a must be a top-level list of entries"
                     (config-shape-error-bin-name condition)
                     (config-shape-error-file condition)))))

;;; ---------------------------------------------------------------------------
;;; Profile manifests
;;; ---------------------------------------------------------------------------

(define-condition profile-manifest-data-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader profile-manifest-data-error-bin-name)
   (file :initarg :file :reader profile-manifest-data-error-file)
   (cause :initarg :cause :reader profile-manifest-data-error-cause))
  (:default-initargs :code :profile-manifest-data)
  (:documentation
   "A profile manifest could be read but not as data.

Distinct from FILE-PARSE-ERROR so a reader can tell a manifest apart from a
configuration.  The sentence is this port's own: the original lets its
`JSON.parse' failure through unchanged, and naming the file here is more useful
than that, so the file header records the difference.")
  (:report (lambda (condition stream)
             (format stream "~a: profile manifest ~a cannot be read as data: ~a"
                     (profile-manifest-data-error-bin-name condition)
                     (profile-manifest-data-error-file condition)
                     (profile-manifest-data-error-cause condition)))))

(define-condition profile-manifest-shape-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader profile-manifest-shape-error-bin-name)
   (file :initarg :file :reader profile-manifest-shape-error-file))
  (:default-initargs :code :profile-manifest-shape)
  (:documentation
   "A profile manifest parsed to something that is not a property list.")
  (:report (lambda (condition stream)
             (format stream "~a: profile manifest ~a must hold a plist"
                     (profile-manifest-shape-error-bin-name condition)
                     (profile-manifest-shape-error-file condition)))))

;;; ---------------------------------------------------------------------------
;;; Patch layers
;;; ---------------------------------------------------------------------------

(define-condition patch-list-shape-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader patch-list-shape-error-bin-name)
   (label :initarg :label :reader patch-list-shape-error-label)
   (file :initarg :file :reader patch-list-shape-error-file))
  (:default-initargs :code :patch-list-shape)
  (:documentation
   "A patch file parsed to something that is not a list of loader patch entries.

LABEL is what to call this list — `patches' or `overlay' — and FILE is the patch
file, so one sentence serves both layers.")
  (:report (lambda (condition stream)
             (format stream "~a: ~a ~a must be a top-level list of loader patch entries"
                     (patch-list-shape-error-bin-name condition)
                     (patch-list-shape-error-label condition)
                     (patch-list-shape-error-file condition)))))

(define-condition patch-row-shape-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader patch-row-shape-error-bin-name)
   (label :initarg :label :reader patch-row-shape-error-label)
   (index :initarg :index :reader patch-row-shape-error-index)
   (file :initarg :file :reader patch-row-shape-error-file))
  (:default-initargs :code :patch-row-shape)
  (:documentation
   "One entry of a patch list is not a loader patch row.

INDEX is the entry's one-based position and FILE the patch file, so the
diagnostic points at the row that is wrong rather than only at the file.")
  (:report (lambda (condition stream)
             (format stream "~a: ~a entry ~d in ~a must be a plist (a loader patch entry)"
                     (patch-row-shape-error-bin-name condition)
                     (patch-row-shape-error-label condition)
                     (patch-row-shape-error-index condition)
                     (patch-row-shape-error-file condition)))))

;;; ---------------------------------------------------------------------------
;;; The environment layers
;;; ---------------------------------------------------------------------------

(define-condition bootstrap-env-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader bootstrap-env-error-bin-name)
   (path :initarg :path :reader bootstrap-env-error-path)
   (name :initarg :name :reader bootstrap-env-error-name)
   (tail :initarg :tail :reader bootstrap-env-error-tail))
  (:default-initargs :code :bootstrap-env)
  (:documentation
   "A `.env' layer in a place that cannot set it declares a bootstrap-only name.

The names that decide how the process starts may only be set by the launching
environment, so a repository `.env' that sets one is refused.  TAIL is the
sentence that tells the caller what to do instead — export the name, or put it in
the harness home's own `.env' — already rendered at the construction site,
because which advice applies depends on whether the name is one of the two proxy
names and the resolved harness home, and a report is compiled here before either
site exists.")
  (:report (lambda (condition stream)
             (format stream
                     "~a: ~a sets ~s, which only the launching environment may set ~
                      (it decides how this process starts, where its code and ~
                      instructions load from, or how it reaches the network); ~a"
                     (bootstrap-env-error-bin-name condition)
                     (bootstrap-env-error-path condition)
                     (bootstrap-env-error-name condition)
                     (bootstrap-env-error-tail condition)))))

;;; ---------------------------------------------------------------------------
;;; Profiles
;;; ---------------------------------------------------------------------------

(define-condition invalid-profile-name-error (app-boot-error)
  ((name :initarg :name :reader invalid-profile-name-error-name))
  (:default-initargs :code :invalid-profile-name)
  (:documentation
   "A profile name is one the profile directory layout cannot hold.

NAME is the refused name, printed readably.  The original refuses `.', `..',
`node_modules', and anything with a separator; the set is kept so the two
implementations agree on which strings are profile names.")
  (:report (lambda (condition stream)
             (format stream "dsh: invalid profile name ~s"
                     (invalid-profile-name-error-name condition)))))

(define-condition profile-bundle-resolution-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader profile-bundle-resolution-error-bin-name)
   (package-name :initarg :package-name
                 :reader profile-bundle-resolution-error-package-name)
   (profile-dir :initarg :profile-dir
                :reader profile-bundle-resolution-error-profile-dir))
  (:default-initargs :code :profile-bundle-resolution)
  (:documentation
   "A bundle a profile declares has no directory under either anchor.

PACKAGE-NAME is the bundle's package name and PROFILE-DIR the profile's own
directory, which is the second anchor after the running installation.")
  (:report (lambda (condition stream)
             (format stream "~a: cannot resolve profile bundle ~s from the dsh installation or ~a"
                     (profile-bundle-resolution-error-bin-name condition)
                     (profile-bundle-resolution-error-package-name condition)
                     (profile-bundle-resolution-error-profile-dir condition)))))

(define-condition profile-bundle-patch-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader profile-bundle-patch-error-bin-name)
   (package-name :initarg :package-name :reader profile-bundle-patch-error-package-name))
  (:default-initargs :code :profile-bundle-patch)
  (:documentation
   "A resolved bundle declares no patch file in its manifest.

PACKAGE-NAME is the bundle's package name.  A bundle the profile lists must name
its own patch layer, so a manifest without one is a misconfiguration.")
  (:report (lambda (condition stream)
             (format stream "~a: profile bundle ~s declares no eikonal.harness.bundle in its manifest"
                     (profile-bundle-patch-error-bin-name condition)
                     (profile-bundle-patch-error-package-name condition)))))

(define-condition profile-missing-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader profile-missing-error-bin-name)
   (name :initarg :name :reader profile-missing-error-name))
  (:default-initargs :code :profile-missing)
  (:documentation
   "A profile was asked for that has no directory and no shipped template.

NAME is the profile's name.  A name with neither is a misconfiguration rather
than an empty profile, so it is refused rather than initialized.")
  (:report (lambda (condition stream)
             (format stream "~a: profile ~s does not exist"
                     (profile-missing-error-bin-name condition)
                     (profile-missing-error-name condition)))))

;;; ---------------------------------------------------------------------------
;;; A profile reload
;;; ---------------------------------------------------------------------------

(define-condition profile-reload-include-error (app-boot-error)
  ((bin-name :initarg :bin-name :reader profile-reload-include-error-bin-name))
  (:default-initargs :code :profile-reload-include)
  (:documentation
   "A profile reload ran against a context that mounted no root Include.

BIN-NAME prefixes the diagnostic.  The root Include is what a reload re-applies
patches to, so without it there is nothing to reconcile.")
  (:report (lambda (condition stream)
             (format stream "~a: profile reload requires the root Include entry"
                     (profile-reload-include-error-bin-name condition)))))

(define-condition profile-reload-failure-error (app-boot-error)
  ((message :initarg :message :reader profile-reload-failure-error-message))
  (:default-initargs :code :profile-reload-failure)
  (:documentation
   "A patch generation introduced a failure the reload did not start from.

MESSAGE is the activation diagnostic already rendered and trimmed, because the
line the original re-signals is that whole rendered report rather than a sentence
this file could compose.")
  (:report (lambda (condition stream)
             (write-string (profile-reload-failure-error-message condition) stream))))
