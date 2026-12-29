;;;; files.lisp --- instruction-file discovery and bounded provider reads
;;;;
;;;; Port of @deepseek-ai/dsh-agent-instructions (src/files.ts).
;;;;
;;;; Differences from the original:
;;;;
;;;;   Discovery and reading are synchronous
;;;;     A provider read answers its text directly and a host read is a file
;;;;     operation, so the `Promise'-returning functions here answer values.
;;;;   The host filesystem is Common Lisp's
;;;;     When no provider is mounted the original reads through `node:fs'; here the
;;;;     same probes are `PROBE-FILE' and `WITH-OPEN-FILE', and a symlink is
;;;;     followed because `PROBE-FILE' resolves one.  An unreadable or vanished
;;;;     file answers the same "not present" the original's caught `stat' does.
;;;;   A discovered/probed/loaded file is a class
;;;;     `InstructionFile' carries the candidate metadata, `LoadedInstructionFile'
;;;;     adds the text, and accessors replace the original's property reads.
;;;;   `dirname' is a string operation
;;;;     `node:path.dirname' has no port helper for a display path; the containing
;;;;     component is the text before the last `/`, or `.` when there is none.
;;;;   Abort signals are polled, not thrown
;;;;     `signal.throwIfAborted()' becomes a check that answers `skip' rather than
;;;;     signalling, because this port has no AbortSignal and no caller that would
;;;;     catch the throw at the read site.  The prompt-level cancellation the
;;;;     original reaches is therefore recorded, not reproduced.

