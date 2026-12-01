;;;; patch-commit.lisp --- committing a preflighted patch, guarded and in order
;;;;
;;;; Port of `fs/tool-fs/src/patch/execute.ts'.  Every operation runs through the
;;;; same intent waterfalls the single-file tools use, so the observation policy
;;;; sees apply_patch exactly as it sees write, edit, and delete.  Operations run
;;;; in patch order and stop at the first failure; completed operations are NOT
;;;; rolled back, which is what the tool's guidance tells the model.
;;;;
;;;; Differences from the original:
;;;;   The report is a plist
;;;;     `(:operations ((:INDEX … :KIND … :STATUS …) …) :stopped BOOL)' — the
;;;;     status of each operation, with `:skipped' for the ones a stop left
;;;;     unexecuted.
;;;;   Failures are values
;;;;     A refused mutation is recorded on its operation and stops the run; it is
;;;;     not signalled out, because the caller reports a partially applied patch
;;;;     to the model.

(in-package #:eikonal.harness.native.tool-fs)

(defun %patch-intent (ctx event target exec fallback)
  "The intent a guarded mutation uses, from the EVENT waterfall or FALLBACK."
  (let ((intent (cordis:context-waterfall
                 ctx event target (%actor exec)
                 (lambda (&rest ignored) (declare (ignore ignored)) fallback))))
    intent))

(defun %patch-add (ctx filesystem exec operation signal sandbox-policy)
  "Create the file OPERATION adds, through the write-intent gate."
  (let* ((target (getf operation :target))
         (intent (%patch-intent ctx 'fs/write-intent target exec
                                (list :kind :create-if-absent)))
         (outcome (file-system-write-text
                   filesystem target (getf operation :after)
                   intent signal sandbox-policy)))
    (cordis:context-emit ctx 'fs/observed target
                         (list :kind :present
                               :version (fs-write-outcome-version outcome))
                         (%actor exec))
    (list :index (getf operation :index) :kind :add
          :path (getf operation :path) :status :completed)))

(defun %patch-update (ctx filesystem exec operation signal sandbox-policy)
  "Replace the file OPERATION updates, through the edit-intent gate."
  (let* ((target (getf operation :target))
         (intent (%patch-intent ctx 'fs/edit-intent target exec nil))
         (expected (when intent (list :kind :replace-if-version
                                      :version (getf intent :version))))
         (outcome (file-system-write-text
                   filesystem target (getf operation :after)
                   expected signal sandbox-policy)))
    (cordis:context-emit ctx 'fs/observed target
                         (list :kind :present
                               :version (fs-write-outcome-version outcome))
                         (%actor exec))
    (list :index (getf operation :index) :kind :update
          :path (getf operation :path) :status :completed)))

(defun %patch-delete (ctx filesystem exec operation signal sandbox-policy)
  "Remove the file OPERATION deletes, through the delete-intent gate."
  (let* ((target (getf operation :target))
         (intent (%patch-intent ctx 'fs/delete-intent target exec nil))
         (expected (when intent (list :version (getf intent :version)))))
    (file-system-delete filesystem target expected signal sandbox-policy)
    (cordis:context-emit ctx 'fs/observed target (list :kind :absent) (%actor exec))
    (list :index (getf operation :index) :kind :delete
          :path (getf operation :path) :status :completed)))

(defun %patch-move (ctx filesystem exec operation signal sandbox-policy)
  "Publish OPERATION's destination, then remove its source.

The destination is written first, through the write-intent gate, so a refused
publication leaves the source untouched.  A source that vanished or moved on
between the plan and this point leaves the published destination in place and
reports the pair, which is the partial outcome the original documents."
  (let* ((source (getf operation :target))
         (destination (getf operation :destination-target))
         (destination-path (getf operation :destination))
         (write-intent (%patch-intent ctx 'fs/write-intent destination exec
                                      (list :kind :create-if-absent))))
    (let ((written (file-system-write-text
                    filesystem destination (getf operation :after)
                    write-intent signal sandbox-policy)))
      (cordis:context-emit ctx 'fs/observed destination
                           (list :kind :present
                                 :version (fs-write-outcome-version written))
                           (%actor exec))
      (handler-case
          (let ((delete-intent (%patch-intent ctx 'fs/delete-intent source exec nil)))
            (file-system-delete filesystem source
                                (when delete-intent
                                  (list :version (getf delete-intent :version)))
                                signal sandbox-policy))
        (fs-error (condition)
          (error (make-fs-error
                  (format nil "~a; destination \"~a\" was written, source \"~a\" remains"
                          (harness.error.message condition)
                          destination-path (getf operation :path))
                  (harness.error.code condition)
                  :cause condition))))
      (cordis:context-emit ctx 'fs/observed source (list :kind :absent) (%actor exec))
      (list :index (getf operation :index) :kind :move
            :path (getf operation :path) :destination destination-path
            :status :completed))))

(defun commit-patch (ctx filesystem exec plan &key sandbox-policy)
  "Apply PLAN's operations in order, stopping at the first failure.

CONTEXT is the calling context, FILESYSTEM the mounted backend, and EXEC the tool
execution (session cwd, actor, cancellation).  Each mutation runs its own intent
waterfall and records an `fs/observed` outcome, so the observation policy gates a
patch exactly as it gates the single-file tools.  Answers
`(:operations OUTCOMES :stopped BOOL)': a failure marks its operation `:failed'
with the remediated message and the ones after it `:skipped'; cancellation marks
the rest `:skipped' and sets `:stopped'.  Completed operations stay committed."
  (let ((operations (getf plan :operations))
        (outcomes '())
        (stopped nil)
        (signal (execution-signal exec)))
    (dolist (operation operations)
      (cond
        (stopped
         (push (list :index (getf operation :index)
                     :kind (getf operation :kind)
                     :path (getf operation :path)
                     :status :skipped)
               outcomes))
        ((and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
         (setf stopped t)
         (push (list :index (getf operation :index)
                     :kind (getf operation :kind)
                     :path (getf operation :path)
                     :status :skipped)
               outcomes))
        (t
         (handler-case
             (push (case (getf operation :kind)
                     (:add (%patch-add ctx filesystem exec operation signal sandbox-policy))
                     (:update (%patch-update ctx filesystem exec operation signal sandbox-policy))
                     (:delete (%patch-delete ctx filesystem exec operation signal sandbox-policy))
                     (:move (%patch-move ctx filesystem exec operation signal sandbox-policy)))
                   outcomes)
           (fs-error (condition)
             (setf stopped t)
             (push (list :index (getf operation :index)
                         :kind (getf operation :kind)
                         :path (getf operation :path)
                         :status :failed
                         :message (princ-to-string
                                   (remediate-fs-error condition (getf operation :path))))
                   outcomes))))))
    (list :operations (nreverse outcomes) :stopped stopped)))
