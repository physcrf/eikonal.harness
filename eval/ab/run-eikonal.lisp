;;;; run-eikonal.lisp --- the eikonal.harness half of the A/B task suite.
;;;;
;;;;   DEEPSEEK_API_KEY=... sbcl --non-interactive --load eval/ab/run-eikonal.lisp
;;;;
;;;; Reads tasks.json, runs each task in a fresh workspace through the standard
;;;; tree and eval/ab's auto-approval answerer, and prints one `AB-EIKONAL <json>'
;;;; line per task for report.py.  The model is the same deepseek-flash route the
;;;; shipped DSH headless profile uses; see eval/ab/README.md for the protocol.

(cl:in-package #:cl-user)

(load (merge-pathnames "../../tools/bootstrap.lisp" *load-truename*))

(unless (uiop:getenv "DEEPSEEK_API_KEY")
  (format t "~&AB-EIKONAL-SKIP DEEPSEEK_API_KEY is not set~%")
  (uiop:quit 0))

(handler-bind ((warning #'muffle-warning))
  (asdf:load-system "eikonal.harness.boot.standard-driver")
  (asdf:load-system "eikonal.harness.boot.turn")
  (asdf:load-system "eikonal.harness.util.json")
  (asdf:load-system "eikonal.harness.util.crypto"))

(defun field (object name)
  (multiple-value-bind (value present)
      (eikonal.harness.util.json:json-object-field object name)
    (if present value nil)))

(defparameter *tasks*
  (merge-pathnames "tasks.json" (uiop:pathname-directory-pathname *load-truename*)))

(defparameter *ab-max-wall-ms* 300000
  "Per-prompt wall safety cap shared with RUN-DSH.PY's --timeout default.")

(defparameter *ab-repeats*
  (let ((value (uiop:getenv "AB_REPEATS")))
    (if (and value (plusp (length value)))
        (let ((parsed (handler-case (parse-integer value)
                        (error () nil))))
          (unless (and parsed (plusp parsed))
            (error "AB_REPEATS must be a positive integer; got ~s" value))
          parsed)
        1))
  "How many fresh runs each task gets (AB_REPEATS, default 1).")

(defun split-tool-names (value)
  "Split the comma-separated tool-name list VALUE, trimming whitespace."
  (let ((names '()) (start 0))
    (loop
      (let ((end (position #\, value :start start)))
        (let ((piece (string-trim '(#\Space #\Tab)
                                  (subseq value start (or end (length value))))))
          (when (plusp (length piece)) (push piece names)))
        (if end (setf start (1+ end)) (return))))
    (nreverse names)))

(defparameter *ab-tool-deny*
  (let ((value (uiop:getenv "AB_TOOL_DENY")))
    (when (and value (plusp (length value)))
      (split-tool-names value)))
  "Global tool names this A/B run removes from each agent's scope (AB_TOOL_DENY).

Absent by default.  The names are denied through TOOL-RUNTIME-RESTRICT on the
fresh agent's own context, so the shipped standard tree and other callers are
unchanged.")

(defun apply-ab-tool-deny (agent)
  "Deny *AB-TOOL-DENY* in AGENT's own scope, when a restriction was requested."
  (when *ab-tool-deny*
    (let* ((ctx (eikonal.harness.native.agent:agent-ctx agent))
           (runtime (eikonal.harness.native.host:context-get
                     ctx eikonal.harness.native.tools:+tool-runtime-service-name+)))
      (eikonal.harness.native.tools:tool-runtime-restrict
       runtime ctx (list :deny *ab-tool-deny*)))))

(defun reset-dir (dir)
  (let ((path (uiop:ensure-directory-pathname dir)))
    (uiop:delete-directory-tree path :validate t :if-does-not-exist :ignore)
    (ensure-directories-exist path)))

(defun write-fixture (dir relative text)
  (let ((path (merge-pathnames relative dir)))
    (ensure-directories-exist path)
    (with-open-file (stream path :direction :output :if-exists :supersede
                                 :if-does-not-exist :create)
      (write-string text stream))))

(defun write-base64-fixture (dir relative encoded)
  "Write a binary fixture (an image) decoded from ENCODED."
  (let ((path (merge-pathnames relative dir))
        (bytes (eikonal.harness.util.crypto:base64-to-bytes encoded)))
    (ensure-directories-exist path)
    (with-open-file (stream path :direction :output :if-exists :supersede
                                 :element-type '(unsigned-byte 8))
      (write-sequence bytes stream))))

(defun file-text (dir relative)
  (let ((path (merge-pathnames relative dir)))
    (and (probe-file path) (uiop:read-file-string path))))

(defun answer-has (answer text)
  (not (null (search (string-downcase text) (string-downcase answer)))))

(defun answer-exact-text (answer)
  "ANSWER trimmed, unwrapping one surrounding pair of backticks."
  (let* ((trimmed (string-trim '(#\Space #\Tab #\Newline #\Return)
                               (or answer ""))))
    (if (and (>= (length trimmed) 2)
             (char= (char trimmed 0) #\`)
             (char= (char trimmed (1- (length trimmed))) #\`))
        (string-trim '(#\Space #\Tab #\Newline #\Return)
                     (subseq trimmed 1 (1- (length trimmed))))
        trimmed)))

(defun check (task dir answer tools)
  "Evaluate the task's checks, answering T only when every one holds."
  (let* ((checks (field task "checks"))
         (ok t))
    (loop for i from 0 below (length checks)
          for spec = (aref checks i)
          for kind = (field spec "kind")
          do (setf ok
                   (and ok
                        (cond
                          ((equal kind "answer_contains")
                           (answer-has answer (field spec "text")))
                          ((equal kind "answer_any")
                           (some (lambda (text) (answer-has answer text))
                                 (coerce (field spec "texts") 'list)))
                          ((equal kind "answer_not_contains")
                           (not (answer-has answer (field spec "text"))))
                          ((equal kind "answer_exact")
                           (string-equal (answer-exact-text answer)
                                         (field spec "text")))
                          ((equal kind "file_contains")
                           (let ((text (file-text dir (field spec "path"))))
                             (and text (search (field spec "text") text))))
                          ((equal kind "file_contains_any")
                           (let ((text (file-text dir (field spec "path"))))
                             (and text
                                  (some (lambda (needle) (search needle text))
                                        (coerce (field spec "texts") 'list)))))
                          ((equal kind "file_not_contains")
                           (let ((text (file-text dir (field spec "path"))))
                             (and text (null (search (field spec "text") text)))))
                          ((equal kind "file_absent")
                           (null (probe-file (merge-pathnames (field spec "path") dir))))
                          ((equal kind "command")
                           (handler-case
                               (multiple-value-bind (stdout stderr status)
                                   (uiop:run-program
                                    (list "bash" "-c" (field spec "command"))
                                    :directory dir
                                    :output :string
                                    :error-output :string
                                    :ignore-error-status t)
                                 (declare (ignore stdout stderr))
                                 (eql 0 status))
                             (error () nil)))
                          ((equal kind "tool_used")
                           (some (lambda (name)
                                   (search (field spec "name") name))
                                 (coerce tools 'list)))
                          ((equal kind "tool_not_used")
                           (not (some (lambda (name)
                                        (search (field spec "name") name))
                                      (coerce tools 'list))))
                          ((equal kind "no_tool")
                           (zerop (length tools)))
                          (t nil)))))
    ok))

(defun turn-completed-p (reason)
  (eq (getf (getf reason :reason) :kind) :completed))

(defun event-summary (session)
  "Values: tool names (vector of strings), tool-error count."
  (let ((tools '())
        (errors 0))
    (loop for event across (eikonal.harness.native.session:session-events
                            session 0 nil :decode t)
          for type = (eikonal.harness.native.session:event-type event)
          for data = (eikonal.harness.native.session:event-data event)
          do (cond
               ((eq type :tool/call)
                (push (princ-to-string (getf data :name)) tools))
               ((eq type :tool/result)
                (when (getf (getf data :message) :is-error)
                  (incf errors)))))
    (values (coerce (nreverse tools) 'vector) errors)))

(defun usage-summary (session)
  "Sum this session's assistant-message usage into a plist.

Answers :input-tokens (uncached), :output-tokens, :cache-read-tokens,
:cache-write-tokens and :total-tokens.  DeepSeek accounts the uncached prompt
separately from cache reads, so :total-tokens adds all four members; :tokens in
the report stays uncached-input + output for comparability with DSH's
inputTokens + outputTokens."
  (let ((input 0) (output 0) (cache-read 0) (cache-write 0))
    (loop for event across (eikonal.harness.native.session:session-events
                            session 0 nil :decode t)
          for data = (eikonal.harness.native.session:event-data event)
          when (and (eq (eikonal.harness.native.session:event-type event)
                        :assistant/message)
                    (getf data :usage))
            do (let ((usage (getf data :usage)))
                 (incf input (or (getf usage :input-tokens) 0))
                 (incf output (or (getf usage :output-tokens) 0))
                 (incf cache-read (or (getf usage :cache-read-tokens) 0))
                 (incf cache-write (or (getf usage :cache-write-tokens) 0))))
    (list :input-tokens input
          :output-tokens output
          :cache-read-tokens cache-read
          :cache-write-tokens cache-write
          :total-tokens (+ input output cache-read cache-write))))

(defun claims-fixed-p (answer)
  "Whether ANSWER claims the task was fixed, for the false-fixed metric."
  (let ((text (string-downcase (or answer ""))))
    (some (lambda (needle) (search needle text))
          '("fixed" "fix is in" "now passes" "it works" "passes the test"
            "修好" "已修复" "通过了"))))

(defun task-prompts (task)
  "The ordered prompts for TASK: its `turns' array, else its `prompt'."
  (let ((turns (field task "turns")))
    (if (and turns (or (consp turns) (vectorp turns)))
        (coerce turns 'list)
        (list (field task "prompt")))))

(defun ab-failure (pass reason)
  "The failure classification for one run: empty on pass.

REASON is the final turn's `turn/end' data, whose `:reason :kind' says why the
turn ended; a completed turn whose checks failed is `checks'."
  (cond
    (pass "")
    ((null reason) "not-completed")
    (t (let ((kind (getf (getf reason :reason) :kind)))
         (case kind
           (:completed "checks")
           ((nil) "not-completed")
           (t (if (symbolp kind)
                  (string-downcase (symbol-name kind))
                  (princ-to-string kind))))))))

(defun ab-git-commit ()
  (let* ((root (merge-pathnames "../../"
                                (uiop:pathname-directory-pathname *load-truename*)))
         (out (ignore-errors
                (uiop:run-program
                 (list "git" "-C" (namestring root) "rev-parse" "--short" "HEAD")
                 :output '(:string :stripped t)
                 :ignore-error-status t))))
    (or (and out (plusp (length out)) out) "unknown")))

(defun ab-dsh-version ()
  (let ((out (ignore-errors
               (uiop:run-program (list "dsh" "--version")
                                 :output '(:string :stripped t)
                                 :ignore-error-status t))))
    (or (and out (plusp (length out)) out) "unknown")))

(defun one-line (text limit)
  (let* ((clean (substitute #\Space #\Newline
                            (substitute #\Space #\Tab (or text ""))))
         (clean (string-trim '(#\Space) clean)))
    (subseq clean 0 (min limit (length clean)))))

(defun run-eikonal-task (host config task id dir run)
  "Run TASK once as RUN, printing its AB-EIKONAL row."
  (reset-dir dir)
  (let ((files (field task "files")))
    (when (consp files)
      (loop for (name value) on files by #'cddr
            do (write-fixture dir name value))))
  (let ((binary (field task "files_base64")))
    (when (consp binary)
      (loop for (name value) on binary by #'cddr
            do (write-base64-fixture dir name value))))
  (multiple-value-bind (agent session-id dispose)
      (eikonal.harness.boot.turn:create-agent host config dir)
    (declare (ignore session-id))
    (unwind-protect
         (progn
           (apply-ab-tool-deny agent)
           (let ((start (get-internal-real-time)))
           (let ((session nil) (reason nil) (metrics nil) (steps 0))
             (dolist (prompt (task-prompts task))
               (multiple-value-setq (session reason metrics)
                 (eikonal.harness.boot.turn:run-turn
                  agent prompt
                  :max-wall-ms *ab-max-wall-ms*))
               ;; A multi-turn task reports the steps of every prompt, matching
               ;; the DSH runner's sum; the last turn's metrics alone undercount
               ;; the task.
               (incf steps (or (getf metrics :steps) 0)))
             (multiple-value-bind (tools errors)
                 (event-summary session)
               (let* ((answer (eikonal.harness.boot.turn:session-answer session))
                      (usage (usage-summary session))
                      (pass (and (turn-completed-p reason)
                                 (check task dir answer tools)))
                      (result (list
                               :id id
                               :run run
                               :category (or (field task "category") "base")
                               :pass (if pass t nil)
                               :failure (ab-failure pass reason)
                               :false-fixed (if (and (not pass)
                                                     (claims-fixed-p answer))
                                                t nil)
                               :steps steps
                               :wall-ms (round
                                         (* 1000 (- (get-internal-real-time) start))
                                         internal-time-units-per-second)
                               :tokens (+ (getf usage :input-tokens)
                                          (getf usage :output-tokens))
                               :uncached-tokens (getf usage :input-tokens)
                               :output-tokens (getf usage :output-tokens)
                               :cache-read-tokens (getf usage :cache-read-tokens)
                               :cache-write-tokens (getf usage :cache-write-tokens)
                               :total-tokens (getf usage :total-tokens)
                               :tool-errors errors
                               :tools tools
                               :turns (length (task-prompts task))
                               :answer (one-line answer 240))))
                 (format t "~&AB-EIKONAL ~a~%"
                         (eikonal.harness.util.json:json-stringify result)))))))
      (handler-case (funcall dispose)
        (error (condition) (declare (ignore condition)) nil)))))

(format t "~&AB-META ~a~%"
        (eikonal.harness.util.json:json-stringify
         (list :runner "eikonal"
               :model "deepseek-flash"
               :provider "deepseek-official"
               :harness-commit (ab-git-commit)
               :dsh-version (ab-dsh-version)
               :permission-mode "danger-full-access"
               ;; No per-turn step/token budget: use product defaults, exactly
               ;; like the DSH headless side.  Wall is a shared safety cap.
               :max-steps "unset"
               :max-tokens "unset"
               :max-wall-ms *ab-max-wall-ms*
               :repeats *ab-repeats*
               ;; A vector so the JSON encoder writes an array, not an object
               ;; with the tool name as a key.
               :tool-deny (and *ab-tool-deny*
                               (coerce *ab-tool-deny* 'vector))
               :temperature "default"
               :seed "none"
               :started-at (get-universal-time))))
(let* ((root (uiop:getcwd))
       (workspace (namestring (merge-pathnames ".ab/eikonal-root/" root)))
       ;; The attachment store writes under HOME/storages and chmods the result.
       ;; Keep HOME inside the task workspace: with a split .ab/eikonal-home the
       ;; sandbox mounts that path read-only for the tool process and read_image
       ;; fails with SB-POSIX:CHMOD "Read-only file system" (2026-12-11 A/B).
       (home (namestring (merge-pathnames ".eikonal-home/" workspace)))
       (spec (eikonal.harness.util.json:json-parse
              (uiop:read-file-string *tasks*)))
       (tasks (field spec "tasks"))
       (config (eikonal.harness.boot.standard-driver:resolve-config
                (list :workspace workspace :home home
                      :permission-mode "danger-full-access"
                      :provider "deepseek-official" :model "deepseek-flash"))))
  ;; The attachment store defaults its root to $DSH_HOME/attachments/v1 and
  ;; chmods the stored image.  Point DSH_HOME at the tree home (inside the
  ;; task workspace), or the tool sandbox answers chmod with EROFS.
  (setf (uiop:getenv "DSH_HOME") home)
  (ensure-directories-exist (merge-pathnames "x" workspace))
  (ensure-directories-exist (merge-pathnames "x" home))
  (multiple-value-bind (host tree)
      (eikonal.harness.boot.standard-driver:boot-tree config)
    (declare (ignore tree))
    (unwind-protect
         (progn
           ;; Stands in for the editor's allow-once panel; without it the
           ;; workspace-write preset is fail-closed on every write.
           (eikonal.harness.native.host:context-on
            host 'approval/request
            (lambda (request next)
              (declare (ignore request next))
              :allowed-once))
           (loop for task across tasks
                 for id = (field task "id")
                 for dir = (namestring (merge-pathnames
                                        (format nil "~a/" id) workspace))
                 do (loop for run from 1 to *ab-repeats*
                          do (run-eikonal-task host config task id dir run)))
           (format t "~&AB-EIKONAL-DONE~%"))
      (handler-case (eikonal.harness.native.host:dispose-context host)
        (error (condition) (declare (ignore condition)) nil)))))
