;;;; patches.lisp --- the patch layers a boot applies over its configuration
;;;;
;;;; Port of `loadOptionalPatches`, `loadOverlayPatches`, `parsePatchList`,
;;;; `anchorInsertedPluginNames`, and `reconcileProfilePatches`.
;;;;
;;;; A patch layer is a file of loader patch rows: id-targeted config overrides
;;;; and insert lists.  Two things make these functions rather than plain reads.
;;;;
;;;; A present patch file that cannot apply is a misconfiguration
;;;;   It fails the boot rather than being skipped.  Only an absent file means
;;;;   "no layer", and only for the optional kind: a file the caller named --
;;;;   an overlay -- must exist.
;;;;
;;;; An inserted plugin name that is a path is anchored beside its own file
;;;;   The original converts it to a `file:` URL, because its loader resolves a
;;;;   module specifier.  This port resolves a plugin name against the plugin
;;;;   table, so what survives of the rule is the anchoring: the name becomes
;;;;   absolute against the patch file's directory, which is the property that
;;;;   made a layer's own files addressable no matter where the boot ran.
;;;;
;;;; The parse dialect is the include's, reached through READ-DATA-TEXT, so a
;;;; patch file and the configuration it patches are read by the same reader in
;;;; the same scope package.

(in-package #:eikonal.harness.boot.app-boot)

;;; ---------------------------------------------------------------------------
;;; Anchoring inserted names
;;; ---------------------------------------------------------------------------

(defun %path-name-p (name)
  "Return T when NAME is written as a filesystem path rather than as a plugin name."
  (or (eikonal.harness.util.home-paths:absolute-path-p name)
      (uiop:string-prefix-p "./" name)
      (uiop:string-prefix-p "../" name)))

(defun anchor-inserted-plugin-names (patches file)
  "Anchor every inserted plugin name that is a path beside FILE.

FILE is the patch file, so a layer keeps addressing its own sibling files
wherever the boot ran from.  Only inserted rows are visited, and a group row's
config is visited in turn, which is where an inserted group's own rows live.
PATHS is returned."
  (let ((base (%dirname (%resolve (%cwd) file))))
    (labels ((visit (row)
               (let ((name (getf row :name)))
                 (when (and (stringp name) (%path-name-p name))
                   (setf (getf row :name) (%resolve base name))))
               (when (getf row :group)
                 (let ((config (getf row :config)))
                   (when (listp config)
                     (dolist (nested config) (visit nested)))))))
      (dolist (patch patches)
        (let ((insert (getf patch :insert)))
          (when insert
            (dolist (row insert) (visit row))))))
    patches))

;;; ---------------------------------------------------------------------------
;;; Reading a patch list
;;; ---------------------------------------------------------------------------

(defun %patch-entry-p (value)
  "Return T when VALUE is a loader patch row.

The two shapes a patch file's top level can hold are a mapping and a list of
mappings, and in Lisp data they differ in what the first element is: a patch row
is a plist and starts with a key, while a list of rows starts with a row."
  (and (consp value) (keywordp (car value))))

(defun parse-patch-list (bin-name file text label)
  "Read TEXT as a patch list, BIN-NAME and LABEL naming it in a diagnostic.

LABEL is what to call this list in an error: `patches` or `overlay`.  A file that
is not a list of patch rows fails the boot, because a patch layer that cannot be
applied at all is a misconfiguration.  A single patch whose target row is absent
is not an error here: the include reports it per row, so one overlay shared across
surfaces does not have to match every tree."
  (let ((parsed (handler-case (read-data-text text)
                  (error (condition)
                    (error 'file-parse-error
                           :bin-name bin-name :label label :file file
                           :cause condition)))))
    (unless (listp parsed)
      (error 'patch-list-shape-error
             :bin-name bin-name :label label :file file))
    (loop for row in parsed
          for index from 1
          unless (%patch-entry-p row)
            do (error 'patch-row-shape-error
                      :bin-name bin-name :label label :index index :file file))
    (anchor-inserted-plugin-names parsed file)))

(defun load-optional-patches (bin-name file)
  "Read the optional patch list at FILE, or NIL when FILE does not exist.

An absent file means \"no layer\".  A file that exists and cannot be read is a
misconfiguration, so it signals rather than being skipped."
  (let ((text (handler-case (uiop:read-file-string file)
                (error (condition)
                  (if (file-absent-p file)
                      (return-from load-optional-patches nil)
                      (error 'file-read-error
                             :bin-name bin-name :label "patches"
                             :file file :cause condition))))))
    (parse-patch-list bin-name file text "patches")))

(defun load-overlay-patches (bin-name file)
  "Read the patch list at FILE, which the caller named and which must exist.

Same format as LOAD-OPTIONAL-PATCHES, but the absence of a file the caller named
is a misconfiguration rather than \"no overlay\", so every read failure signals."
  (let ((text (handler-case (uiop:read-file-string file)
                (error (condition)
                  (error 'file-read-error
                         :bin-name bin-name :label "overlay"
                         :file file :cause condition)))))
    (parse-patch-list bin-name file text "overlay")))

;;; ---------------------------------------------------------------------------
;;; Turning the include's diagnostics into a string
;;; ---------------------------------------------------------------------------

(defun %substitute-code (control arguments)
  "CONTROL with each `%C` replaced by the next of ARGUMENTS, printed readably.

The include logs through Cordis's printf-style logger, where `%C` is a code
fragment.  A caller with no logger -- the configuration dump, and composing a
profile's layers -- substitutes the argument inline instead, which is what the
original's `message.replace(/%C/g, ...)` does."
  (let ((index 0))
    (with-output-to-string (out)
      (loop with length = (length control)
            for position = 0 then (1+ position)
            while (< position length)
            do (if (and (char= (char control position) #\%)
                        (< (1+ position) length)
                        (char= (char control (1+ position)) #\C)
                        (< index (length arguments)))
                   (progn
                     (princ (prin1-to-string (nth index arguments)) out)
                     (incf index)
                     (incf position))
                   (write-char (char control position) out))))))

;;; ---------------------------------------------------------------------------
;;; Applying a generation and comparing it with the last
;;; ---------------------------------------------------------------------------

(defun %options-key (options)
  "A textual key for an option plist, for comparing two generations of a tree.

The original compares `JSON.stringify(entry.options)`.  The scope package is
bound, so a symbol in an expression prints the same way every time rather than
picking up a prefix from whatever package happened to be current."
  (let ((*package* (find-package '#:cordis-loader/config))
        (*print-pretty* nil))
    (prin1-to-string options)))

(defun %previous-failure (failure)
  "The comparable record of FAILURE, taken before a patch generation is applied.

The fiber and the options are captured as they stand now, because the comparison
after the generation is about whether this entry changed: a restarted fiber, a
rewritten option list, or a different diagnostic all mean the failure is new."
  (let ((entry (inactive-entry-entry failure)))
    (list :entry entry
          :fiber (cordis-loader:entry-fiber entry)
          :options (%options-key (cordis-loader:entry-options entry))
          :diagnostic (inactive-diagnostic failure))))

(defun reconcile-profile-patches (ctx patches bin-name &optional required-ids)
  "Apply one complete patch generation and report the inactive entries it left.

Returns the diagnostics of the entries that were already inactive before the
generation, so a reload reports what it did not change.  It signals instead when
the generation introduced a failure: an entry that failed again after restarting,
an entry that failed for a different reason, or a required id that is inactive.
A rejection already recorded on a fiber that had failed before is re-signalled
after that check, because it is the original failure rather than a new one.

REQUIRED-IDS are explicit enablement targets whose existing failures also reject
the reconciliation."
  (let ((entry (gethash ctx *bootstrap-includes*)))
    (unless entry
      (error 'profile-reload-include-error :bin-name bin-name))
    (let* ((loader (cordis:context-get ctx 'cordis-loader:loader))
           (previous (mapcar #'%previous-failure (inactive-entries ctx)))
           ;; Entries the generation removes leave the tree before their disposers
           ;; finish, so the fibers are collected before the update removes them.
           (fibers (loop for row in (cordis-loader:entry-tree-entries loader)
                         for fiber = (cordis-loader:entry-fiber row)
                         when fiber
                           collect (cons fiber
                                         (not (null (member (cordis:fiber-state fiber)
                                                            '(:failed :disposed)))))))
           (config (getf (cordis-loader:entry-options entry) :config))
           (kept (loop for (key value) on config by #'cddr
                       unless (eq key :patches) append (list key value))))
      (cordis-loader:entry-update
       entry (list :config (append kept (list :patches patches))))
      (let ((results (mapcar (lambda (pair)
                               (handler-case (progn (cordis:fiber-await (car pair)) nil)
                                 (error (condition) condition)))
                             fibers)))
        (cordis-loader:entry-tree-await (cordis:context-get ctx 'cordis-loader:loader))
        (let ((failures (inactive-entries ctx)))
          (let ((introduced
                  (remove-if-not
                   (lambda (failure)
                     (let* ((target (inactive-entry-entry failure))
                            (id (getf (cordis-loader:entry-options target) :id))
                            (fiber (cordis-loader:entry-fiber target))
                            (options (%options-key (cordis-loader:entry-options target)))
                            (diagnostic (inactive-diagnostic failure)))
                       (or (member id required-ids :test #'equal)
                           (not (some (lambda (record)
                                        (and (eq (getf record :entry) target)
                                             (eq (getf record :fiber) fiber)
                                             (equal (getf record :options) options)
                                             (equal (getf record :diagnostic) diagnostic)))
                                      previous)))))
                   failures)))
            (when introduced
              (error 'profile-reload-failure-error
                     :message (string-right-trim '(#\Newline #\Return #\Space #\Tab)
                                                 (activation-diagnostic bin-name introduced))))
            (loop for pair in fibers
                  for result in results
                  when (and result (not (cdr pair)))
                    do (error result))
            (mapcar #'inactive-diagnostic failures)))))))
