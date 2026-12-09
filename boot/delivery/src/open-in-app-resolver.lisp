;;;; resolver.lisp --- template expansion and the Windows registry dump
;;;;
;;;; Port of the pure half of `packages/host/open-in-app/src/resolver.ts': how a launcher
;;;; candidate's `${VAR}' references and leading `~/' expand, how a registry value's `%VAR%'
;;;; references expand, and how one `reg.exe query … /s' dump is parsed.
;;;;
;;;; Differences from the original:
;;;;   The environment and home are arguments
;;;;     The original reads `internals.env' and `internals.home'.  They are passed in, so
;;;;     a test exercises the same expansion without a platform probe.
;;;;   The registry view is an alist
;;;;     `((KEY . ((NAME . DATA) …)) …)' in dump order, which is what a resolution pass
;;;;     iterates.

(in-package #:eikonal.harness.native.open-in-app)

(alexandria:define-constant +path-token+ "{path}"
  :test #'equalp
  :documentation "The placeholder a catalog entry's argument template carries for the file.")

(alexandria:define-constant +app-paths-roots+ '("HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\App Paths"
    "HKLM\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\App Paths")
  :test #'equalp
  :documentation "The `App Paths' roots, user hive first: a per-user install shadows a machine one.")

(alexandria:define-constant +uninstall-roots+ '("HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall"
    "HKLM\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Uninstall"
    "HKLM\\SOFTWARE\\WOW6432Node\\Microsoft\\Windows\\CurrentVersion\\Uninstall")
  :test #'equalp
  :documentation "The Uninstall roots: user hive, 64-bit machine hive, then the 32-bit view.")

(defun expand-candidate (template environment home)
  "TEMPLATE with `${VAR}' replaced from ENVIRONMENT and a leading `~/' joined with HOME.

Expansion is string substitution, not path rewriting: the candidate keeps its template's
`/' separators after the expanded prefix.  A template naming an unset variable expands to
NIL, because a launcher whose path contains a literal `${VAR}' would be launched at that
nonsense path."
  (let ((unset '())
        (out (make-string-output-stream)))
    (loop with start = 0
          for open = (search "${" template :start2 start)
          while open
          do (let* ((close (search "}" template :start2 (+ open 2) :from-end nil))
                    (name (and close (subseq template (+ open 2) close))))
               (unless close
                 (return (progn (write-string (subseq template start) out)
                                (get-output-stream-string out))))
               (write-string (subseq template start open) out)
               (let ((value (assoc name environment :test #'equal)))
                 (if value
                     (write-string (cdr value) out)
                     (progn (push name unset)
                            (write-string (subseq template open (1+ close)) out))))
               (setf start (1+ close)))
          finally (progn (write-string (subseq template start) out)
                         (return (if unset
                                     nil
                                     (let ((expanded (get-output-stream-string out)))
                                       (if (and (>= (length expanded) 2)
                                                (char= (char expanded 0) #\~)
                                                (char= (char expanded 1) #\/))
                                           (eikonal.harness.util.home-paths:join-path
                                            home (subseq expanded 2))
                                           expanded))))))))

(defun expand-registry-value (value environment)
  "VALUE with `%VAR%' references replaced from ENVIRONMENT, or NIL when one is unset.

Registry values are a separate syntax from candidates (`%VAR%' rather than `${VAR}'),
which is why the original has two expanders."
  (let ((unset '())
        (out (make-string-output-stream)))
    (loop with start = 0
          for open = (position #\% value :start start)
          while open
          do (let ((close (position #\% value :start (1+ open))))
               (unless close
                 (return (progn (write-string (subseq value start) out)
                                (get-output-stream-string out))))
               (write-string (subseq value start open) out)
               (let* ((name (subseq value (1+ open) close))
                      (found (assoc name environment :test #'equal)))
                 (if found
                     (write-string (cdr found) out)
                     (progn (push name unset)
                            (write-string (subseq value open (1+ close)) out))))
               (setf start (1+ close)))
          finally (progn (write-string (subseq value start) out)
                         (return (if unset nil (get-output-stream-string out)))))))

(defun %fields (text)
  "TEXT split on runs of spaces and tabs."
  (let ((fields '())
        (start nil))
    (loop for index from 0 below (length text)
          for character = (char text index)
          do (if (member character '(#\Space #\Tab))
                 (when start
                   (push (subseq text start index) fields)
                   (setf start nil))
                 (unless start (setf start index))))
    (when start (push (subseq text start) fields))
    (nreverse fields)))

(defun %registry-value-line-p (line)
  "Whether LINE is a `reg.exe' value line, answering the value name and data.

A value line is indented, then a value name, a `REG_*' type token, and the data — the
columns are separated by runs of spaces, so the line is read as fields rather than by
searching for the type token (`REG_SZ' is a substring of `REG_EXPAND_SZ')."
  (when (and (plusp (length line)) (member (char line 0) '(#\Space #\Tab)))
    (let* ((fields (%fields (string-trim '(#\Space #\Tab) line)))
           (name (first fields))
           (type-token (second fields)))
      (when (and name type-token
                 (member type-token '("REG_SZ" "REG_EXPAND_SZ") :test #'equal))
        ;; `reg.exe' localizes the default-value marker; every locale wraps it in
        ;; parentheses.
        (let ((normalized (if (and (> (length name) 1)
                                   (char= (char name 0) #\())
                            "(Default)"
                            name))
              (data (string-trim '(#\Space #\Tab)
                                 (subseq line (+ (search type-token line) (length type-token))))))
          (values normalized data))))))

(defun parse-registry-dump (dump)
  "DUMP parsed into an alist of subkey → alist of value name → data.

A line starting with `HK' begins a subkey; an indented line carrying `REG_SZ' or
`REG_EXPAND_SZ' is a value.  Anything else — headers, blank lines, other value types — is
skipped, so a newer `reg.exe' that prints more stays readable.  The answer is in dump
order, so a caller's first match is the first the registry printed."
  (let ((keys '())
        (current nil))
    (labels ((finish ()
               (when current
                 (push current keys)
                 (setf current nil)))
             (note-line (line)
               (cond
                 ((and (>= (length line) 2) (equal (subseq line 0 2) "HK"))
                  (finish)
                  (setf current (list (string-trim '(#\Space #\Tab) line) '())))
                 (t
                  (when current
                    (multiple-value-bind (name data) (%registry-value-line-p line)
                      (when name
                        (setf (second current)
                              (append (second current) (list (cons name data)))))))))))
      (with-input-from-string (stream (substitute #\Newline #\Return dump))
        (loop for line = (read-line stream nil nil)
              while line
              do (note-line line)))
      (finish))
    (nreverse keys)))
