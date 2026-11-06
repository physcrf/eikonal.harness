;;;; suite.lisp --- the test suite, its fixtures, and its entry point

(in-package #:cordis-logger-console/tests)

(def-suite logger-console-suite
  :description "Common Lisp port of the cordis console logger exporter.")

(in-suite logger-console-suite)

(defvar *last-exporter* nil
  "The exporter a fixture built, so a test can send a second message to it.")

(defun console-context ()
  "A root context with its logging service, which is where an exporter registers."
  (make-context))

(defun console-exporter (&optional config)
  "Build an exporter on a fresh context and remember it.

The default config carries no timestamp, so an assertion is about the line under
test rather than about the hour the suite runs at.  The default is appended, not
prepended, so a caller's own `:SHOW-TIME` is the one that is read."
  (setf *last-exporter* (make-console-exporter (console-context)
                                               (append config (list :show-time "")))))

(defun a-message (&key (ts 0) (name "app") (type :info) (args '("hello")))
  "A log message as the logging service would hand one to an exporter."
  (make-message :ts ts :name name :type type :args args))

(defun render (message &optional exporter)
  "The line EXPORTER writes for MESSAGE, captured from the standard output."
  (let ((*standard-output* (make-string-output-stream)))
    (funcall (exporter-export-fn (or exporter *last-exporter*)) message)
    (get-output-stream-string *standard-output*)))

(defun strip-escapes (text)
  "TEXT with every ANSI sequence removed, so a test can compare what a reader sees.

The colour codes are real characters in the line, so any assertion about the
column a field lands in has to look past them."
  (with-output-to-string (out)
    (loop with index = 0
          while (< index (length text))
          do (if (char= (char text index) #\Escape)
                 (let ((end (position #\m text :start index)))
                   (setf index (if end (1+ end) (length text))))
                 (progn (write-char (char text index) out)
                        (incf index))))))

(defun run-tests ()
  "Run the whole suite and report.

Signals an error when anything failed, so `asdf:test-system` and a
non-interactive SBCL run both report the failure through their exit status."
  (let* ((results (run 'logger-console-suite))
         (passed (results-status results)))
    (explain! results)
    (format t "~&~:[FAILED~;PASSED~]: cordis-logger-console Common Lisp port~%" passed)
    (unless passed
      (error "cordis-logger-console test suite failed"))
    t))

(test lifecycle-plugin-registers-and-releases-its-exporter
  (let* ((ctx (console-context))
         (service (context-logger-service ctx))
         (before (hash-table-count (logger-service-exporters service)))
         (fiber (context-plugin ctx 'logger-console)))
    (is (= (1+ before) (hash-table-count (logger-service-exporters service))))
    (fiber-dispose fiber)
    (is (= before (hash-table-count (logger-service-exporters service))))))
