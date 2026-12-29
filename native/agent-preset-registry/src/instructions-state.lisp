;;;; state.lisp --- session-visible instruction state and reconciliation
;;;;
;;;; Port of @deepseek-ai/dsh-agent-instructions (src/state.ts).
;;;;
;;;; Differences from the original:
;;;;
;;;;   Reconciliation is synchronous
;;;;     `reconcileInstructionContext' returns a promise upstream because its
;;;;     probes and reads are asynchronous; here it answers its record directly.
;;;;   The version cache is a weak hash table
;;;;     `WeakMap<Session, Map<string, InstructionVersionState>>' becomes one
;;;;     `:weakness :key' table whose values are EQUAL tables keyed by scope.
;;;;   A change and a rendered item are still plists
;;;;     `AgentInstructionChange' is `(:ACTION … :SCOPE … :PATH … [:DIGEST …])'
;;;;     and a render item is `(:CHANGE … :FILE …)'.
;;;;   Version state, version update, and baseline state are objects
;;;;     `InstructionVersionState' carries PATH/VERSION/DIGEST/TRIMMED-DIGEST,
;;;;     `InstructionVersionUpdate' carries CHANGE/STATE, and
;;;;     `InstructionBaselineState' carries the two maps and their orders.
;;;;   A scope set is a hash table with a separate order
;;;;     The original iterates a `Set' in insertion order; a Common Lisp hash
;;;;     table has none, so the insertion order is kept beside it.

(in-package #:eikonal.harness.native.agent-instructions)

(alexandria:define-constant +plugin-name+ "agent-instructions"
  :test #'equalp
  :documentation "The plugin name attributed to a baseline message's source.")

;;; ---------------------------------------------------------------------------
;;; State records
;;; ---------------------------------------------------------------------------

(defclass instruction-version-state ()
  ((path :initarg :path :initform nil :reader instruction-version-state-path)
   (version :initarg :version :initform nil :reader instruction-version-state-version)
   (digest :initarg :digest :initform nil :reader instruction-version-state-digest)
   (trimmed-digest :initarg :trimmed-digest :initform nil
                   :reader instruction-version-state-trimmed-digest))
  (:documentation
   "The metadata cache entry for one instruction scope."))

(defun make-instruction-version-state (&key path version digest trimmed-digest)
  "Build one instruction version-state entry."
  (make-instance 'instruction-version-state
                 :path path :version version :digest digest
                 :trimmed-digest trimmed-digest))

(defclass instruction-version-update ()
  ((change :initarg :change :initform nil :reader instruction-version-update-change)
   (state :initarg :state :initform nil :reader instruction-version-update-state))
  (:documentation
   "One metadata-cache transition: CHANGE's scope takes STATE, or loses it when
STATE is NIL."))

(defun make-instruction-version-update (&key change state)
  "Build one instruction version-cache transition."
  (make-instance 'instruction-version-update :change change :state state))

(defclass instruction-baseline-state ()
  ((changes :initarg :changes :initform nil
            :reader instruction-baseline-state-changes)
   (changes-order :initarg :changes-order :initform nil
                  :reader instruction-baseline-state-changes-order)
   (versions :initarg :versions :initform nil
             :reader instruction-baseline-state-versions)
   (versions-order :initarg :versions-order :initform nil
                   :reader instruction-baseline-state-versions-order))
  (:documentation
   "The change map, version map, and insertion orders retained per baseline."))

(defun make-instruction-baseline-state (&key changes changes-order
                                             versions versions-order)
  "Build one baseline instruction state."
  (make-instance 'instruction-baseline-state
                 :changes changes
                 :changes-order changes-order
                 :versions versions
                 :versions-order versions-order))

;;; ---------------------------------------------------------------------------
;;; Messages
;;; ---------------------------------------------------------------------------

(defun agent-instructions-message (text)
  "Build the user-role message for a rendered baseline TEXT."
  (create-user-message (vector (list :type :text :text text))
                       (list :kind :agent-instructions)))

(defun %agent-instructions-hook (text changes)
  "Build the user-role reconciliation message for TEXT and its retained CHANGES."
  (create-user-message (vector (list :type :text :text text))
                       (list :kind :agent-instructions :form :instructions
                             :changes (coerce changes 'vector))))

;;; ---------------------------------------------------------------------------
;;; Reading a change out of a source
;;; ---------------------------------------------------------------------------

(defun %is-record (value)
  "Whether VALUE is a JSON object, the original's `isRecord'."
  (eikonal.harness.util.json:json-object-p value))

