;;;; read-target.lisp --- shared path resolution for the model-facing read tools
;;;;
;;;; Port of `fs/tool-fs/src/read-target.ts' and `fs/tool-fs/src/session-cwd.ts'.
;;;; The two are one file here because the session cwd's only consumer is the
;;;; resolution options, and upstream keeps them apart only to avoid a cycle.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A tool execution is a plist, so the agent is read structurally
;;;;     `exec.agent?.session.header.cwd' reads a property chain.  A Common Lisp
;;;;     tool execution is a plist whose `:AGENT' member is either a live AGENT
;;;;     object or the structural plist a test passes, so SESSION-CWD narrows both
;;;;     and the fs/observed actor carries the session plist the policy seam reads
;;;;     (see EIKONAL.HARNESS.FS.TOOL-STR-REPLACE-EDITOR for the same narrowing).
;;;;   `stat(target, exec.signal)' is positional
;;;;     The filesystem seam keeps the original's bare optional signal.

(in-package #:eikonal.harness.native.tool-fs)

;;; ---------------------------------------------------------------------------
;;; Reading the model's arguments
;;; ---------------------------------------------------------------------------

(defun %wire (object key)
  "KEY's value in the wire object OBJECT, or NIL when it is absent."
  (json-object-field object key))

(defun %stated-p (object key)
  "Whether OBJECT states KEY, whether or not its value is NIL."
  (nth-value 1 (json-object-field object key)))

(defun %nullish (value)
  "VALUE with the JSON null folded into NIL, the original's `value ?? fallback'."
  (if (json-null-p value) nil value))

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page)
  :test #'equalp
  :documentation "The characters the tools trim where the original calls `trim()'.")

(defun %blank-p (value)
  "Whether VALUE is not a string, or a string holding only whitespace."
  (or (not (stringp value))
      (zerop (length (string-trim +whitespace+ value)))))

(defun %basename (path)
  "PATH's final segment after the last POSIX or Windows separator."
  (let ((slash (max (or (position #\/ path :from-end t) -1)
                    (or (position #\\ path :from-end t) -1))))
    (subseq path (1+ slash))))

(defun %positive-integer (value name)
  "VALUE when it is a positive integer, else a refusal naming NAME.

A JSON `1.0' arrives as a double and the original's `Number.isInteger' accepts it;
the parameter layer above already reads it as an integer, so refusing it here would
make the tool reject an argument its own schema admitted."
  (unless (and (or (integerp value)
                   (and (floatp value) (= value (fround value))))
               (plusp value))
    (refusal "~a must be a positive integer" name))
  value)

(defun %execution-session (exec)
  "EXEC's session, from either a live agent or the structural plist a test passes."
  (let ((agent (execution-agent (execution-from-plist exec))))
    (cond ((typep agent 'agent) (agent-session agent))
          ((consp agent) (getf agent :session))
          (t nil))))

(defun session-cwd (exec)
  "The session workspace cwd for this call, or NIL when none applies.

Preserves the cwd's spelling, so the filesystem provider resolves parent
traversal and symlinks itself, exactly as the original does.  A live agent's
session is a real object; the structural plist a direct caller passes is narrowed
here rather than through the session seam's readers."
  (let ((agent (execution-agent (execution-from-plist exec))))
    (cond
      ((typep agent 'agent)
       (session-header-cwd (session-header (agent-session agent))))
      ((consp agent)
       (let ((session (getf agent :session)))
         (when (consp session)
           (getf (getf session :header) :cwd))))
      (t nil))))

(defun session-resolve-options (exec &optional policy-workspace-root)
  "Resolution options shared by all model-facing filesystem tools.

POLICY-WORKSPACE-ROOT, when supplied, is the resolved per-call root a mutation
carries; otherwise the session workspace applies.  The signal is always carried."
  (let ((cwd (or policy-workspace-root (session-cwd exec))))
    (append (when cwd (list :cwd cwd))
            (list :signal (execution-signal (execution-from-plist exec))))))

(defun %actor (exec)
  "EXEC as the opaque actor the `fs/*' events carry.

The observed-state policy's owner seam reads `:AGENT' as a session plist, while
the ambient tool execution carries a live AGENT object; the agent member is
therefore the session plist, and every other execution member stays as it is."
  (let* ((execution (execution-from-plist exec))
         (agent (execution-agent execution)))
    (if (typep agent 'agent)
        (list* :agent (list :session (agent-session agent))
               (execution-to-plist execution))
        (execution-to-plist execution))))

(defun %agent-options (exec)
  "EXEC's calling agent's options plist, or NIL."
  (let ((agent (execution-agent (execution-from-plist exec))))
    (cond ((typep agent 'agent) (agent-options agent))
          ((consp agent) (getf agent :options))
          (t nil))))

(defun %routed-config (exec)
  "The session's latest routed request config, or NIL."
  (let ((session (%execution-session exec)))
    (when (and session (not (consp session)))
      (let ((header (session-request-header session)))
        (when header (getf header :config))))))

(defun resolve-regular-read-target (ctx fs exec requested-path)
  "Resolve a model-supplied path, observe absence, and require a regular file.

CTX is the registration context the `fs/observed' event is emitted through, and
FS the injected filesystem the path resolves on.  Answers two values: the
resolved target plist and its single stat result.  Records an absence observation
and signals FS_NOT_FOUND for a missing file, and FS_NOT_REGULAR_FILE for anything
that is not a regular file."
  (let* ((target (file-system-resolve fs requested-path
                                      :cwd (session-cwd exec)
                                      :signal (execution-signal (execution-from-plist exec))))
         (info (file-system-stat fs target (execution-signal (execution-from-plist exec)))))
    (when (null info)
      (cordis:context-emit ctx 'fs/observed target (list :kind :absent) (%actor exec))
      (error (make-fs-error
              (format nil "cannot read \"~a\": not found" (fs-target-display-path target))
              +fs-not-found-code+)))
    (unless (eq (fs-info-type info) :file)
      (error (make-fs-error
              (format nil "cannot read \"~a\": not a regular file"
                      (fs-target-display-path target))
              +fs-not-regular-file-code+)))
    (values target info)))
