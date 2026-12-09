;;;; real-smoke.lisp --- five real-model turns against the standard tree.
;;;;
;;;;   DEEPSEEK_API_KEY=... sbcl --non-interactive --load eval/real-smoke.lisp
;;;;
;;;; The deterministic scenarios prove the plumbing; this proves the provider
;;;; path end to end: one standard-driver tree, five fresh agents, and a turn
;;;; each, with the answer, step count, wall time, token count, and tool names
;;;; printed.  It answers "does a real model still complete these turns" — not
;;;; "how good is the model"; the sample is five, not a benchmark.
;;;;
;;;; The approval answerer below stands in for the editor's "allow once" panel:
;;;; without it, a workspace-write session is fail-closed for write tools (which
;;;; is the production behavior, and would make three of these tasks refuse).
;;;; Nothing here is written into eval/recordings; run it as a smoke, not a
;;;; recording pass.

(cl:in-package #:cl-user)

(load (merge-pathnames "../tools/bootstrap.lisp" *load-truename*))

(unless (uiop:getenv "DEEPSEEK_API_KEY")
  (format t "~&REAL-SMOKE-SKIP DEEPSEEK_API_KEY is not set~%")
  (uiop:quit 0))

(handler-bind ((warning #'muffle-warning))
  (asdf:load-system "eikonal.harness.boot.standard-driver")
  (asdf:load-system "eikonal.harness.boot.turn"))

(defparameter *tasks*
  '(("read-one-file" . "读 README.md，告诉我第一行是什么。")
    ("edit-one-line" . "把 README.md 的第一行改成“hello”。")
    ("approval-once" . "写一个新文件 a.txt，内容 ok。")
    ("error-tool-result" . "读一个不存在的文件。")
    ("final-no-tool" . "直接回答，不要调用工具。"))
  "Five tasks drawn from eval/tasks.sexp that need no host fixture.")

(defun reset-workspace (dir)
  (ensure-directories-exist (merge-pathnames "README.md" dir))
  (with-open-file (stream (merge-pathnames "README.md" dir)
                          :direction :output :if-exists :supersede)
    (format stream "first line hello~%second line~%"))
  (let ((a (merge-pathnames "a.txt" dir)))
    (when (probe-file a) (delete-file a))))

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

(defun tool-calls (session)
  (loop for event across (eikonal.harness.native.session:session-events
                          session 0 nil :decode t)
        when (eq (eikonal.harness.native.session:event-type event) :tool/call)
          collect (getf (eikonal.harness.native.session:event-data event) :name)))

(defun first-line (path)
  (with-open-file (stream path :if-does-not-exist nil)
    (and stream (read-line stream nil ""))))

(defun check-task (id session dir)
  "The task's minimal expectation, as (VALUES OK DETAIL)."
  (let ((readme (first-line (merge-pathnames "README.md" dir)))
        (a (first-line (merge-pathnames "a.txt" dir)))
        (answer (eikonal.harness.boot.turn:session-answer session)))
    (cond
      ((string= id "read-one-file")
       (values (and (plusp (length answer))
                    (equal "first line hello" readme))
               (format nil "readme=~s answer=~d chars" readme (length answer))))
      ((string= id "edit-one-line")
       (values (equal "hello" readme) (format nil "readme=~s" readme)))
      ((string= id "approval-once")
       (values (equal "ok" a) (format nil "a.txt=~s" a)))
      ((string= id "error-tool-result")
       (values t (format nil "tools=~s" (tool-calls session))))
      ((string= id "final-no-tool")
       (values (null (tool-calls session))
               (format nil "tools=~s" (tool-calls session))))
      (t (values t "")))))

(let* ((root (uiop:getcwd))
       (workspace (namestring (merge-pathnames "dsh-real-smoke/work/"
                                               (uiop:temporary-directory))))
       (home (namestring (merge-pathnames "dsh-real-smoke/home/"
                                          (uiop:temporary-directory)))))
  (ensure-directories-exist (merge-pathnames "x" workspace))
  (ensure-directories-exist (merge-pathnames "x" home))
  (let ((config (eikonal.harness.boot.standard-driver:resolve-config
                 (list :workspace workspace :home home
                       :permission-mode "workspace-write"
                       :provider "deepseek-official" :model "deepseek-flash"))))
    (multiple-value-bind (host tree)
        (eikonal.harness.boot.standard-driver:boot-tree config)
      (declare (ignore tree))
      (unwind-protect
           (progn
             (eikonal.harness.native.host:context-on
              host 'approval/request
              (lambda (request next)
                (declare (ignore request next))
                :allowed-once))
             (let ((failed 0))
               (dolist (task *tasks*)
                 (let* ((id (car task))
                        (prompt (cdr task))
                        (dir (namestring (merge-pathnames
                                          (format nil "~a/" id) workspace))))
                   (ensure-directories-exist (merge-pathnames "x" dir))
                   (reset-workspace dir)
                   (multiple-value-bind (agent session-id dispose)
                       (eikonal.harness.boot.turn:create-agent host config dir)
                     (declare (ignore session-id))
                     (unwind-protect
                          (let ((start (get-internal-real-time)))
                            (multiple-value-bind (session reason metrics)
                                (eikonal.harness.boot.turn:run-turn
                                 agent prompt :max-steps 8 :max-wall-ms 120000)
                              (multiple-value-bind (ok detail)
                                  (check-task id session dir)
                                (unless (and ok
                                             (eq (getf (getf reason :reason) :kind)
                                                 :completed))
                                  (incf failed))
                                (format t "~&REAL-SMOKE ~a ~:[FAIL~;PASS~] steps=~d wall-ms=~d tokens=~d tools=~a ~a~%"
                                        id ok (getf metrics :steps)
                                        (round (* 1000 (- (get-internal-real-time) start))
                                               internal-time-units-per-second)
                                        (usage-tokens session)
                                        (format nil "~{~a~^,~}" (tool-calls session))
                                        detail))))
                       (handler-case (funcall dispose)
                         (error (condition) (declare (ignore condition)) nil))))))
               (format t "~&REAL-SMOKE-TOTAL tasks=~d failed=~d~%"
                       (length *tasks*) failed)
               (uiop:quit (if (zerop failed) 0 1))))
        (handler-case (eikonal.harness.native.host:dispose-context host)
          (error (condition) (declare (ignore condition)) nil))))))
