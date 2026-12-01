;;;; index.lisp --- the model-facing `str_replace_editor' tool
;;;;
;;;; Port of @deepseek-ai/dsh-tool-str-replace-editor (src/index.ts).
;;;;
;;;; The whole tool: one schema with four commands over the `ctx.fs' seam.
;;;; Mutations never touch the provider directly with their own assumptions: each
;;;; one runs the `fs/write-intent' or `fs/edit-intent' waterfall to obtain the
;;;; policy plugin's guard, resolves the per-call sandbox policy when the mounted
;;;; `ctx.fs' confines, and delegates enforcement to the provider.  `str_replace'
;;;; and `insert' additionally re-read the file and use the observed version as
;;;; the compare-and-swap basis when no policy plugin supplies a guard.
;;;;
;;;; Differences from the original:
;;;;
;;;;   `FsInfo', `FsTarget', and `FsWriteIntent' are plists
;;;;     The original reads properties off typed objects; here they are the
;;;;     plists EIKONAL.HARNESS.FS.FS's readers answer, and the readers are called where the
;;;;     original writes a property.
;;;;   `ctx.fs' and `ctx.sandboxPolicy' are constructor arguments
;;;;     `ctx.fs.resolve(…)' and `ctx.get('sandboxPolicy')' read services the
;;;;     original reaches through a traceable proxy.  The native service receives
;;;;     the filesystem and the optional sandbox-policy resolver as constructor
;;;;     arguments and threads them through every command, so no tool body calls
;;;;     `cordis:context-get'.  The registration context is still the instance's
;;;;     own slot: it owns the `fs/observed' emissions and the `fs/*-intent'
;;;;     waterfalls the surrounding tree listens on.
;;;;   The `fs/*' actor carries the calling session as its agent member
;;;;     EIKONAL.HARNESS.FS.FS-OBSERVATION-POLICY's owner seam reads `actor.agent.session'; the
;;;;     ambient tool execution this port hands the events carries a LIVE AGENT
;;;;     object, which that seam's default reader cannot see.  The events'
;;;;     `:AGENT' member is therefore the session plist the seam reads, with every
;;;;     other execution member left in place.
;;;;   A `structuredClone' has no counterpart
;;;;     The write intent and edit guard are fresh plists handed to one write, so
;;;;     the original's detaching copy has nothing to detach here.
;;;;   `HarnessError' is not built here
;;;;     The two mutation families reuse EIKONAL.HARNESS.FS.FS:MAKE-FS-ERROR and its code set,
;;;;     which is what the original does; every untagged refusal is this package's
;;;;     own condition (see errors.lisp).
;;;;   `apply' is REGISTER-STR-REPLACE-EDITOR
;;;;     The original exports an `apply(ctx, config)' function.  `apply' is
;;;;     CL:APPLY, which the package lock forbids rebinding, so the entry point is
;;;;     REGISTER-STR-REPLACE-EDITOR; the native service calls the same function.
;;;;   The plugin tail is a native service
;;;;     `export const name', `inject', `Config', and `apply' become
;;;;     TOOL-STR-REPLACE-EDITOR-SERVICE: the tool registry, the filesystem, and
;;;;     the optional sandbox-policy resolver are constructor arguments, ACTIVATE
;;;;     keeps every disposer, and DEACTIVATE withdraws them in reverse.  Every
;;;;     `cordis:context-get' for a service disappears from the tool bodies.
;;;;   The null placeholders are presence-aware readers
;;;;     `args.file_text ?? undefined' treats a stated null and an absent key the
;;;;     same way, so the argument readers ask for the wire value and fold `null'
;;;;     into `omitted'.  `str_replace.new_str' is the one place the original keeps
;;;;     the two apart — a stated null is refused there — so it reads the raw value.

