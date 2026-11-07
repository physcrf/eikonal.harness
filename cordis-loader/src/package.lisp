;;;; package.lisp --- package definitions
;;;;
;;;; CORDIS-LOADER/CONFIG is the package configuration files are read in.  It
;;;; exists so that an expression written in a file can name the functions its
;;;; scope offers without a package prefix, which is what the original's
;;;; `with (ctx)` gave its own expression language for free.
;;;;
;;;; It is defined first because CORDIS-LOADER takes a local nickname for it,
;;;; and DEFPACKAGE resolves a local nickname against a package that already
;;;; exists.  The nickname is local rather than global so that no other system
;;;; loading into this image can collide with a package spelled CONFIG.

(defpackage #:cordis-loader/config
  (:use #:cl)
  (:export #:*ctx* #:env #:cwd #:ctx-get))

(defpackage #:cordis-loader
  (:use #:cl)
  (:local-nicknames (#:config #:cordis-loader/config))
  (:export
   ;; configuration expressions
   #:expr-p #:expr-form #:+expr-tag+ #:evaluate #:interpolate
   ;; entries
   #:entry-carrier
   #:entry #:entry-p #:make-entry
   #:entry-options #:entry-ctx #:entry-context #:entry-fiber #:entry-parent
   #:entry-subgroup #:entry-subtree #:entry-init-task #:entry-id
   #:entry-owner-entry
   #:entry-disabled #:entry-disabled-of #:entry-evaluate #:entry-refresh
   #:entry-update #:entry-init #:entry-outer-stack
   ;; entry groups
   #:entry-group #:entry-group-p #:make-entry-group
   #:entry-group-data #:entry-group-ctx #:entry-group-context #:entry-group-tree
   #:entry-group-create #:entry-group-unlink #:entry-group-remove
   #:entry-group-update #:entry-group-stop
   #:group #:group-p #:make-group #:group-config
   ;; entry trees
   #:fiber-entry
   #:entry-tree #:entry-tree-p
   #:entry-tree-ctx #:entry-tree-context #:entry-tree-root #:entry-tree-store
   #:entry-tree-enable-logs #:entry-tree-entries #:entry-tree-tasks
   #:entry-tree-await #:entry-tree-ensure-id #:entry-tree-resolve
   #:entry-tree-resolve-group #:entry-tree-create #:entry-tree-remove
   #:entry-tree-update #:entry-tree-persist #:entry-tree-import
   #:entry-tree-show-log
   #:*entry-sep*
   ;; isolation
   #:realm #:realm-p #:realm-store #:realm-suffix #:realm-access #:realm-delete
   #:realm-size
   #:local-realm #:make-local-realm #:local-realm-entry
   #:global-realm #:make-global-realm #:global-realm-label
   #:loader-isolate
   ;; the loader service
   #:loader #:loader-p #:make-loader
   #:loader-config #:loader-builtins #:loader-env-data
   #:loader-check #:loader-locate #:loader-show-log #:loader-exit
   #:loader-unwrap-exports #:loader-persist
   #:register-builtin
   ;; refusals this module authors itself
   #:loader-error #:loader-error-code
   #:entry-resolve-error #:entry-resolve-error-id
   #:not-a-group-error #:not-a-group-error-id
   #:group-without-entry-error
   #:isolate-label-error #:isolate-label-error-name #:isolate-label-error-label
   #:shared-env-error
   #:plugin-resolve-error #:plugin-resolve-error-name
   #:plugin-resolve-error-detail #:plugin-resolve-error-outer-stack))
