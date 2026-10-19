;;;; dev-context.lisp --- the harness development context
;;;;
;;;; Port of `packages/context/harness-dev-context/src/index.ts': the path- and
;;;; URL-free prompt sections that orient an agent able to inspect and extend the
;;;; Harness serving its Web GUI, the frozen paragraphs earlier releases embedded
;;;; the values into, and the fold that keeps a Session's admitted paragraphs.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The state is a keyword plist
;;;;     `LegacyPrompt' is `{ source, web }' with nullable strings; here it is
;;;;     `(:SOURCE … :WEB …)' where NIL is the absent value.
;;;;   The section texts substitute the runtime values elsewhere
;;;;     The original closes over `SOURCE_ROOT' and `ctx.webApp'; the prompt texts
;;;;     here are the constants, and a caller that knows the values renders them,
;;;;     which keeps this module free of a service.
;;;;   The projection is the fold
;;;;     `foldLegacyPrompt' is the projection's `apply'; registering it with the
;;;;     session-projection registry belongs to the composing plugin.

(in-package #:eikonal.harness.context.harness-dev-context)

(defparameter +harness-source+ "harness:source"
  "Prompt-section and runtime-context name for the implementation checkout.")

(defparameter +web-surface+ "app:web-surface"
  "Prompt-section and runtime-context name for the Web GUI orientation and its URL.")

(defparameter +harness-source-guidance+
  "The checkout location and current working directory are separate values and may differ; never infer the working directory from the checkout path. Use pwd to determine the current working directory. Use this checkout only to inspect or extend DSH itself."
  "The guidance the harness-source section carries.")

(defparameter +harness-source-prompt+
  (format nil "The runtime context names the DeepSeek Harness implementation checkout. ~a"
          +harness-source-guidance+)
  "The section text used when a Session has not admitted a value-bearing paragraph.")

(defparameter +web-surface-guidance+
  "When the user refers to \"this page\", \"this GUI\", or \"this app\" without naming another target, they mean this GUI. The browser provides no implicit DOM, route, or screenshot context. The client-plugin HMR receiver is active, but client-plugin changes reload without a refresh only while `pnpm run dev:web` is also running from this same checkout to rebuild their bundles; verify that watcher before promising automatic updates. Every other change — the apps/web shell and plain packages — requires rebuilding the affected Web artifacts and verifying this existing URL after a page refresh. Starting another server does not update this GUI. The apps/web Vite entry builds the shell but is not a standalone application because only dsh web injects window.__DSH_BOOT__. Do not start a replacement server unless the user asks; if one is needed, use a managed background job and verify its exact URL."
  "The Web-surface guidance.")

(defparameter +web-surface-prompt+
  (format nil "You are interacting with the user through the DeepSeek Harness Web GUI whose URL the runtime context names. ~a"
          +web-surface-guidance+)
  "The section text used when a Session has not admitted a value-bearing paragraph.")

;; Frozen as earlier releases rendered them: never edit these together with the
;; current guidance, or Sessions holding the earlier paragraphs stop matching.

(defparameter +legacy-source+
  (list :prefix "The DeepSeek Harness implementation checkout is at "
        :suffix (format nil ". The checkout location and current working directory are separate values and may differ; never infer the working directory from this path. Use pwd to determine the current working directory. Use this checkout only to inspect or extend DSH itself."))
  "The frozen harness-source paragraph's fixed text.")

(defparameter +legacy-web-surface+
  (list :prefix "You are interacting with the user through the DeepSeek Harness Web GUI at "
        :suffix (format nil ". ~a" +web-surface-guidance+))
  "The frozen Web-surface paragraph's fixed text.")

(defparameter +admitted-nothing+ (list :source nil :web nil)
  "The state a Session with no admitted value-bearing paragraph reports.")

(defun legacy-paragraph (prompt descriptor)
  "The complete single-line paragraph between DESCRIPTOR's prefix and suffix, or NIL.

DESCRIPTOR is `(:PREFIX … :SUFFIX …)'.  A paragraph containing a newline is not a
paragraph this rule admits."
  (let ((start (search (getf descriptor :prefix) prompt)))
    (when start
      (let ((end (search (getf descriptor :suffix) prompt
                         :start2 (+ start (length (getf descriptor :prefix))))))
        (when end
          (let ((paragraph (subseq prompt start (+ end (length (getf descriptor :suffix))))))
            (unless (find #\Newline paragraph)
              paragraph)))))))

(defun %single-text-block (message)
  "MESSAGE's content when it is exactly one nonempty text block, else NIL."
  (let ((content (getf message :content)))
    (when (and (vectorp content) (= 1 (length content)))
      (let ((block (aref content 0)))
        (when (and (equal (nth-value 0 (json-object-field block "type")) "text")
                   (let ((text (nth-value 0 (json-object-field block "text"))))
                     (and (stringp text) (plusp (length text)))))
          (nth-value 0 (json-object-field block "text")))))))

(defun fold-legacy-prompt (state event)
  "Fold one committed EVENT into the admitted paragraphs STATE.

Only a single nonempty text block is a prompt version; an emptied or other version
keeps the previous state, because a series consolidation can log only the emptied
later version."
  (if (not (eq (getf event :type) :system-message))
      state
      (let ((text (%single-text-block (getf (getf event :data) :message))))
        (if (null text)
            state
            (let ((source (legacy-paragraph text +legacy-source+))
                  (web (legacy-paragraph text +legacy-web-surface+)))
              (if (and (equal source (getf state :source))
                       (equal web (getf state :web)))
                  state
                  (list :source source :web web)))))))

(defun admitted-value (state key)
  "STATE's admitted paragraph under KEY (`:SOURCE' or `:WEB'), or NIL."
  (getf state key))
