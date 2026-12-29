;;;; index.lisp --- the local filesystem skill provider
;;;;
;;;; Port of `packages/skill/skill-filesystem/src/index.ts': one implementation of
;;;; the `ctx.skills' provider registry that discovers directory-bundle and flat
;;;; Markdown skills from project, custom, and user roots, parses their YAML
;;;; frontmatter, and loads bodies through the filesystem instance the
;;;; composition supplies when one is present.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There is no file watcher
;;;;     The original's `SkillWatchManager' owns Chokidar handles, missing-root
;;;;     probes, per-project bounds, and coalesced invalidation — roughly a third
;;;;     of the file.  This port has no file watcher (EIKONAL.HARNESS.UTIL.HOME-PATHS drops
;;;;     `canonicalizeWatchPath' for the same reason, and EIKONAL.HARNESS.SETTINGS.SETTINGS-
;;;;     FILE carries none either), so the manager, the `watch' family of
;;;;     configuration fields, and the `.spec' cases that drive them are not
;;;;     ported.  What remains is the half the catalog depends on: discovery, and
;;;;     the synchronous `fs/observed' invalidation path, which is exactly the
;;;;     path the original's own test exercises with `watch: false'.
;;;;   Roots are retained for that invalidation path
;;;;     `observeHostMutation' decides whether a host write could have changed a
;;;;     watched skill by testing the path against the roots a lookup retained.
;;;;     The original retains those roots inside the watch manager; here the
;;;;     provider keeps the most recent lookup's roots in a table, so the
;;;;     `fs/observed' path answers the same question.  The per-project bound
;;;;     (`watchMaxProjects') only mattered for how many native watchers stayed
;;;;     open, so it is gone with the watchers.
;;;;   The host fallback reads through the mechanics EIKONAL.HARNESS.NATIVE.FS-LOCAL owns
;;;;     With no filesystem service the original calls `node:fs' directly.  This
;;;;     port enumerates with `directory-entry-names' and reads with
;;;;     `read-whole-text', so a NUL-containing sample is a typed `FS_NOT_TEXT'
;;;;     refusal on this path too; the original's `readFile(…, "utf8")' would
;;;;     have replaced the invalid bytes instead.  Only the no-service fallback
;;;;     is affected, and the fixture that proves a native read failure still
;;;;     reaches it through a directory, not a binary sample.
;;;;   Frontmatter parsing is the port's own subset
;;;;     See src/yaml.lisp.  A document outside the subset raises the same kind
;;;;     of one-file warning the original's `yaml' parse failure raises.
;;;;   The provider answers synchronously, and disposal is a flag
;;;;     The generic functions are synchronous, so `list' and `get' run to
;;;;     completion inside the call; the abort signal is observed on the way in
;;;;     and on the way out, as EIKONAL.HARNESS.SKILL.SKILL documents.  `dispose' answers
;;;;     NIL rather than a promise and only latches a flag, because there is no
;;;;     watcher to close and no late callback to contain.
;;;;   The plugin tail is a native service
;;;;     `defplugin-class' with an `:inject' list and a `CONFIG' validator becomes
;;;;     SKILL-FILESYSTEM-SERVICE: the skill registry, the optional filesystem,
;;;;     the listener capability, and the warning sink are constructor arguments,
;;;;     and the registration context is the instance's own slot.  The provider
;;;;     reads the filesystem and the warning sink from its own slots, so no body
;;;;     or listener resolves a service through a context lookup.  ACTIVATE
;;;;     resolves the configuration and keeps every registration's disposer;
;;;;     DEACTIVATE withdraws them in reverse.

(in-package #:eikonal.harness.native.skill-filesystem)

;;; ---------------------------------------------------------------------------
;;; Vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +plugin-name+ "skill-filesystem"
  :test #'equalp
  :documentation "The plugin's name, as the original's `name' export spells it.")

(alexandria:define-constant +injects+ (list +skills-service-name+)
  :test #'equalp
  :documentation "The services this plugin declares it needs, in the original's order.")

(alexandria:define-constant +default-provider-name+ "filesystem"
  :test #'equalp
  :documentation "The provider name a configuration that states none gets.")

(alexandria:define-constant +default-agents-home-dir+ ".agents"
  :test #'equalp
  :documentation "The shared agent-config directory under the operating-system home.")

(alexandria:define-constant +agents-home-env+ "DSH_AGENTS_HOME"
  :test #'equalp
  :documentation "The environment variable that overrides the shared agent-config root.")

(alexandria:define-constant +bundled-skill-dir-env+ "DSH_BUNDLED_SKILL_DIR"
  :test #'equalp
  :documentation "The environment variable that supplies the default bundled skill root.")

(alexandria:define-constant +project-dsh-rank+ 100
  :test #'equalp
  :documentation "Rank of `<projectRoot>/.dsh/skills'.")

(alexandria:define-constant +project-agents-rank+ 200
  :test #'equalp
  :documentation "Rank of `<projectRoot>/.agents/skills'.")

(alexandria:define-constant +custom-rank+ 300
  :test #'equalp
  :documentation "Rank of every `customSkillDirs' root.")

(alexandria:define-constant +user-dsh-rank+ 400
  :test #'equalp
  :documentation "Rank of `<dshHome>/skills'.")

(alexandria:define-constant +user-agents-rank+ 500
  :test #'equalp
  :documentation "Rank of `<agentsHome>/skills'.")

;;; ---------------------------------------------------------------------------
;;; Configuration
;;; ---------------------------------------------------------------------------

(defun %non-empty-string-p (value)
  "Whether VALUE is a string with at least one character."
  (and (stringp value) (plusp (length value))))

(deftype non-empty-string ()
  '(satisfies %non-empty-string-p))

(defun %string-roots-p (value)
  "Whether VALUE is a list or vector of strings."
  (and (or (listp value) (vectorp value))
       (every #'stringp value)))

(deftype skill-filesystem-directories ()
  '(satisfies %string-roots-p))

(defconfig skill-filesystem-config
  ((provider-name
    :type non-empty-string :default "filesystem"
    :documentation "The provider name a configuration that states none gets.")
   (include-default-roots
    :type :boolean :default t
    :documentation "Whether the user and project default roots are scanned.")
   (dsh-home
    :type :string
    :documentation "The harness home the default roots resolve under, or NIL.")
   (agents-home
    :type :string
    :documentation "The agents home the default roots resolve under, or NIL.")
   (custom-skill-dirs
    :type skill-filesystem-directories :default #()
    :documentation "The extra skill directories, in addition to the default roots.")
   (bundled-skill-dir
    :type :string
    :documentation "The bundled skill directory, or NIL for the environment fallback.")))

(defun resolve-skill-filesystem-config (config)
  "Answer the deployment plist the provider reads from validated CONFIG.

A missing member already takes the defconfig's default, which is what the
original's plugin `CONFIG' channel did before `apply'.  Activation resolves this
first, so a deployment the defconfig refuses registers no provider at all.  The
unstated optional homes and bundled directory are omitted so the provider's
presence check keeps the environment fallbacks."
  (let ((dsh-home (skill-filesystem-config-dsh-home config))
        (agents-home (skill-filesystem-config-agents-home config))
        (bundled (skill-filesystem-config-bundled-skill-dir config)))
    (append
     (list :provider-name (skill-filesystem-config-provider-name config)
           :include-default-roots
           (skill-filesystem-config-include-default-roots config)
           :custom-skill-dirs
           (skill-filesystem-config-custom-skill-dirs config))
     (when dsh-home (list :dsh-home dsh-home))
     (when agents-home (list :agents-home agents-home))
     (when bundled (list :bundled-skill-dir bundled)))))

(defun %config-present-p (config key)
  "Whether CONFIG states KEY at all.

A plist cannot tell a stated NIL from an absent member, and the two differ for
the two members whose absence has a default, so presence is asked directly."
  (and (member key config :test #'eq) t))

;;; ---------------------------------------------------------------------------
;;; Path helpers
;;; ---------------------------------------------------------------------------

(defun %ends-with-p (text suffix)
  "Whether TEXT ends with SUFFIX."
  (let ((start (- (length text) (length suffix))))
    (and (>= start 0) (string= text suffix :start1 start))))

(defun %starts-with-p (text prefix)
  "Whether TEXT begins with PREFIX."
  (and (>= (length text) (length prefix))
       (string= text prefix :end1 (length prefix))))

(defun %dirname (path)
  "PATH's parent directory, as `node:path.dirname' answers it."
  (eikonal.harness.util.workspace-path:dirname path))

(defun %relative-path (base target)
  "TARGET expressed relative to BASE, both already absolute and normalized.

`node:path.relative' has no port helper; the only caller is a containment test
between two spellings of the same relation, so a segment walk is enough."
  (let ((base-segments (uiop:split-string (string-right-trim "/" base) :separator "/"))
        (target-segments (uiop:split-string (string-right-trim "/" target) :separator "/")))
    (if (equal base-segments target-segments)
        ""
        (let ((common 0))
          (loop while (and (< common (length base-segments))
                           (< common (length target-segments))
                           (string= (nth common base-segments)
                                    (nth common target-segments)))
                do (incf common))
          (format nil "~{~a~^/~}"
                  (append (make-list (- (length base-segments) common)
                                     :initial-element "..")
                          (nthcdr common target-segments)))))))

;;; ---------------------------------------------------------------------------
;;; The project root
;;; ---------------------------------------------------------------------------

(defun %path-exists (path filesystem)
  "Whether PATH names something a read could reach, through FILESYSTEM or the host."
  (if filesystem
      (handler-case
          (let ((target (file-system-resolve filesystem path)))
            (and (file-system-stat filesystem target) t))
        (error () nil))
      (and (handler-case (probe path) (error () nil)) t)))

(defun %find-project-root (cwd filesystem)
  "The nearest ancestor of CWD holding a `.git', or CWD itself."
  (loop with current = cwd
        do (when (%path-exists (join-path current ".git") filesystem)
             (return current))
           (let ((parent (%dirname current)))
             (when (string= parent current) (return cwd))
             (setf current parent))))

;;; ---------------------------------------------------------------------------
;;; Frontmatter
;;; ---------------------------------------------------------------------------

(defun %frontmatter-field (object key)
  "KEY's value in the string-keyed plist OBJECT, or NIL when absent."
  (loop for (name value) on object by #'cddr
        when (equal name key) return value))

(defun %frontmatter-has-field-p (object key)
  "Whether the string-keyed plist OBJECT states KEY."
  (loop for (name) on object by #'cddr
        thereis (equal name key)))

(defun %frontmatter-string-field (object key)
  "KEY's value in OBJECT when it is a non-empty string."
  (let ((value (%frontmatter-field object key)))
    (when (and (stringp value) (plusp (length value))) value)))

(defun %frontmatter-boolean (data key)
  "Resolve KEY's boolean per the documented spellings.

Answers (VALUES BOOLEAN PRESENT-P): PRESENT-P tells a stated `false' from an
absent key, which the invocation default needs and a plist cannot express."
  (unless (%frontmatter-has-field-p data key)
    (return-from %frontmatter-boolean (values nil nil)))
  (let ((value (%frontmatter-field data key)))
    (values
     (cond ((eq value t) t)
           ((null value) nil)
           ((eql value 1) t)
           ((eql value 0) nil)
           ((and (stringp value) (string= value "1")) t)
           ((and (stringp value) (string= value "0")) nil)
           ((stringp value)
            (let ((folded (string-downcase value)))
              (cond ((member folded '("true" "yes" "on") :test #'string=) t)
                    ((member folded '("false" "no" "off") :test #'string=) nil)
                    (t (%yaml-fail "frontmatter field \"~a\" must be a boolean" key)))))
           (t (%yaml-fail "frontmatter field \"~a\" must be a boolean" key)))
     t)))

(defun %reject-legacy-invocation-key (data legacy canonical)
  "Refuse DATA when it still spells the invocation key LEGACY rather than CANONICAL."
  (when (%frontmatter-has-field-p data legacy)
    (%yaml-fail "frontmatter field \"~a\" is unsupported; use \"~a\"" legacy canonical)))

(defun %parse-invocation-policy (data)
  "DATA's invocation policy, with both surfaces permitted by default."
  (%reject-legacy-invocation-key data "disableModelInvocation" "disable-model-invocation")
  (%reject-legacy-invocation-key data "modelInvocable" "disable-model-invocation")
  (%reject-legacy-invocation-key data "userInvocable" "user-invocable")
  (multiple-value-bind (disable disable-present)
      (%frontmatter-boolean data "disable-model-invocation")
    (multiple-value-bind (user user-present)
        (%frontmatter-boolean data "user-invocable")
      (make-skill-invocation-policy
       :model-invocable (if (and disable-present (eq disable t)) nil t)
       :user-invocable (if (and user-present (null user)) nil t)))))

(defun %optional-metadata (data)
  "DATA's `metadata' member as (:METADATA PLIST), or NIL when it is not a mapping."
  (let ((value (%frontmatter-field data "metadata")))
    (when (consp value) (list :metadata value))))

(defun %find-closing-frontmatter (raw start)
  "Find the `---' line that closes the frontmatter RAW opens at START.

Answers (VALUES DELIMITER-LINE-START BODY-START), or NIL when no such line
exists.  The scan is deliberately a line scan rather than a YAML-aware one: a
block scalar's content that happens to be exactly `---' closes the document,
which is what the original's own delimiter scan does."
  (let ((line-start start))
    (loop while (<= line-start (length raw))
          do (let* ((next-newline (position #\Newline raw :start line-start))
                    (line-end (or next-newline (length raw)))
                    (line (string-right-trim '(#\Return)
                                             (subseq raw line-start line-end))))
               (when (string= line "---")
                 (return-from %find-closing-frontmatter
                   (values line-start
                           (if next-newline (1+ next-newline) (length raw)))))
               (when (null next-newline)
                 (return-from %find-closing-frontmatter nil))
               (setf line-start (1+ next-newline))))))

(defun parse-frontmatter (raw)
  "Split RAW into its YAML frontmatter and body.

Answers (:DATA PLIST :BODY TEXT) when RAW opens with `---' and carries a closing
delimiter around a mapping, or NIL otherwise.  The body keeps everything after
the delimiter's newline; the caller trims it."
  (let ((first-end (position #\Newline raw)))
    (when (null first-end) (return-from parse-frontmatter nil))
    (let ((first (string-right-trim '(#\Return) (subseq raw 0 first-end))))
      (unless (string= first "---") (return-from parse-frontmatter nil))
      (multiple-value-bind (yaml-start body-start)
          (%find-closing-frontmatter raw (1+ first-end))
        (when (null yaml-start) (return-from parse-frontmatter nil))
        (multiple-value-bind (value mapping-p)
            (yaml-parse (subseq raw (1+ first-end) yaml-start))
          (when mapping-p
            (list :data value :body (subseq raw body-start))))))))

;;; ---------------------------------------------------------------------------
;;; The provider
;;; ---------------------------------------------------------------------------

(defclass file-system-skill-provider (skill-provider)
  ((filesystem :initarg :filesystem :initform nil :reader provider-filesystem)
   (warn :initarg :warn :initform nil :reader provider-warn)
   (include-default-roots :initarg :include-default-roots
                          :reader provider-include-default-roots)
   (dsh-home :initarg :dsh-home :reader provider-dsh-home)
   (agents-home :initarg :agents-home :reader provider-agents-home)
   (custom-skill-dirs :initarg :custom-skill-dirs :reader provider-custom-skill-dirs)
   (bundled-skill-dir :initarg :bundled-skill-dir :reader provider-bundled-skill-dir)
   (invalidate :initarg :invalidate :reader provider-invalidate)
   (retained-roots :initform (make-hash-table :test #'equal)
                   :reader provider-retained-roots)
   (disposed :initform nil :accessor provider-disposed-p))
  (:documentation
   "The provider that maps local project, custom, and user skill roots into `skills'.

It answers synchronously: discovery and every load run inside the call.  The
retained-root table is what lets a first-party `fs/observed' write invalidate the
catalog without a watcher.  FILESYSTEM is the optional filesystem instance the
composition supplies; WARN is the warning sink, a function of a format control
and its arguments, so this class holds neither a context nor a service lookup."))

;;; ---------------------------------------------------------------------------
;;; Reading a skill file
;;; ---------------------------------------------------------------------------

(defun %ignore-warning (&rest arguments)
  "A warning sink that discards its arguments.

The direct provider constructor is a seam tests and tools call without a logger;
a refusal is still a refusal, so losing its wording changes no behaviour."
  (declare (ignore arguments))
  nil)

(defun %warn (provider format-control &rest arguments)
  "Emit one warning through PROVIDER's sink, the way the original's `logger.warn' does."
  (apply (or (provider-warn provider) #'%ignore-warning) format-control arguments))

(defun %error-message (value)
  "VALUE rendered as a string without letting a hostile renderer escape."
  (handler-case (princ-to-string value)
    (error () "[unrenderable thrown value]")))

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when SIGNAL has already aborted."
  (when (and signal (abort-signal-aborted-p signal))
    (let ((reason (abort-signal-reason signal)))
      (if (typep reason 'condition)
          (error reason)
          (error 'skill-filesystem-thrown-error :message (%error-message reason))))))

(defun %absent-skill-path-error-p (condition)
  "Whether CONDITION means the skill path, or a parent segment, is not there.

Both a raw `ENOENT'/'ENOTDIR' from the host walk and a typed `FS_NOT_FOUND' or
`FS_NOT_DIRECTORY' from the filesystem service are absences rather than failures,
which is the original's `isAbsentSkillPathError'."
  (or (and (typep condition 'sb-posix:syscall-error)
           (let ((errno (sb-posix:syscall-errno condition)))
             (or (eql errno sb-posix:enoent) (eql errno sb-posix:enotdir))))
      (and (typep condition 'fs-error)
           (member (harness.error.code condition)
                   (list +fs-not-found-code+ +fs-not-directory-code+)
                   :test #'string=))))

(defun %read-skill-text-from-node (path signal)
  "Read PATH through the host mechanics, or answer NIL when it is absent."
  (%throw-if-aborted signal)
  (handler-case
      (let ((target (resolve-local-target "/" path)))
        (make-skill-file-text :path (local-target-target-key target)
                              :content (read-whole-text target signal)))
    (error (condition)
      (%throw-if-aborted signal)
      (if (%absent-skill-path-error-p condition) nil (error condition)))))

(defun %read-skill-text-from-file-system (provider filesystem path signal)
  "Read PATH through FILESYSTEM, or answer NIL when it is absent or not a file."
  (%throw-if-aborted signal)
  (let ((target (handler-case (file-system-resolve filesystem path :signal signal)
                  (error (condition)
                    (if (%absent-skill-path-error-p condition)
                        (return-from %read-skill-text-from-file-system nil)
                        (error condition))))))
    (%throw-if-aborted signal)
    (let ((info (handler-case (file-system-stat filesystem target signal)
                  (error (condition)
                    (%throw-if-aborted signal)
                    (if (%absent-skill-path-error-p condition)
                        (return-from %read-skill-text-from-file-system nil)
                        (error condition))))))
      (when (or (null info) (not (eq (fs-info-type info) :file)))
        (return-from %read-skill-text-from-file-system nil))
      (handler-case
          (make-skill-file-text
           :path (file-system-process-path filesystem target)
           :content (file-system-read-text filesystem target signal))
        (error (condition)
          (%throw-if-aborted signal)
          (cond
            ((%absent-skill-path-error-p condition) nil)
            ((not (and (typep condition 'fs-error)
                       (string= (harness.error.code condition) +fs-not-text-code+)))
             (error condition))
            (t
             ;; A binary sample is not fatal to discovery: the one file is
             ;; skipped with a warning, exactly as the original skips it.
             (%warn provider "skill file ~a ignored: failed to read text file at ~a: ~a"
                    path (fs-target-display-path target) (%error-message condition))
             nil)))))))

(defun %read-skill-text (provider path signal trusted-host)
  "Read PATH's text, preferring PROVIDER's filesystem when one was supplied.

A trusted host root (`bundled') always reads through the host, because it is the
provider's own installed content rather than a path the execution world owns."
  (let ((filesystem (provider-filesystem provider)))
    (if (and filesystem (not trusted-host))
        (%read-skill-text-from-file-system provider filesystem path signal)
        (%read-skill-text-from-node path signal))))

(defun %parse-skill-file (path provider signal trusted-host)
  "Parse the skill at PATH, or answer NIL when it contributes no skill.

Every refusal warns and answers NIL, so one unreadable file neither hides its
valid siblings nor fails the whole discovery."
  (let ((raw (%read-skill-text provider path signal trusted-host)))
    (%throw-if-aborted signal)
    (when raw
      (let ((parsed (handler-case (parse-frontmatter (skill-file-text-content raw))
                      (frontmatter-error (condition)
                        (signal 'skill-file-skipped
                                :path path :reason "invalid YAML frontmatter"
                                :cause condition)
                        (%warn provider "skill file ~a ignored: invalid YAML frontmatter: ~a"
                               path (%error-message condition))
                        nil))))
        (cond
          ((null parsed)
           (%warn provider "skill file ~a ignored: missing YAML frontmatter" path)
           nil)
          (t
           (let* ((document (make-frontmatter-document
                             :data (getf parsed :data)
                             :body (getf parsed :body)))
                  (data (frontmatter-document-data document))
                  (name (%frontmatter-string-field data "name"))
                  (description (%frontmatter-string-field data "description")))
             (cond
               ((or (null name) (null description))
                (%warn provider "skill file ~a ignored: frontmatter requires name and description"
                       path)
                nil)
               ((not (skill-name-p name))
                (%warn provider "skill file ~a ignored: invalid skill name \"~a\"" path name)
                nil)
               (t
                (let ((invocation
                        (handler-case (%parse-invocation-policy data)
                          (frontmatter-error (condition)
                            (signal 'skill-file-skipped
                                    :path path :reason "invalid invocation frontmatter"
                                    :cause condition)
                            (%warn provider "skill file ~a ignored: invalid invocation frontmatter: ~a"
                                   path (%error-message condition))
                            nil))))
                  (when invocation
                    (make-parsed-skill
                     :name name
                     :description description
                     :when-to-use (%frontmatter-string-field data "whenToUse")
                     :invocation invocation
                     :metadata (getf (%optional-metadata data) :metadata)
                     :path (skill-file-text-path raw)
                     :content (string-trim +yaml-whitespace+
                                           (frontmatter-document-body document))))))))))))))

;;; ---------------------------------------------------------------------------
;;; Listing one root
;;; ---------------------------------------------------------------------------

(defun %node-entry-kind (full-path provider)
  "Whether FULL-PATH is a directory or a file, following a final symbolic link.

Answers NIL for everything else, including a link whose target cannot be
followed — the original's `nodeEntryKind'."
  (let ((info (handler-case (probe-no-follow full-path) (error () nil))))
    (when info
      (case (path-info-type info)
        (:directory :directory)
        (:file :file)
        (:symlink
         (handler-case
             (let ((followed (probe full-path)))
               (cond ((null followed) nil)
                     ((eq (path-info-type followed) :directory) :directory)
                     ((eq (path-info-type followed) :file) :file)
                     (t nil)))
           (error (condition)
             (%warn provider "skill entry ~a ignored: failed to follow symbolic link: ~a"
                    full-path (%error-message condition))
             nil)))
        (t nil)))))

(defun %list-skill-root-entries-from-node (root provider)
  "List ROOT's children through the host mechanics, sorted by name."
  (handler-case
      (let ((names (directory-entry-names (skill-root-path root))))
        (loop for name in (sort names #'string<)
              for full = (join-path (skill-root-path root) name)
              collect (make-skill-directory-entry
                       :name name
                       :type (or (%node-entry-kind full provider) :other)
                       :path full)))
    (error (condition)
      (if (%absent-skill-path-error-p condition)
          '()
          (error condition)))))

(defun %list-skill-root-entries-from-file-system (root filesystem)
  "List ROOT's children through FILESYSTEM, or an empty list when it is absent."
  (handler-case
      (map 'list
           (lambda (entry)
             (make-skill-directory-entry
              :name (fs-dir-entry-name entry)
              :type (fs-dir-entry-type entry)
              :path (fs-target-display-path (fs-dir-entry-target entry))))
           (file-system-list-dir filesystem
                                 (file-system-resolve filesystem
                                                      (skill-root-path root))))
    (error (condition)
      (if (%absent-skill-path-error-p condition)
          '()
          (error condition)))))

(defun %list-skill-root-entries (root provider)
  "List ROOT's direct entries, preferring the provider's filesystem when supplied."
  (let ((filesystem (provider-filesystem provider)))
    (if (and filesystem (not (skill-root-trusted-host root)))
        (%list-skill-root-entries-from-file-system root filesystem)
        (%list-skill-root-entries-from-node root provider))))

;;; ---------------------------------------------------------------------------
;;; Discovery
;;; ---------------------------------------------------------------------------

(defun %entry-name-less-p (left right)
  "Order two listed entries by name code point."
  (and (string< (skill-directory-entry-name left)
                (skill-directory-entry-name right))
       t))

(defun %discover-root (root provider provider-name)
  "Every candidate ROOT contributes, sorted by entry name."
  (let ((skills '()))
    (dolist (entry (sort (%list-skill-root-entries root provider) #'%entry-name-less-p))
      (unless (and (skill-root-skip-system root)
                   (string= (skill-directory-entry-name entry) ".system"))
        (let* ((type (skill-directory-entry-type entry))
               (name (skill-directory-entry-name entry))
               (path (skill-directory-entry-path entry))
               (locator (cond ((eq type :directory)
                               (make-skill-locator
                                :path (join-path path "SKILL.md")
                                :directory path))
                              ((and (eq type :file) (%ends-with-p name ".md"))
                               (make-skill-locator
                                :path path
                                :directory (skill-root-path root)))
                              (t nil))))
          (when locator
            (let ((parsed (%parse-skill-file (skill-locator-path locator)
                                             provider nil
                                             (skill-root-trusted-host root))))
              (when parsed
                (push (make-skill-candidate
                       :name (parsed-skill-name parsed)
                       :description (parsed-skill-description parsed)
                       :when-to-use (parsed-skill-when-to-use parsed)
                       :invocation (parsed-skill-invocation parsed)
                       :provider provider-name
                       :source (skill-root-source root)
                       :rank (skill-root-rank root)
                       :locator locator
                       :resource-base (make-skill-directory-base
                                       (skill-locator-directory locator))
                       :path (parsed-skill-path parsed)
                       :metadata (parsed-skill-metadata parsed))
                      skills)))))))
    (nreverse skills)))

;;; ---------------------------------------------------------------------------
;;; Constructing the provider
;;; ---------------------------------------------------------------------------

(defun make-file-system-skill-provider (control config &key filesystem warn)
  "Build the provider CONFIG names, registered through CONTROL.

CONTROL's abort signal disposes the provider, which is the original's
`signal.addEventListener(\"abort\", …)': the registry aborts it when the
registration is torn down.  FILESYSTEM is the optional filesystem instance the
composition supplies and WARN is the warning sink, so the provider never looks a
service up; both are NIL for a direct construction that wants neither."
  (let* ((include-default-roots
           (if (%config-present-p config :include-default-roots)
               (getf config :include-default-roots)
               t))
         (bundled
           (cond ((%config-present-p config :bundled-skill-dir)
                  (getf config :bundled-skill-dir))
                 (include-default-roots (uiop:getenv +bundled-skill-dir-env+))
                 (t nil)))
         (provider
           (make-instance
            'file-system-skill-provider
            :name (or (getf config :provider-name) +default-provider-name+)
            :filesystem filesystem
            :warn warn
            :include-default-roots include-default-roots
            :dsh-home (resolve-dsh-home (getf config :dsh-home))
            :agents-home (normalize-path
                          (or (getf config :agents-home)
                              (uiop:getenv +agents-home-env+)
                              (join-path (home-directory) +default-agents-home-dir+)))
            :custom-skill-dirs (let ((directories (getf config :custom-skill-dirs)))
                                 (mapcar #'normalize-path
                                         (coerce (if directories directories #()) 'list)))
            :bundled-skill-dir (and (stringp bundled) (normalize-path bundled))
            :invalidate (skill-provider-control-invalidate control))))
    (abort-signal-listen (skill-provider-control-signal control)
                         (lambda (reason)
                           (declare (ignore reason))
                           (file-system-skill-provider-dispose provider)))
    provider))

(defun %roots (provider cwd)
  "The roots one lookup scans, in rank order."
  (let ((roots '()))
    (when (and (provider-include-default-roots provider) cwd)
      (let* ((cwd (normalize-path cwd))
             (project (%find-project-root cwd (provider-filesystem provider))))
        (setf roots
              (append roots
                      (list (make-skill-root
                             :path (join-path project ".dsh/skills")
                             :source "project-dsh"
                             :rank +project-dsh-rank+
                             :project-root project)
                            (make-skill-root
                             :path (join-path project ".agents/skills")
                             :source "project-agents"
                             :rank +project-agents-rank+
                             :project-root project))))))
    (dolist (directory (provider-custom-skill-dirs provider))
      (setf roots (append roots
                          (list (make-skill-root
                                 :path directory
                                 :source "custom"
                                 :rank +custom-rank+)))))
    (when (provider-include-default-roots provider)
      (setf roots
            (append roots
                    (list (make-skill-root
                           :path (join-path (provider-dsh-home provider) "skills")
                           :source "user-dsh"
                           :rank +user-dsh-rank+
                           :skip-system t)
                          (make-skill-root
                           :path (join-path (provider-agents-home provider) "skills")
                           :source "user-agents"
                           :rank +user-agents-rank+)))))
    (let ((bundled (provider-bundled-skill-dir provider)))
      (when bundled
        (setf roots (append roots
                            (list (make-skill-root
                                   :path bundled
                                   :source "bundled"
                                   :rank +bundled-skill-rank+
                                   :trusted-host t))))))
    roots))

(defun %retain-roots (provider roots)
  "Remember ROOTS for the `fs/observed' invalidation path."
  (dolist (root roots)
    (setf (gethash (skill-root-path root) (provider-retained-roots provider)) root)))

(defmethod skill-provider-list ((provider file-system-skill-provider) options)
  "Discover the roots `:CWD' selects, as an array of candidates.

The answer is always the complete-array shorthand, because there is no watcher
whose startup failure could make an observation incomplete."
  (let* ((roots (%roots provider (getf options :cwd)))
         (name (skill-provider-name provider))
         (candidates '()))
    (%retain-roots provider roots)
    (dolist (root roots)
      (dolist (candidate (%discover-root root provider name))
        (push candidate candidates)))
    (coerce (nreverse candidates) 'vector)))

(defmethod skill-provider-get ((provider file-system-skill-provider) candidate options)
  "Load CANDIDATE's body from the file its locator names, or answer NIL.

Every load re-reads the file, so editing a body needs no versioning or cache
invalidation."
  (let* ((locator (skill-candidate-locator candidate))
         (parsed (%parse-skill-file (skill-locator-path locator)
                                    provider
                                    (getf options :signal)
                                    (equal (skill-summary-source candidate) "bundled"))))
    (when parsed
      (make-skill-definition
       :name (parsed-skill-name parsed)
       :description (parsed-skill-description parsed)
       :when-to-use (parsed-skill-when-to-use parsed)
       :invocation (parsed-skill-invocation parsed)
       :source (skill-summary-source candidate)
       :provider (skill-provider-name provider)
       :resource-base (make-skill-directory-base
                       (skill-locator-directory locator))
       :path (parsed-skill-path parsed)
       :content (parsed-skill-content parsed)
       :metadata (parsed-skill-metadata parsed)))))

(defgeneric file-system-skill-provider-observe-host-mutation (provider path)
  (:documentation
   "Invalidate PROVIDER when a first-party write or edit at PATH could affect a
skill a lookup has already retained.

PATH is the host display path the mutation observed.  A path outside every
retained root, a bundle resource below `references/' or `scripts/', and the
`.system' child of the user DSH root all leave the catalog alone.")
  (:method ((provider file-system-skill-provider) path)
    (when (provider-disposed-p provider)
      (return-from file-system-skill-provider-observe-host-mutation nil))
    (let ((normalized (normalize-path path)))
      (when (loop for root being the hash-values of (provider-retained-roots provider)
                  thereis (%potential-skill-path-p root normalized))
        (funcall (provider-invalidate provider))))
    nil))

(defgeneric file-system-skill-provider-dispose (provider)
  (:documentation
   "Close PROVIDER, containing any later first-party observation.

This port closes no watcher, so disposal only latches a flag; the provider stays
readable, which is what the original's own disposal case asserts.")
  (:method ((provider file-system-skill-provider))
    (setf (provider-disposed-p provider) t)
    nil))

(defun %contained-segments (root path)
  "PATH's segments below ROOT, or NIL when PATH is not contained in ROOT."
  (let ((child (%relative-path root path)))
    (cond ((zerop (length child)) '())
          ((string= child "..") nil)
          ((%starts-with-p child "../") nil)
          ((and (plusp (length child)) (char= (char child 0) #\/)) nil)
          (t (uiop:split-string child :separator "/")))))

(defun %potential-skill-path-p (root path)
  "Whether a write at PATH could have changed a skill under ROOT.

The original's `isPotentialSkillPath': a top-level `<name>.md', or one
`<name>/SKILL.md' one level down, and never the skipped `.system' child."
  (let ((segments (%contained-segments (skill-root-path root) path)))
    (when (or (null segments) (zerop (length segments)) (> (length segments) 2))
      (return-from %potential-skill-path-p nil))
    (when (and (skill-root-skip-system root) (string= (car segments) ".system"))
      (return-from %potential-skill-path-p nil))
    (if (= (length segments) 1)
        (%ends-with-p (car segments) ".md")
        (string= (cadr segments) "SKILL.md"))))

(defun %mutation-tool-name (actor)
  "The mutating tool name ACTOR carries, or NIL.

The original's `mutationToolName': only a first-party `write' or `edit' can
invalidate synchronously, because only those have just observed their own
target."
  (let ((name (and (consp actor) (getf actor :name))))
    (when (and (stringp name) (member name '("edit" "write") :test #'string=))
      name)))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(defun register-skill-filesystem (ctx services config)
  "Register the local provider on CTX's skill registry and wire its invalidation.

CTX is the registration context; SERVICES is the plist of the skill registry and
the optional filesystem instance, listener capability, and warning sink the
composition supplies, so the module never looks a service up.  CONFIG is the raw
deployment configuration, resolved here before a provider is registered, so an
unusable configuration registers nothing at all.

Answers the disposers, in registration order, that withdraw everything this call
started: the provider registration, the provider's own disposal, and the
`fs/observed' listener.  The provider is disposed before it is unregistered when
the answer is run in reverse, which is the order the original's context effects
ran in."
  (let ((registry (getf services :skills)))
    (unless registry
      (error "skill-filesystem: the skill registry service was not supplied"))
    (let* ((filesystem (getf services :fs))
           (on (getf services :on))
           (warn (getf services :warn))
           (resolved (resolve-skill-filesystem-config config))
           (provider nil)
           (disposers '()))
      (push (skill-registry-register-provider
             registry ctx
             (lambda (control)
               (setf provider
                     (make-file-system-skill-provider
                      control resolved
                      :filesystem filesystem
                      :warn warn))))
            disposers)
      (push (lambda () (file-system-skill-provider-dispose provider)) disposers)
      (when on
        (push (funcall on 'fs/observed
                       (lambda (target observation actor)
                         (declare (ignore observation))
                         (when (%mutation-tool-name actor)
                           (file-system-skill-provider-observe-host-mutation
                            provider (fs-target-display-path target)))))
              disposers))
      (nreverse disposers))))

(define-service skill-filesystem-service
    (:requires +injects+
     :mixins disposable-service-mixin
     :documentation
     "The local filesystem skill provider, its root discovery, and its first-party
invalidation.

CONTEXT is the registration context; SERVICES is the plist of the skill registry
and the optional filesystem instance, listener capability, and warning sink the
composition supplies, so no provider body looks a service up.  CONFIGURATION is
the row's own config, resolved by REGISTER-SKILL-FILESYSTEM before a provider is
registered.

ACTIVATE registers the provider and its `fs/observed' listener and keeps every
disposer; DEACTIVATE withdraws them in reverse order.")
  ((context :initarg :context :reader skill-filesystem-service-context)
   (services :initarg :services :reader skill-filesystem-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader skill-filesystem-service-configuration)))

(defmethod activate ((service skill-filesystem-service))
  "Register the local provider and wire its first-party invalidation.

The configuration is resolved first, so a deployment the schema refuses registers
no provider at all."
  (service-add-disposers
   service
   (register-skill-filesystem (skill-filesystem-service-context service)
                              (skill-filesystem-service-services service)
                              (skill-filesystem-service-configuration service)))
  service)