(in-package #:eikonal.harness.native.agent-instructions)

;;; ---------------------------------------------------------------------------
;;; Path helpers
;;; ---------------------------------------------------------------------------

(defun %dirname (path)
  "PATH's containing directory, or `.` when it has no separator."
  (eikonal.harness.util.workspace-path:dirname path))

(defun %name (path)
  "PATH's final component."
  (let ((slash (position #\/ path :from-end t)))
    (if slash (subseq path (1+ slash)) path)))

(defun relative-display (root path)
  "PATH expressed relative to the project ROOT for display."
  (%relative-path root path))

(defun ancestor-chain (root cwd)
  "The inclusive root-to-cwd directory chain, broadest first."
  (let ((resolved-root (normalize-path root))
        (climbed '()))
    (loop for cursor = (normalize-path cwd) then (%dirname cursor)
          while (not (string= cursor resolved-root))
          do (push cursor climbed)
             (when (string= (%dirname cursor) cursor) (return)))
    (append (list resolved-root) climbed)))

(defun descendant-dirs-between (root touched-path)
  "Descendant directories crossed between ROOT and TOUCHED-PATH, shallowest first."
  (let* ((resolved-root (normalize-path root))
         (target-path (if (absolute-path-p touched-path)
                          (normalize-path touched-path)
                          (normalize-path (join-path resolved-root touched-path))))
         (target-dir (%dirname target-path))
         (rel (%relative-path resolved-root target-dir)))
    (if (or (string= rel "") (and (>= (length rel) 2) (string= rel ".." :end1 2))
            (absolute-path-p rel))
        '()
        (cdr (ancestor-chain resolved-root target-dir)))))

;;; ---------------------------------------------------------------------------
;;; Probing
;;; ---------------------------------------------------------------------------

(defun %host-file-size (path)
  "PATH's byte size, or NIL when it cannot be read."
  (handler-case (progn (with-open-file (stream path) (file-length stream))) (error (condition) (declare (ignore condition)) nil)))

(defun %host-stat-file (path)
  "PROBE PATH on the host, answering a stat-file probe plist."
  (let ((truename (handler-case (progn (probe-file path)) (error (condition) (declare (ignore condition)) nil))))
    (cond ((null truename) (list :kind :absent))
          ((uiop:directory-pathname-p truename) (list :kind :absent))
          (t (list :kind :present
                   :info (list :size (%host-file-size path)))))))

(defun %fs-stat-file (path file-system signal)
  "Probe PATH through FILE-SYSTEM, answering a stat-file probe plist."
  (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
    (return-from %fs-stat-file (list :kind :unavailable)))
  (handler-case
      (let* ((target (file-system-resolve file-system path :signal signal))
             (info (file-system-stat file-system target signal)))
        (if (and info (eq (fs-info-type info) :file))
            (list :kind :present
                  :info (list* :target target :version (fs-info-version info)
                               (when (fs-info-size info) (list :size (fs-info-size info)))))
            (list :kind :absent)))
    (error () (list :kind :unavailable))))

(defun %stat-file (path file-system signal)
  "Probe PATH through FILE-SYSTEM, or the host when none is mounted."
  (if file-system
      (%fs-stat-file path file-system signal)
      (%host-stat-file path)))

(defun %missing-provider-path-error-p (condition)
  "Whether CONDITION is an FS_NOT_FOUND filesystem failure."
  (and (typep condition 'fs-error)
       (string= (eikonal.harness.native.llm:harness.error.code condition) +fs-not-found-code+)))

(defun %exists-as-marker (path file-system signal)
  "Whether PATH exists as a project-root marker, following a symlink."
  (if file-system
      (handler-case
          (let ((target (file-system-resolve file-system path :signal signal)))
            (not (null (file-system-stat file-system target signal))))
        (fs-error (condition)
          (if (%missing-provider-path-error-p condition) nil (error condition))))
      (not (null (handler-case (progn (probe-file path)) (error (condition) (declare (ignore condition)) nil))))))

(defun find-project-root (cwd markers file-system signal)
  "Walk upward to the first directory containing a configured root marker.

Answers CWD itself when no marker exists."
  (let ((current (normalize-path cwd)))
    (loop
      (loop for marker across markers
            do (when (%exists-as-marker (join-path current marker) file-system signal)
                 (return-from find-project-root current)))
      (let ((parent (%dirname current)))
        (when (string= parent current)
          (return-from find-project-root (normalize-path cwd)))
        (setf current parent)))))

;;; ---------------------------------------------------------------------------
;;; Discovery
;;; ---------------------------------------------------------------------------

(defun %user-global-display-path (dsh-home)
  "The display path of the user-global instruction under DSH-HOME."
  (format nil "~a/~a" (eikonal.harness.home-display dsh-home) +user-global-file+))

(defun %all-existing-instruction-files (dir root candidates file-system signal chain)
  "Every present candidate of CANDIDATES in DIR, as discovered instruction files."
  (let ((found '()))
    (loop for candidate across candidates
          do (let* ((path (join-path dir candidate))
                    (probe (%stat-file path file-system signal)))
               (when (eq (getf probe :kind) :present)
                 (let ((info (getf probe :info)))
                   (push (make-instruction-file
                          :absolute-path path
                          :display-path (relative-display root path)
                          :target (getf info :target)
                          :version (getf info :version)
                          :size (getf info :size)
                          :chain chain)
                         found)))))
    (nreverse found)))

(defun %discover-instruction-files (options file-system)
  "Discover every present instruction candidate within OPTIONS' scope."
  (let* ((config (resolve-discovery-config options))
         (dsh-home (getf config :dsh-home))
         (markers (getf config :project-root-markers))
         (signal (getf options :signal))
         (files '())
         (seen (make-hash-table :test #'equal))
         (add-file (lambda (file)
                     (let ((path (instruction-file-absolute-path file)))
                       (unless (gethash path seen)
                         (setf (gethash path seen) t)
                         (push file files))))))
    (let* ((user-global (join-path dsh-home +user-global-file+))
           (probe (%stat-file user-global file-system signal)))
      (when (eq (getf probe :kind) :present)
        (let ((info (getf probe :info)))
          (funcall add-file
                   (make-instruction-file
                    :chain :user
                    :absolute-path user-global
                    :display-path (%user-global-display-path dsh-home)
                    :target (getf info :target)
                    :version (getf info :version)
                    :size (getf info :size))))))
    (let* ((cwd (normalize-path (getf options :cwd)))
           (project-root (or (getf options :project-root)
                             (find-project-root cwd markers file-system signal))))
      (dolist (dir (ancestor-chain project-root cwd))
        (dolist (candidates (list (getf config :instruction-file-candidates)
                                  (getf config :local-instruction-file-candidates)))
          (dolist (file (%all-existing-instruction-files dir project-root candidates
                                                         file-system signal :project))
            ;; The chain tag is what makes the budget per chain: everything the
            ;; project walk finds is the project chain, one budget for all of it.
            (funcall add-file file)))))
    (nreverse files)))

(defun discover-baseline-instruction-files (options)
  "Discover host-visible user-global and root-to-cwd instruction candidates."
  (mapcar (lambda (file)
            (make-instruction-file
             :absolute-path (instruction-file-absolute-path file)
             :display-path (instruction-file-display-path file)))
          (%discover-instruction-files options (getf options :file-system))))

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(defun %read-host-text (path)
  "PATH's whole text, or NIL when it cannot be read."
  (handler-case (progn (with-open-file (stream path :external-format :utf-8)
      (let ((content (make-string (file-length stream))))
        (subseq content 0 (read-sequence content stream)))))
    (error (condition)
      (declare (ignore condition))
      nil)))

(defun %read-bounded (file max-source-bytes file-system signal)
  "FILE's content under MAX-SOURCE-BYTES, or NIL when unavailable or too large."
  (when (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal))
    (return-from %read-bounded nil))
  (when (and (instruction-file-size file)
             (> (instruction-file-size file) max-source-bytes))
    (return-from %read-bounded nil))
  (handler-case
      (let ((text (if (and file-system (instruction-file-target file))
                      (let ((chunks (file-system-stream-text file-system
                                                             (instruction-file-target file)
                                                             signal))
                            (parts '())
                            (bytes 0))
                        (loop for chunk across chunks
                              do (incf bytes (%utf8-byte-length chunk))
                                 (when (> bytes max-source-bytes)
                                   (return-from %read-bounded nil))
                                 (push chunk parts))
                        (format nil "~{~a~}" (nreverse parts)))
                      (%read-host-text (instruction-file-absolute-path file)))))
        (when (and text (> (%utf8-byte-length text) max-source-bytes))
          (return-from %read-bounded nil))
        text)
    (error () nil)))

(defun dedup-instruction-files-by-directory (files)
  "Drop later candidates whose trimmed content duplicates an earlier sibling.

Different directories never collapse; within one directory the earliest candidate
in discovery order is kept."
  (let ((kept-digests-by-dir (make-hash-table :test #'equal))
        (kept '()))
    (dolist (file files)
      (let* ((dir (%dirname (instruction-file-display-path file)))
             (digests (or (gethash dir kept-digests-by-dir)
                          (setf (gethash dir kept-digests-by-dir) (make-hash-table :test #'equal))))
             (digest (trimmed-instruction-digest
                      (loaded-instruction-file-content file))))
        (unless (gethash digest digests)
          (setf (gethash digest digests) t)
          (push file kept))))
    (nreverse kept)))

(defun %render-replacement-empty (config)
  "The explicit empty replacement set for a baseline with no loaded file."
  (let ((rendered (render-agent-instruction-set '() (list :max-bytes (getf config :max-bytes)
                                                          :replace-previous-baseline t))))
    (make-instruction-baseline-set
     :rendered (getf rendered :rendered)
     :observed '()
     :included (getf rendered :included))))

(defun load-baseline-instruction-set (options file-system)
  "Load a baseline together with the files retained after rendering."
  (let* ((config (resolve-config options))
         (max-bytes (getf config :max-bytes))
         (max-source-bytes (getf config :max-source-bytes)))
    (when (or (not (plusp max-bytes))
              (and (floatp max-bytes)
                   (or (sb-ext:float-nan-p max-bytes) (sb-ext:float-infinity-p max-bytes)))
              (not (plusp max-source-bytes))
              (and (floatp max-source-bytes)
                   (or (sb-ext:float-nan-p max-source-bytes)
                       (sb-ext:float-infinity-p max-source-bytes))))
      (return-from load-baseline-instruction-set nil))
    (let* ((discovered (%discover-instruction-files options file-system))
           (signal (getf options :signal))
           (loaded '()))
      (dolist (file discovered)
        (let ((content (%read-bounded file max-source-bytes file-system signal)))
          (when content
            (push (make-loaded-instruction-file
                   :absolute-path (instruction-file-absolute-path file)
                   :display-path (instruction-file-display-path file)
                   :content content
                   :version (instruction-file-version file))
                  loaded))))
      (setf loaded (nreverse loaded))
      (let ((deduped (dedup-instruction-files-by-directory loaded)))
        (if (null deduped)
            (if (not (eq (getf options :replace-previous-baseline) t))
                nil
                (%render-replacement-empty config))
            (let ((rendered (render-agent-instruction-set
                             deduped
                             (list* :max-bytes max-bytes
                                    (when (getf options :replace-previous-baseline)
                                      (list :replace-previous-baseline
                                            (getf options :replace-previous-baseline)))))))
              (make-instruction-baseline-set
               :rendered (getf rendered :rendered)
               :observed loaded
               :included (getf rendered :included))))))))

(defun load-baseline-instructions (options file-system)
  "Discover, read, and render the baseline instruction chain."
  (let ((loaded (load-baseline-instruction-set options file-system)))
    (and loaded (instruction-baseline-set-rendered loaded))))

;;; ---------------------------------------------------------------------------
;;; Per-scope probing and reading
;;; ---------------------------------------------------------------------------

(defun probe-scope-instruction (scope project-root resolved file-system signal)
  "Probe the current provider metadata for one per-candidate instruction scope."
  (multiple-value-bind (directory candidate-name) (decode-scope-key scope)
    (let* ((dsh-home (getf resolved :dsh-home))
           (dir (cond ((string= directory +user-global-directory+) dsh-home)
                      ((string= directory ".") project-root)
                      (t (join-path project-root directory))))
           (absolute-path (join-path dir candidate-name)))
      (let ((target nil) (info nil))
        (handler-case
            (progn (setf target (file-system-resolve file-system absolute-path :signal signal)
                         info (file-system-stat file-system target signal))
                   ;; A missing target and a non-file target are both a confirmed
                   ;; absence; only a provider exception is unavailable.
                   (unless (and info (eq (fs-info-type info) :file))
                     (return-from probe-scope-instruction (list :kind :absent))))
          (error () (return-from probe-scope-instruction (list :kind :unavailable))))
        (list :kind :present
              :file (make-instruction-file
                     :absolute-path absolute-path
                     :display-path (if (string= directory +user-global-directory+)
                                       (%user-global-display-path dsh-home)
                                       (relative-display project-root absolute-path))
                     :target target
                     :version (fs-info-version info)
                     :size (fs-info-size info)))))))

(defun read-scope-instruction (file max-source-bytes file-system signal)
  "Read one already-probed scope candidate under the configured source cap."
  (let ((content (%read-bounded file max-source-bytes file-system signal)))
    (when content
      (make-loaded-instruction-file
       :absolute-path (instruction-file-absolute-path file)
       :display-path (instruction-file-display-path file)
       :content content
       :version (instruction-file-version file)))))
