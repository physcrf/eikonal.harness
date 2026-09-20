;;;; dump.lisp --- rendering the configuration a boot would mount
;;;;
;;;; Port of `ConfigDumpLayer`, `renderConfigDump`, and `groupedDump`.
;;;;
;;;; The dump composes the effective entry list exactly as BOOT would mount it:
;;;; the base file read in the include's dialect, then every layer's patches
;;;; applied as ONE flattened list through the include's own patch algorithm.  It
;;;; is the same single call BOOT makes, so even the corner cases of patch
;;;; visibility -- a later layer targeting a group child a plain config
;;;; replacement introduced, which the single-pass id index never sees -- compose
;;;; identically.
;;;;
;;;; The output is a loadable configuration with source comments.  The original
;;;; writes YAML, where `# ==` starts a comment and consecutive documents read
;;;; back as one array; here the rows are Lisp data, so `;; ==` starts the
;;;; comment and the whole run is wrapped in one list.  Each comment names the
;;;; file a run of rows came from and the layers that patched them, which is what
;;;; makes the dump usable for finding which layer set a value.
;;;;
;;;; The file and patch labels come from prefix snapshots -- base, base with
;;;; layer 1, and so on -- diffed positionally.  The patch algorithm only
;;;; rewrites rows in place or appends, so a top-level index identifies one row
;;;; across snapshots and a layer whose addition changed the row is listed as
;;;; having patched it.

(in-package #:dsh.boot.app-boot)

(defstruct (config-dump-layer (:constructor make-config-dump-layer (&key label patches)))
  "One overlay patch list with the source label printed in dump comments."
  (label nil :type string :read-only t)
  (patches '() :type list :read-only t))

(defun %dump-warn-line (line)
  "Write LINE to the error stream followed by a newline.

The dump's default sink appends one, which the audit's does not: an audit warning
is a whole multi-line block that already ends in a newline, while a dump
diagnostic is a single line."
  (write-string line *error-output*)
  (write-char #\Newline *error-output*)
  (finish-output *error-output*))

(defun %substitute-code (control arguments)
  "CONTROL with each `%C` replaced by the next of ARGUMENTS, printed readably.

The include logs through Cordis's printf-style logger, where `%C` is a code
fragment.  A dump has no logger, so the argument is substituted inline, which is
what the original's `message.replace(/%C/g, ...)` does."
  (let ((index 0))
    (with-output-to-string (out)
      (loop with length = (length control)
            for position = 0 then (1+ position)
            while (< position length)
            do (if (and (char= (char control position) #\%)
                        (< (1+ position) length)
                        (char= (char control (1+ position)) #\C)
                        (< index (length arguments)))
                   (progn
                     (princ (prin1-to-string (nth index arguments)) out)
                     (incf index)
                     (incf position))
                   (write-char (char control position) out))))))

(defun %dump-snapshot (base layers count)
  "Compose the entry list BOOT would mount from the first COUNT layers.

Returns the composed list and the diagnostics the patches produced, which the
caller compares against the previous prefix's so each new line is attributed to
the layer that added it.

The patches are cloned for this call.  APPLY-ENTRY-PATCHES detaches the row list
but takes an insert row from the patch list by reference, so sharing patch objects
across snapshots would leak a later snapshot's mutations into an earlier one."
  (let ((flattened '())
        (warnings '()))
    (loop for layer in (subseq layers 0 count)
          do (dolist (patch (config-dump-layer-patches layer))
               (push (cosmokit:clone patch) flattened)))
    (values (cordis-include:apply-entry-patches
             base (nreverse flattened)
             (lambda (control &rest arguments)
               (setf warnings
                     (nconc warnings (list (%substitute-code control arguments))))))
            warnings)))

(defun %dump-rows (rows)
  "ROWS rendered as configuration data, one row per line.

The scope package is bound and pretty printing is on, matching the include's own
serializer, so a row prints the way the file it came from would have written it.
The original dumps with `noRefs`, which suppresses YAML anchors for shared
structure; a Lisp printer has no such feature to suppress."
  (let ((*package* (find-package '#:cordis-loader/config))
        (*print-pretty* t))
    (with-output-to-string (out)
      (loop for (row . rest) on rows
            do (write row :stream out)
               (when rest (terpri out))))))

(defun grouped-dump (composed origins)
  "Render COMPOSED grouped under one source-and-patches comment per contiguous run.

ORIGINS is index-aligned with COMPOSED and names each row's file and the layers
that patched it."
  (let ((lines '())
        (label nil)
        (labelled nil)
        (group '()))
    (labels ((flush ()
               (when (and labelled group)
                 (push (format nil ";; == ~a" label) lines)
                 (push (%dump-rows (nreverse group)) lines)
                 (setf group '()))))
      (loop for row in composed
            for record in origins
            for current = (let ((patched (getf record :patched-by)))
                            (if patched
                                (format nil "~a, patched by ~{~a~^, ~}"
                                        (getf record :origin) patched)
                                (getf record :origin)))
            do (unless (and labelled (equal current label))
                 (flush)
                 (setf label current
                       labelled t))
               (push row group))
      (flush))
    (format nil "(~%~{~a~^~%~})~%" (nreverse lines))))

(defun render-config-dump (bin-name absolute-config-path layers
                           &optional (warn #'%dump-warn-line))
  "Compose the entry list BOOT would mount and render it with source comments.

LAYERS are the overlay layers in application order, later winning.  A patch that
matched no row is reported through WARN with its layer label, mirroring the
warning the loader itself gives at boot; each layer's warning list extends the
previous one, so only the new tail belongs to the layer that was added."
  (let ((text (handler-case (uiop:read-file-string absolute-config-path)
                (error (condition)
                  (error "~a: failed to read config ~a: ~a"
                         bin-name absolute-config-path condition)))))
    (let ((base (handler-case (read-data-text text)
                  (error (condition)
                    (error "~a: failed to parse config ~a: ~a"
                           bin-name absolute-config-path condition)))))
      (unless (listp base)
        (error "~a: config ~a must be a top-level list of entries"
               bin-name absolute-config-path))
      (let* ((base-label (%basename absolute-config-path))
             (origins (mapcar (lambda (row)
                                (declare (ignore row))
                                (list :origin base-label :patched-by '()))
                              base))
             (previous base)
             (previous-warnings '())
             (composed base))
        (loop for layer in layers
              for count from 1
              do (multiple-value-bind (next warnings)
                     (%dump-snapshot base layers count)
                   (dolist (line (nthcdr (length previous-warnings) warnings))
                     (funcall warn (format nil "~a: [~a] ~a"
                                           bin-name (config-dump-layer-label layer) line)))
                   (let ((before (mapcar #'%options-key previous)))
                     (loop for row in next
                           for index from 0
                           do (if (>= index (length before))
                                  (setf origins
                                        (nconc origins
                                               (list (list :origin (config-dump-layer-label layer)
                                                           :patched-by '()))))
                                  (unless (equal (%options-key row) (nth index before))
                                    (let ((record (nth index origins)))
                                      (setf (getf record :patched-by)
                                            (append (getf record :patched-by)
                                                    (list (config-dump-layer-label layer)))))))))
                   (setf previous next
                         previous-warnings warnings
                         composed next)))
        (grouped-dump composed origins)))))
