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

(defun usage-tokens (session)
  (let ((tokens 0))
    (loop for event across (eikonal.harness.native.session:session-events
                            session 0 nil :decode t)
          for data = (eikonal.harness.native.session:event-data event)
          when (and (eq (eikonal.harness.native.session:event-type event)
                        :assistant/message)
                    (getf data :usage))
            do (incf tokens (+ (or (getf (getf data :usage) :input-tokens) 0)
                               (or (getf (getf data :usage) :output-tokens) 0))))
    tokens))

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

(format t "~&AB-META ~a~%"
        (eikonal.harness.util.json:json-stringify
         (list :runner "eikonal"
               :model "deepseek-flash"
               :provider "deepseek-official"
               :harness-commit (ab-git-commit)
               :dsh-version (ab-dsh-version)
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
           (loop for index from 0 below (length tasks)
                 for task = (aref tasks index)
                 for id = (field task "id")
                 for dir = (namestring (merge-pathnames
                                        (format nil "~a/" id) workspace))
                 do (reset-dir dir)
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
                           (let ((start (get-internal-real-time)))
                             (multiple-value-bind (session reason metrics)
                                 (eikonal.harness.boot.turn:run-turn
                                  agent (field task "prompt")
                                  :max-steps 12 :max-wall-ms 180000)
                               (multiple-value-bind (tools errors)
                                   (event-summary session)
                                 (let* ((answer (eikonal.harness.boot.turn:session-answer session))
                                        (pass (and (turn-completed-p reason)
                                                   (check task dir answer tools)))
                                        (result (list :id id :pass (if pass t nil)
                                                      :steps (getf metrics :steps)
                                                      :wall-ms (round
                                                                (* 1000 (- (get-internal-real-time) start))
                                                                internal-time-units-per-second)
                                                      :tokens (usage-tokens session)
                                                      :tool-errors errors
                                                      :tools tools
                                                      :answer (one-line answer 240))))
                                   (format t "~&AB-EIKONAL ~a~%"
                                           (eikonal.harness.util.json:json-stringify result))))))
                        (handler-case (funcall dispose)
                          (error (condition) (declare (ignore condition)) nil)))))
           (format t "~&AB-EIKONAL-DONE~%"))
      (handler-case (eikonal.harness.native.host:dispose-context host)
        (error (condition) (declare (ignore condition)) nil)))))
