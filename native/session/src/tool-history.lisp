;;;; tool-history.lisp --- the session-folded tool history a route projects
;;;;
;;;; Port of `packages/core/session/src/tool-history.ts': the incremental fold
;;;; over committed request headers and developer messages that produces the
;;;; `ToolHistory' an adapter's `projectToolUpdates' consumes.
;;;;
;;;; The fold has two halves.  A request header records the declarations in force
;;;; and, when it starts a new series, resets the baseline; a developer message
;;;; records additions and removals, and its additions resolve against the header
;;;; it cites.  A snapshot is only trustworthy while the latest header's active
;;;; names are exactly the names the baseline and updates reconstruct — an older
;;;; session with headers but no matching developer messages reports its active
;;;; declarations with no updates at all.
;;;;
;;;; Differences from the original:
;;;;   The projection is a struct with hash tables
;;;;     A `Map' of seq to declarations and one of name to declaration are the
;;;;     natural Clojure here; the snapshot stays a plist of `:TOOLS' and
;;;;     `:UPDATES', as the LLM projection reads it.
;;;;   The redeclaration test compares JSON data directly
;;;;     `JSON.stringify(before) !== JSON.stringify(tool)' becomes
;;;;     DEEP-EQUAL-JSON, which compares the same members without serializing and
;;;;     therefore tolerates the port's `+EMPTY-OBJECT+' marker.
;;;;   The session owns one projection instance and applies only new events
;;;;     `toolHistory()' slices the log from the last read; SESSION-TOOL-HISTORY
;;;;     does the same with a sequence counter, so a per-step read costs O(new
;;;;     events).

(in-package #:eikonal.harness.native.session)

(defstruct (tool-history-projection
            (:constructor make-tool-history-projection ()))
  "The incrementally folded tool history of one session."
  (headers (make-hash-table :test #'eql))
  (declared (make-hash-table :test #'equal))
  (active (vector))
  (available (make-hash-table :test #'equal))
  (baseline-seq nil)
  (history (list :tools (vector) :updates (vector))))

(defun %declarations-differ-p (before after)
  "Whether two declarations of one name differ in any JSON-visible member."
  (not (deep-equal-json before after)))

(defun %fold-request-header-event (projection tools header-data seq)
  "Fold one request header's declaration series into PROJECTION."
  (setf (gethash seq (tool-history-projection-headers projection))
        (coerce (or tools (vector)) 'vector))
  ;; A retained name cannot acquire a different definition without losing prefix
  ;; reuse; an unchanged restored name is re-offered by its recorded addition.
  (let ((redeclared
          (loop for tool across (or tools (vector))
                when (let ((before (gethash (getf tool :name)
                                            (tool-history-projection-declared projection))))
                       (and before (%declarations-differ-p before tool)))
                  return t)))
    (when (or (null (tool-history-projection-baseline-seq projection))
              (equal (getf header-data :reason) :series)
              (getf header-data :starts-series)
              redeclared)
      (setf (tool-history-projection-baseline-seq projection) seq
            (tool-history-projection-declared projection) (make-hash-table :test #'equal)
            (tool-history-projection-history projection)
            (list :tools (coerce (or tools (vector)) 'vector) :updates (vector))
            (tool-history-projection-available projection) (make-hash-table :test #'equal))
      (loop for tool across (or tools (vector))
            do (setf (gethash (getf tool :name) (tool-history-projection-declared projection)) tool
                     (gethash (getf tool :name) (tool-history-projection-available projection)) t)))
    (setf (tool-history-projection-active projection) (coerce (or tools (vector)) 'vector))))

(defun %fold-developer-message-event (projection message header-seq)
  "Fold one developer message's additions and removals into PROJECTION."
  (let ((definitions (when header-seq
                       (gethash header-seq (tool-history-projection-headers projection))))
        (additions '()))
    (loop for block across (or (eikonal.harness.native.llm:message-content message) (vector))
          do (when (eq (getf block :type) :tool-addition)
               (let ((tool (and definitions
                                 (find (getf block :tool-name) definitions
                                       :key (lambda (candidate) (getf candidate :name))
                                       :test #'equal))))
                 (unless tool
                   (error "tool history: missing definition for ~a" (getf block :tool-name)))
                 (push tool additions))))
    (dolist (tool additions)
      (setf (gethash (getf tool :name) (tool-history-projection-declared projection)) tool))
    (loop for block across (or (eikonal.harness.native.llm:message-content message) (vector))
          do (case (getf block :type)
               (:tool-addition
                (setf (gethash (getf block :tool-name)
                               (tool-history-projection-available projection)) t))
               (:tool-removal
                (remhash (getf block :tool-name)
                         (tool-history-projection-available projection)))))
    (let* ((history (tool-history-projection-history projection))
           (updates (coerce (append (coerce (getf history :updates) 'list)
                                    (list (list :message-id (eikonal.harness.native.llm:message-id message)
                                                :additions (coerce (nreverse additions) 'vector))))
                            'vector)))
      (setf (tool-history-projection-history projection)
            (list :tools (getf history :tools) :updates updates)))))

(defun tool-history-apply (projection event)
  "Consume the next committed EVENT, in log order, into PROJECTION."
  (let ((type (event-type event))
        (seq (event-seq event))
        (data (event-data event)))
    (case type
      (:request/header
       (%fold-request-header-event projection
                                   (getf (getf data :header) :tools)
                                   (getf data :header) seq))
      (:developer/message
       (%fold-developer-message-event projection
                                      (getf data :message)
                                      (getf data :header-seq))))))

(defun tool-history-snapshot (projection)
  "The immutable `:TOOLS'/`:UPDATES' snapshot PROJECTION currently describes.

A session written before tool-update emission has headers without matching
developer messages; its active declarations are then reported with no updates."
  (let ((active (tool-history-projection-active projection))
        (available (tool-history-projection-available projection)))
    (if (or (/= (length active) (hash-table-count available))
            (loop for tool across active
                  unless (gethash (getf tool :name) available)
                    return t))
        (list :tools active :updates (vector))
        (tool-history-projection-history projection))))
