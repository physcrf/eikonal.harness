;;;; boot.lisp --- mounting the root include and booting the tree
;;;;
;;;; Port of `mountRootInclude` and `boot`.
;;;;
;;;; The original's loader resolves module specifiers, so it registers the
;;;; include and group classes as builtins and hands the include a `file:` URL.
;;;; Here a plugin name is resolved against the plugin table, so the builtins are
;;;; the classes themselves and the include's `:path` is the configuration path
;;;; as given.  One option of the original is gone with that difference: there is
;;;; no `bareModuleBaseUrl`, because no plugin name is a module specifier that a
;;;; host's own package set would resolve.
;;;;
;;;; The diagnostic context BOOT creates exists for one reason: the startup log
;;;; collector has to outlive the root fiber's disposal, because a plugin's
;;;; cleanup can log after the tree is gone.  It is a second context sharing the
;;;; root's logging service, and it is disposed last.

(in-package #:eikonal.harness.boot.app-boot)

(defun mount-root-include (ctx absolute-config-path &optional patches)
  "Mount the root include of CTX over ABSOLUTE-CONFIG-PATH and remember it.

Returns the created entry, or NIL when a surface disposed the whole tree -- taking
the loader service with it -- while the entry was being created.  The entry is
remembered so a later audit recognizes it as required and a profile reload can
find it: the include is app glue rather than a configuration row, and an
unreadable root configuration has to be fatal.

Its id is pinned rather than generated, because it appears in loader failure
chains and a random id would make startup diagnostics differ between runs."
  (let ((loader (cordis:context-get ctx 'cordis-loader:loader)))
    (cordis-loader:register-builtin loader "include" (find-class 'cordis-include:include))
    ;; `cordis:group` alongside it: a group row is how a composition gives one
    ;; isolation realm to a provider and its consumers together, and a
    ;; configuration outside this workspace cannot reach the group plugin by
    ;; whatever name it happens to be registered under.
    (cordis-loader:register-builtin loader "group" (find-class 'cordis-loader:group))
    (let* ((config (list* :path absolute-config-path
                          (when patches (list :patches (copy-list patches)))))
           (id (cordis-loader:entry-tree-create
                loader (list :id "include" :name "cordis:include" :config config))))
      (let ((loader (cordis:context-get ctx 'cordis-loader:loader)))
        (when loader
          (let ((entry (cordis-loader:entry-tree-resolve loader id)))
            (setf (gethash ctx *bootstrap-includes*) entry)
            entry))))))

(defun %deepest-cause (cause)
  "The innermost condition CAUSE wraps, or CAUSE itself.

The walk stops at a cycle rather than looping, so a self-referential cause
terminates the diagnostic instead of replacing the original failure."
  (let ((deepest cause)
        (seen '()))
    (loop while (and (typep deepest 'condition)
                     (not (member deepest seen :test #'eq))
                     (%cause-of deepest))
          do (push deepest seen)
             (setf deepest (%cause-of deepest)))
    deepest))

(defun %startup-log-record (message)
  "The startup log fields BOOT keeps for MESSAGE.

The original keeps `{ts, name, type, args}` and drops the serial number and the
fiber, which belong to the logger rather than to the diagnostic."
  (list :ts (cordis:message-ts message)
        :name (cordis:message-name message)
        :type (cordis:message-type message)
        :args (cordis:message-args message)))

(defun boot (bin-name absolute-config-path &key patches prepare)
  "Boot the loader against ABSOLUTE-CONFIG-PATH and return the settled context.

BIN-NAME prefixes every diagnostic.  PATCHES are optional overlay patches applied
over the included tree.  PREPARE is an optional host setup function of the context,
run after the loader is installed and before any configuration row mounts, so its
failure is reported as host preparation rather than as the plugin tree.

The returned context is the root one, after the startup audit.  A required entry
that did not activate signals STARTUP-ERROR carrying the startup logs; anything
else signals a BOOT-ERROR labelled with the stage it failed in, after disposing
the partial context."
  (let* ((ctx (cordis:make-context))
         (diagnostics (cordis:make-context))
         (startup-logs '())
         (stage "host preparation failed"))
    ;; The collector has to outlive the root fiber, so it is registered on a
    ;; context of its own that shares the root's logging service and is disposed
    ;; last.  Its threshold admits warnings and errors only.
    (setf (cordis:context-logger-service diagnostics)
          (cordis:context-logger-service ctx))
    (cordis:logger-service-add-exporter
     diagnostics
     (cordis:make-exporter
      :levels (let ((levels (make-hash-table :test 'equal)))
                (setf (gethash :default levels) cordis:+log-warn+)
                levels)
      :export-fn (lambda (message)
                   (when (member (cordis:message-type message) '(:warn :error))
                     (setf startup-logs
                           (nconc startup-logs (list (%startup-log-record message))))))))
    (unwind-protect
         (handler-case
             (progn
               (cordis:context-provide ctx 'cordis-loader/config::eikonal.harness.home-path
                                       #'eikonal.harness.util.home-paths:eikonal.harness.home-path)
               ;; Fiber.update discards the restart's failure; observe it here,
               ;; where the waterfall returns, so it reaches the logger rather
               ;; than the activation audit alone.
               (cordis:context-on
                ctx 'internal/update
                (lambda (config no-save next)
                  (declare (ignore config no-save))
                  (handler-case (funcall next)
                    (error (condition) (cordis:context-log-error ctx condition))))
                :global t :prepend t)
               (cordis:context-plugin
                ctx 'cordis-loader:loader
                (list :base-url (format nil "~a/" (%dirname absolute-config-path))))
               (when prepare (funcall prepare ctx))
               (setf stage "plugin tree failed to load")
               (mount-root-include ctx absolute-config-path patches)
               ;; A surface can finish and dispose the whole tree while startup is
               ;; still in flight, before the last entry settles.  The loader
               ;; service goes with it, and the audit describes a live tree, so
               ;; the loader is re-read after settlement rather than audited over
               ;; an application that exited exactly as asked.
               (let ((loader (cordis:context-get ctx 'cordis-loader:loader)))
                 (when loader (cordis-loader:entry-tree-await loader))
                 (unless loader (return-from boot ctx)))
               (audit-startup-entries ctx bin-name)
               ctx)
           (error (cause)
             ;; Root disposal contains cleanup failures per observer, so this
             ;; cannot reject and replace CAUSE.
             (cordis:fiber-dispose (cordis:context-fiber ctx))
             (when (typep cause 'startup-error)
               (setf (startup-error-startup cause)
                     (list :configuration-path absolute-config-path
                           :messages startup-logs))
               (error cause))
             (let* ((deepest (%deepest-cause cause))
                    (stack (cond ((typep deepest 'cordis:aggregate-error)
                                  (format nil "~%~a~%~{~a~^~%~}"
                                          (%error-message deepest)
                                          (mapcar #'format-activation-error
                                                  (cordis:aggregate-error-errors deepest))))
                                 ((and (typep deepest 'condition) (not (eq deepest cause)))
                                  (format nil "~%~a" (%error-message deepest)))
                                 (t ""))))
               (error 'boot-error
                      :message (format nil "~a: ~a: ~a~a"
                                       bin-name stage (%error-message cause) stack)
                      :cause cause))))
      (cordis:fiber-dispose (cordis:context-fiber diagnostics)))))
