;;;; directory.lisp --- the child's starting directory
;;;;
;;;; Port of `resolveDirectory' in `packages/subagent/subagent/src/manager.ts': an
;;;; absolute request wins, and a relative one resolves against the parent's
;;;; committed working directory.
;;;;
;;;; Differences from the original:
;;;;   The parent directory is an argument
;;;;     The original awaits `ctx.workingDirectory.ensure(parent, signal)' itself;
;;;;     this function takes the already-committed parent directory, so the service
;;;;     read stays where the composition can do it.

(in-package #:eikonal.harness.subagent.subagent)

(defun resolve-subagent-directory (requested parent-directory)
  "The directory a child starts in.

An absolute REQUESTED path wins as given.  A relative one is resolved against
PARENT-DIRECTORY, which is the parent's committed working directory; a nil request
addresses the parent's own `.'."
  (cond
    ;; The parent itself is the answer; merging `.` would leave a dot segment.
    ((or (null requested) (equal requested ".") (equal requested ""))
     parent-directory)
    ((absolute-path-p requested)
     requested)
    (t
     ;; The merge keeps dot segments; NORMALIZE-PATH resolves them, which is what
     ;; `path.resolve' does in the original.
     (eikonal.harness.util.home-paths:normalize-path
      (uiop:unix-namestring
       (uiop:merge-pathnames*
        (uiop:parse-unix-namestring requested)
        (uiop:ensure-directory-pathname parent-directory)))))))

(defun parent-working-directory (parent)
  "PARENT's committed working directory, from the mounted service or its header.

A composition that mounts the `working-directory' service answers its committed
directory; otherwise the Session header's original directory is where the child
starts, which is the same fallback the filesystem tools use."
  (let* ((ctx (and (typep parent 'agent) (agent-ctx parent)))
         (service (when ctx
                    (cordis:context-get (cordis:context-root ctx)
                                        +working-directory-service-name+))))
    (if service
        (working-directory-service-ensure service parent :signal nil)
        (session-header-cwd (session-header (agent-session parent))))))

(defun child-directory (parent requested)
  "The directory a child of PARENT starts in when REQUESTED it states.

A request resolves against PARENT's committed directory; an omitted request
inherits that directory unchanged."
  (if requested
      (resolve-subagent-directory requested (parent-working-directory parent))
      (parent-working-directory parent)))
