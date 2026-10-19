;;;; mount.lisp --- mounting one drawing surface for a caller or a test
;;;;
;;;; Port of the surface half of `testing.ts': run a `ui.render' hook chain and
;;;; read what a mod drew.  A mounted surface renders afresh through the mods'
;;;; `ui.render' hooks on every read, so a test sees what the hook draws after the
;;;; state it changed, and `press' runs a Button's own callback before redrawing.
;;;;
;;;; Differences from the original:
;;;;   A mounted surface is a struct of the engine and its input
;;;;     The kit's `MountedSurface' holds closures over a rendering function; the
;;;;     same facts are a struct here, so a case can mount, read, and unmount
;;;;     without the kit's `mock' object.
;;;;   The pattern reader is FIND-ALL's plist pattern
;;;;     `find(pattern)' in the kit takes an element-type predicate; the port's
;;;;     FIND-ALL takes a `:TYPE'/`:TEXT'/`:LABEL' plist, and the mount exposes it
;;;;     unchanged.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defstruct (mounted-surface
            (:constructor %make-mounted-surface
                (&key engine component surface request-id props binding signal)))
  "One surface mounted through a mod chain."
  (engine nil :read-only t)
  (component "AbovePrompt" :read-only t)
  (surface "AbovePrompt" :read-only t)
  (request-id nil :read-only t)
  (props '() :read-only t)
  (binding '() :read-only t)
  (signal nil :read-only t))

(defun %mount-input (mounted)
  (append (list "component" (mounted-surface-component mounted)
                "surface" (mounted-surface-surface mounted)
                "props" (mounted-surface-props mounted))
          (when (mounted-surface-request-id mounted)
            (list "requestId" (mounted-surface-request-id mounted)))))

(defun ui-mount (engine &key (component "AbovePrompt") (surface "AbovePrompt")
                              request-id props binding signal)
  "Mount one drawing surface through ENGINE's `ui.render' hooks.

Answers a MOUNTED-SURFACE; every read renders afresh, which is what makes a case
observe the hook's current drawing rather than the one it first returned."
  (%make-mounted-surface :engine engine :component component :surface surface
                         :request-id request-id :props (or props '())
                         :binding (or binding '()) :signal signal))

(defun mounted-surface-tree (mounted)
  "Render MOUNTED's surface now, answering the tree the hooks drew or NIL.

A tree that fails the element vocabulary is reported and read as nothing drawn,
so a broken hook cannot crash the reader that is inspecting it."
  (let ((tree (engine-raise (mounted-surface-engine mounted)
                            "ui.render"
                            (%mount-input mounted)
                            (lambda (input) (declare (ignore input)) nil)
                            :binding (mounted-surface-binding mounted)
                            :signal (mounted-surface-signal mounted))))
    (let ((problem (tree-problem tree)))
      (when problem
        (engine-report (mounted-surface-engine mounted)
                       (format nil "a ui.render hook returned a tree that does not validate: ~a"
                               problem))
        (setf tree nil))
      tree)))

(defun mounted-surface-text (mounted)
  "The plain text MOUNTED's surface draws, one line per top-level node."
  (let ((tree (mounted-surface-tree mounted)))
    (if tree (render-text tree) "")))

(defun mounted-surface-find-all (mounted pattern)
  "Every element of MOUNTED's drawing matching PATTERN, in drawing order."
  (let ((tree (mounted-surface-tree mounted)))
    (if tree (find-all tree pattern) '())))

(defun mounted-surface-find (mounted pattern)
  "The first element of MOUNTED's drawing matching PATTERN, or NIL."
  (first (mounted-surface-find-all mounted pattern)))

(defun ui-element-press (element)
  "Run ELEMENT's own `onPress' callback, answering its result.

Signals when ELEMENT carries no callback: pressing something that draws no button
is a defect in the case, not a no-op."
  (let ((on-press (%prop element "onPress")))
    (unless (functionp on-press)
      (error "the element has no onPress callback"))
    (funcall on-press)))

(defun mounted-surface-unmount (mounted)
  "Drop MOUNTED, answering whether it was still mounted.

A struct carries no resource here; the disposer exists so a case written against
the original's `unmount()' keeps its shape."
  (declare (ignore mounted))
  nil)
