;;;; surfaces.lisp --- the band above the prompt
;;;;
;;;; Port of `packages/experimental/claude-code-mods/src/surfaces.ts': the band a
;;;; session's `ui.render' hooks draw, the latest tree with its button callbacks
;;;; held host-side, the `$.state' slots a render read, and the watchers told of
;;;; each new generation.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Drawing is synchronous
;;;;     `render' answers a promise upstream and the table serializes concurrent
;;;;     redraws; here one refresh draws inline, so there is one pass at a time by
;;;;     construction.
;;;;   Watching is a registration
;;;;     `watch' is an async generator; SURFACE-WATCH registers a callback that
;;;;     receives each snapshot and answers a disposer.
;;;;   The surface input is a string-keyed plist
;;;;     `component', `surface', `props', and `viewport' keep their wire names.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defstruct (session-band
            (:constructor make-session-band ()))
  "One session's band: the latest drawing, its actions, and its watchers."
  (generation 0)
  (tree nil)
  (subscribed '())
  (actions (make-hash-table :test #'equal))
  (watchers '())
  (closed nil)
  (collecting nil))

(defclass surface-table ()
  ((host :initarg :host :reader surface-table-host)
   (bands :initform (make-hash-table :test #'equal) :accessor surface-table-bands)
   (disposed :initform nil :accessor surface-table-disposed))
  (:documentation
   "Bands by session id."))

(defun %host (table key)
  (getf (surface-table-host table) key))

(defun %band-of (table session-id)
  (or (gethash session-id (surface-table-bands table))
      (setf (gethash session-id (surface-table-bands table)) (make-session-band))))

(defun %snapshot (band)
  (list :generation (session-band-generation band)
        :tree (session-band-tree band)))

(defun surface-current (table session-id)
  "The latest snapshot of a session's band, drawing it first when nothing was drawn yet."
  (let ((band (%band-of table session-id)))
    (when (zerop (session-band-generation band))
      (surface-refresh table session-id))
    (%snapshot band)))

(defun surface-watch (table session-id callback)
  "Call CALLBACK with each new snapshot of SESSION-ID's band until the disposer runs."
  (let ((band (%band-of table session-id)))
    (push callback (session-band-watchers band))
    (lambda ()
      (setf (session-band-watchers band)
            (remove callback (session-band-watchers band) :test #'eq)))))

(defun %render-input (table)
  (list "component" "AbovePrompt"
        "surface" "AbovePrompt"
        "props" (list "bodyColumns" (%host table :columns)
                      "hasSurvey" nil
                      "isWorking" nil
                      "maxRows" (%host table :rows))
        "viewport" (list "columns" (%host table :columns))))

(defun %surface-report (table control &rest arguments)
  (let ((report (%host table :report)))
    (when report
      (funcall report (apply #'format nil control arguments)))))

(defun surface-refresh (table session-id)
  "Redraw a session's band through the mods and notify watchers when the tree changed."
  (when (surface-table-disposed table)
    (return-from surface-refresh nil))
  (let ((band (%band-of table session-id)))
    (when (not (session-band-closed band))
      ;; A non-empty marker, so "a render is collecting" is true even before the
      ;; first read: the empty list is false in CL.
      (setf (session-band-collecting band) (list :collecting))
      (let ((tree (handler-case (funcall (%host table :render) session-id (%render-input table))
                    (error (condition)
                      (%surface-report table "band render failed: ~a" condition)
                      nil))))
        (setf (session-band-subscribed band) (cdr (session-band-collecting band))
              (session-band-collecting band) nil)
        (let ((problem (tree-problem tree)))
          (when problem
            (%surface-report table "a ui.render hook returned a tree that does not validate: ~a" problem)
            (setf tree nil)))
        (let* ((actions (make-hash-table :test #'equal))
               (index 0)
               (serialized (serialize-tree
                            tree
                            (lambda (callback)
                              (let ((id (format nil "a~a" index)))
                                (incf index)
                                (setf (gethash id actions) callback)
                                id))))
               (next (if (zerop (length serialized)) nil serialized)))
          (if (and (plusp (session-band-generation band))
                   (equal (json-stringify next) (json-stringify (session-band-tree band))))
              ;; The same drawing with possibly fresh closures: keep the generation, hold the new callbacks.
              (setf (session-band-actions band) actions)
              (progn
                (incf (session-band-generation band))
                (setf (session-band-tree band) next
                      (session-band-actions band) actions)
                (dolist (watcher (reverse (session-band-watchers band)))
                  (funcall watcher (%snapshot band)))))))))
  nil)

(defun surface-press (table session-id generation action-id)
  "Run the callback a button holds and redraw.

A press naming an action from another generation is ignored: the button it names
may no longer exist."
  (let* ((band (%band-of table session-id))
         (action (and (= generation (session-band-generation band))
                      (gethash action-id (session-band-actions band)))))
    (unless action
      (%surface-report table "band press ignored: ~a of generation ~a is not on the current drawing (~a)"
               action-id generation (session-band-generation band))
      (return-from surface-press (%snapshot band)))
    (funcall (%host table :run-action) session-id action)
    (surface-refresh table session-id)
    (%snapshot band)))

(defun surface-state-read (table session-id slot)
  "Note a `$.state' read: during a render it subscribes the band to SLOT."
  (let ((band (gethash session-id (surface-table-bands table))))
    (when (and band (session-band-collecting band))
      (pushnew slot (cdr (session-band-collecting band)) :test #'equal)))
  nil)

(defun surface-state-written (table session-id slot)
  "Note a `$.state' write: a subscribed band redraws."
  (let ((band (gethash session-id (surface-table-bands table))))
    (when (and band (member slot (session-band-subscribed band) :test #'equal))
      (surface-refresh table session-id)))
  nil)

(defun surface-forget (table session-id)
  "Forget a session's band: its watchers end and no further pass renders it."
  (let ((band (gethash session-id (surface-table-bands table))))
    (when band
      (remhash session-id (surface-table-bands table))
      (setf (session-band-closed band) t
            (session-band-watchers band) '())))
  nil)

(defun surface-dispose (table)
  "Stop drawing: every band is forgotten."
  (setf (surface-table-disposed table) t)
  (dolist (session-id (loop for key being the hash-keys
                            of (surface-table-bands table) collect key))
    (surface-forget table session-id))
  nil)
