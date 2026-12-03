;;;; workspace-path.lisp --- path classification, joining and display helpers
;;;;
;;;; Port of packages/util/workspace-path/src/index.ts.
;;;;
;;;; Nothing here touches a filesystem, and nothing here resolves `.` or `..`.
;;;; A path is a string that a Host will later interpret, so the helpers only
;;;; classify it, join it, or shorten it for display.  Both separator spellings
;;;; are accepted everywhere, which is what lets a Windows path arrive from a
;;;; remote Host without the callers knowing.
;;;;
;;;; The original's `undefined` is NIL and its absent optional argument is an
;;;; omitted one, so CWD and HOME are optional parameters here.  Its regex
;;;; suffix and prefix trims are written as loops, since they only ever walk a
;;;; run of one or two characters at an end.

(in-package #:eikonal.harness.util.workspace-path)

;;; ---------------------------------------------------------------------------
;;; Trimming helpers
;;; ---------------------------------------------------------------------------
;;; `/[/\\]+$/` drops either separator, `/+$/` only the forward one, and
;;; `/^[/\\]+/` drops either at the front.  The two kinds are separate because
;;; the original uses them separately: a Windows path's backslash is a separator
;;; when it is one, and a slash-only trim is what keeps `C:\` from collapsing.

(defun %strip-trailing-separators (path)
  "PATH with every trailing `/` or `\\` removed."
  (let ((end (length path)))
    (loop while (and (> end 0)
                     (let ((character (char path (1- end))))
                       (or (char= character #\/) (char= character #\\))))
          do (decf end))
    (subseq path 0 end)))

(defun %strip-trailing-slashes (path)
  "PATH with every trailing `/` removed, a backslash being left alone."
  (let ((end (length path)))
    (loop while (and (> end 0) (char= (char path (1- end)) #\/))
          do (decf end))
    (subseq path 0 end)))

(defun strip-trailing-slashes (path)
  "PATH without trailing `/`, except that the root keeps its one slash.

This is the shared POSIX-string rule the native filesystem modules used to
copy: `/a/b/` becomes `/a/b`, `/` stays `/`, and an empty string stays empty."
  (let ((end (length path)))
    (loop while (and (> end 1) (char= (char path (1- end)) #\/))
          do (decf end))
    (subseq path 0 end)))

(defun dirname (path)
  "PATH without its last segment, or the root when there is nothing left.

PATH is an absolute POSIX path (the native filesystem modules only pass those);
`/a/b` answers `/a`, `/a` answers `/`, and `/` answers `/`."
  (let* ((trimmed (strip-trailing-slashes path))
         (slash (position #\/ trimmed :from-end t)))
    (cond ((null slash) ".")
          ((zerop slash) "/")
          (t (subseq trimmed 0 slash)))))

(defun %strip-leading-separators (path)
  "PATH with every leading `/` or `\\` removed."
  (let ((start 0)
        (length (length path)))
    (loop while (and (< start length)
                     (let ((character (char path start)))
                       (or (char= character #\/) (char= character #\\))))
          do (incf start))
    (subseq path start)))

(defun %windows-style-path-p (path)
  "Whether PATH opens with a Windows drive (`C:/`, `C:\\`) or a UNC `\\\\`.

A bare `C:` is not a path prefix, so it does not qualify, matching the
original's `/^[A-Za-z]:[/\\\\]/`."
  (or (and (>= (length path) 3)
           (alpha-char-p (char path 0))
           (char= (char path 1) #\:)
           (or (char= (char path 2) #\/) (char= (char path 2) #\\)))
      (uiop:string-prefix-p "\\\\" path)))

(defun %last-separator (path)
  "The index of PATH's last `/` or `\\`, or -1 when it has neither."
  (max (or (position #\/ path :from-end t) -1)
       (or (position #\\ path :from-end t) -1)))

;;; ---------------------------------------------------------------------------
;;; Classification and joining
;;; ---------------------------------------------------------------------------

(defun absolute-workspace-path-p (path)
  "Whether PATH is absolute in either spelling a Host accepts.

POSIX (`/a/b`) and a Windows drive or UNC path are absolute; everything else is
workspace-relative, the empty string included."
  (or (uiop:string-prefix-p "/" path) (%windows-style-path-p path)))

(defun resolve-workspace-path (cwd path)
  "Join the workspace-relative PATH onto CWD.

An absolute PATH is returned unchanged, and so is a relative one when CWD is
absent or empty, there being no root to join onto.  The separator follows CWD's
own spelling: a Windows root that writes a backslash joins with one.  CWD's
trailing separators and PATH's leading ones are both dropped, so the join adds
exactly one separator."
  (cond ((absolute-workspace-path-p path) path)
        ((or (null cwd) (string= cwd "")) path)
        (t (concatenate 'string
                        (%strip-trailing-separators cwd)
                        (if (and (%windows-style-path-p cwd) (find #\\ cwd))
                            "\\"
                            "/")
                        (%strip-leading-separators path)))))

;;; ---------------------------------------------------------------------------
;;; Display helpers
;;; ---------------------------------------------------------------------------

(defun abbreviate-home-path (path &optional home)
  "PATH with a POSIX HOME prefix replaced by `~`.

HOME itself reads as `~` and its descendants as `~/…`.  A Windows path or a
Windows HOME is left alone, as is a HOME that is empty or the filesystem root,
and so is a PATH that merely shares a name prefix with HOME."
  (cond ((or (null home) (string= home "")) path)
        ((or (%windows-style-path-p path) (%windows-style-path-p home)) path)
        (t (let ((root (%strip-trailing-slashes home)))
             (cond ((or (string= root "") (string= root "/")) path)
                   ((string= (%strip-trailing-slashes path) root) "~")
                   ((uiop:string-prefix-p (concatenate 'string root "/") path)
                    (concatenate 'string "~" (subseq path (length root))))
                   (t path))))))

(defun workspace-title-of (path)
  "PATH's final non-empty segment, for a workspace label.

Trailing separators are dropped first, so a directory path names its own last
segment rather than the empty string after it.  A separator-only path yields the
empty string."
  (let ((trimmed (%strip-trailing-separators path)))
    (subseq trimmed (1+ (%last-separator trimmed)))))

(defun path-parts-of (path)
  "Split PATH for display, returning the directory prefix and the final segment.

Both separators divide, and the separator stays with the directory, so joining
the two values returns PATH up to its trailing separators.  Trailing separators
are dropped first, so a directory path names its own last segment.  A path with
no separator, or a separator-only path, is all name: the second value is then
the original PATH."
  (let ((trimmed (%strip-trailing-separators path)))
    (if (string= trimmed "")
        (values "" path)
        (let ((cut (1+ (%last-separator trimmed))))
          (values (subseq trimmed 0 cut) (subseq trimmed cut))))))

(defun relativize-to-cwd (text cwd)
  "TEXT with the workspace root CWD stripped from the front, for display.

Only a descendant is shortened, and only when CWD is present and non-empty.  The
separator after the root may be either spelling, and one character is always
removed with it, so a CWD of `/` leaves `/report.txt` reading as `report.txt`."
  (if (or (null cwd) (string= cwd ""))
      text
      (let ((root (%strip-trailing-separators cwd)))
        (if (or (uiop:string-prefix-p (concatenate 'string root "/") text)
                (uiop:string-prefix-p (concatenate 'string root "\\") text))
            (subseq text (1+ (length root)))
            text))))

;;; ---------------------------------------------------------------------------
;;; Addressing a path
;;; ---------------------------------------------------------------------------

(defun file-address-for (session-id cwd path)
  "The address of PATH as the caller holds it, read through SESSION-ID.

A workspace-relative path, and an absolute path inside the workspace rooted at
CWD, both become `session`-scoped addresses whose path is relative to that root.
An absolute path outside it, or one with no CWD to compare against, keeps its
absolute path inside the same session address, since the Host still resolves it
against the root it holds.  Backslashes are normalized first, so a Windows path
compares against a Windows root."
  (let ((normalized (substitute #\/ #\\ path)))
    (if (absolute-workspace-path-p normalized)
        (let ((root (if (null cwd)
                        ""
                        (%strip-trailing-slashes (substitute #\/ #\\ cwd)))))
          (cond ((and (not (string= root "")) (string= normalized root))
                 (session-file-address session-id ""))
                ((and (not (string= root ""))
                      (uiop:string-prefix-p (concatenate 'string root "/") normalized))
                 (session-file-address session-id (subseq normalized (1+ (length root)))))
                (t (session-file-address session-id normalized))))
        (session-file-address session-id normalized))))