(defun %action-keyword (value)
  "VALUE as one of :SET, :REPLACE, or :REMOVE, or NIL when it is none."
  (cond ((eq value :set) :set)
        ((eq value :replace) :replace)
        ((eq value :remove) :remove)
        ((and (stringp value)
              (string-equal value "set")) :set)
        ((and (stringp value)
              (string-equal value "replace")) :replace)
        ((and (stringp value)
              (string-equal value "remove")) :remove)
        (t nil)))

(defun %workspace-instruction-changes (source)
  "The well-formed changes SOURCE carries, the original's `workspaceInstructionChanges'."
  (let ((changes '()))
    (dolist (value (coerce (or (getf source :changes) (vector)) 'list))
      (when (%is-record value)
        (let ((action (%action-keyword (getf value :action)))
              (scope (getf value :scope))
              (path (getf value :path))
              (digest (getf value :digest)))
          (when (and action
                     (stringp scope)
                     (stringp path)
                     (or (null (nth-value 1 (json-object-field value :digest)))
                         (stringp digest)))
            (push (list* :action action :scope scope :path path
                         (when (stringp digest) (list :digest digest)))
                  changes)))))
    (nreverse changes)))

(defun %agent-instructions-source-p (source)
  "Whether SOURCE is an agent-instructions source carrying a changes array."
  (and (%is-record source)
       (eq (getf source :kind) :agent-instructions)
       (vectorp (getf source :changes))))

(defun %same-instruction-change (a b)
  "Whether two changes are identical in action, scope, path, and digest."
  (and (eq (getf a :action) (getf b :action))
       (equal (getf a :scope) (getf b :scope))
       (equal (getf a :path) (getf b :path))
       (equal (getf a :digest) (getf b :digest))))

(defun %visible-instruction-changes (agent authority-messages)
  "The changes the session's surface and AUTHORITY-MESSAGES make visible.

Answers a record `(:MAP TABLE :ORDER SCOPES)': the scope-keyed table, and its
scopes in first-seen order."
  (let ((visible (make-hash-table :test #'equal))
        (order '()))
    (labels ((record (source)
               (when (%agent-instructions-source-p source)
                 (dolist (change (%workspace-instruction-changes source))
                   (let ((scope (getf change :scope)))
                     (unless (gethash scope visible)
                       (setf order (append order (list scope))))
                     (setf (gethash scope visible) change))))))
      (loop for seq across (surface-manager-nodes (session-surface (agent-session agent)))
            do (let ((event (session-at (agent-session agent) seq :decode t)))
                 (when (and event (eq (event-type event) :user/message))
                   (record (message-source (event-message event))))))
      (dolist (message authority-messages)
        (record (message-source message))))
    (list :map visible :order order)))

;;; ---------------------------------------------------------------------------
;;; Baseline state and the version cache
;;; ---------------------------------------------------------------------------

(defun baseline-instruction-state (files)
  "Convert retained baseline FILES into comparison and metadata-cache state.

Answers an INSTRUCTION-BASELINE-STATE carrying the change and version maps
with their insertion orders."
  (let ((changes (make-hash-table :test #'equal))
        (change-order '())
        (versions (make-hash-table :test #'equal))
        (version-order '()))
    (dolist (file files)
      (let* ((digest (instruction-content-sha1 (getf file :content)))
             (scope (instruction-scope-key (getf file :display-path)))
             (change (list :action :set :scope scope
                           :path (getf file :display-path) :digest digest)))
        (setf (gethash scope changes) change)
        (setf change-order (append change-order (list scope)))
        (when (getf file :version)
          (setf version-order (append version-order (list scope)))
          (setf (gethash scope versions)
                (make-instruction-version-state
                 :path (getf file :display-path)
                 :version (getf file :version)
                 :digest digest
                 :trimmed-digest (trimmed-instruction-digest
                                  (getf file :content)))))))
    (make-instruction-baseline-state
     :changes changes
     :changes-order change-order
     :versions versions
     :versions-order version-order)))

(defun instruction-version-cache ()
  "A fresh session-isolated metadata cache."
  (make-hash-table :test 'eq :weakness :key))

(defun %version-states-for (session cache)
  "SESSION's own scope state table in CACHE, created on first use."
  (or (gethash session cache)
      (setf (gethash session cache) (make-hash-table :test #'equal))))

(defun retained-instruction-version-updates (updates rendered-changes)
  "Keep only cache updates represented by a rendered change."
  (remove-if-not (lambda (update)
                   (some (lambda (change)
                           (%same-instruction-change
                            (instruction-version-update-change update)
                            change))
                         rendered-changes))
                 updates))

(defun apply-instruction-version-updates (session updates cache)
  "Apply metadata-cache transitions without retaining instruction prose."
  (when updates
    (let ((states (%version-states-for session cache)))
      (dolist (update updates)
        (let* ((change (instruction-version-update-change update))
               (scope (getf change :scope))
               (state (instruction-version-update-state update)))
          (if state
              (setf (gethash scope states) state)
              (remhash scope states))))
      (when (zerop (hash-table-count states))
        (remhash session cache)))))

;;; ---------------------------------------------------------------------------
;;; Reconciliation
;;; ---------------------------------------------------------------------------

(defun %relative-scope (project-root dir)
  "DIR relative to PROJECT-ROOT, `.` when they are the same."
  (let ((scope (relative-display project-root dir)))
    (if (zerop (length scope)) "." scope)))

(defun %scope-set-add (set order scope)
  "Add SCOPE to SET, appending it to ORDER when new."
  (unless (gethash scope set)
    (setf (gethash scope set) t)
    (setf order (append order (list scope))))
  order)

(defun reconcile-instruction-context (agent resolved version-cache file-system options)
  "Compare visible state with provider-visible files and render transitions.

Answers a record `(:CONTEXT MESSAGE :VERSION-UPDATES UPDATES)', or NIL when
unchanged or unavailable."
  (let* ((session (agent-session agent))
         (authority-messages (getf options :authority-messages))
         (scope-messages (getf options :scope-messages))
         (touched-paths (getf options :touched-paths))
         (include-baseline-scopes (getf options :include-baseline-scopes))
         (excluded-baseline-scopes (getf options :excluded-baseline-scopes))
         (signal (getf options :signal))
         (visible-changes (%visible-instruction-changes agent authority-messages))
         (effective (getf visible-changes :map))
         (effective-order (getf visible-changes :order))
         (cwd (normalize-path (or (session-header-cwd (session-header session))
                                  (namestring (uiop:getcwd)))))
         (project-root (or (getf options :project-root)
                           (find-project-root cwd (getf resolved :project-root-markers)
                                              file-system signal))))
    (let ((scopes (make-hash-table :test #'equal))
          (scope-order '())
          (baseline-scopes (make-hash-table :test #'equal))
          (baseline-order '()))
      (labels ((add-dir-scopes (target order directory)
                 (let ((order order))
                   (loop for candidate across (getf resolved :instruction-file-candidates)
                         do (setf order (%scope-set-add target order
                                                        (candidate-scope-key directory candidate))))
                   (loop for candidate across (getf resolved :local-instruction-file-candidates)
                         do (setf order (%scope-set-add target order
                                                        (candidate-scope-key directory candidate))))
                   order))
               (add-project-scopes (target order dir)
                 (add-dir-scopes target order (%relative-scope project-root dir))))
        (setf baseline-order (%scope-set-add baseline-scopes baseline-order
                                             (candidate-scope-key +user-global-directory+
                                                                  +user-global-file+)))
        (dolist (dir (ancestor-chain project-root cwd))
          (setf baseline-order (add-project-scopes baseline-scopes baseline-order dir)))
        (when include-baseline-scopes
          (dolist (scope baseline-order)
            (setf scope-order (%scope-set-add scopes scope-order scope))))
        (dolist (message scope-messages)
          (let ((source (message-source message)))
            (when (%agent-instructions-source-p source)
              (dolist (change (%workspace-instruction-changes source))
                (unless (and (not include-baseline-scopes)
                             (gethash (getf change :scope) baseline-scopes))
                  (setf scope-order (%scope-set-add scopes scope-order (getf change :scope))))))))
        (dolist (scope effective-order)
              (unless (and (not include-baseline-scopes)
                              (gethash scope baseline-scopes))
                   (multiple-value-bind (directory) (decode-scope-key scope)
                     (if (string= directory +user-global-directory+)
                         (setf scope-order (%scope-set-add
                                            scopes scope-order
                                            (candidate-scope-key +user-global-directory+
                                                                 +user-global-file+)))
                         (setf scope-order (add-dir-scopes scopes scope-order directory))))))
        (dolist (touched-path touched-paths)
          (dolist (dir (descendant-dirs-between cwd touched-path))
            (setf scope-order (add-project-scopes scopes scope-order dir)))))
      (let ((versions (%version-states-for session version-cache))
            (seen-absolute-paths (make-hash-table :test #'equal))
            (kept-trimmed-by-dir (make-hash-table :test #'equal))
            (items '())
            (version-updates '())
            (scopes-by-directory (make-hash-table :test #'equal))
            (directory-order '()))
        (labels ((register-kept-trimmed (directory digest)
                   (let ((digests (or (gethash directory kept-trimmed-by-dir)
                                      (setf (gethash directory kept-trimmed-by-dir)
                                            (make-hash-table :test #'equal)))))
                     (if (gethash digest digests)
                         t
                         (progn (setf (gethash digest digests) t) nil))))
                 (push-removal (scope path)
                   (let ((change (list :action :remove :scope scope :path path)))
                   (setf items (append items
                                         (list (list :change change
                                                     :file (list :absolute-path (format nil "removed:~a" scope)
                                                                 :display-path path
                                                                 :content "")))))
                     (setf version-updates
                           (append version-updates
                                   (list (make-instruction-version-update
                                          :change change)))))))
          (dolist (scope scope-order)
            (multiple-value-bind (directory) (decode-scope-key scope)
              (let ((existing (gethash directory scopes-by-directory)))
                (if existing
                    (setf (gethash directory scopes-by-directory)
                          (append existing (list scope)))
                    (progn
                      (setf (gethash directory scopes-by-directory) (list scope))
                      (setf directory-order (append directory-order (list directory))))))))
          (dolist (directory directory-order)
            (let ((directory-scopes (gethash directory scopes-by-directory)))
              (let ((probed-scopes '()))
                (dolist (scope directory-scopes)
                  (if (and excluded-baseline-scopes
                           (gethash scope baseline-scopes)
                           (gethash scope excluded-baseline-scopes))
                      (let ((previous (gethash scope effective)))
                        (if (or (null previous) (eq (getf previous :action) :remove))
                            (remhash scope versions)
                            (push-removal scope (getf previous :path))))
                      (push scope probed-scopes)))
                (setf probed-scopes (nreverse probed-scopes))
                (let ((item-start (length items))
                      (version-update-start (length version-updates))
                      (added-absolute-paths '())
                      (prior-versions (loop for scope in probed-scopes
                                            collect (cons scope (gethash scope versions)))))
                  (block directory-scopes-loop
                    (dolist (scope probed-scopes)
                      (block each-scope
                      (let ((previous (gethash scope effective))
                            (probe (probe-scope-instruction scope project-root resolved
                                                            file-system signal)))
                        (when (eq (getf probe :kind) :unavailable)
                          (unless (or (null previous) (eq (getf previous :action) :remove))
                            (setf items (subseq items 0 item-start))
                            (setf version-updates (subseq version-updates 0 version-update-start))
                            (dolist (pair prior-versions)
                              (if (cdr pair)
                                  (setf (gethash (car pair) versions) (cdr pair))
                                  (remhash (car pair) versions)))
                            (dolist (absolute-path added-absolute-paths)
                              (remhash absolute-path seen-absolute-paths))
                            (remhash directory kept-trimmed-by-dir)
                            (return-from directory-scopes-loop nil)))
                        (when (eq (getf probe :kind) :absent)
                          (if (or (null previous) (eq (getf previous :action) :remove))
                              (remhash scope versions)
                              (push-removal scope (getf previous :path)))
                          (return-from each-scope))
                        (let ((probed-file (getf probe :file)))
                          (when (gethash (getf probed-file :absolute-path) seen-absolute-paths)
                            (return-from each-scope))
                          (setf (gethash (getf probed-file :absolute-path) seen-absolute-paths) t)
                          (push (getf probed-file :absolute-path) added-absolute-paths)
                          (let ((cached (gethash scope versions)))
                            (when (and cached
                                       (equal (instruction-version-state-path cached)
                                              (getf probed-file :display-path))
                                       (equal (instruction-version-state-version cached)
                                              (getf probed-file :version))
                                       previous
                                       (not (eq (getf previous :action) :remove))
                                       (equal (getf previous :path)
                                              (instruction-version-state-path cached))
                                       (equal (getf previous :digest)
                                              (instruction-version-state-digest cached)))
                              (when (register-kept-trimmed
                                     directory
                                     (instruction-version-state-trimmed-digest cached))
                                (push-removal scope (getf previous :path)))
                              (return-from each-scope))
                            (let ((file (read-scope-instruction probed-file
                                                                (getf resolved :max-source-bytes)
                                                                file-system signal)))
                              (when (null file) (return-from each-scope))
                              (let ((current-digest (instruction-content-sha1 (getf file :content)))
                                    (trimmed-digest (trimmed-instruction-digest (getf file :content))))
                                (when (register-kept-trimmed directory trimmed-digest)
                                  (if (and previous (not (eq (getf previous :action) :remove)))
                                      (push-removal scope (getf previous :path))
                                      (remhash scope versions))
                                  (return-from each-scope))
                                (let ((next-version
                                        (make-instruction-version-state
                                         :path (getf file :display-path)
                                         :version (getf probed-file :version)
                                         :digest current-digest
                                         :trimmed-digest trimmed-digest)))
                                  (when (and previous
                                             (not (eq (getf previous :action) :remove))
                                             (equal (getf previous :path) (getf file :display-path))
                                             (equal (getf previous :digest) current-digest))
                                    (setf (gethash scope versions) next-version)
                                    (return-from each-scope))
                                  (let ((action (if (or (null previous)
                                                        (eq (getf previous :action) :remove))
                                                    :set :replace)))
                                    (let ((change (list :action action :scope scope
                                                        :path (getf file :display-path)
                                                        :digest current-digest)))
                                      (setf items (append items (list (list :change change :file file))))
                                      (setf version-updates
                                            (append version-updates
                                                    (list (make-instruction-version-update
                                                           :change change
                                                           :state next-version)))))))))))))))))))
        (when (null items)
          (return-from reconcile-instruction-context nil))
        (let ((rendered (render-instruction-changes items (getf resolved :max-bytes))))
          (when (or (zerop (length (getf rendered :text)))
                    (null (getf rendered :changes)))
            (return-from reconcile-instruction-context nil))
          (list :context (%agent-instructions-hook (getf rendered :text) (getf rendered :changes))
                :version-updates (retained-instruction-version-updates
                                  version-updates (getf rendered :changes)))))))))
