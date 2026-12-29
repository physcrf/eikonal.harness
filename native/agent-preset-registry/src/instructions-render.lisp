;;;; render.lisp --- model-facing instruction rendering within a byte budget
;;;;
;;;; Port of @deepseek-ai/dsh-agent-instructions (src/render.ts).
;;;;
;;;; Differences from the original:
;;;;
;;;;   A loaded file is a class
;;;;     `LoadedInstructionFile' carries the candidate metadata and the text;
;;;;     accessors replace the original's property reads.
;;;;   A render style is a plist of an intro string and a section function
;;;;     `RenderStyle' is `{ intro, section }'; here it is
;;;;     `(:intro TEXT :section FN)', and FN is called with the file.
;;;;   Byte lengths are UTF-8 octet counts
;;;;     `Buffer.byteLength(value, "utf8")' counts encoded bytes, not characters,
;;;;     so a budget can cut through a code point; `TRUNCATE-UTF8' backs up to the
;;;;     lead byte exactly as the original does.
;;;;   The framed text is built by string concatenation
;;;;     `[…].join("\n\n")' and `[…].join("\n")' are the two joins here.

(in-package #:eikonal.harness.native.agent-instructions)

;;; ---------------------------------------------------------------------------
;;; The vocabulary
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +system-reminder-open+ "<system-reminder>"
  :test #'equalp
  :documentation "The frame opening every rendered instruction message.")

(alexandria:define-constant +system-reminder-close+ "</system-reminder>"
  :test #'equalp
  :documentation "The frame closing every rendered instruction message.")

(defparameter +agent-instructions-intro+
  (concatenate 'string
               "The following workspace instructions may be relevant to your work. "
               "Use them as guidance when applicable. More specific instructions take precedence over broader ones. "
               "They do not override system, developer, or direct user instructions.")
  "The introduction a baseline renders with.")

(defparameter +replacement-agent-instructions-intro+
  (concatenate 'string
               "This complete workspace instruction baseline replaces all earlier workspace instruction baselines. "
               +agent-instructions-intro+)
  "The introduction a non-empty replacing baseline renders with.")

(defparameter +empty-replacement-agent-instructions-intro+
  (concatenate 'string
               "This complete workspace instruction baseline replaces all earlier workspace instruction baselines. "
               "No workspace instructions are currently active.")
  "The introduction an empty replacing baseline renders with.")

(alexandria:define-constant +compact-agent-instructions-intro+ "Workspace instructions were omitted or truncated to fit the configured byte budget."
  :test #'equalp
  :documentation "The shorter introduction a compact truncation renders with.")

(alexandria:define-constant +user-global-directory+ "user-global"
  :test #'equalp
  :documentation "The directory component that identifies the single user-global instruction scope.")

(alexandria:define-constant +user-global-file+ "AGENTS.md"
  :test #'equalp
  :documentation "The file name of the single user-global instruction file under `$DSH_HOME'.")

(defparameter +scope-separator+ (string (code-char 0))
  "The NUL separator pairing a directory with a candidate file name in a scope key.")

;;; ---------------------------------------------------------------------------
;;; Reading a file
;;; ---------------------------------------------------------------------------

(defun submitted-file-content (file)
  "The exact UTF-8 instruction text FILE carries."
  (loaded-instruction-file-content file))

;;; ---------------------------------------------------------------------------
;;; Text mechanics
;;; ---------------------------------------------------------------------------

