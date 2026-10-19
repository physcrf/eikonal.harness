;;;; paths.lisp --- path canonicalization for workspace identity
;;;;
;;;; Port of `packages/workspace/workspace/src/paths.ts'.  The `fs.realpath' call is the
;;;; caller's (it is filesystem work); what is stated here is the *judgment* both before and
;;;; after it: whether a path names one fixed location, and what a workspace is called when
;;;; the user gave no title.
;;;;
;;;; Differences from the original:
;;;;   The platform is a keyword
;;;;     `:unix' or `:windows' instead of `process.platform'; the rules are the two the
;;;;     original branches on, not every Node platform name.
;;;;   Path parsing is textual
;;;;     The port has no `node:path', so a leading separator, a drive letter, and a UNC
;;;;     prefix are recognized by inspection.  The judgments are the ones the original
;;;;     makes with `win32.parse(path).root'.

(in-package #:eikonal.harness.workspace.workspace)

(defun %windows-drive-absolute-p (path)
  "Whether PATH is `X:\\…' or `X:/…' with a letter drive."
  (and (>= (length path) 3)
       (alpha-char-p (char path 0))
       (char= (char path 1) #\:)
       (member (char path 2) '(#\\ #\/))))

(defun %windows-unc-p (path)
  "Whether PATH begins with a UNC prefix."
  (and (>= (length path) 2)
       (member (char path 0) '(#\\ #\/))
       (member (char path 1) '(#\\ #\/))
       ;; A single leading separator is a rooted-but-drive-relative path, which is the
       ;; case the original rejects.
       t))

(defun fully-qualified-workspace-path-p (path &optional (platform :unix))
  "Whether PATH names one fixed location without cwd or current-drive resolution.

`posix.isAbsolute' is a leading separator; `win32.isAbsolute' also accepts `\\foo', which
is still relative to the current drive — the original rejects exactly that, so a Windows
path must be drive-qualified or UNC."
  (unless (and (stringp path) (plusp (length path)))
    (return-from fully-qualified-workspace-path-p nil))
  (if (eq platform :windows)
      (and (or (%windows-drive-absolute-p path) (%windows-unc-p path))
           ;; `\\' and `\' alone are root spellings the original rejects.
           (not (member path '("\\" "/" "\\\\" "//") :test #'equal)))
      (member (char path 0) '(#\/))))

(defun %separator-p (character &optional (platform :unix))
  (if (eq platform :windows)
      (member character '(#\\ #\/))
      (char= character #\/)))

(defun default-workspace-title (path &optional (platform :unix))
  "PATH's final segment, or its root spelling when the path is a root.

A workspace needs a title: an empty one would make an unnamed row in a picker, so the
root's own spelling (`/' or `C:\\') is the fallback."
  (let* ((path (if (stringp path) path ""))
         (trimmed (if (zerop (length path))
                      path
                      (string-right-trim (if (eq platform :windows) "/\\" "/") path)))
         (position (position-if (lambda (character) (%separator-p character platform))
                                trimmed :from-end t)))
    (cond
      ((zerop (length trimmed)) (if (eq platform :windows) "\\" "/"))
      ;; A drive-only path (`C:\') has no segment after the separator: its root spelling
      ;; is the title, as `win32.parse(path).root' answers.
      ((and (eq platform :windows) (= (length trimmed) 2)
            (char= (char trimmed 1) #\:))
       (format nil "~a\\" trimmed))
      ((null position) trimmed)
      ((= position (1- (length trimmed))) trimmed)
      (t (subseq trimmed (1+ position))))))
