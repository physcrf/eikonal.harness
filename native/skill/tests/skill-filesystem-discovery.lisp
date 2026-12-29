;;;; discovery.lisp --- the provider, ported from `skill-filesystem.spec.ts'
;;;;
;;;; Differences from the original:
;;;;
;;;;   The watcher cases are not ported
;;;;     The original's `refreshes additions, …', `bounds project watchers …',
;;;;     the followed-symlink refresh, the whole `watcher.spec.ts', and the
;;;;     `validates watcher tunables' case all drive the Chokidar manager this
;;;;     port does not have.  The synchronous `fs/observed' path they complement
;;;;     is ported in full, and it is the path the original's own test names as
;;;;     the `without a watcher' case.
;;;;   The cancellation case is rewritten for a synchronous provider
;;;;     The original starts a load, waits for its read to begin, and then aborts
;;;;     the controller that races the pending promise.  Here the load runs to
;;;;     completion inside the call, so the injected read aborts the lookup's own
;;;;     signal and the provider observes the reason on the way out, which is the
;;;;     arm EIKONAL.HARNESS.SKILL.SKILL's synchronous providers document.
;;;;   `setupLocal' omits `watch'
;;;;     There is no `watch' field to set, so the fixture states only the two
;;;;     home roots.

(in-package #:eikonal.harness.native.skill-filesystem/tests)

(in-suite skill-filesystem-suite)

;;; ---------------------------------------------------------------------------
;;; Local helpers and fixtures
;;; ---------------------------------------------------------------------------

(define-condition turn-cancelled-error (error)
  ()
  (:documentation "A caller's own abort reason, which a lookup must re-signal whole.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "turn cancelled" stream))))

(defun invocation-pair (policy)
  "POLICY as (MODEL-INVOCABLE USER-INVOCABLE)."
  (list (skill-invocation-policy-model-invocable policy)
        (skill-invocation-policy-user-invocable policy)))

(defun write-frontmatter-file (root file-name frontmatter)
  "Write ROOT/FILE-NAME.md whose frontmatter is the given lines, body `Body.'."
  (write-text-file (join-path root (format nil "~a.md" file-name))
                   (format nil "---~%~a~%---~%~%~%Body.~%" frontmatter)))

