;;;; paths.lisp --- path classification and display forms
;;;;
;;;; Port of the pure helpers in `packages/deliverables/workspace-changes/src/paths.ts':
;;;; the slash-separated spelling a changed file is reported under, and whether a path is
;;;; the workspace root or lies under it.

(in-package #:eikonal.harness.deliverables.workspace-changes)

(defun to-posix-path (path &optional (separator #\/))
  "PATH with SEPARATOR written as `/'.

A changed file's path is reported slash-separated on every platform, so a summary read on
Windows and in a browser names the same file."
  (if (char= separator #\/)
      path
      (map 'string (lambda (character)
                     (if (char= character separator) #\/ character))
           path)))

(defun path-inside-p (root path &optional (separator #\/))
  "Whether PATH is ROOT or lies under it, comparing whole path segments.

A string prefix is not containment: `/work/project-2' is not inside `/work/project', and
`/work/project/../other' is not either — the caller canonicalizes, and this only refuses to
claim containment it cannot see."
  (let* ((root (string-right-trim (string separator) root))
         (path (string-right-trim (string separator) path)))
    (cond
      ((equal root path) t)
      ((< (length path) (1+ (length root))) nil)
      ((not (equal (subseq path 0 (length root)) root)) nil)
      (t (char= (char path (length root)) separator)))))
