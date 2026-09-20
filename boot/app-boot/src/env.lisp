;;;; env.lisp --- the layered `.env` snapshot a boot starts from
;;;;
;;;; Port of `loadEnv`, `readEnvLayer`, `loadLayeredEnv`, and the bootstrap name
;;;; tables from `index.ts`.  The harness reads up to two `.env` files -- the
;;;; invoking directory's and the harness home's -- checks both before applying
;;;; either, and refuses a variable that decides how the process starts, where
;;;; its code and instructions load from, or how it reaches the network.
;;;;
;;;; `parseEnv` is Node's `util.parseEnv`, which the original imports from
;;;; `node:util`.  Its rules are not obvious and are pinned here rather than
;;;; invented: `\r` is removed everywhere rather than treated as a line break,
;;;; the `export` keyword must be followed by a space, a quoted value's scan for
;;;; its closing quote crosses newlines, and an unterminated quote falls back to
;;;; the rest of the line with the quote kept.  Each of those is a case a
;;;; reasonable reading of "dotenv" would get wrong.
;;;;
;;;; The names still include the interpreter startup hooks (PERL5OPT, PYTHONPATH,
;;;; RUBYOPT, the JAVA_ ones) because a booted harness spawns subprocesses, so a
;;;; discovered file setting one of them is exactly the redirect this list is
;;;; meant to refuse.

(in-package #:dsh.boot.app-boot)

;;; ---------------------------------------------------------------------------
;;; What a discovered file may not set
;;; ---------------------------------------------------------------------------

(defparameter +bootstrap-names+
  '("PATH" "HOME" "USERPROFILE" "SHELL"
    "NODE_OPTIONS" "NODE_PATH" "NODE_EXTRA_CA_CERTS"
    "LD_PRELOAD" "LD_LIBRARY_PATH" "LD_AUDIT"
    ;; interpreter startup hooks
    "BASH_ENV" "ENV" "SHELLOPTS" "BASHOPTS"
    "PERL5OPT" "PERL5LIB" "PYTHONSTARTUP" "PYTHONPATH" "RUBYOPT" "RUBYLIB"
    "JAVA_TOOL_OPTIONS" "_JAVA_OPTIONS" "JDK_JAVA_OPTIONS"
    "PYTHONHOME"
    ;; version-control hooks, config redirects, and ambient command selectors
    "GIT_SSH" "GIT_SSH_COMMAND" "GIT_EXTERNAL_DIFF" "GIT_PAGER" "GIT_EDITOR"
    "GIT_ASKPASS" "SSH_ASKPASS"
    "GIT_CONFIG_GLOBAL" "GIT_CONFIG_SYSTEM" "GIT_CONFIG_COUNT"
    "EDITOR" "VISUAL" "PAGER" "BROWSER"
    ;; network reach and trust
    "DEEPSEEK_BASE_URL" "DEEPSEEK_SEARCH_BASE_URL"
    "SSL_CERT_FILE" "SSL_CERT_DIR"
    "HTTP_PROXY" "HTTPS_PROXY" "ALL_PROXY" "NO_PROXY"
    "REQUESTS_CA_BUNDLE" "CURL_CA_BUNDLE"
    "NODE_TLS_REJECT_UNAUTHORIZED")
  "Exact names no discovered file may set.")

(defparameter +bootstrap-prefixes+ '("DSH_" "XDG_" "DYLD_" "BASH_FUNC_")
  "Name prefixes no discovered file may set.")

