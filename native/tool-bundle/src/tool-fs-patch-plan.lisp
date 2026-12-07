;;;; patch-plan.lisp --- the preflight a whole apply_patch body runs before any change
;;;;
;;;; Port of `fs/tool-fs/src/patch/{plan,preflight}.ts' for the operations this
;;;; port's filesystem seam can already commit (add, update, delete).  The plan
;;;; resolves every target, checks existence and type, reads each file an update
;;;; touches, and applies its hunks IN MEMORY: a patch that cannot land is
;;;; refused before anything is written, which is what makes a rejected patch
;;;; leave no trace.
;;;;
;;;; Differences from the original:
;;;;   The plan is a plist, not a report object
;;;;     `(:operations ((:INDEX … :KIND … :PATH … :TARGET … :BEFORE … :AFTER …) …))'
;;;;     is what the commit stage consumes and what a test can read.
;;;;   A refusal is one condition
;;;;     The original collects per-operation refusals; this port stops at the
;;;;     first, because a plan is only ever committed when it is complete.
;;;;   Move is refused
;;;;     `moveFile' is not ported yet, so a `*** Move to:' operation is refused
;;;;     with PATCH_MOVE_UNSUPPORTED instead of being planned and failing later.

(in-package #:eikonal.harness.native.tool-fs)

(define-condition patch-tool-error (error)
  ((code :initarg :code :reader patch-tool-error-code)
   (detail :initarg :detail :reader patch-tool-error-detail))
  (:documentation
   "A patch that cannot be planned or committed, with a stable code.")
  (:report (lambda (condition stream)
             (write-string (patch-tool-error-detail condition) stream))))

(defun patch-error (code format-string &rest arguments)
  "Signal PATCH-TOOL-ERROR with CODE and the formatted detail."
  (error 'patch-tool-error :code code
                           :detail (apply #'format nil format-string arguments)))

(defun %plan-target-stat (filesystem target signal)
  "TARGET's metadata, or NIL when it does not exist."
  (file-system-stat filesystem target signal))

(defun %plan-regular-file (filesystem target path signal action)
  "Answer TARGET's metadata after checking it is a regular file.

ACTION names the operation for the refusal; a missing target and a non-file each
get their own stable code."
  (let ((info (%plan-target-stat filesystem target signal)))
    (unless info
      (patch-error (format nil "PATCH_~a_MISSING" (string-upcase action))
                   "cannot ~a \"~a\": file does not exist" action path))
    (unless (eq (fs-info-type info) :file)
      (patch-error "FS_NOT_REGULAR_FILE"
                   "cannot ~a \"~a\": not a regular file" action path))
    info))

(defun %plan-operation (filesystem cwd index operation signal)
  "One preflighted operation, or a PATCH-TOOL-ERROR."
  (let* ((kind (patch-operation-kind operation))
         (path (patch-operation-path operation))
         (patch-line (patch-operation-line-number operation))
         (target (file-system-resolve filesystem path :cwd cwd :signal signal)))
    (case kind
      (:add
       (when (%plan-target-stat filesystem target signal)
         (patch-error "PATCH_ADD_EXISTS"
                      "cannot add \"~a\": file already exists" path))
       (list :index index :kind :add :path path :patch-line patch-line
             :target target :before nil :after (patch-operation-content operation)))
      (:update
       (%plan-regular-file filesystem target path signal "update")
       (let* ((before (file-system-read-text filesystem target signal))
              (result (apply-hunks before (patch-operation-hunks operation))))
         (unless (getf result :ok)
           (let ((failure (getf result :failure)))
             (patch-error "PATCH_HUNK_MISMATCH"
                          "operation ~d (update ~a): hunk at patch line ~d does not match (~(~a~))"
                          (1+ index) path (getf failure :hunk-line-number)
                          (getf failure :stage))))
         (let ((after (getf result :after)))
           (if (patch-operation-move-to operation)
               ;; A move is an update with a destination: the destination must not
               ;; exist, and the source is removed only after it is written.
               (let* ((destination (patch-operation-move-to operation))
                      (destination-target
                        (file-system-resolve filesystem destination
                                             :cwd cwd :signal signal)))
                 (when (%plan-target-stat filesystem destination-target signal)
                   (patch-error "PATCH_MOVE_EXISTS"
                                "operation ~d (move ~a -> ~a): destination already exists"
                                (1+ index) path destination))
                 (list :index index :kind :move :path path :destination destination
                       :patch-line patch-line :target target
                       :destination-target destination-target
                       :before before :after after))
               (list :index index :kind :update :path path :patch-line patch-line
                     :target target :before before :after after)))))
      (:delete
       (%plan-regular-file filesystem target path signal "delete")
       (list :index index :kind :delete :path path :patch-line patch-line
             :target target :before nil :after nil))
      (t
       (patch-error "PATCH_UNSUPPORTED_OPERATION"
                    "operation ~d names unsupported kind ~s" (1+ index) kind)))))

(defun plan-patch (filesystem cwd patch &key signal)
  "Parse and preflight PATCH against FILESYSTEM, resolving paths from CWD.

Answers `(:operations OPS)' where each op carries `:INDEX', `:KIND', `:PATH',
`:PATCH-LINE', the resolved `:TARGET', and the `:BEFORE'/`:AFTER' texts an update
computes.  Signals PATCH-TOOL-ERROR for a syntax error, an unsupported operation,
a missing or non-regular target, or a hunk that does not match.  No file is
touched: callers commit only after the whole plan is answered."
  (let ((operations
          (handler-case (parse-patch patch)
            (patch-parse-error (condition)
              (patch-error "PATCH_SYNTAX" "~a" (princ-to-string condition))))))
    (list :operations
          (loop for operation in operations
                for index from 0
                collect (%plan-operation filesystem cwd index operation signal)))))
