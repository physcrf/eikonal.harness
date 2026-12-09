;;;; index.lisp --- named, budgeted editor context sections (RH1.3 protocol slice)

(in-package #:eikonal.harness.native.context-provider)

(defstruct (context-provider (:constructor %make-context-provider))
  "One named context source: NAME, PRIORITY, optional MAX-TOKENS and COLLECT.

COLLECT is called with the caller's context and answers a string or a
context-section. A higher PRIORITY is rendered first."
  (name nil :type keyword)
  (priority 0 :type integer)
  (max-tokens nil :type (or null integer))
  (collect nil :type function))

(defstruct (context-section (:constructor %make-context-section))
  (name nil :type keyword)
  (text "" :type string)
  (tokens 0 :type integer))

(defun make-context-section (name text &key tokens)
  (let ((text (or text "")))
    (%make-context-section
     :name (if (keywordp name) name (intern (string-upcase (string name)) :keyword))
     :text text
     :tokens (or tokens (ceiling (length text) 4)))))

(defvar *context-providers* '()
  "Providers in registration order; CONTEXT-PROVIDERS sorts a copy.")

(defun context-provider-name-key (name)
  (if (keywordp name) name (intern (string-upcase (string name)) :keyword)))

(defun make-context-provider (name &key (priority 0) max-tokens collect)
  (unless (functionp collect)
    (error "context provider ~s needs a function :collect" name))
  (%make-context-provider
   :name (context-provider-name-key name)
   :priority priority
   :max-tokens max-tokens
   :collect collect))

(defun register-context-provider (provider)
  "Register PROVIDER, replacing an existing provider with the same name."
  (check-type provider context-provider)
  (setf *context-providers*
        (cons provider (remove (context-provider-name provider)
                               *context-providers*
                               :key #'context-provider-name)))
  provider)

(defmacro define-context-provider (name &key (priority 0) max-tokens collect)
  "Register a context provider at load time.

  (define-context-provider :current-buffer
    :priority 100 :max-tokens 800
    :collect (lambda (ctx) ...))"
  (unless (or (keywordp name) (symbolp name))
    (error "DEFINE-CONTEXT-PROVIDER ~s: NAME must be a keyword or symbol" name))
  `(register-context-provider
    (make-context-provider ,name :priority ,priority :max-tokens ,max-tokens
                                 :collect ,collect)))

(defun context-providers ()
  "All registered providers, highest priority first (registration order breaks ties)."
  (stable-sort (copy-list *context-providers*) #'>
               :key #'context-provider-priority))

(defun context-provider-find (name)
  (find (context-provider-name-key name) *context-providers*
        :key #'context-provider-name))

(defun %cap-section (section max-tokens)
  "Trim SECTION's text to MAX-TOKENS by the 4-chars-per-token heuristic."
  (when (and max-tokens (< max-tokens (context-section-tokens section)))
    (let ((text (subseq (context-section-text section)
                        0 (max 0 (* 4 max-tokens)))))
      (setf (context-section-text section) text
            (context-section-tokens section) (ceiling (length text) 4))))
  section)

(defun context-sections (ctx &key budget)
  "Collect providers in priority order, capped per provider and by BUDGET.

  BUDGET is in tokens; NIL means no total budget. A provider whose section no
  longer fits is skipped, not truncated (a prompt section cut mid-sentence is
  worse than omitted). Answers a list of CONTEXT-SECTION."
  (let ((sections '())
        (used 0))
    (dolist (provider (context-providers))
      (let* ((raw (funcall (context-provider-collect provider) ctx))
             (section (etypecase raw
                        (null nil)
                        (string (make-context-section
                                 (context-provider-name provider) raw))
                        (context-section raw))))
        (when section
          (setf section (%cap-section section (context-provider-max-tokens provider)))
          (when (or (null budget)
                    (<= (+ used (context-section-tokens section)) budget))
            (incf used (context-section-tokens section))
            (push section sections)))))
    (nreverse sections)))

(defun context-prompt (sections &key (heading-prefix "## "))
  "Render SECTIONS as a prompt fragment: a heading per section, then its text.

  The caller keeps ordering/budgeting in CONTEXT-SECTIONS; this function is only
  the stable textual shape a prompt-section consumer can diff and count."
  (with-output-to-string (out)
    (loop for section in sections
          for first = t then nil
          do (unless first (terpri out) (terpri out))
             (format out "~a~(~a~)~%" heading-prefix
                     (context-section-name section))
             (write-string (context-section-text section) out))))