(defun %truncate-utf8 (value max-bytes)
  "VALUE cut to at most MAX-BYTES UTF-8 octets, never splitting a code point."
  (let ((bytes (%utf8-encode value)))
    (if (<= (length bytes) max-bytes)
        value
        (let ((end (max 0 (truncate max-bytes))))
          (loop while (and (> end 0) (= #x80 (logand (aref bytes end) #xc0)))
                do (decf end))
          (sb-ext:octets-to-string (subseq bytes 0 end) :external-format :utf-8)))))

(defun %escape-frame-body (body)
  "BODY with a literal closing delimiter neutralized."
  (let ((position (search +system-reminder-close+ body)))
    (if (null position)
        body
        (with-output-to-string (out)
          (let ((start 0))
            (loop
              (let ((match (search +system-reminder-close+ body :start2 start)))
                (when (null match) (write-string (subseq body start) out) (return))
                (write-string (subseq body start match) out)
                (write-string "<\\/system-reminder>" out)
                (setf start (+ match (length +system-reminder-close+))))))))))

(defun %section-text (file)
  "The baseline section for FILE."
  (format nil "Instructions from: ~a~%~%~a"
          (instruction-file-display-path file)
          (submitted-file-content file)))

(defun %additional-section-text (file)
  "The changed-context section for a newly set FILE."
  (let ((scope (scope-for-display-path (instruction-file-display-path file))))
    (format nil "~a~%~%These instructions apply to work under `~a`. Use them as guidance when relevant; more specific instructions take precedence. They do not override system, developer, or direct user instructions.~%~%~a"
            (format nil "Additional instructions from: ~a" (instruction-file-display-path file))
            scope
            (submitted-file-content file))))

;;; ---------------------------------------------------------------------------
;;; Scope keys
;;; ---------------------------------------------------------------------------

(defun scope-for-display-path (display-path)
  "The logical instruction scope of DISPLAY-PATH."
  (if (or (string= display-path "~/.dsh/AGENTS.md")
          (string= display-path "$DSH_HOME/AGENTS.md"))
      +user-global-directory+
      (let ((slash (position #\/ display-path :from-end t)))
        (if slash (subseq display-path 0 slash) "."))))

(defun candidate-scope-key (directory candidate-name)
  "Compose the reconciliation key for one instruction candidate file."
  (concatenate 'string directory +scope-separator+ candidate-name))

(defun instruction-scope-key (display-path)
  "Derive the per-candidate scope key for a loaded instruction file."
  (let ((slash (position #\/ display-path :from-end t)))
    (candidate-scope-key (scope-for-display-path display-path)
                         (if slash (subseq display-path (1+ slash)) display-path))))

(defun decode-scope-key (scope)
  "Recover the directory and candidate name SCOPE encoded, as two values."
  (let ((separator (search +scope-separator+ scope)))
    (if (null separator)
        (values scope "")
        (values (subseq scope 0 separator)
                (subseq scope (+ separator (length +scope-separator+)))))))

;;; ---------------------------------------------------------------------------
;;; The render styles
;;; ---------------------------------------------------------------------------

(defparameter +baseline-render-style+
  (list :intro +agent-instructions-intro+ :section #'%section-text)
  "The style a baseline renders with when it replaces nothing.")

(defun baseline-render-style (files replace-previous-baseline)
  "The style a baseline renders with for FILES and the replacement flag."
  (if (not (eq replace-previous-baseline t))
      +baseline-render-style+
      (list :intro (if (null files)
                       +empty-replacement-agent-instructions-intro+
                       +replacement-agent-instructions-intro+)
            :section #'%section-text)))

(defun %changed-section-text (item)
  "The section for one INSTRUCTION-RENDER-ITEM."
  (let ((change (instruction-render-item-change item))
        (file (instruction-render-item-file item)))
    (case (instruction-change-action change)
      (:set (%additional-section-text file))
      (:remove (format nil "Instructions removed: ~a~%~%The previously loaded instructions from this file no longer apply."
                       (instruction-change-path change)))
      (t (format nil "Updated instructions from: ~a~%~%This file changed after it was loaded. Use the following content instead of the previously loaded instructions from this file.~%~%~a"
                 (instruction-change-path change)
                 (submitted-file-content file))))))

(defun %as-instruction-render-item (item)
  "ITEM as an INSTRUCTION-RENDER-ITEM, decoding the plist form when needed."
  (if (typep item 'instruction-render-item)
      item
      (make-instruction-render-item
       :change (%as-instruction-change (getf item :change))
       :file (getf item :file))))

;;; ---------------------------------------------------------------------------
;;; Building the framed text
;;; ---------------------------------------------------------------------------

(defun %marker-text (max-bytes omitted truncated)
  "The budget marker naming OMITTED and TRUNCATED files, or the empty string."
  (if (and (null omitted) (null truncated))
      ""
      (let ((parts '()))
        (when omitted
          (push (format nil "omitted ~{~a~^, ~}"
                        (mapcar #'instruction-file-display-path omitted))
                parts))
        (when truncated
          (push (format nil "truncated ~{~a~^, ~}"
                        (mapcar (lambda (item)
                                  (format nil "~a from ~a to ~a bytes"
                                          (instruction-truncation-display-path item)
                                          (instruction-truncation-original-bytes item)
                                          (instruction-truncation-included-bytes item)))
                                truncated))
                parts))
        (format nil "Workspace instruction budget ~a bytes: ~{~a~^; ~}"
                max-bytes (nreverse parts)))))

(defun %build-instruction-text (files max-bytes omitted truncated style)
  "The framed instruction text for FILES under STYLE, with its marker."
  (let* ((marker (%marker-text max-bytes omitted truncated))
         (section (getf style :section))
         (body (remove-if (lambda (block) (zerop (length block)))
                          (append (list marker (getf style :intro))
                                  (mapcar section files)))))
    (format nil "~a~%~a~%~a"
            +system-reminder-open+
            (%escape-frame-body (format nil "~{~a~^~%~%~}" body))
            +system-reminder-close+)))

(defun %with-truncated-content (file included-bytes)
  "FILE with its content cut to INCLUDED-BYTES octets."
  (make-loaded-instruction-file
   :absolute-path (instruction-file-absolute-path file)
   :display-path (instruction-file-display-path file)
   :content (%truncate-utf8 (loaded-instruction-file-content file) included-bytes)
   :version (instruction-file-version file)))

(defun %truncate-to-fit (file included-files max-bytes omitted style)
  "The largest prefix of FILE's content that fits beside INCLUDED-FILES."
  (let* ((original-bytes (%utf8-byte-length (loaded-instruction-file-content file)))
         (low 0)
         (high original-bytes)
         (best (%with-truncated-content file 0)))
    (loop while (<= low high)
          do (let* ((mid (floor (+ low high) 2))
                    (candidate (%with-truncated-content file mid))
                    (truncated (list (make-instruction-truncation
                                      :display-path (instruction-file-display-path file)
                                      :original-bytes original-bytes
                                      :included-bytes (%utf8-byte-length
                                                       (loaded-instruction-file-content
                                                        candidate)))))
                    (text (%build-instruction-text (append included-files (list candidate))
                                                   max-bytes omitted truncated style)))
               (if (<= (%utf8-byte-length text) max-bytes)
                   (progn (setf best candidate) (setf low (1+ mid)))
                   (setf high (1- mid)))))
    best))

;;; ---------------------------------------------------------------------------
;;; Rendering one context
;;; ---------------------------------------------------------------------------

(defun %render-instruction-context (files max-bytes style)
  "Render FILES under STYLE within MAX-BYTES, answering the context plist."
  (when (or (<= max-bytes 0)
            (or (and (floatp max-bytes) (sb-ext:float-nan-p max-bytes))
                (and (floatp max-bytes) (sb-ext:float-infinity-p max-bytes))))
    (return-from %render-instruction-context
      (list :text "" :omitted files :truncated '() :represented '())))
  (let ((full-text (%build-instruction-text files max-bytes '() '() style)))
    (when (<= (%utf8-byte-length full-text) max-bytes)
      (return-from %render-instruction-context
        (list :text full-text :omitted '() :truncated '() :represented files)))
    (loop for start from 1 below (length files)
          do (let* ((included (nthcdr start files))
                    (omitted (mapcar (lambda (file)
                                       (make-instruction-file
                                        :absolute-path (instruction-file-absolute-path file)
                                        :display-path (instruction-file-display-path file)))
                                     (subseq files 0 start)))
                    (suffix-text (%build-instruction-text included max-bytes omitted '() style)))
               (when (<= (%utf8-byte-length suffix-text) max-bytes)
                 (return-from %render-instruction-context
                   (list :text suffix-text :omitted omitted :truncated '()
                         :represented included)))))
    (let ((most-specific (car (last files))))
      (when (null most-specific)
        (return-from %render-instruction-context
          (list :text "" :omitted '() :truncated '() :represented '())))
      (let ((omitted (mapcar (lambda (file)
                               (make-instruction-file
                                :absolute-path (instruction-file-absolute-path file)
                                :display-path (instruction-file-display-path file)))
                             (butlast files)))
            (original-bytes (%utf8-byte-length
                             (loaded-instruction-file-content most-specific))))
        (dolist (candidate-style (list style
                                       (list* :intro +compact-agent-instructions-intro+
                                              (loop for (key value) on style by #'cddr
                                                    unless (eq key :intro)
                                                      append (list key value)))))
          (let* ((truncated-file (%truncate-to-fit most-specific '() max-bytes omitted candidate-style))
                 (included-bytes (%utf8-byte-length
                                  (loaded-instruction-file-content truncated-file)))
                 (truncated (list (make-instruction-truncation
                                   :display-path (instruction-file-display-path
                                                  most-specific)
                                   :original-bytes original-bytes
                                   :included-bytes included-bytes)))
                 (text (%build-instruction-text (list truncated-file) max-bytes omitted
                                                truncated candidate-style)))
            (when (<= (%utf8-byte-length text) max-bytes)
              (return-from %render-instruction-context
                (list :text text :omitted omitted :truncated truncated
                      :represented (if (or (plusp included-bytes) (zerop original-bytes))
                                       (list most-specific)
                                       '()))))))
        (let* ((truncated (list (make-instruction-truncation
                                 :display-path (instruction-file-display-path
                                                most-specific)
                                 :original-bytes original-bytes
                                 :included-bytes 0)))
               (compact-notice (%escape-frame-body (%marker-text max-bytes omitted truncated)))
               (compact-with-heading
                 (%escape-frame-body
                  (format nil "~a~%~%~a" compact-notice
                          (funcall (getf style :section)
                                   (%with-truncated-content most-specific 0))))))
          (when (<= (%utf8-byte-length compact-with-heading) max-bytes)
            (return-from %render-instruction-context
              (list :text compact-with-heading :omitted omitted :truncated truncated
                    :represented (if (zerop original-bytes) (list most-specific) '()))))
          (return-from %render-instruction-context
            (list :text (if (<= (%utf8-byte-length compact-notice) max-bytes)
                            compact-notice
                            (%truncate-utf8 compact-notice max-bytes))
                  :omitted omitted :truncated truncated :represented '())))))))

;;; ---------------------------------------------------------------------------
;;; The public renderers
;;; ---------------------------------------------------------------------------

(defun %render-one-instruction-chain (files options)
  "Render FILES as ONE chain: the pre-0.2.1 single-budget behavior.

FILES is ordered from broadest to most specific.  OPTIONS is a plist of `:MAX-BYTES'
and optionally `:REPLACE-PREVIOUS-BASELINE'.  Answers `(:RENDERED … :INCLUDED …)'."
  (let* ((style (baseline-render-style files (getf options :replace-previous-baseline)))
         (context (%render-instruction-context files (getf options :max-bytes) style)))
    (list :rendered (list :text (getf context :text)
                          :omitted (getf context :omitted)
                          :truncated (getf context :truncated))
          :included (getf context :represented))))

(defun %instruction-chain-groups (files)
  "FILES grouped by their `:CHAIN', in first-appearance order.

A file without a chain belongs to the one unnamed chain, which is what every caller
that hands the renderer a bare list expects.  Discovery tags its two sources, so the
baseline arrives as a user-global chain followed by a project chain."
  (let ((order '())
        (table (make-hash-table :test #'equal)))
    (dolist (file files)
      (let ((chain (or (instruction-file-chain file) :default)))
        (unless (gethash chain table)
          (setf (gethash chain table) '())
          (push chain order))
        (setf (gethash chain table) (append (gethash chain table) (list file)))))
    (loop for chain in (nreverse order)
          collect (list :chain chain :files (gethash chain table)))))

(defun render-agent-instruction-set (files options)
  "Render a baseline together with the exact source files represented in it.

FILES is ordered from broadest to most specific.  OPTIONS is a plist of `:MAX-BYTES'
and optionally `:REPLACE-PREVIOUS-BASELINE'.  Answers `(:RENDERED … :INCLUDED …)'.

The budget applies to EACH instruction chain separately, which is 0.2.1-rc.2's
behavior: a user-global file and a project file can each spend `:MAX-BYTES', so a
baseline holding both may reach twice the configured size.  Budgeting the union
would let a large project chain starve the user-global one — or, worse, silently
drop the operator's own file because the repository happened to be verbose."
  (let ((groups (%instruction-chain-groups files)))
    (if (<= (length groups) 1)
        (%render-one-instruction-chain files options)
        (let ((texts '())
              (included '())
              (omitted '())
              (truncated '()))
          (dolist (group groups)
            (let* ((one (%render-one-instruction-chain (getf group :files) options))
                   (rendered (getf one :rendered)))
              (unless (string= "" (getf rendered :text))
                (push (getf rendered :text) texts))
              (setf omitted (append omitted (getf rendered :omitted))
                    truncated (append truncated (getf rendered :truncated))
                    included (append included (getf one :included)))))
          (list :rendered (list :text (format nil "~{~a~^~%~%~}" (nreverse texts))
                                :omitted omitted
                                :truncated truncated)
                :included included)))))

(defun render-agent-instructions (files options)
  "Render the baseline instruction chain with deterministic precedence budgeting."
  (getf (render-agent-instruction-set files options) :rendered))

(defun render-instruction-changes (items max-bytes)
  "Render one reconciliation batch and retain only transitions that fit.

ITEMS is a list of INSTRUCTION-RENDER-ITEM objects or their
`(:CHANGE … :FILE …)' plist form; a change may be an INSTRUCTION-CHANGE or its
wire plist.  Answers `(:TEXT … :CHANGES …)', the changes back in the wire plist
form a message source carries."
  (let* ((items (mapcar #'%as-instruction-render-item items))
         (by-absolute-path
           (loop for item in items
                 collect (cons (instruction-file-absolute-path
                                (instruction-render-item-file item))
                               item)))
         (files (mapcar #'instruction-render-item-file items)))
    (let ((style (list :intro ""
                       :section (lambda (file)
                                  (let ((item (cdr (assoc (instruction-file-absolute-path
                                                           file)
                                                          by-absolute-path :test #'equal))))
                                    (if item
                                        (%changed-section-text
                                         (make-instruction-render-item
                                          :change (instruction-render-item-change item)
                                          :file file))
                                        ""))))))
      (let ((context (%render-instruction-context files max-bytes style)))
        (list :text (getf context :text)
              :changes (loop for item in items
                             when (member (instruction-file-absolute-path
                                           (instruction-render-item-file item))
                                          (getf context :represented)
                                          :key #'instruction-file-absolute-path
                                          :test #'equal)
                               collect (instruction-change-plist
                                        (instruction-render-item-change item))))))))