(defparameter +home-layer-proxy-names+ '("HTTP_PROXY" "HTTPS_PROXY" "ALL_PROXY" "NO_PROXY")
  "The bootstrap names the harness home's own `.env` may still set.

A proxy chooses the route every request takes, so the invoking directory's file --
which arrives with a clone -- keeps refusing them.  The home file is the user's
own, and `DSH_HOME` is itself bootstrap-only, so no `.env` can relocate this
exemption.  The CA and TLS names in the same group stay refused everywhere: they
change what is trusted, not where traffic goes.")

(defun is-bootstrap-only (name)
  "Return T when only the inherited environment may supply NAME."
  (let ((upper (string-upcase name)))
    (or (member upper +bootstrap-names+ :test #'string=)
        (some (lambda (prefix) (uiop:string-prefix-p prefix upper))
              +bootstrap-prefixes+))))

;;; ---------------------------------------------------------------------------
;;; Parsing one file
;;; ---------------------------------------------------------------------------

(defun %strip-export (key)
  "KEY with a leading `export` keyword removed.

The keyword must be followed by a space, and what follows it must still name
something.  Both halves matter: `export\\tA=1` keeps the key `export\\tA` because
the separator is a tab, and `export =1` keeps the key `export` because trimming
the key first leaves no space for the test to find."
  (let ((length (length key)))
    (if (and (> length 7)
             (string= "export" key :end1 6 :end2 6)
             (char= (char key 6) #\Space))
        (string-trim '(#\Space #\Tab) (subseq key 7))
        key)))

(defun %unescape-newlines (text)
  "Replace the two-character sequence `\\n` with a newline, leaving every other
backslash as it stands.

That is the one escape Node's parser processes inside a double-quoted value.
`\\t` stays literal and `\\\"` does not escape the quote, so a value cannot escape
its own closing quote."
  (with-output-to-string (out)
    (loop with length = (length text)
          for index = 0 then (1+ index)
          while (< index length)
          do (if (and (char= (char text index) #\\)
                      (< (1+ index) length)
                      (char= (char text (1+ index)) #\n))
                 (progn (write-char #\Newline out) (incf index))
                 (write-char (char text index) out)))))

(defun parse-env (content)
  "Parse CONTENT as a `.env` file, returning an alist in first-seen order.

A name that appears twice keeps its first position and its last value, which is
what `Object.keys` order plus assignment gives the original."
  (let* ((content (remove #\Return content))
         (length (length content))
         (table (make-hash-table :test 'equal))
         (cells '()))
    (flet ((skip-blanks (index)
             (loop while (and (< index length)
                              (member (char content index) '(#\Space #\Tab)))
                   do (incf index) finally (return index)))
           (skip-to-eol (index)
             (loop while (and (< index length)
                              (not (char= (char content index) #\Newline)))
                   do (incf index) finally (return index)))
           (record (name value)
             (let ((cell (gethash name table)))
               (if cell
                   (setf (cdr cell) value)
                   (let ((cell (cons name value)))
                     (setf (gethash name table) cell)
                     (push cell cells))))))
      (loop with index = 0
            while (< index length)
            do (setf index (skip-blanks index))
               (cond
                 ((>= index length))
                 ((char= (char content index) #\Newline) (incf index))
                 ((char= (char content index) #\#)
                  (setf index (skip-to-eol index)))
                 (t
                  (let* ((start index)
                         (stop (loop for position = index then (1+ position)
                                     while (and (< position length)
                                                (not (char= (char content position) #\=))
                                                (not (char= (char content position) #\Newline)))
                                     finally (return position))))
                    (setf index stop)
                    (if (or (>= index length) (char= (char content index) #\Newline))
                        ;; no `=` on this line
                        nil
                        (let* ((raw (string-trim '(#\Space #\Tab)
                                                 (subseq content start stop)))
                               (name (%strip-export raw)))
                          (incf index)
                          (if (string= name "")
                              (setf index (skip-to-eol index))
                              (let ((value-start (skip-blanks index)))
                                (setf index value-start)
                                (cond
                                  ((and (< index length)
                                        (member (char content index) '(#\" #\')))
                                   (let* ((quote-character (char content index))
                                          (close (loop for position = (1+ index)
                                                         then (1+ position)
                                                       while (and (< position length)
                                                                  (not (char= (char content position)
                                                                              quote-character)))
                                                       finally (return position))))
                                     (if (< close length)
                                         (let ((raw (subseq content (1+ index) close)))
                                           (record name
                                                   (if (char= quote-character #\")
                                                       (%unescape-newlines raw)
                                                       raw))
                                           ;; the rest of the line after the quote is ignored
                                           (setf index (skip-to-eol (1+ close))))
                                         ;; unterminated: the rest of the line, quote included
                                         (let ((end (skip-to-eol index)))
                                           (record name (subseq content index end))
                                           (setf index end)))))
                                  (t
                                   (let* ((end (loop for position = index then (1+ position)
                                                     while (and (< position length)
                                                                (not (char= (char content position) #\Newline))
                                                                (not (char= (char content position) #\#)))
                                                     finally (return position)))
                                          (raw (subseq content index end)))
                                     (record name (string-right-trim '(#\Space #\Tab) raw))
                                     (setf index (if (and (< end length)
                                                          (char= (char content end) #\#))
                                                     (skip-to-eol end)
                                                     end)))))))))))))
      (nreverse cells))))

;;; ---------------------------------------------------------------------------
;;; Applying the layers
;;; ---------------------------------------------------------------------------

(defun %warn-line (line)
  "Write LINE to the error stream, which is where the original's default sink
puts it."
  (write-string line *error-output*)
  (finish-output *error-output*))

(defun %process-environment-alist ()
  "The inherited environment as an alist, the way `{...process.env}` copies it.

SBCL is the only implementation this port targets, and it is the one that can
enumerate the environment."
  (loop for entry in (sb-ext:posix-environ)
        for separator = (position #\= entry)
        when separator
          collect (cons (subseq entry 0 separator) (subseq entry (1+ separator)))))

(defun load-env (bin-name &optional (dir (%cwd)) (warn #'%warn-line))
  "Load the optional gitignored `.env` from DIR into the process environment.

A missing file leaves the ambient environment alone; every other read failure is
reported through WARN.  The values are applied as they parse, without the
bootstrap check LOAD-LAYERED-ENV performs: this is the original's
`process.loadEnvFile`, which a host calls on its own behalf rather than as a
discovered layer."
  (let ((path (%resolve dir ".env")))
    (handler-case
        (dolist (pair (parse-env (uiop:read-file-string path)))
          (setf (uiop:getenv (car pair)) (cdr pair)))
      (error (condition)
        (unless (file-absent-p path)
          (funcall warn (format nil "~a: failed to load .env: ~a~%" bin-name condition)))))
    nil))

(defun read-env-layer (bin-name dir warn home)
  "Parse DIR's `.env` without applying it, rejecting bootstrap-only names.

Returns a plist (:PATH :VALUES) or NIL when the file is absent or unreadable.
HOME is the resolved harness home, which is the one directory whose file may
still set the proxy names."
  (let* ((path (%resolve dir ".env"))
         (home-layer (string= (%resolve (%cwd) dir) home))
         (text (handler-case (uiop:read-file-string path)
                 (error (condition)
                   (unless (file-absent-p path)
                     (funcall warn (format nil "~a: failed to load .env: ~a~%"
                                           bin-name condition)))
                   (return-from read-env-layer nil)))))
    (let ((values (parse-env text)))
      (dolist (pair values)
        (let ((name (car pair)))
          (when (is-bootstrap-only name)
            (let ((proxy (member (string-upcase name) +home-layer-proxy-names+
                                 :test #'string=)))
              (unless (and home-layer proxy)
                (error "~a: ~a sets ~s, which only the launching environment may set ~
                        (it decides how this process starts, where its code and ~
                        instructions load from, or how it reaches the network); ~a"
                       bin-name path name
                       (if proxy
                           (format nil "export ~a, or put it in ~a/.env, which does ~
                                        not travel with a repository"
                                   name home)
                           (format nil "export ~a instead of putting it in a .env file"
                                   name))))))))
      (list :path path :values values))))

(defun load-layered-env (bin-name &optional (cwd (%cwd)) (warn #'%warn-line))
  "Load the inherited > invoking-directory > harness-home environment snapshot.

The harness home resolves before either file, both files are checked before
either is applied, and an accepted value never replaces an inherited one.  The
snapshot records which layer supplied each value, so a consumer can tell a
proxied run from a direct one."
  (let* ((home (dsh.util.home-paths:resolve-dsh-home))
         (inherited (%process-environment-alist))
         (project (read-env-layer bin-name cwd warn home))
         (user (unless (string= home (%resolve (%cwd) cwd))
                 (read-env-layer bin-name home warn home))))
    (dolist (layer (list project user))
      (when layer
        (dolist (pair (getf layer :values))
          (unless (uiop:getenv (car pair))
            (setf (uiop:getenv (car pair)) (cdr pair))))))
    (dsh.util.launch-environment:create-launch-environment-snapshot
     (append (list (list :source :process :values inherited))
             (when project
               (list (list :source :project-env
                           :path (getf project :path)
                           :values (getf project :values))))
             (when user
               (list (list :source :user-env
                           :path (getf user :path)
                           :values (getf user :values))))))))
