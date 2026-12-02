;;;; suite.lisp --- the suite, its small helpers, and its entry point
;;;;
;;;; The cases live in OFFENDERS.LISP, one per converted boundary: native.llm
;;;; (provider 500), native.session-persistence-jsonl (corruption and disk-full),
;;;; native.host (a PTY-backed service whose shell disconnects), and
;;;; native.agent-loop (token-budget exhaustion).
;;;; Nothing here re-implements an assertion helper the production suites already
;;;; have; these are only the few lookups a fault case needs.

(in-package #:eikonal.harness.test-support.fault-injection/tests)

(def-suite fault-injection-suite
  :description "P4: the five injected faults recover or degrade explicitly.")

(in-suite fault-injection-suite)

;;; ---------------------------------------------------------------------------
;;; Small helpers
;;; ---------------------------------------------------------------------------

(defun signalled-condition (thunk)
  "The condition THUNK signalled, or NIL when it answered instead."
  (handler-case (progn (funcall thunk) nil)
    (error (condition) condition)))

(defun write-fault-log (backend header events)
  "Create, append, and close one whole session log."
  (let ((handle (session-persistence-create backend header)))
    (unwind-protect
         (session-handle-append handle events)
      (session-handle-close handle))))

(defun read-seqs (backend id)
  "The committed `:seq's of session ID, read back through the public seam."
  (let ((handle (session-persistence-open backend id :read)))
    (unwind-protect
         (map 'list (lambda (event) (getf event :seq))
              (session-handle-read-result-events (session-handle-read handle)))
      (session-handle-close handle))))

(defun artifact-text (backend id &key (cwd "/work"))
  "The whole text of session ID's current artifact."
  (let ((path (log-path (jsonl-session-persistence-root backend) cwd id :none)))
    (with-open-file (stream path :direction :input :element-type '(unsigned-byte 8))
      (let ((buffer (make-array (file-length stream) :element-type '(unsigned-byte 8))))
        (read-sequence buffer stream)
        (sb-ext:octets-to-string buffer :external-format :utf-8)))))

(defun find-entry (tree id)
  "The loader entry named ID."
  (find id (tree-entries tree) :key #'entry-id :test #'equal))

(define-test-runner run-tests fault-injection-suite
  "Fault injection: provider 500, JSONL corruption, disk-full, PTY disconnect, token budget")