(in-package #:eikonal.harness.native.tool-str-replace-editor)

;;; ---------------------------------------------------------------------------
;;; Names, description, and configuration
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-name+ "str_replace_editor"
  :test #'equalp
  :documentation "The model-facing tool name.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal string on
reload without the EQL mismatch DEFCONSTANT would signal.")

(defparameter +truncated-message+
  (concatenate 'string
               "<response clipped><NOTE>To save on context only part of this file "
               "has been shown to you. You should retry this tool after you have "
               "searched inside the file with `grep -n` in order to find the line "
               "numbers of what you are looking for.</NOTE>")
  "The notice a clipped view appends, verbatim.")

(defparameter +default-description+
  (format nil "~a~%~a~%~a~%~a~%~a~%~a~%~%~a~%~a~%~a~%~a"
          "Custom editing tool for viewing, creating and editing files"
          "* State is persistent across command calls and discussions with the user"
          "* If `path` is a file, `view` displays the result of applying `cat -n`. If `path` is a directory, `view` lists non-hidden files and directories up to 2 levels deep"
          "* The `create` command cannot be used if the specified `path` already exists as a file"
          "* If a `command` generates a long output, it will be truncated and marked with `<response clipped>`"
          "* A null placeholder for a parameter unused by the selected command is treated as omitted. Required parameters still need values; omit `str_replace.new_str` rather than setting it to null when deleting a match"
          "Notes for using the `str_replace` command:"
          "* The `old_str` parameter should match EXACTLY one or more consecutive lines from the original file. Be mindful of whitespaces!"
          "* If the `old_str` parameter is not unique in the file, the replacement will not be performed. Make sure to include enough context in `old_str` to make it unique"
          "* The `new_str` parameter should contain the edited lines that should replace the `old_str`")
  "The tool description the model reads when the deployment configures none.

The original writes a template literal and `.trim()`s it; the leading and trailing
whitespace it trims are absent here, so the text is the same.")

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page)
  :test #'equalp
  :documentation "The characters a blank path or description is trimmed of, the original's `trim()'.")

