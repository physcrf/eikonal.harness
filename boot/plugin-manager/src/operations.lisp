;;;; operations.lisp --- package arguments and the profile patch layer
;;;;
;;;; Port of the two parts of `packages/boot/plugin-manager/src/operations.ts` and
;;;; `patch.ts` that do not run a package manager: resolving a relative package
;;;; argument against the invocation directory, and persisting one plugin's
;;;; enablement into the profile's patch layer.
;;;;
;;;; Not ported, with the reason:
;;;;
;;;;   runProfilePnpm, runPluginCommand, viewProfilePackage, PackageOperationContext,
;;;;   PackageOperationOptions, PackageViewOptions, PackageViewResult
;;;;     Spawn a package manager, capture its output under a byte bound, stream it
;;;;     to a callback, cancel it, and reconcile bundles when it succeeded.  There
;;;;     is no package manager in this port to spawn, so there is nothing to bound,
;;;;     stream, cancel, or reconcile after.
;;;;
;;;;   bundleManifest, saveManifest, PackageResult
;;;;     A thin read and write of a profile manifest, which the boot glue already
;;;;     has: RESOLVE-BUNDLE-DIR, READ-PROFILE-MANIFEST and WRITE-PROFILE-MANIFEST
;;;;     cover both, and the package result type describes a run that cannot happen.
;;;;
;;;; WRITE-PLUGIN-ENABLED loses one property the original has.  Its upstream file
;;;; is titled "Comment-preserving profile plugin enablement edits", and it edits
;;;; a YAML document so that a person's comments, `!!js` expressions and unrelated
;;;; configuration survive.  A patch layer here is Lisp data read with `read`, so
;;;; rewriting the file cannot keep a `;` comment: the edit below is correct and
;;;; idempotent, but it rewrites the layer whole, and the comment block that
;;;; INIT-PROFILE writes into a new layer is among what goes.

(in-package #:eikonal.harness.boot.plugin-manager)

(defparameter +relative-package-argument+
  (cl-ppcre:create-scanner "^(?:(?:file|link):)?(\\.{1,2}(?:[/\\\\].*)?)$")
  "A package argument that is a relative path, with an optional `file:` or `link:` prefix.

The captured group is the path, which is what gets anchored; the prefix is kept
as the person wrote it.")

(defun anchor-path-spec (argument cwd)
  "Resolve a relative package ARGUMENT against CWD, leaving every other one alone.

Only a `.` or `..` path is anchored: the invocation directory is where a person
typed the spec, and the profile directory is where the package manager would
otherwise resolve it.  A `file:` or `link:` prefix is preserved, and a registry
spec, a URL or an absolute path is returned as it stands."
  (multiple-value-bind (match groups)
      (cl-ppcre:scan-to-strings +relative-package-argument+ argument)
    (if (null match)
        argument
        (let* ((path (aref groups 0))
               (prefix (subseq argument 0 (- (length argument) (length path)))))
          (concatenate 'string prefix
                       (eikonal.harness.util.home-paths:normalize-path
                        (eikonal.harness.util.home-paths:join-path cwd path)))))))

;;; ---------------------------------------------------------------------------
;;; The profile patch layer
;;; ---------------------------------------------------------------------------

(defun %patch-list-p (value)
  "Return T when VALUE is a patch layer: a list of patch rows.

The original checks only that the document is a sequence and lets the boot glue's
loader check the rows.  Reading the layer once gives both here, so the row shape
is checked in the same pass."
  (and (listp value)
       (every (lambda (row) (and (consp row) (keywordp (car row)))) value)))

(defun %disabled-present-p (row)
  "Return T when ROW declares `:DISABLED`, even with a NIL value."
  (loop for (key nil) on row by #'cddr thereis (eq key :disabled)))

(defun %last-enablement-target (patches id name)
  "The last row in PATCHES that ID and NAME may switch, or NIL.

A row qualifies when it names ID, is not an insertion, and either declares no
`:NAME` or declares the one asked for.  The last one wins because a later
override is the one that decides, and a row that asserts a different name is left
alone so an unambiguous switch is appended instead of one that would take over
another package's row."
  (let ((found nil))
    (dolist (row patches found)
      (when (and (consp row)
                 (not (getf row :insert))
                 (equal (getf row :id) id)
                 (let ((expected (getf row :name)))
                   (or (null expected) (equal expected name))))
        (setf found row)))))

(defun %write-patch-layer (filename patches)
  "Replace FILENAME with PATCHES, written the way a configuration file is.

The scope package is bound while printing, so an expression reads back as
`(:EXPR (ENV \"X\"))` rather than with a package prefix on every name, and the
replacement is atomic so a reader sees one complete layer."
  (let ((*package* (find-package '#:cordis-loader/config))
        (*print-pretty* t))
    (eikonal.harness.util.atomic-write:write-file-atomic
     filename
     (with-output-to-string (stream)
       (prin1 patches stream)
       (terpri stream))
     :mode #o600)))

(defun write-plugin-enabled (filename id name enabled)
  "Persist ID's enablement in the patch layer at FILENAME, answering whether it changed.

ID is a composition entry id and NAME the module name a name-qualified override
is matched against.  A layer that does not exist yet is created.  The row that
decides is the last one naming ID that is not an insertion and that either
declares no name or declares this one; when there is none, an unambiguous row is
appended after the existing ones, which is what keeps an insertion's rows intact.

Answers NIL when the layer already says what ENABLED asks for, so a caller can
report \"nothing to do\" rather than a change it did not make.  A layer that
cannot be read or is not a patch layer signals, and is left as it was."
  (let* ((text (if (uiop:file-exists-p filename)
                   (uiop:read-file-string filename)
                   "()"))
         ;; The layer is read once and validated by the boot glue's own reader,
         ;; which is what the original gets from calling the loader's reader after
         ;; parsing the document.  Its answer is discarded: it anchors an inserted
         ;; row's path-like name against the file, and the file must be written
         ;; back as the person wrote it.
         (patches (eikonal.harness.boot.app-boot:read-data-text text)))
    (eikonal.harness.boot.app-boot:parse-patch-list "plugin-manager" filename text "patches")
    (unless (%patch-list-p patches)
      (error 'patch-layer-shape-error :file filename))
    (let ((target (%last-enablement-target patches id name)))
      (cond
        ((and target (%disabled-present-p target) (eq (getf target :disabled) (not enabled)))
         ;; Already what was asked for, so the file is not touched at all.
         nil)
        (target
         (setf (getf target :disabled) (not enabled))
         (%write-patch-layer filename patches)
         t)
        (t
         (setf patches (append patches (list (list :id id :disabled (not enabled)))))
         (%write-patch-layer filename patches)
         t)))))
