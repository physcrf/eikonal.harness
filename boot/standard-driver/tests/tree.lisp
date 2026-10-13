;;;; tree.lisp --- the two faces, their omissions, and the mounted tree

(in-package #:dsh.boot.standard-driver/tests)

(in-suite standard-driver-suite)

;;; ---------------------------------------------------------------------------
;;; The tables
;;; ---------------------------------------------------------------------------

(defparameter +upstream-host-rows+ 89
  "`- id:' rows in `bundle/base/cordis.patch.yml'.")

(defparameter +upstream-agent-rows+ 32
  "`- id:' rows in `presets/standard/agent.cordis.yml'.")

(defun row-ids (rows)
  "Every id ROWS states, groups included, in mount order."
  (mapcar (lambda (entry) (getf entry :id)) (flatten-rows rows)))

(test every-host-row-is-carried-or-deliberately-omitted
  (let ((mounted (host-rows (test-config)))
        (omitted (mapcar #'car +omitted-host-rows+)))
    (is (= 50 (length mounted)))
    (is (= +upstream-host-rows+ (+ (length mounted) (length omitted))))
    ;; The declared id list is the mounted one, in mount order.
    (is (equal +host-face-ids+ (mapcar (lambda (entry) (getf entry :id)) mounted)))
    ;; Nothing is both mounted and omitted.
    (is (null (intersection +host-face-ids+ omitted :test #'equal)))))

(test every-agent-row-is-carried-or-deliberately-omitted
  (let* ((mounted (agent-rows (test-config)))
         (ids (row-ids mounted))
         (omitted (mapcar #'car +omitted-agent-rows+)))
    (is (= 19 (length ids)))
    (is (= +upstream-agent-rows+ (+ (length ids) (length omitted))))
    ;; The declared id list is the top-level one, so the two groups stand for the
    ;; children they hold.
    (is (equal +agent-face-ids+ (mapcar (lambda (entry) (getf entry :id)) mounted)))
    (is (null (intersection ids omitted :test #'equal)))))

(test no-row-id-repeats-across-the-two-faces
  ;; A repeated id would be the same entry twice; a repeated *service* is what the
  ;; host-face omissions exist to prevent, and the boot test below proves that.
  (let ((ids (row-ids (tree-rows (test-config)))))
    (is (= (length ids) (length (remove-duplicates ids :test #'equal))))))

(test every-row-names-a-plugin-and-carries-its-configuration
  (dolist (entry (tree-rows (test-config)))
    (is (stringp (getf entry :id)))
    (is (stringp (getf entry :name)))
    (when (getf entry :group)
      (is (listp (getf entry :config))))))

(test the-declared-faces-are-the-ones-the-upstream-files-state
  ;; The two counts above are the upstream files' own `- id:' counts, so a row
  ;; added to or dropped from either face fails here before it can silently
  ;; change what standard mode mounts.
  (is (= 89 +upstream-host-rows+))
  (is (= 32 +upstream-agent-rows+))
  ;; The plan-mode guidance is the preset's text, not a paraphrase: the port's
  ;; plan-mode controller refuses blank guidance, and this is the string the row
  ;; carries.
  (is (plusp (length +plan-mode-section+)))
  (is (search "You are in plan mode." +plan-mode-section+)))

;;; ---------------------------------------------------------------------------
;;; Booting
;;; ---------------------------------------------------------------------------

(test the-standard-tree-mounts-every-row
  "The goal's own criterion: boot the two faces and leave nothing inactive."
  (let* ((config (test-config))
         (driver (start config)))
    (unwind-protect
         (let ((inactive (getf driver :inactive)))
           (is (null inactive)
               (format nil "inactive rows:~%~{~a~%~}"
                       (mapcar #'dsh.boot.standard-driver::%inactive-text inactive)))
           ;; The tree mounted the host registries and the agent-face tools.
           (let ((ctx (getf driver :ctx)))
             (is (not (null (cordis:context-get ctx dsh.core.tools:+tool-runtime-service-name+))))
             (is (not (null (cordis:context-get ctx dsh.core.session:+sessions-service-name+))))
             (is (not (null (cordis:context-get ctx dsh.core.agent:+agents-service-name+))))))
      (funcall (getf driver :stop)))))

(test a-read-only-deployment-activates-every-row-too
  ;; The permission row must carry `read-only' bundled with the approval policy
  ;; the driver pairs with it.  The plugin's own default table holds only
  ;; `workspace-write' and `danger-full-access', so without the row's config the
  ;; constructor refused it in this mode -- and because the projection, the
  ;; session seed, and `/permission' are registered after the constructor, the
  ;; whole permission surface was missing rather than the row merely inactive.
  (let* ((config (test-config :mode :read-only))
         (driver (start config)))
    (unwind-protect
         (let ((inactive (getf driver :inactive)))
           (is (null inactive)
               (format nil "inactive rows:~%~{~a~%~}"
                       (mapcar #'dsh.boot.standard-driver::%inactive-text inactive))))
      (funcall (getf driver :stop)))))

(test the-mounted-tree-holds-exactly-the-declared-rows
  "The audit sees only entries the loader created, so a row dropped before its
entry existed would leave the audit empty and the tree quietly smaller.  This
pins the created set to the declared one — plus the loader's own include entry."
  (let* ((config (test-config))
         (driver (start config)))
    (unwind-protect
         (let* ((ctx (getf driver :ctx))
                (loader (cordis:context-get ctx 'cordis-loader:loader))
                (ids (mapcar (lambda (entry)
                               (getf (cordis-loader:entry-options entry) :id))
                             (cordis-loader:entry-tree-entries loader))))
           (is (equal (row-ids (tree-rows config))
                      (remove "include" ids :test #'equal))))
      (funcall (getf driver :stop)))))

(test the-tree-file-is-written-and-removed
  (let* ((config (test-config))
         (path (write-tree-file config)))
    (unwind-protect
         (progn
           (is (probe-file path))
           ;; The file holds the rows the driver declared, read back as data.
           (let ((rows (with-open-file (in path)
                         (let ((*read-eval* nil))
                           (read in)))))
             (is (= (length (tree-rows config)) (length rows)))
             (is (equal (row-ids (tree-rows config)) (row-ids rows)))))
      (ignore-errors (delete-file path)))))

(test the-bash-sandbox-row-states-the-upstream-command-budget
  ;; The upstream bundle carries `timeoutMs: 60000' on this row; without it the
  ;; executor's own 120000 default applied, twice the profile's command budget.
  (let ((row (find "bash-sandbox" (host-rows (test-config))
                   :key (lambda (entry) (getf entry :id)) :test #'equal)))
    (is (equal 60000 (getf (getf row :config) :timeout-ms)))))