(defparameter +config-schema+
  (schemastery:schema-object
   (list :max-output-chars (schemastery:schema-default (schemastery:schema-number) 16000)
         :description (schemastery:schema-default (schemastery:schema-string)
                                                  +default-description+)))
  "The service's configuration shape.

Both members declare the defaults the original declares, so an omitted key
resolves to the same value and an explicit one stands — including a stated
`maxOutputChars` of zero, which the constructor then refuses.")

(defun check-config (config)
  "Validate CONFIG against the service's schema, for the service's configuration slot."
  (schemastery:schema-validate +config-schema+ config))

(defun resolve-tool-str-replace-editor-config (config)
  "Validate CONFIG and answer the deployment plist the service registers under.

The original plugin's `CONFIG' channel ran the schema before `apply', so an
omitted key took its declared default.  ACTIVATE calls this first, which is what
makes an unusable cap register nothing at all."
  (multiple-value-bind (value issues) (check-config (or config '()))
    (when issues
      (error 'cordis:validation-error :issues issues))
    value))

;;; ---------------------------------------------------------------------------
;;; Reading the model's arguments
;;; ---------------------------------------------------------------------------

(defun %wire (object key)
  "KEY's value in the arguments object OBJECT, or NIL when it is absent."
  (json-object-field object key))

(defun %nullish (value)
  "VALUE with the JSON null folded into NIL, the original's `?? undefined' operand."
  (if (json-null-p value) nil value))

(defun %optional (args key)
  "KEY's value in ARGS, with a stated null treated as omitted."
  (%nullish (%wire args key)))

(defun %stated-p (args key)
  "Whether ARGS states KEY, whether or not its value is NIL."
  (nth-value 1 (json-object-field args key)))

(defun %safe-integer-p (value)
  "Whether VALUE is an integer a JavaScript reader represents exactly."
  (and (integerp value) (<= (abs value) (1- (expt 2 53)))))

;;; ---------------------------------------------------------------------------
;;; The `fs/*' actor
;;; ---------------------------------------------------------------------------

(defun %actor (exec)
  "EXEC as the opaque actor the `fs/*' events carry.

The observed-state policy's owner seam reads `:AGENT' as a session plist, while
the ambient execution carries a live AGENT object; the agent member is therefore
the session plist, and every other execution member stays as it is.  An execution
with no agent (or one already shaped as a plist) is returned unchanged."
  (let* ((execution (execution-from-plist exec))
         (agent (execution-agent execution)))
    (if (typep agent 'agent)
        (list* :agent (list :session (agent-session agent))
               (execution-to-plist execution))
        (execution-to-plist execution))))

;;; ---------------------------------------------------------------------------
;;; The mutation policy
;;; ---------------------------------------------------------------------------

(defclass mutation-policy ()
  ((service :initarg :service :reader mutation-policy-service))
  (:documentation
   "The sandbox resolver a confining filesystem requires, or NIL.

A backend that reports no sandbox mode confines nothing, so no resolver is
needed; a confining backend without the shared policy service fails the load."))

(defun make-mutation-policy (services)
  "Build the mutation policy the injected filesystem requires, or NIL.

SERVICES is the plist the service was constructed from: the filesystem instance
and the optional sandbox-policy resolver.  A filesystem that confines but has no
shared sandbox-policy resolver fails the load, because every mutation would have
to guess the per-call policy."
  (let* ((fs (getf services :fs))
         (mode (file-system-sandbox-mode fs))
         (policy (and mode (getf services :sandbox-policy))))
    (when (and mode (null policy))
      (error 'sandbox-policy-missing-composition-error))
    (make-instance 'mutation-policy :service policy)))

(defun mutation-policy-resolve (policy exec)
  "The per-call sandbox policy for EXEC, or NIL when nothing confines.

The original spreads `{session: exec.agent.session}' only when an agent is
present, so an agentless call takes the resolver's own default."
  (let ((service (mutation-policy-service policy)))
    (when service
      (let ((agent (execution-agent exec)))
        (sandbox-policy-resolve service
                                (if agent (list :session (agent-session agent)) '()))))))

(defun %map-error (policy error)
  "Map a provider write failure to its model-facing form.

Only an FS_SANDBOX_DENIED typed failure is rewritten — into the shared denial
marker for POLICY's mode, keeping the original as its cause; every other failure
is re-signalled unchanged, which is what the original's `mapError' returns."
  (if (and (typep error 'fs-error)
           (string= (harness.error.code error) +fs-sandbox-denied-code+))
      (error (make-fs-error (sandbox-denial-marker (getf policy :mode))
                            +fs-sandbox-denied-code+
                            :cause error))
      (error error)))

;;; ---------------------------------------------------------------------------
;;; Small string helpers
;;; ---------------------------------------------------------------------------

(defun %maybe-truncate (content max-output-chars)
  "CONTENT when it fits, else its prefix plus the clipping notice."
  (if (<= (length content) max-output-chars)
      content
      (concatenate 'string (subseq content 0 max-output-chars) +truncated-message+)))

(defun %codepoint-compare (left right)
  "The code-unit order of two strings, the original's `<'/`>' comparison."
  (cond ((string< left right) -1)
        ((string> left right) 1)
        (t 0)))

(defun %split-lines (text)
  "TEXT split on newlines, keeping empty lines, the original's `split('\\n')'."
  (let ((lines '())
        (start 0))
    (loop for index from 0 below (length text)
          when (char= (char text index) #\Newline)
            do (push (subseq text start index) lines)
               (setf start (1+ index)))
    (push (subseq text start) lines)
    (nreverse lines)))

(defun %match-offsets (content search)
  "The non-overlapping literal occurrences of SEARCH in CONTENT, in order."
  (let ((offsets '())
        (offset 0))
    (loop
      (let ((match (search search content :start2 offset)))
        (when (null match) (return (nreverse offsets)))
        (push match offsets)
        (setf offset (+ match (length search)))))))

(defun %line-numbers-at (content offsets)
  "The one-based line number of each offset in OFFSETS, in order."
  (let ((line 1)
        (cursor 0)
        (result '()))
    (dolist (offset offsets (nreverse result))
      (loop while (< cursor offset)
            do (when (char= (char content cursor) #\Newline) (incf line))
               (incf cursor))
      (push line result))))

;;; ---------------------------------------------------------------------------
;;; Reading the filesystem
;;; ---------------------------------------------------------------------------

(defun resolve-target (fs path signal)
  "Resolve PATH into a target through FS, refusing a blank or relative path."
  (unless (stringp path)
    (error 'invalid-path-error))
  (when (zerop (length (string-trim +whitespace+ path)))
    (error 'invalid-path-error))
  (unless (absolute-path-p path)
    (error 'relative-path-error :path path))
  (file-system-resolve fs path :signal signal))

(defun %stat-existing (ctx fs target command exec)
  "TARGET's metadata, recording confirmed absence and refusing a directory.

COMMAND is the calling command, because only `view' accepts a directory."
  (let ((info (file-system-stat fs target (execution-signal exec))))
    (when (null info)
      (cordis:context-emit ctx 'fs/observed target (list :kind :absent) (%actor exec))
      (error (make-fs-error
              (format nil "The path ~a does not exist. Please provide a valid path."
                      (fs-target-display-path target))
              +fs-not-found-code+)))
    (when (and (eq (fs-info-type info) :directory) (not (eq command :view)))
      (error (make-fs-error
              (format nil "The path ~a is a directory and only the `view` command can be used on directories"
                      (fs-target-display-path target))
              +fs-not-regular-file-code+)))
    info))

(defun %required-for-command (value parameter command allow-empty)
  "VALUE, refusing an omitted one and — when not ALLOW-EMPTY — an empty one."
  (when (null value)
    (error 'required-parameter-error :parameter parameter :command command))
  (when (and (not allow-empty) (zerop (length value)))
    (error 'empty-parameter-error :parameter parameter :command command))
  value)

;;; ---------------------------------------------------------------------------
;;; Viewing
;;; ---------------------------------------------------------------------------

(defun %integer-value-p (value)
  "Whether VALUE is a JSON integer: an exact integer or an integral float.

The original tests `Number.isInteger', which accepts a JSON `1.0'; the parameter
layer above reads it the same way, so a body that insisted on INTEGERP would
refuse an argument its own schema admitted."
  (or (integerp value)
      (and (floatp value) (= value (fround value)))))

(defun format-file-view (path content max-output-chars view-range)
  "The numbered view of CONTENT, clipped to MAX-OUTPUT-CHARS.

VIEW-RANGE, when supplied, is a two-element integer vector selecting lines."
  (let* ((all-lines (%split-lines content))
         (lines all-lines)
         (initial-line 1)
         (prompt (format nil "Here's the content of ~a with line numbers (which has a total of ~a lines)"
                         path (length all-lines))))
    (when view-range
      (when (or (not (and (vectorp view-range)
                          (eq (array-element-type view-range) t)))
                (/= 2 (length view-range))
                (not (every #'%integer-value-p (coerce view-range 'list))))
        (error 'invalid-view-range-shape-error))
      (let* ((range-text (format nil "~{~a~^, ~}" (coerce view-range 'list)))
             (initial (aref view-range 0))
             (final (aref view-range 1)))
        (when (or (< initial 1) (> initial (length all-lines)))
          (error 'view-range-first-out-of-bounds-error
                 :range-text range-text :element initial :lines (length all-lines)))
        (when (> final (length all-lines))
          (error 'view-range-second-out-of-bounds-error
                 :range-text range-text :element final :lines (length all-lines)))
        (when (and (/= final -1) (< final initial))
          (error 'view-range-reversed-error
                 :range-text range-text :second final :first initial))
        (setf initial-line initial
              lines (if (= final -1)
                        (subseq all-lines (1- initial))
                        (subseq all-lines (1- initial) final))
              prompt (format nil "~a with view_range=[~a, ~a]" prompt initial final))))
    (let ((numbered (format nil "~{~a~^~%~}"
                            (loop for line in lines
                                  for index from 0
                                  collect (format nil "~6d  ~a" (+ initial-line index) line)))))
      (%maybe-truncate (format nil "~a:~%~a~%" prompt numbered) max-output-chars))))

(defun list-directory (ctx fs target max-output-chars exec)
  "The two-level listing of TARGET, clipped to MAX-OUTPUT-CHARS."
  (declare (ignore ctx))
  (labels ((visit (dir depth)
             (let ((rows '()))
               (loop for entry across (file-system-list-dir fs dir (execution-signal exec))
                     do (let ((name (fs-dir-entry-name entry)))
                   (when (and (or (zerop (length name)) (not (char= (char name 0) #\.)))
                              (not (equal name "node_modules"))
                              (not (equal name "__pycache__")))
                     (let ((type (case (fs-dir-entry-type entry)
                                   (:directory #\d)
                                   (:file #\f)
                                   (t #\?))))
                       (push (format nil "~a~c~a" type #\Tab
                                     (fs-target-display-path (fs-dir-entry-target entry)))
                             rows)
                       (when (and (eq (fs-dir-entry-type entry) :directory) (< depth 2))
                         (dolist (row (visit (fs-dir-entry-target entry) (1+ depth)))
                           (push row rows)))))))
               (nreverse rows))))
    (let* ((rows (cons (format nil "d~c~a" #\Tab (fs-target-display-path target))
                       (visit target 1)))
           (sorted (stable-sort rows
                                (lambda (left right)
                                  (minusp (%codepoint-compare (%path-part left)
                                                              (%path-part right))))))
           (listing (%maybe-truncate (format nil "~{~a~^~%~}~%" sorted) max-output-chars)))
      (format nil "Here're the files and directories up to 2 levels deep in ~a, excluding hidden items, node_modules, and Python cache directories:~%~a~%"
              (fs-target-display-path target) listing))))

(defun %path-part (row)
  "The path after the type tab of a listing ROW."
  (subseq row (1+ (position #\Tab row))))

(defun view-path (ctx fs path view-range max-output-chars exec)
  "The `view' command's rendering for PATH through FS."
  (let* ((signal (execution-signal exec))
         (target (resolve-target fs path signal))
         (info (%stat-existing ctx fs target :view exec)))
    (cond
      ((eq (fs-info-type info) :directory)
       (when view-range
         (error 'view-range-for-directory-error))
       (list-directory ctx fs target max-output-chars exec))
      ((not (eq (fs-info-type info) :file))
       (error (make-fs-error
               (format nil "cannot view \"~a\": not a regular file or directory"
                       (fs-target-display-path target))
               +fs-not-regular-file-code+)))
      (t
       (let ((content (file-system-read-text fs target signal)))
         (cordis:context-emit ctx 'fs/observed target
                              (list :kind :present :version (fs-info-version info))
                              (%actor exec))
         (format-file-view (fs-target-display-path target) content max-output-chars view-range))))))

;;; ---------------------------------------------------------------------------
;;; Mutating
;;; ---------------------------------------------------------------------------

(defun create-file (ctx fs policy path file-text exec)
  "The `create' command's rendering for PATH through FS."
  (let* ((content (%required-for-command file-text "file_text" "create" t))
         (signal (execution-signal exec))
         (sandbox-policy (mutation-policy-resolve policy exec))
         (target (resolve-target fs path signal)))
    (when (file-system-stat fs target signal)
      (error 'file-already-exists-error :path (fs-target-display-path target)))
    (let* ((intent (cordis:context-waterfall
                    ctx 'fs/write-intent target (%actor exec)
                    (lambda (target actor next)
                      (declare (ignore target actor next))
                      (list :kind :create-if-absent))))
           (outcome (handler-case
                        (file-system-write-text fs target content intent signal sandbox-policy)
                      (fs-error (condition) (%map-error sandbox-policy condition)))))
      (cordis:context-emit ctx 'fs/observed target
                           (list :kind :present :version (fs-write-outcome-version outcome))
                           (%actor exec))
      (format nil "New file created successfully at: ~a" (fs-target-display-path target)))))

(defun replace-in-file (ctx fs policy path old-str new-str exec)
  "The `str_replace' command's rendering for PATH through FS.

NEW-STR is the raw wire value: a stated null is refused, while an omitted one
deletes the match."
  (when (json-null-p new-str)
    (error 'replace-new-str-null-error))
  (let* ((signal (execution-signal exec))
         (sandbox-policy (mutation-policy-resolve policy exec))
         (target (resolve-target fs path signal))
         (intent (cordis:context-waterfall
                  ctx 'fs/edit-intent target (%actor exec)
                  (lambda (target actor next)
                    (declare (ignore target actor next))
                    nil)))
         (old-value (%required-for-command old-str "old_str" "str_replace" nil))
         (new-value (or new-str ""))
         (info (%stat-existing ctx fs target :str-replace exec)))
    (unless (eq (fs-info-type info) :file)
      (error (make-fs-error
              (format nil "cannot edit \"~a\": not a regular file"
                      (fs-target-display-path target))
              +fs-not-regular-file-code+)))
    (let* ((before (file-system-read-text fs target signal))
           (offsets (%match-offsets before old-value)))
      (when (null offsets)
        (error (make-fs-error
                (format nil "No replacement was performed, old_str `~a` did not appear verbatim in ~a."
                        old-value (fs-target-display-path target))
                +fs-edit-not-found-code+)))
      (when (> (length offsets) 1)
        (error (make-fs-error
                (format nil "No replacement was performed. Multiple occurrences of old_str `~a` in lines [~{~a~^, ~}]. Please ensure it is unique"
                        old-value (%line-numbers-at before offsets))
                +fs-ambiguous-edit-code+)))
      (let* ((offset (first offsets))
             (expected (list :kind :replace-if-version
                             :version (if intent (getf intent :version) (fs-info-version info))))
             (after (concatenate 'string
                                 (subseq before 0 offset)
                                 new-value
                                 (subseq before (+ offset (length old-value)))))
             (outcome (handler-case
                          (file-system-write-text fs target after expected signal sandbox-policy)
                        (fs-error (condition) (%map-error sandbox-policy condition)))))
        (cordis:context-emit ctx 'fs/observed target
                             (list :kind :present :version (fs-write-outcome-version outcome))
                             (%actor exec))
        (format nil "The file ~a has been edited successfully." (fs-target-display-path target))))))

(defun insert-in-file (ctx fs policy path insert-line new-str exec)
  "The `insert' command's rendering for PATH through FS."
  (when (null insert-line)
    (error 'required-parameter-error :parameter "insert_line" :command "insert"))
  (let* ((value (%required-for-command new-str "new_str" "insert" t))
         (signal (execution-signal exec))
         (sandbox-policy (mutation-policy-resolve policy exec))
         (target (resolve-target fs path signal))
         (intent (cordis:context-waterfall
                  ctx 'fs/edit-intent target (%actor exec)
                  (lambda (target actor next)
                    (declare (ignore target actor next))
                    nil)))
         (info (%stat-existing ctx fs target :insert exec)))
    (unless (eq (fs-info-type info) :file)
      (error (make-fs-error
              (format nil "cannot insert into \"~a\": not a regular file"
                      (fs-target-display-path target))
              +fs-not-regular-file-code+)))
    (let* ((before (file-system-read-text fs target signal))
           (lines (%split-lines before)))
      (unless (and (%integer-value-p insert-line)
                   (>= insert-line 0)
                   (<= insert-line (length lines)))
        (error 'invalid-insert-line-error :value insert-line :lines (length lines)))
      (let* ((after (format nil "~{~a~^~%~}"
                            (append (subseq lines 0 insert-line)
                                    (%split-lines value)
                                    (subseq lines insert-line))))
             (expected (list :kind :replace-if-version
                             :version (if intent (getf intent :version) (fs-info-version info))))
             (outcome (handler-case
                          (file-system-write-text fs target after expected signal sandbox-policy)
                        (fs-error (condition) (%map-error sandbox-policy condition)))))
        (cordis:context-emit ctx 'fs/observed target
                             (list :kind :present :version (fs-write-outcome-version outcome))
                             (%actor exec))
        (format nil "The file ~a has been edited successfully." (fs-target-display-path target))))))

;;; ---------------------------------------------------------------------------
;;; UI presentation
;;; ---------------------------------------------------------------------------

(defun %present-new-text (args key)
  "The diff's replacement text for KEY, a stated null becoming the empty string."
  (or (%nullish (%wire args key)) ""))

(defun %present-old-text (args)
  "The diff's replaced text, a stated or absent null staying the null placeholder."
  (let ((value (%wire args "old_str")))
    (if (or (null value) (json-null-p value)) 'null value)))

(defun present-editor-call (args)
  "Present one pending call, by the selected command."
  (let ((path (%wire args "path")))
    (cond
      ((equal (%wire args "command") "view")
       (list :card :generic
             :title (format nil "view ~a" path)
             :kind :read
             :locations (vector (list :path path))))
      ((equal (%wire args "command") "create")
       (list :card :diff
             :title (format nil "create ~a" path)
             :diffs (vector (list :path path
                                  :old-text 'null
                                  :new-text (%present-new-text args "file_text")))
             :locations (vector (list :path path))))
      ((equal (%wire args "command") "str_replace")
       (list :card :diff
             :title (format nil "str_replace ~a" path)
             :diffs (vector (list :path path
                                  :old-text (%present-old-text args)
                                  :new-text (%present-new-text args "new_str")))
             :locations (vector (list :path path))))
      ((equal (%wire args "command") "insert")
       (let ((line (%wire args "insert_line")))
         (list :card :generic
               :title (format nil "insert ~a" path)
               :kind :edit
               :locations (vector (if (or (null line) (json-null-p line))
                                      (list :path path)
                                      (list :path path :line (max 1 (1+ line))))))))
      (t nil))))

;;; ---------------------------------------------------------------------------
;;; The body and the definition
;;; ---------------------------------------------------------------------------

(defun %execute (ctx fs policy max-output-chars args exec)
  "The `str_replace_editor' body: dispatch on the selected command."
  (let ((command (%wire args "command")))
    (cond
      ((equal command "view")
       (view-path ctx fs (%wire args "path") (%optional args "view_range")
                  max-output-chars exec))
      ((equal command "create")
       (create-file ctx fs policy (%wire args "path")
                    (%optional args "file_text") exec))
      ((equal command "str_replace")
       (replace-in-file ctx fs policy (%wire args "path")
                        (%optional args "old_str") (%wire args "new_str") exec))
      ((equal command "insert")
       (insert-in-file ctx fs policy (%wire args "path")
                       (%optional args "insert_line") (%optional args "new_str") exec))
      (t nil))))

(alexandria:define-constant +command-description+ "The commands to run. Allowed options are: `view`, `create`, `str_replace`, `insert`."
  :test #'equalp
  :documentation "What the `command' parameter is described as, verbatim.")

(alexandria:define-constant +path-description+ "Absolute path to file or directory, e.g. `/repo/file.py` or `/repo`."
  :test #'equalp
  :documentation "What the `path' parameter is described as, verbatim.")

(alexandria:define-constant +file-text-description+ "Required string parameter of `create` command, with the content of the file to be created. A null placeholder is treated as omitted by commands that do not use this parameter."
  :test #'equalp
  :documentation "What the `file_text' parameter is described as, verbatim.")

(alexandria:define-constant +insert-line-description+ "Required integer parameter of `insert` command. The `new_str` will be inserted AFTER the line `insert_line` of `path`. A null placeholder is treated as omitted by commands that do not use this parameter."
  :test #'equalp
  :documentation "What the `insert_line' parameter is described as, verbatim.")

(alexandria:define-constant +new-str-description+ "Optional string parameter of `str_replace` command containing the new string (if omitted, no string will be added). Required string parameter of `insert` command containing the string to insert. A null placeholder is accepted only by commands that do not use this parameter."
  :test #'equalp
  :documentation "What the `new_str' parameter is described as, verbatim.")

(alexandria:define-constant +old-str-description+ "Required string parameter of `str_replace` command containing the string in `path` to replace. A null placeholder is treated as omitted by commands that do not use this parameter."
  :test #'equalp
  :documentation "What the `old_str' parameter is described as, verbatim.")

(alexandria:define-constant +view-range-description+ "Optional parameter of `view` command when `path` points to a file. If omitted or null, the full file is shown. If provided, the file will be shown in the indicated line number range, e.g. [11, 12] will show lines 11 and 12. Indexing at 1 to start. Setting `[start_line, -1]` shows all lines from `start_line` to the end of the file."
  :test #'equalp
  :documentation "What the `view_range' parameter is described as, verbatim.")

(defun %parameters-spec ()
  "The `str_replace_editor' parameter map, as the author value-schema DSL spells it."
  (list
   "command" (list "type" "string" "required" t
                   "enum" (vector "view" "create" "str_replace" "insert")
                   "description" +command-description+)
   "path" (list "type" "string" "required" t
                "description" +path-description+)
   "file_text" (list "oneOf" (vector (list "type" "string") (list "type" "null"))
                     "description" +file-text-description+)
   "insert_line" (list "oneOf" (vector (list "type" "integer") (list "type" "null"))
                       "description" +insert-line-description+)
   "new_str" (list "oneOf" (vector (list "type" "string") (list "type" "null"))
                   "description" +new-str-description+)
   "old_str" (list "oneOf" (vector (list "type" "string") (list "type" "null"))
                   "description" +old-str-description+)
   "view_range" (list "oneOf" (vector (list "type" "array" "items" (list "type" "integer"))
                                      (list "type" "null"))
                      "description" +view-range-description+)))

(defun editor-tool-definition (ctx fs policy max-output-chars description)
  "Build the registry-ready `str_replace_editor' definition for CTX over FS."
  (define-tool
   (list
    :name +tool-name+
    :description description
    :parameters (%parameters-spec)
    :output (list :schema (list "type" "string")
                  :render (lambda (args value)
                            (declare (ignore args))
                            (vector (list :type :text :text value))))
    :execute (lambda (args exec)
               (%execute ctx fs policy max-output-chars args exec))
    :present-call #'present-editor-call)))

;;; ---------------------------------------------------------------------------
;;; The native service
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-str-replace-editor-inject+
    (list +tool-runtime-service-name+ +fs-service-name+)
  :test #'equalp
  :documentation "The required services the original plugin declared, in its own order.

A list rather than a vector: the inject resolver reads a list as service names.
The native service takes the instances as constructor arguments; this constant is
the row's dependency spelling.  The sandbox-policy resolver is an optional
instance the hosted rule also passes, because the source resolved it per call and
only when the mounted filesystem confines.")

(defun register-str-replace-editor (ctx services config)
  "Register the `str_replace_editor' tool through CTX.

CTX is the registration context; SERVICES is the plist of the tool registry, the
filesystem, and the optional sandbox-policy resolver the composition supplies, so
no tool body looks a service up.  CONFIG is the raw deployment configuration,
resolved here before anything registers.  Answers the disposers, in registration
order, that withdraw what this call started."
  (dolist (key '(:tools :fs))
    (unless (getf services key)
      (error "tool-str-replace-editor: the ~a service was not supplied" key)))
  (let* ((config (resolve-tool-str-replace-editor-config config))
         (max-output-chars (or (getf config :max-output-chars) 16000))
         (description (or (getf config :description) +default-description+)))
    (unless (and (%safe-integer-p max-output-chars) (plusp max-output-chars))
      (error 'invalid-max-output-chars-error))
    (when (zerop (length (string-trim +whitespace+ description)))
      (error 'empty-description-error))
    (let ((policy (make-mutation-policy services)))
      (list (tool-runtime-register
             (getf services :tools)
             ctx
             (editor-tool-definition ctx (getf services :fs) policy
                                     max-output-chars description))))))

(define-service tool-str-replace-editor-service
    (:documentation
     "The model-facing `str_replace_editor' tool over the injected filesystem.

CONTEXT is the registration context; SERVICES is the plist of the tool registry,
the filesystem, and the optional sandbox-policy resolver the tool reads, so the
composition wires the dependencies instead of the tool looking them up.
ACTIVATE resolves the configuration, registers the tool, and keeps every disposer;
DEACTIVATE withdraws them in reverse order.")
  ((context :initarg :context :reader tool-str-replace-editor-service-context)
   (services :initarg :services :reader tool-str-replace-editor-service-services)
   (configuration :initarg :configuration :initform nil
                  :reader tool-str-replace-editor-service-configuration)
   (disposers :initform '() :accessor tool-str-replace-editor-service-disposers)))

(defmethod activate ((service tool-str-replace-editor-service))
  "Register the `str_replace_editor' tool.

The configuration is resolved first, so a deployment with an unusable cap
registers nothing at all."
  (setf (tool-str-replace-editor-service-disposers service)
        (register-str-replace-editor
         (tool-str-replace-editor-service-context service)
         (tool-str-replace-editor-service-services service)
         (tool-str-replace-editor-service-configuration service)))
  service)

(defmethod deactivate ((service tool-str-replace-editor-service))
  (dolist (dispose (reverse (tool-str-replace-editor-service-disposers service)))
    (funcall dispose))
  (setf (tool-str-replace-editor-service-disposers service) '())
  (values))
