;;;; registry.lisp --- which registries one package operation asks
;;;;
;;;; Port of `packages/boot/plugin-manager/src/registry.ts': the URL form pnpm
;;;; compares registries in, the ordered plan one operation asks, and what a
;;;; failed attempt could not reach.
;;;;
;;;; Differences from the original:
;;;;   The plan input is a plist
;;;;     `(:REGISTRY URL|:pnpm :FALLBACK-REGISTRIES (URL…) :RESOLVED URL|NIL)' is the
;;;;     original's `PluginRegistries'; `:PNPM' stands for the `null' that names the
;;;;     registry pnpm's own configuration provides.
;;;;   URL parsing is explicit
;;;;     The original uses WHATWG `URL'; this walks the scheme authority and path
;;;;     itself, which is all the normalization needs — lower-case host, trailing
;;;;     slash on the path — and refuses anything that is not http(s).
;;;;   Failure attribution answers a keyword
;;;;     `:registry', `:spec-host', or `:other', as the original's union.

(in-package #:eikonal.harness.boot.plugin-manager)

(defparameter +official-npm-registry+ "https://registry.npmjs.org/"
  "npm's own registry: what pnpm names without configuration.")

(defparameter +npmmirror-registry+ "https://registry.npmmirror.com/"
  "Public npmmirror URL, the shipped fallback.")

(defparameter +next-registry-kinds+
  '(:network :timeout :not-found :no-matching-version)
  "The failure kinds after which another registry can answer differently.")

(defparameter +error-line-scanner+
  (ppcre:create-scanner "ERR_|ERROR|\\berror\\b|fatal:|Could not resolve|unable to access|ssh:|\\bE[A-Z]{4,}\\b")
  "A line of pnpm or git output that reports a failure.")

(defstruct (registry-url (:constructor %make-registry-url (&key scheme host port path)))
  "A parsed registry URL: its scheme, host, optional port, and path."
  (scheme "https")
  (host "")
  (port nil)
  (path "/"))

(defun parse-registry-url (url)
  "URL as a REGISTRY-URL, or NIL when it is not an http(s) URL."
  (when (stringp url)
    (let ((scheme-end (search "://" url)))
      (when scheme-end
        (let ((scheme (string-downcase (subseq url 0 scheme-end)))
              (rest (subseq url (+ scheme-end 3))))
          (when (member scheme '("http" "https") :test #'equal)
            (let* ((slash (position #\/ rest))
                   (authority (if slash (subseq rest 0 slash) rest))
                   (path (if slash (subseq rest slash) "/"))
                   (colon (position #\: authority)))
              (when (plusp (length authority))
                (%make-registry-url
                 :scheme scheme
                 :host (string-downcase (if colon (subseq authority 0 colon) authority))
                 :port (and colon (subseq authority (1+ colon)))
                 :path (if (plusp (length path)) path "/"))))))))))

(defun normalize-registry (url)
  "URL in the form pnpm compares registries in: lower-case host, trailing slash.

Signals for anything that is not an http(s) URL, as the original's TypeError does."
  (let ((parsed (parse-registry-url url)))
    (unless parsed
      (error "a registry must be an http(s) URL: ~a" url))
    (let ((path (registry-url-path parsed)))
      (unless (and (plusp (length path))
                   (char= (char path (1- (length path))) #\/))
        (setf path (concatenate 'string path "/")))
      (format nil "~a://~a~@[:~a~]~a"
              (registry-url-scheme parsed)
              (registry-url-host parsed)
              (registry-url-port parsed)
              path))))

;;; ---------------------------------------------------------------------------
;;; The plan
;;; ---------------------------------------------------------------------------

(defun %pnpm-registry-p (registry)
  (eq registry :pnpm))

(defun %registry-key (registry own)
  "What REGISTRY is compared as: pnpm's own stands for the URL it names."
  (if (%pnpm-registry-p registry)
      own
      (normalize-registry registry)))

(defun registry-plan (requested configured)
  "The registries one operation asks, first to last.

REQUESTED is the caller's registry, or NIL to defer to the configured first one.
CONFIGURED is `(:registry … :fallback-registries (…) :resolved URL|NIL)', where
`:pnpm' names the registry pnpm's own configuration provides.

A requested registry is asked first when it is one of them and alone otherwise, so
a private registry never falls through to a public one; pnpm's own belongs to the
set only when what it names is known to be public."
  (let* ((own (let ((resolved (getf configured :resolved)))
                (and resolved (normalize-registry resolved))))
         (fallbacks (mapcar #'normalize-registry
                            (copy-list (getf configured :fallback-registries))))
         (own-is-public (and own (or (equal own +official-npm-registry+)
                                     (member own fallbacks :test #'equal))))
         (known '())
         (keys '()))
    (dolist (registry (cons (getf configured :registry)
                            (copy-list (getf configured :fallback-registries))))
      (when (and (%pnpm-registry-p registry) (not own-is-public))
        (return))
      (let ((key (%registry-key registry own)))
        (unless (member key keys :test #'equal)
          (push (if (%pnpm-registry-p registry) :pnpm (normalize-registry registry)) known)
          (push key keys))))
    (setf known (nreverse known)
          keys (nreverse keys))
    (let* ((first (or requested (getf configured :registry)))
           (first-key (%registry-key first own))
           (normalized-first (if (%pnpm-registry-p first) :pnpm (normalize-registry first))))
      ;; A private or unknown registry of pnpm's own, whichever way it was asked
      ;; for, is asked alone.
      (if (and (or (%pnpm-registry-p first) (equal first-key own)) (not own-is-public))
          (list normalized-first)
          (if (not (member first-key keys :test #'equal))
              (list normalized-first)
              (cons normalized-first
                    (loop for registry in known
                          for key in keys
                          unless (equal key first-key) collect registry)))))))

;;; ---------------------------------------------------------------------------
;;; Failure attribution
;;; ---------------------------------------------------------------------------

(defun attribute-failure (kind log spec)
  "What a failed attempt could not reach: `:registry', `:spec-host', or `:other'.

KIND is the failure kind, LOG what the attempt printed, and SPEC the parsed install
spec (a plist of `:kind' and, for a git or tarball spec, `:host')."
  (unless (member kind +next-registry-kinds+ :test #'eq)
    (return-from attribute-failure :other))
  (let* ((spec-kind (getf spec :kind))
         (host (when (member spec-kind '(:git :tarball) :test #'eq)
                 (let ((host (getf spec :host)))
                   (and host (string-downcase host))))))
    (if (null host)
        :registry
        (if (some (lambda (line)
                    (and (ppcre:scan +error-line-scanner+ line)
                         (search (string-downcase host) (string-downcase line))))
                  (uiop:split-string log :separator '(#\Newline)))
            :spec-host
            :registry))))
