;;;; launch-environment.lisp --- trust order, provenance, and the fallback

(in-package #:eikonal.harness.util.launch-environment/tests)

(in-suite launch-environment-suite)

(defun layered ()
  "A three-layer snapshot where every layer supplies SHARED."
  (snapshot (cons :process '(("SHARED" . "from-process") ("ONLY_PROCESS" . "p")))
            (cons :project-env '(("SHARED" . "from-project") ("ONLY_PROJECT" . "j")))
            (cons :user-env '(("SHARED" . "from-user") ("ONLY_USER" . "u")))))

;;; ---------------------------------------------------------------------------
;;; Resolution
;;; ---------------------------------------------------------------------------

(test resolution-walks-every-layer-most-trusted-first
  "The winning entry carries its value and the layer that supplied it."
  (let ((environment (layered)))
    (let ((entry (launch-environment-get environment "SHARED")))
      (is (string= "from-process" (launch-environment-entry-value entry)))
      (is (eq :process (launch-environment-entry-source entry)))
      ;; No file stands behind the inherited environment.
      (is (null (launch-environment-entry-path entry))))
    (let ((entry (launch-environment-get environment "ONLY_PROJECT")))
      (is (string= "j" (launch-environment-entry-value entry)))
      (is (eq :project-env (launch-environment-entry-source entry)))
      (is (string= "/tmp/project-env.env" (launch-environment-entry-path entry))))
    (let ((entry (launch-environment-get environment "ONLY_USER")))
      (is (string= "u" (launch-environment-entry-value entry)))
      (is (eq :user-env (launch-environment-entry-source entry))))
    (is (null (launch-environment-get environment "ABSENT")))))

(test filtering-layers-does-not-change-their-trust-order
  "A routing field that must never come from a project directory is reached by
listing the layers, never by reordering them."
  (let ((environment (layered)))
    (is (null (launch-environment-get-from environment "ONLY_PROJECT"
                                            '(:process :user-env))))
    (let ((entry (launch-environment-get-from environment "SHARED"
                                               '(:user-env :process))))
      (is (string= "from-process" (launch-environment-entry-value entry)))
      (is (eq :process (launch-environment-entry-source entry))))
    (is (null (launch-environment-get-from environment "SHARED" '())))))

(test construction-copies-each-layer
  "Mutating the caller's alist after construction cannot change the snapshot."
  (let* ((values (list (cons "KEY" "first")))
         (environment (create-launch-environment-snapshot
                       (list (list :source :process :values values)))))
    (setf (cdr (assoc "KEY" values :test #'string=)) "second")
    (push (cons "LATE" "added") values)
    (is (string= "first" (value-of environment "KEY")))
    (is (null (launch-environment-get environment "LATE")))))

(test an-empty-value-is-a-present-value
  "An empty value is kept, for its owner to judge."
  (let ((environment (snapshot (cons :process '(("EMPTY" . ""))))))
    (let ((entry (launch-environment-get environment "EMPTY")))
      (is (not (null entry)))
      (is (string= "" (launch-environment-entry-value entry))))))

(test lookups-are-canonical-regardless-of-construction-order
  "The layers are searched in trust order, not in the order they were given."
  (let ((environment (snapshot (cons :user-env '(("K" . "u")))
                               (cons :process '(("K" . "p"))))))
    (is (string= "p" (value-of environment "K")))))

(test names-are-matched-exactly
  "POSIX environment names are case-sensitive, so a case variant is a
different variable."
  (let ((environment (snapshot (cons :process '(("Path" . "upper"))))))
    (is (string= "upper" (value-of environment "Path")))
    (is (null (launch-environment-get environment "PATH")))))

;;; ---------------------------------------------------------------------------
;;; SSH detection
;;; ---------------------------------------------------------------------------

(test ssh-markers-count-only-from-the-process-layer
  "A marker in a project or user `.env` says nothing about how this process
was launched."
  (dolist (name '("SSH_CONNECTION" "SSH_TTY"))
    (dolist (source '(:process :project-env :user-env))
      (let ((environment (snapshot (cons source (list (cons name "ssh-marker"))))))
        (is (eq (eq source :process) (launched-through-ssh environment)))))))

(test absent-or-empty-inherited-markers-stay-local
  "Neither an unset marker nor an empty one, nor a stale `.env` copy, claims
an SSH session."
  (dolist (values (list '()
                        '(("SSH_CONNECTION" . "") ("SSH_TTY" . ""))))
    (let ((environment (snapshot (cons :process values)
                                 (cons :project-env '(("SSH_CONNECTION" . "stale-connection")))
                                 (cons :user-env '(("SSH_TTY" . "stale-tty"))))))
      (is (not (launched-through-ssh environment))))))

;;; ---------------------------------------------------------------------------
;;; The launcher's snapshot
;;; ---------------------------------------------------------------------------

(cordis:defplugin launch-environment-probe () (ctx config)
  (declare (ignore ctx config))
  nil)

(test the-launcher-snapshot-is-returned-when-provided
  (let* ((root (cordis:make-context))
         (environment (layered)))
    (cordis:context-provide root +dsh-launch-environment-key+ environment)
    (is (eq environment (launch-environment-of root)))))

(test a-bare-context-falls-back-to-the-inherited-environment
  "With no launcher, the process layer is the only layer."
  (let* ((root (cordis:make-context))
         (environment (launch-environment-of root)))
    (let ((entry (launch-environment-get environment "PATH")))
      (is (not (null entry)))
      (is (eq :process (launch-environment-entry-source entry)))
      (is (string= (uiop:getenv "PATH")
                   (launch-environment-entry-value entry))))))

(test a-plugin-context-whose-launcher-provided-nothing-falls-back
  "A missing name signals on a plugin context rather than returning NIL, so the
fallback has to survive that."
  (let* ((root (cordis:make-context))
         (fiber (cordis:context-plugin root 'launch-environment-probe))
         (environment (launch-environment-of (cordis:fiber-ctx fiber))))
    (is (not (null (launch-environment-get environment "PATH"))))))

(test a-plugin-context-finds-the-launcher-snapshot
  "The snapshot provided on the root is visible to a dependent plugin."
  (let* ((root (cordis:make-context))
         (environment (layered)))
    (cordis:context-provide root +dsh-launch-environment-key+ environment)
    (let ((fiber (cordis:context-plugin root 'launch-environment-probe)))
      (is (eq environment (launch-environment-of (cordis:fiber-ctx fiber)))))))
