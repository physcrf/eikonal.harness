;;;; run-real.lisp --- run the RH1 tasks with a real model and capture traces.
;;;;
;;;; Requires DEEPSEEK_API_KEY in the environment.  The key is never printed or
;;;; written.  A tree is booted once, then each task gets a fresh agent over a
;;;; reset scratch workspace.  Recordings are structural (no prompts, no secrets)
;;;; and replay.lisp consumes them.

(asdf:load-system "eikonal.harness.boot.standard-driver")
(asdf:load-system "eikonal.harness.boot.turn")

(in-package #:cl-user)

(defparameter +dir+
  (make-pathname :name nil :type nil :defaults *load-truename*))
(defun path (name) (merge-pathnames name +dir+))
(defun env (name) (uiop:getenv name))

(defun load-tasks ()
  (with-open-file (s (path "tasks.sexp"))
    (let ((*read-eval* nil)) (read s))))

(defun reset-workspace (dir)
  (ensure-directories-exist (merge-pathnames "README.md" dir))
  (with-open-file (s (merge-pathnames "README.md" dir)
                     :direction :output :if-exists :supersede)
    (format s "first line hello~%second line~%"))
  (handler-case (progn (delete-file (merge-pathnames "a.txt" dir))) (error (condition) (declare (ignore condition)) nil)))

(defun tool-name (name)
  (let ((s (string-downcase (string name))))
    (cond ((member s '("read" "read-file") :test #'string=) :read-file)
          ((member s '("write" "write-file") :test #'string=) :write-file)
          ((member s '("edit" "apply-patch") :test #'string=) :edit)
          ((member s '("bash" "shell" "run") :test #'string=) :bash)
          (t (intern (string-upcase (substitute #\- #\_ s)) :keyword)))))

(defun reason-kind (data)
  (let* ((reason (getf data :reason))
         (kind (and (listp reason) (getf reason :kind))))
    kind))

(defun file-events (dir)
  (loop for file in (directory (merge-pathnames "*.md" dir))
        append (list (list :event :file
                           :path (file-namestring file)
                           :content (uiop:read-file-string file)))
        into events
        append (loop for file in (directory (merge-pathnames "*.txt" dir))
                     collect (list :event :file
                                   :path (file-namestring file)
                                   :content (uiop:read-file-string file)))
        into more
        finally (return (append events more))))

(defun structural-events (session dir)
  (let ((events (eikonal.harness.native.session:session-events session 0 nil :decode t))
        (out '()))
    (loop for event across events
          for type = (eikonal.harness.native.session:event-type event)
          for data = (eikonal.harness.native.session:event-data event)
          do (cond
               ((eq type :tool/call)
                (push (list :event :tool-call :name (tool-name (getf data :name))) out))
               ((eq type :tool/result)
                (let ((message (getf data :message)))
                  (when (and (listp message) (getf message :is-error))
                    (push (list :event :tool-result :is-error t) out))))
               ((eq type :approval/asked)
                (push (list :event :approval/asked) out))
               ((eq type :turn/end)
                (let* ((kind (reason-kind data))
                       (budget (getf (getf data :reason) :budget)))
                  (push (list :event :turn/end :kind (or budget kind)) out)
                  (push (list :event :turn/status
                              :status (case kind
                                        (:completed :complete)
                                        (:cancelled :cancelled)
                                        (t (or kind :error))))
                        out)))
               (t
                (push (list* :event :raw :type type
                             (when (listp data)
                               (loop for (key value) on data by #'cddr
                                     when (member key '(:phase :code :kind :name
                                                       :status :section :preset
                                                       :mode :outcome))
                                       append (list key value))))
                      out))))
    (append (nreverse out) (file-events dir))))

(defun run-one (host config id prompt)
  (let* ((dir (path (format nil ".eval-work/~a/" id)))
         (dir (pathname (format nil "~a/" (namestring dir)))))
    (ensure-directories-exist dir)
    (reset-workspace dir)
    (multiple-value-bind (agent session-id dispose)
        (eikonal.harness.boot.turn:create-agent host config (namestring dir))
      (declare (ignore session-id))
      (unwind-protect
           (progn
             (multiple-value-bind (session reason metrics)
                 (eikonal.harness.boot.turn:run-turn
                  agent prompt
                  :max-steps (if (string= id "tool-budget") 2 12)
                  :max-wall-ms (cond ((string= id "wall-budget") 1)
                                     (t 180000))
                  :max-tokens (when (string= id "token-budget") 100)
                  :max-cost (when (string= id "cost-budget") 0))
               (declare (ignore reason metrics))
               (let ((events (structural-events session dir)))
                 (ensure-directories-exist (path "recordings/"))
                 (with-open-file (s (path (format nil "recordings/~(~a~).sexp" id))
                                    :direction :output :if-exists :supersede)
                   (let ((*print-pretty* t)) (prin1 events s) (terpri s)))
                 (format t "~&RUN ~a events=~d~%" id (length events))))
        (handler-case (progn (funcall dispose)) (error (condition) (declare (ignore condition)) nil)))))))

(defun main ()
  (unless (env "DEEPSEEK_API_KEY")
    (error "DEEPSEEK_API_KEY is not set"))
  (let* ((all (load-tasks))
         (start (or (handler-case (progn (parse-integer (env "RH1_START"))) (error (condition) (declare (ignore condition)) nil)) 0))
         (limit (handler-case (progn (parse-integer (or (env "RH1_LIMIT") "40"))) (error (condition) (declare (ignore condition)) nil)))
         (end (min (length all) (+ start (or limit (length all)))))
         (tasks (subseq all (min start (length all)) end))
         (workspace (namestring (path ".eval-workspace/")))
         (home (namestring (path ".eval-home/")))
         (config (eikonal.harness.boot.standard-driver:resolve-config
                  (list :workspace workspace :home home
                        :permission-mode "workspace-write"
                        :provider "deepseek-official"
                        :model "deepseek-flash"))))
    (ensure-directories-exist (path ".eval-workspace/"))
    (ensure-directories-exist (path ".eval-home/"))
    (multiple-value-bind (host tree)
        (eikonal.harness.boot.standard-driver:boot-tree config)
      (declare (ignore tree))
      (dolist (task tasks)
        (format t "~&TASK ~a~%" (getf task :id))
        (handler-case
            (run-one host config (string-downcase (symbol-name (getf task :id)))
                     (getf task :prompt))
          (error (condition)
            (format t "~&TASK-ERROR ~a ~a~%" (getf task :id) condition))))
      (handler-case (progn (eikonal.harness.native.host:dispose-context host)) (error (condition) (declare (ignore condition)) nil)))))

(main)
