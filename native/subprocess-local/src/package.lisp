;;;; package.lisp --- package definition
;;;;
;;;; P3 migration of EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS-LOCAL.  The names of the
;;;; seam this backend implements are imported rather than package-prefixed,
;;;; because a method's generic function and a condition's class are written far
;;;; more often than a reader is; everything else is reached with its own package
;;;; prefix, the way EIKONAL.HARNESS.SUBPROCESS.SUBPROCESS reaches its dependencies.
;;;;
;;;; The seam's abstract SUBPROCESS-RUNTIME class is deliberately NOT imported: it
;;;; is a `cordis:service', and a native service that inherited it would be
;;;; activated a second time by the adapter that provides it under the seam's key
;;;; (docs/migration-playbook.md §2.6).  This module implements the seam's four
;;;; protocol generics directly on its own native class, which is the same protocol
;;;; a consumer calls.
;;;;
;;;; EIKONAL.HARNESS.NATIVE.SERVICE is USEd because this module defines one service
;;;; whose ACTIVATE/DEACTIVATE are specializations.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed.  The port needs it for
;;;; the pipes, the descriptor flags, the process-group signals, the executable
;;;; probe, and the private spill directory, none of which the standard offers.
;;;;
;;;; COLLECT.LISP is the bounded tail collector, SPAWN.LISP the process plumbing,
;;;; and INDEX.LISP the service, which is why the package holds all three: the
;;;; original splits them into `output.ts`, `spawn.ts`, and `index.ts` and the
;;;; split is mirrored in the file names, not in three packages.  The four
;;;; unported sources -- `linux-scope.ts`, `windows-job.ts`, `spawn-runner.ts`, and
;;;; the rest of the runner family -- have no file here at all; SPAWN.LISP's header
;;;; records why.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.subprocess-local
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:subprocess-resolve-executable
                #:subprocess-terminal-environment
                #:subprocess-spawn
                #:subprocess-spawn-terminal
                #:subprocess-handle
                #:subprocess-handle-done
                #:subprocess-handle-terminate
                #:subprocess-handle-wait-for-exit
                #:subprocess-output-reader
                #:subprocess-output-reader-read-from
                #:spawn-spec-argv
                #:spawn-spec-cwd
                #:spawn-spec-stdio
                #:spawn-spec-grace-ms
                #:spawn-spec-signal
                #:spawn-spec-env
                #:stdio-stdin
                #:stdio-stdout
                #:stdio-stderr
                #:stdio-control
                #:collect-mode-p
                #:collect-max-bytes
                #:collect-spill-max-bytes
                #:scrubbed-parent-env
                #:+subprocess-control-env+
                ;; the terminal-process primitive, which TERMINAL.LISP implements
                #:spawn-terminal-spec-argv
                #:spawn-terminal-spec-cwd
                #:spawn-terminal-spec-env
                #:spawn-terminal-spec-rows
                #:spawn-terminal-spec-cols
                #:spawn-terminal-spec-terminal-type
                #:spawn-terminal-spec-shell-activity
                #:spawn-terminal-spec-grace-ms
                #:spawn-terminal-spec-signal
                #:subprocess-terminal-handle
                #:subprocess-terminal-pid
                #:subprocess-terminal-output
                #:subprocess-terminal-done
                #:subprocess-terminal-write
                #:subprocess-terminal-resize
                #:subprocess-terminal-inspect-foreground
                #:subprocess-terminal-inspect-activity
                #:subprocess-terminal-signal-foreground
                #:subprocess-terminal-terminate
                #:+terminal-signals+
                #:terminal-signal-p)
  (:export
   ;; the backend, provided under the seam's `subprocess' key
   #:local-subprocess-runtime
   #:make-local-subprocess-runtime
   #:local-subprocess-runtime-internals
   #:local-subprocess-handle
   ;; the process plumbing
   #:child-env
   #:validate-subprocess-spec
   #:spawn-subprocess
   #:kill-group
   #:prepare-managed-process-binding
   ;; the bounded tail collector
   #:output-collector
   #:collector-push
   #:private-spill-dir
   ;; the process-table view one terminal inspects its world through
   #:process-member
   #:process-member-pid
   #:process-member-identity
   #:process-member-ppid
   #:process-member-pgrp
   #:process-member-session
   #:process-member-tty-nr
   #:process-member-tpgid
   #:process-member-state
   #:process-snapshot
   #:process-snapshot-members
   #:process-snapshot-complete
   #:inspect-processes
   #:snapshot-member
   #:snapshot-tree
   #:snapshot-session
   #:snapshot-foreground-pgid
   #:snapshot-input-waiting-p
   #:snapshot-live-p
   #:member-alive-p
   #:signal-process-group
   #:signal-member
   ;; one shell's own lifecycle reporting
   #:shell-activity
   #:shell-activity-directory
   #:shell-activity-argv
   #:shell-activity-env
   #:shell-activity-invalidate
   #:shell-activity-inspect
   #:shell-activity-dispose
   #:prepare-shell-activity
   ;; the PTY-backed terminal primitive
   #:local-terminal-handle
   #:spawn-terminal
   ;; the refusals this backend authors itself
   #:subprocess-local-error
   #:subprocess-local-error-code
   #:empty-executable-command-error
   #:relative-executable-command-error
   #:relative-executable-command-error-command
   #:invalid-grace-error
   #:spawn-aborted-error
   #:spawn-aborted-error-reason
   #:invalid-argv-error
   #:nul-in-spawn-input-error
   #:nul-in-spawn-input-error-field
   #:invalid-output-mode-error
   #:invalid-output-mode-error-mode
   #:reserved-control-marker-error
   #:reserved-control-marker-error-name
   #:control-channel-unavailable-error
   #:subprocess-teardown-error
   #:subprocess-teardown-error-failures
   #:terminal-argv-error
   #:terminal-exited-error
   #:terminal-foreground-error
   #:terminal-foreground-error-pid
   #:terminal-kill-shell-error
   #:terminal-cleanup-error
   #:terminal-cleanup-error-pids
   #:unknown-terminal-signal-error
   #:unknown-terminal-signal-error-signal
   #:shell-activity-directory-error))
