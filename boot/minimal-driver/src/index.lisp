;;;; index.lisp --- the driver's entry points: START, STOP, and MAIN
;;;;
;;;; One call boots the minimal tree, binds the socket, and hands the caller the
;;;; three things a host needs: the root context, the bound port, and a function
;;;; that tears both down.  This is the layer the upstream bundle has no
;;;; counterpart for — a `cordis.patch.yml' composes a tree but does not own a
;;;; process — so the shape here is chosen rather than ported: START takes one
;;;; options plist and answers a plist carrying `:CTX', `:PORT', `:SERVER', and a
;;;; `:STOP' function, and STOP accepts that answer.
;;;;
;;;; The booting itself lives in DEPLOYMENT.LISP, because the interactive entry in
;;;; TERMINAL.LISP boots through the same door and opens no port at all.

(in-package #:eikonal.harness.boot.minimal-driver)

(defun parse-options (argv)
  "ARGV as the driver's own option plist.

Accepts `--workspace DIR`, `--port N`, and `--stdio`, the knobs a host has to
state to run the driver from a command line; anything else is refused rather than
ignored, so a typo cannot silently start a server on the wrong workspace.  A
relative workspace is resolved against the working directory here, which is where
the tree's `workspaceRoot` and the spawned shells' cwd both come from."
  (loop with workspace = nil
        with port = nil
        with stdio = nil
        with rest = argv
        while rest
        for flag = (pop rest)
        do (cond
             ((string= flag "--workspace")
              (let ((value (pop rest)))
                (when (or (null value) (zerop (length value)))
                  (error 'driver-config-error :name :workspace))
                (setf workspace (namestring (truename value)))))
             ((string= flag "--port")
              (let* ((value (pop rest))
                     (parsed (and value
                                  (handler-case (parse-integer value)
                                    (error () nil)))))
                (unless (and parsed (<= 0 parsed 65535))
                  (error 'driver-config-error :name :port))
                (setf port parsed)))
             ((string= flag "--stdio") (setf stdio t))
             (t (error 'driver-config-error :name flag)))
        finally (return (append (when workspace (list :workspace workspace))
                                (when port (list :port port))
                                (when stdio (list :stdio t))))))

(defun main (&optional (argv (rest sb-ext:*posix-argv*)))
  "Run the minimal driver in the foreground, serving whichever surface ARGV names.

This is the executable entry the goal asks for.  A host loads this system — by
`--load'-ing a small file, from a saved core, or from a build script — and calls
MAIN with its option list; ARGV defaults to the process's own arguments after the
implementation's, which is what a saved core receives.

Without `--stdio' the process binds a port, prints it, serves `session/run'
requests until a client asks for `server/shutdown', and then stops.  With it the
process opens no port: it reads prompts from standard input and prints each turn
until end of input or `/exit'; see REPL.  ARGV is a parameter so a test can drive
the parsing without starting a process."
  (let ((options (parse-options argv)))
    (if (getf options :stdio)
        (repl options)
        (let* ((driver (start options))
               (server (getf driver :server)))
          (format t "~&minimal driver listening on port ~d~%" (server-port server))
          (force-output)
          (unwind-protect
               (progn
                 (eikonal.harness.threads:join-thread (server-thread server) :default nil)
                 ;; A listener that died of its own error is not a normal stop,
                 ;; and a host reading only "stopped" could not tell.
                 (let ((failure (server-failure server)))
                   (when failure (error failure))))
            (funcall (getf driver :stop)))
          (format t "~&minimal driver stopped~%")
          (force-output)
          nil))))

(defun start (&optional options)
  "Boot the minimal tree over OPTIONS and answer the driver.

OPTIONS is a plist of `:WORKSPACE' (default: the working directory), `:PORT'
(default: 0, an ephemeral port), and `:CONFIG-OVERRIDES' (a plist merged over the
driver configuration; see %RESOLVE-CONFIG).

The answer is a plist carrying `:CTX' (the root context), `:PORT' (the port the
listener is bound to), `:SERVER' (the server), and `:STOP', a function of no
arguments that closes the server and disposes the context.  A tree that fails to
boot signals before a listener exists."
  (let* ((config (resolve-config options)))
    (multiple-value-bind (ctx path) (boot-tree config)
      ;; A listener that cannot bind (the port is taken, say) must not strand the
      ;; tree and its file: the boot is undone before the refusal travels.
      (handler-case
          (let* ((server (make-jsonrpc-server ctx config))
                 (driver (list :ctx ctx
                               :port (server-port server)
                               :server server
                               :config config
                               :tree-path path)))
            (setf (getf driver :stop) (lambda () (stop driver)))
            driver)
        (error (condition)
          (dispose-tree ctx path)
          (error condition))))))

(defun stop (driver)
  "Close DRIVER's server, dispose its deployment, and answer T.

Accepts what START answered.  Disposal is idempotent, and a failure while
disposing cannot strand the socket or the file, so each step is independent."
  (let ((server (getf driver :server)))
    (when server (server-stop server))
    (dispose-tree (getf driver :ctx) (getf driver :tree-path))
    t))
