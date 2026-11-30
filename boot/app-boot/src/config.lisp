;;;; config.lisp --- which configuration file a run boots
;;;;
;;;; Port of `resolveConfigPath`.  One function, but it is the only place that
;;;; knows a replay run boots a different file from a normal one, so it is worth
;;;; its own compile unit: the rest of boot reads whatever path it returns.
;;;;
;;;; The original swaps the `cordis.yml` basename for `cordis.snapshot.yml`.  A
;;;; configuration here is Lisp data, so the file is `cordis.lisp` and the replay
;;;; file beside it is `cordis.snapshot.lisp`.  The rule is the same suffix
;;;; replacement, not a fixed filename: a path ending in `cordis.lisp` keeps its
;;;; directory and its prefix, so `my-cordis.lisp` becomes
;;;; `my-cordis.snapshot.lisp`, exactly as `my-cordis.yml` does upstream.

(in-package #:eikonal.harness.boot.app-boot)

(alexandria:define-constant +replay-suffix+ "cordis.lisp"
  :test #'equalp
  :documentation "Basename suffix a replay run replaces.")

(alexandria:define-constant +replay-name+ "cordis.snapshot.lisp"
  :test #'equalp
  :documentation "What a replay run replaces that suffix with.")

(defun resolve-config-path (config-path snapshot-mode &optional (cwd (%cwd)))
  "Resolve the configuration to boot to an absolute path.

CONFIG-PATH is absolute or relative to CWD, and SNAPSHOT-MODE is the bin's
`$DSH_SNAPSHOT` value.  Only the value `replay` swaps the basename, and only when
the basename carries the suffix a replay file is written beside; every other mode
and every other name keeps the path it was given."
  (let ((absolute (%resolve cwd config-path)))
    (unless (string= snapshot-mode "replay")
      (return-from resolve-config-path absolute))
    (let ((name (%basename absolute)))
      (if (uiop:string-suffix-p name +replay-suffix+)
          (%resolve (%dirname absolute)
                    (concatenate 'string
                                 (subseq name 0 (- (length name) (length +replay-suffix+)))
                                 +replay-name+))
          absolute))))