(defun crlf-join (lines)
  "LINES joined by CRLF."
  (with-output-to-string (out)
    (loop for line in lines
          for first = t then nil
          do (unless first (write-string (format nil "~c~c" #\Return #\Newline) out))
             (write-string line out))))

(defun write-binary-skill (path name description)
  "Write PATH as UTF-8 frontmatter followed by one invalid byte and a newline."
  (let* ((prefix (sb-ext:string-to-octets
                  (format nil "---~%name: ~a~%description: ~a~%---~%~%~%" name description)
                  :external-format :utf-8))
         (octets (make-array (+ (length prefix) 2) :element-type '(unsigned-byte 8))))
    (replace octets prefix)
    (setf (aref octets (length prefix)) #xFF
          (aref octets (1+ (length prefix))) 10)
    (ensure-directories-exist path)
    (with-open-file (stream path :direction :output :if-exists :supersede
                                   :if-does-not-exist :create
                                   :element-type '(unsigned-byte 8))
      (write-sequence octets stream))
    path))

(defun restore-env (name previous)
  "Put NAME back to PREVIOUS, which NIL means it was unset."
  (if previous
      (sb-posix:setenv name previous 1)
      (sb-posix:unsetenv name)))

(defun emit-observed (ctx path &optional actor)
  "Emit the `fs/observed' observation a first-party tool would."
  (context-emit ctx 'fs/observed
                (list :target-key path :display-path path)
                (list :kind :present :version "observed")
                actor))

;;; ---------------------------------------------------------------------------
;;; The native service lifecycle
;;; ---------------------------------------------------------------------------

(test mounting-the-service-registers-a-provider-and-disposing-withdraws-it
  (let* ((home (make-scratch-dir))
         (ctx (make-context)))
    (mount-skill-registry ctx)
    (write-skill (join-path home ".dsh/skills") "service-skill" "Service skill")
    (let ((fiber (mount-skill-filesystem
                  ctx
                  (list :dsh-home (join-path home ".dsh")
                        :agents-home (join-path home ".agents")))))
      (is (equal '("service-skill") (listed-names ctx)))
      ;; The fiber owns the registration, so disposing it runs the service's
      ;; DEACTIVATE and unregisters the provider the ACTIVATE registered.
      (fiber-dispose fiber)
      (is (equal '() (listed-names ctx))))))

;;; ---------------------------------------------------------------------------
;;; Roots and priority
;;; ---------------------------------------------------------------------------

(test discovers-project-custom-user-and-agents-roots-in-priority-order
  (let* ((home (make-scratch-dir))
         (project (make-scratch-dir))
         (custom (make-scratch-dir))
         (bundled (make-scratch-dir)))
    (ensure-directories-exist (format nil "~a/.git/" project))
    (write-skill (join-path home ".agents/skills") "same" "user agents skill")
    (write-skill (join-path home ".dsh/skills") "same" "user dsh skill")
    (write-skill custom "same" "custom skill")
    (write-skill (join-path project ".agents/skills") "same" "project agents skill")
    (write-skill (join-path project ".dsh/skills") "same" "project dsh skill")
    (write-skill custom "custom-only" "custom only")
    (write-skill (join-path home ".dsh/skills/.system") "hidden-system" "hidden system")
    (write-skill bundled "bundled-only" "bundled skill")
    (write-skill bundled "same" "bundled skill")
    (let* ((ctx (setup-local home (list :custom-skill-dirs (vector custom)
                                        :bundled-skill-dir bundled)))
           (options (list :cwd (join-path project "src"))))
      (is (equal '("bundled-only" "custom-only" "same") (listed-names ctx options)))
      (is (string= "custom only" (skill-summary-description (listed ctx "custom-only" options))))
      (is (string= "project dsh skill" (skill-summary-description (listed ctx "same" options))))
      (is (string= "project-dsh" (skill-summary-source (listed ctx "same" options))))
      (is (null (listed ctx "hidden-system" options)))
      (is (string= "bundled" (skill-summary-source (listed ctx "bundled-only" options))))
      (is (string= "Use the skill." (skill-definition-content (loaded ctx "bundled-only"))))
      (let ((no-git (make-scratch-dir)))
        (write-skill (join-path no-git ".dsh/skills") "fallback-root" "Fallback root")
        (is (member "fallback-root" (listed-names ctx (list :cwd no-git))
                    :test #'string=))))))

(test project-skills-override-runtime-while-runtime-overrides-custom-and-user
  (let* ((home (make-scratch-dir))
         (project (make-scratch-dir))
         (custom (make-scratch-dir)))
    (ensure-directories-exist (format nil "~a/.git/" project))
    (write-skill (join-path project ".dsh/skills") "project-name" "Project wins")
    (write-skill custom "runtime-name" "Custom loses")
    (write-skill (join-path home ".dsh/skills") "runtime-name" "User loses")
    (let* ((ctx (setup-local home (list :custom-skill-dirs (vector custom))))
           (registry (skills-of ctx)))
      (skill-registry-register registry ctx
                               (list :name "project-name"
                                     :description "Runtime loses to project"
                                     :content "Runtime body."
                                     :source "runtime"))
      (skill-registry-register registry ctx
                               (list :name "runtime-name"
                                     :description "Runtime wins"
                                     :content "Runtime body."
                                     :source "runtime"))
      (is (string= "Project wins"
                   (skill-summary-description (loaded ctx "project-name" (list :cwd project)))))
      (is (string= "Runtime wins"
                   (skill-summary-description (loaded ctx "runtime-name" (list :cwd project))))))))

;;; ---------------------------------------------------------------------------
;;; Frontmatter through the provider
;;; ---------------------------------------------------------------------------

(test parses-flat-skills-and-filters-invalid-skills
  (let* ((home (make-scratch-dir))
         (root (join-path home ".dsh/skills")))
    (write-flat-skill root "flat-skill" "flat description" "Flat instructions.")
    (write-text-file (join-path root "rich-skill.md")
                     (format nil "---~%name: rich-skill~%description: rich description~%
whenToUse: For richer local parsing~%disable-model-invocation: off~%user-invocable: YES~%
metadata:~%  owner: tests~%---~%~%~%Rich body.~%"))
    (write-text-file (join-path root "bad.md")
                     (format nil "---~%name: Bad_Name~%description: bad~%---~%~%~%bad~%"))
    (write-text-file (join-path root "missing-description.md")
                     (format nil "---~%name: missing-description~%---~%~%~%bad~%"))
    (write-text-file (join-path root "no-frontmatter.md") "No frontmatter.")
    (write-text-file (join-path root "plain-markdown.md")
                     (format nil "# Notes~%Not a skill.~%"))
    (write-text-file (join-path root "open-frontmatter.md")
                     (format nil "---~%name: open-frontmatter"))
    (write-text-file (join-path root "non-object.md")
                     (format nil "---~%[]~%---~%~%~%bad~%"))
    (write-text-file (join-path root "no-trailing-body.md")
                     (format nil "---~%name: no-trailing-body~%description: No trailing body~%---"))
    (write-text-file (join-path root "notes.txt") "ignored")
    (ensure-directories-exist (format nil "~a/" (join-path root "not-a-skill")))
    (write-skill root "user-only-skill" "user-only description" "User-only.")
    (write-text-file (join-path root "user-only-skill/SKILL.md")
                     (format nil "---~%name: user-only-skill~%description: user-only description~%
disable-model-invocation: true~%---~%~%~%User-only.~%"))
    (write-skill root "model-only-skill" "model-only description" "Model-only.")
    (write-text-file (join-path root "model-only-skill/SKILL.md")
                     (format nil "---~%name: model-only-skill~%description: model-only description~%
user-invocable: false~%---~%~%~%Model-only.~%"))
    (let* ((ctx (setup-local home))
           (before (listed-names ctx))
           (flat-summary (listed ctx "flat-skill")))
      (sb-posix:unlink (join-path root "flat-skill.md"))
      (is (equal '("flat-skill" "model-only-skill" "no-trailing-body" "rich-skill" "user-only-skill")
                 before))
      (is (equal '(t t) (invocation-pair (skill-summary-invocation flat-summary))))
      ;; The body has a separate lifecycle from the catalog: the load re-reads
      ;; the file, so a deleted one answers nothing.
      (is (null (loaded ctx "flat-skill")))
      (is (equal '(t t) (invocation-pair
                         (skill-definition-invocation (loaded ctx "no-trailing-body")))))
      (let ((user-only (loaded ctx "user-only-skill")))
        (is (equal '(nil t) (invocation-pair (skill-definition-invocation user-only))))
        (is (string= "User-only." (skill-definition-content user-only))))
      (let ((model-only (loaded ctx "model-only-skill")))
        (is (equal '(t nil) (invocation-pair (skill-definition-invocation model-only))))
        (is (string= "Model-only." (skill-definition-content model-only))))
      (let ((rich (loaded ctx "rich-skill")))
        (is (string= "For richer local parsing" (skill-definition-when-to-use rich)))
        (is (equal '(t t) (invocation-pair (skill-definition-invocation rich))))
        (is (string= "tests" (field (skill-definition-metadata rich) "owner"))))
      (is (null (loaded ctx "Bad_Name"))))))

(test accepts-the-documented-boolean-spellings
  (let* ((home (make-scratch-dir))
         (root (join-path home ".dsh/skills"))
         (truthy '("true" "TRUE" "\"true\"" "yes" "ON" "1" "\"1\""))
         (falsy '("false" "FALSE" "\"false\"" "no" "OFF" "0" "\"0\"")))
    (ensure-directories-exist (format nil "~a/" root))
    (loop for value in truthy
          for index from 0
          do (write-frontmatter-file
              root (format nil "truthy-~d" index)
              (format nil "name: truthy-~d~%description: Truthy ~d~%disable-model-invocation: ~a"
                      index index value)))
    (loop for value in falsy
          for index from 0
          do (write-frontmatter-file
              root (format nil "falsy-~d" index)
              (format nil "name: falsy-~d~%description: Falsy ~d~%user-invocable: ~a"
                      index index value)))
    (let ((ctx (setup-local home)))
      (loop for index from 0 below (length truthy)
            do (is (equal '(nil t)
                          (invocation-pair
                           (skill-definition-invocation
                            (loaded ctx (format nil "truthy-~d" index)))))))
      (loop for index from 0 below (length falsy)
            do (is (equal '(t nil)
                          (invocation-pair
                           (skill-definition-invocation
                            (loaded ctx (format nil "falsy-~d" index))))))))))

(test rejects-legacy-and-invalid-invocation-frontmatter
  (let* ((home (make-scratch-dir))
         (root (join-path home ".dsh/skills")))
    (write-skill root "good-skill" "Good skill")
    (dolist (case '(("legacy-model" . "disableModelInvocation: true")
                    ("legacy-positive-model" . "modelInvocable: false")
                    ("legacy-user" . "userInvocable: false")
                    ("bad-string" . "disable-model-invocation: maybe")
                    ("bad-value" . "user-invocable: null")))
      (write-frontmatter-file root (car case)
                              (format nil "name: ~a~%description: ~a~%~a"
                                      (car case) (car case) (cdr case))))
    (is (equal '("good-skill") (listed-names (setup-local home))))))

(test supports-crlf-frontmatter-and-ignores-delimiter-looking-text
  (let* ((home (make-scratch-dir))
         (root (join-path home ".dsh/skills")))
    (ensure-directories-exist (format nil "~a/" root))
    (write-text-file (join-path root "crlf-skill.md")
                     (crlf-join '("---" "name: crlf-skill" "description: CRLF skill"
                                  "metadata:" "  marker: \"----\"" "---" "" "CRLF body.")))
    (write-text-file (join-path root "block-skill.md")
                     (lines-text (list "---" "name: block-skill" "description: |"
                                       "  Includes a ---- marker that is not a delimiter."
                                       "---" "" "Block body.")))
    (let ((ctx (setup-local home)))
      (let ((crlf (loaded ctx "crlf-skill")))
        (is (string= "CRLF body." (skill-definition-content crlf)))
        (is (string= "----" (field (skill-definition-metadata crlf) "marker"))))
      (let ((block (loaded ctx "block-skill")))
        (is (string= (format nil "Includes a ---- marker that is not a delimiter.~%")
                     (skill-summary-description block)))
        (is (string= "Block body." (skill-definition-content block)))))))

(test skips-invalid-yaml-skill-files-without-hiding-valid-siblings
  (let* ((home (make-scratch-dir))
         (root (join-path home ".dsh/skills"))
         (skips '()))
    (write-skill root "good-skill" "Good skill")
    (write-text-file (join-path root "bad-yaml.md")
                     (format nil "---~%name: bad-yaml~%description: [unclosed~%---~%~%~%Bad body.~%"))
    (handler-bind ((skill-file-skipped (lambda (condition) (push condition skips))))
      (is (equal '("good-skill") (listed-names (setup-local home)))))
    (is (= 1 (length skips)))
    (let ((skip (first skips)))
      (is (search "bad-yaml.md" (skill-file-skipped-path skip)))
      (is (typep (skill-file-skipped-cause skip) 'frontmatter-error)))))

;;; ---------------------------------------------------------------------------
;;; Symbolic links
;;; ---------------------------------------------------------------------------

(test publishes-regular-file-paths-for-linked-skills
  (dolist (with-file-system '(nil t))
    (let* ((home (make-scratch-dir))
           (external (make-scratch-dir))
           (root (join-path home ".dsh/skills")))
      (write-skill external "linked-dir" "Linked directory")
      (write-flat-skill external "linked-flat" "Linked flat")
      (ensure-directories-exist (format nil "~a/" root))
      (sb-posix:symlink (join-path external "linked-dir") (join-path root "linked-dir"))
      (sb-posix:symlink (join-path external "linked-flat.md") (join-path root "linked-flat.md"))
      (sb-posix:symlink (join-path external "missing") (join-path root "broken-link"))
      (sb-posix:symlink "/dev/null" (join-path root "device-link"))
      (let ((ctx (make-context)))
        (when with-file-system
          (mount-test-file-system ctx)
          (setf (test-realpath-resolve (backend-of ctx)) t))
        (mount-skill-registry ctx)
        (mount-skill-filesystem ctx (list :dsh-home (join-path home ".dsh")
                                          :agents-home (join-path home ".agents")))
        (is (equal '("linked-dir" "linked-flat") (listed-names ctx)))
        (dolist (name '("linked-dir" "linked-flat"))
          (let ((path (if (string= name "linked-dir")
                          (join-path external name "SKILL.md")
                          (join-path external "linked-flat.md")))
                (base (if (string= name "linked-dir") (join-path root name) root)))
            (is (string= path (skill-summary-path (listed ctx name))))
            (let* ((definition (loaded ctx name))
                   (resource (skill-summary-resource-base definition)))
              (is (string= path (skill-definition-path definition)))
              (is (eq :directory (skill-resource-base-kind resource)))
              (is (string= base (skill-resource-base-path resource)))
              (is (eq :file (path-info-type (probe path)))))))
        ;; Re-pointing the flat link changes what the next load reads.
        (write-text-file (join-path external "replacement.md")
                         (format nil "---~%name: linked-flat~%description: Replacement~%---~%~%~%Replacement body.~%"))
        (sb-posix:unlink (join-path root "linked-flat.md"))
        (sb-posix:symlink (join-path external "replacement.md")
                          (join-path root "linked-flat.md"))
        (is (string= "Replacement body."
                     (skill-definition-content (loaded ctx "linked-flat"))))))))

;;; ---------------------------------------------------------------------------
;;; The filesystem service
;;; ---------------------------------------------------------------------------

(test uses-the-filesystem-service-for-discovery-reads-and-project-root-lookup
  (let* ((home (make-scratch-dir))
         (project (make-scratch-dir))
         (nested (join-path project "packages/app"))
         (root (join-path home ".dsh/skills")))
    (ensure-directories-exist (format nil "~a/" nested))
    (write-flat-skill root "text-skill" "Text skill" "Text body.")
    (write-flat-skill root "resolve-fail" "Resolve fail" "Resolve body.")
    (write-flat-skill root "stat-fail" "Stat fail" "Stat body.")
    (ensure-directories-exist (format nil "~a/" (join-path root "empty-dir")))
    (ensure-directories-exist (format nil "~a/" (join-path root "directory-skill/SKILL.md")))
    (write-binary-skill (join-path root "binary-skill.md") "binary-skill" "Binary skill")
    (write-skill (join-path project ".agents/skills") "backend-root" "Backend root skill")
    (let ((ctx (make-context)))
      (mount-test-file-system ctx)
      (let ((fs (backend-of ctx)))
        (setf (gethash (join-path root "resolve-fail.md") (test-fail-resolve-paths fs)) t
              (gethash (join-path root "stat-fail.md") (test-fail-stat-paths fs)) t
              (gethash (join-path nested ".git") (test-fail-resolve-paths fs)) t
              (gethash (join-path project "packages/.git") (test-fail-stat-paths fs)) t
              (gethash (join-path project ".git") (test-stat-overrides fs))
              (list :version "virtual-git" :type :directory :size 0)))
      (mount-skill-registry ctx)
      (mount-skill-filesystem ctx (list :dsh-home (join-path home ".dsh")
                                        :agents-home (join-path home ".agents")))
      (is (equal '(("backend-root" . "project-agents") ("text-skill" . "user-dsh"))
                 (map 'list
                      (lambda (summary)
                        (cons (skill-summary-name summary) (skill-summary-source summary)))
                      (skill-registry-list (skills-of ctx) (list :cwd nested)))))
      (is (plusp (test-list-dir-calls (backend-of ctx))))
      (is (null (loaded ctx "binary-skill"))))
    ;; The bundled root is the provider's own installed content: it reads through
    ;; the host even when a filesystem service is composed and would refuse it.
    (let* ((bundled (make-scratch-dir))
           (ctx (make-context)))
      (write-skill bundled "bundled-host" "Bundled host skill")
      (mount-test-file-system ctx)
      (setf (gethash bundled (test-fail-resolve-paths (backend-of ctx))) t)
      (mount-skill-registry ctx)
      (mount-skill-filesystem ctx (list :dsh-home (join-path home ".dsh")
                                        :agents-home (join-path home ".agents")
                                        :bundled-skill-dir bundled))
      (is (string= "bundled" (skill-summary-source (loaded ctx "bundled-host")))))))

(test reports-transient-root-reads-as-incomplete-without-caching
  (let* ((home (make-scratch-dir))
         (root (join-path home ".agents/skills"))
         (ctx (make-context)))
    (write-skill root "stable-skill" "Stable skill")
    (mount-test-file-system ctx)
    (mount-skill-registry ctx)
    (mount-skill-filesystem ctx (list :dsh-home (join-path home ".dsh")
                                      :agents-home (join-path home ".agents")))
    (multiple-value-bind (names complete) (snapshot-of ctx)
      (is (equal '("stable-skill") names))
      (is (eq t complete)))
    (let ((path (join-path root "stable-skill/SKILL.md"))
          (fs (backend-of ctx)))
      (setf (gethash root (test-fail-list-dir-paths fs)) t)
      (emit-observed ctx path (list :name "edit"))
      (multiple-value-bind (names complete) (snapshot-of ctx)
        (is (null names))
        (is (null complete)))
      (remhash root (test-fail-list-dir-paths fs))
      (multiple-value-bind (names complete) (snapshot-of ctx)
        (is (equal '("stable-skill") names))
        (is (eq t complete))))))

(test distinguishes-transient-entry-failures-from-confirmed-disappearance
  (let* ((home (make-scratch-dir))
         (root (join-path home ".agents/skills"))
         (path (join-path root "stable-skill/SKILL.md"))
         (ctx (make-context)))
    (write-skill root "stable-skill" "Stable skill")
    (mount-test-file-system ctx)
    (mount-skill-registry ctx)
    (mount-skill-filesystem ctx (list :dsh-home (join-path home ".dsh")
                                      :agents-home (join-path home ".agents")))
    (let ((fs (backend-of ctx)))
      (flet ((complete-p () (nth-value 1 (snapshot-of ctx)))
             (invalidate () (emit-observed ctx path (list :name "write"))))
        (is (eq t (complete-p)))
        (dolist (table (list (test-error-resolve-paths fs)
                             (test-error-stat-paths fs)
                             (test-error-read-paths fs)))
          (setf (gethash path table) t)
          (invalidate)
          (is (null (complete-p)))
          (remhash path table))
        (setf (gethash path (test-missing-read-paths fs)) t)
        (invalidate)
        (multiple-value-bind (names complete) (snapshot-of ctx)
          (is (null names))
          (is (eq t complete)))
        (remhash path (test-missing-read-paths fs))
        (invalidate)
        (multiple-value-bind (names complete) (snapshot-of ctx)
          (is (equal '("stable-skill") names))
          (is (eq t complete)))))))

(test marks-an-unexpected-native-skill-file-read-failure-incomplete
  (let* ((home (make-scratch-dir))
         (root (join-path home ".agents/skills")))
    (ensure-directories-exist (format nil "~a/" (join-path root "broken-skill/SKILL.md")))
    (multiple-value-bind (names complete) (snapshot-of (setup-local home))
      (is (null names))
      (is (null complete)))))

(test forwards-cancellation-to-filesystem-reads-while-loading-a-skill
  (let* ((home (make-scratch-dir))
         (ctx (make-context)))
    (write-skill (join-path home ".dsh/skills") "abortable-skill" "Abortable skill")
    (mount-test-file-system ctx)
    (mount-skill-registry ctx)
    (mount-skill-filesystem ctx (list :dsh-home (join-path home ".dsh")
                                      :agents-home (join-path home ".agents")))
    (is (equal '("abortable-skill") (listed-names ctx)))
    (let* ((fs (backend-of ctx))
           (signal (make-abort-signal))
           (reason (make-condition 'turn-cancelled-error))
           (read-signal nil))
      (setf (test-stat-signals fs) '()
            (test-read-text-signals fs) '()
            (test-read-text-override fs)
            (lambda (target read-signal-value)
              (declare (ignore target))
              (setf read-signal read-signal-value)
              ;; The read's signal is the lookup's own; aborting it mid-read is
              ;; what the provider then observes on the way out.
              (abort-signal-abort read-signal-value reason)
              (format nil "---~%name: abortable-skill~%description: Abortable skill~%---~%~%~%Body.~%")))
      (let ((condition (signals-condition
                        (lambda ()
                          (skill-registry-get (skills-of ctx) "abortable-skill"
                                              (list :signal signal))))))
        (is (eq reason condition))
        (is (eq signal read-signal))
        (is (equal (list signal) (test-stat-signals fs)))
        (is (equal (list signal) (test-read-text-signals fs)))
        (is (eq reason (abort-signal-reason signal)))))))

;;; ---------------------------------------------------------------------------
;;; First-party invalidation and disposal
;;; ---------------------------------------------------------------------------

(test fs-observed-invalidates-synchronously-without-a-watcher
  (let* ((home (make-scratch-dir))
         (root (join-path home ".agents/skills"))
         (ctx (setup-local home)))
    (is (equal '() (listed-names ctx)))
    (let ((invalidations 0))
      (context-on ctx 'skills/change
                  (lambda (&rest arguments)
                    (declare (ignore arguments))
                    (incf invalidations)))
      (write-skill root "observed-skill" "Observed skill")
      (let ((path (join-path root "observed-skill/SKILL.md")))
        (emit-observed ctx path)
        (emit-observed ctx path (list))
        (emit-observed ctx path (list :name "read"))
        (emit-observed ctx (join-path home "outside.md") (list :name "write"))
        (emit-observed ctx root (list :name "write"))
        (emit-observed ctx (join-path root "observed-skill/references/notes.md") (list :name "write"))
        (emit-observed ctx (join-path home ".dsh/skills/.system/SKILL.md") (list :name "write"))
        (emit-observed ctx (join-path root "flat-skill.md") (list :name "write"))
        (emit-observed ctx path (list :name "edit")))
      (is (= 2 invalidations))
      (is (equal '("observed-skill") (listed-names ctx))))))

(test contains-repeated-disposal-and-late-first-party-observations
  (let* ((home (make-scratch-dir))
         (non-directory (join-path home "not-a-directory"))
         (ctx (make-context)))
    (write-text-file non-directory "not a skill root")
    (write-skill (join-path home ".agents/skills") "disposed-skill" "Disposed skill")
    (mount-skill-registry ctx)
    (let ((provider nil))
      (let ((unregister
              (skill-registry-register-provider
               (skills-of ctx) ctx
               (lambda (control)
                 (setf provider
                       (make-file-system-skill-provider
                        control
                        (list :dsh-home (join-path home ".dsh")
                              :agents-home (join-path home ".agents")
                              :custom-skill-dirs (vector non-directory))))))))
        (is (equal '("disposed-skill")
                   (map 'list #'skill-summary-name (skill-provider-list provider nil))))
        ;; Disposal is idempotent, and a late observation is contained rather
        ;; than signalled.
        (file-system-skill-provider-dispose provider)
        (file-system-skill-provider-dispose provider)
        (file-system-skill-provider-observe-host-mutation
         provider (join-path home ".agents/skills/disposed-skill/SKILL.md"))
        (is (equal '("disposed-skill")
                   (map 'list #'skill-summary-name (skill-provider-list provider nil))))
        (funcall unregister)))))

;;; ---------------------------------------------------------------------------
;;; Default home resolution
;;; ---------------------------------------------------------------------------

(test uses-default-home-root-resolution-without-exposing-builtin-skills
  (let ((previous-dsh-home (uiop:getenv "DSH_HOME"))
        (previous-agents-home (uiop:getenv "DSH_AGENTS_HOME"))
        (previous-bundled (uiop:getenv "DSH_BUNDLED_SKILL_DIR"))
        (env-home (make-scratch-dir)))
    (unwind-protect
         (progn
           (sb-posix:setenv "DSH_HOME" (join-path env-home ".dsh") 1)
           (sb-posix:setenv "DSH_AGENTS_HOME" (join-path env-home ".agents") 1)
           (sb-posix:setenv "DSH_BUNDLED_SKILL_DIR" (join-path env-home "bundled-skills") 1)
           (write-skill (join-path env-home ".dsh/skills") "env-skill" "Env skill")
           (write-skill (join-path env-home "bundled-skills") "env-bundled-skill"
                        "Env bundled skill")
           (let ((ctx (make-context)))
             (mount-skill-registry ctx)
             (mount-skill-filesystem ctx)
             (is (equal '("env-bundled-skill" "env-skill") (listed-names ctx))))
           ;; An isolated provider sees only its explicit roots: the environment
           ;; bundled root is a default root, so `includeDefaultRoots: false'
           ;; drops it and no isolated provider re-claims the app's builtins.
           (let* ((isolated (make-context))
                  (custom (join-path env-home "custom-only")))
             (mount-skill-registry isolated)
             (write-skill custom "custom-isolated-skill" "Custom isolated skill")
             (let ((fiber (mount-skill-filesystem isolated
                                (list :provider-name "isolated"
                                      :include-default-roots nil
                                      :custom-skill-dirs (vector custom)))))
               (is (equal '("custom-isolated-skill") (listed-names isolated)))
               (fiber-dispose fiber)))
           (sb-posix:setenv "DSH_HOME" (join-path env-home "empty-dsh") 1)
           (sb-posix:unsetenv "DSH_BUNDLED_SKILL_DIR")
           (sb-posix:setenv "DSH_AGENTS_HOME" (join-path env-home "empty-agents") 1)
           (let ((empty (make-context)))
             (mount-skill-registry empty)
             (register-skill-filesystem
              empty (skill-filesystem-services empty)
              (eikonal.harness.native.skill-filesystem:make-skill-filesystem-config
               nil))
             (is (equal '() (listed-names empty))))
           (sb-posix:unsetenv "DSH_AGENTS_HOME")
           (let ((control (make-skill-provider-control (make-abort-signal)
                                                       (lambda () nil))))
             (is (string= "filesystem"
                          (skill-provider-name
                           (make-file-system-skill-provider
                            control
                            (list :dsh-home (join-path env-home "empty-dsh"))))))))
      (restore-env "DSH_HOME" previous-dsh-home)
      (restore-env "DSH_AGENTS_HOME" previous-agents-home)
      (restore-env "DSH_BUNDLED_SKILL_DIR" previous-bundled))))
