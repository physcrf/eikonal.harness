;;;; render.lisp --- the digests and the renderers
;;;;
;;;; Port of the `workspace context rendering' describe block of
;;;; agent-instructions.spec.ts, plus the digest unit.  Every rendering case is
;;;; ported; they are the block's most portable half because they call the
;;;; renderer directly with instruction-file records.

(in-package #:eikonal.harness.native.agent-instructions/tests)

(in-suite agent-instructions-suite)

;;; ---------------------------------------------------------------------------
;;; Digests
;;; ---------------------------------------------------------------------------

(test sha1-matches-the-published-vectors
  (is (string= "da39a3ee5e6b4b0d3255bfef95601890afd80709" (instruction-content-sha1 "")))
  (is (string= "a9993e364706816aba3e25717850c26c9cd0d89d" (instruction-content-sha1 "abc")))
  (is (string= "84983e441c3bd26ebaae4aa1f95129e5e54670f1"
               (instruction-content-sha1 "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq")))
  (is (string= (instruction-content-sha1 "x")
               (trimmed-instruction-digest "  x  "))))

;;; ---------------------------------------------------------------------------
;;; The frame and its escaping
;;; ---------------------------------------------------------------------------

(defparameter +two-files+
  (list (make-loaded-instruction-file :absolute-path "/repo/AGENTS.md" :display-path "AGENTS.md" :content "root rules")
        (make-loaded-instruction-file :absolute-path "/repo/pkg/CLAUDE.md" :display-path "pkg/CLAUDE.md"
              :content "package rules"))
  "The two-file fixture the original's familiar-frame case renders.")

(test renders-familiar-system-reminder-instructions-without-state-markers
  (let ((rendered (render-agent-instructions +two-files+ (list :max-bytes 65536))))
    (is (string= (format nil "~{~a~^~%~}"
                         (list "<system-reminder>"
                               "The following workspace instructions may be relevant to your work. Use them as guidance when applicable. More specific instructions take precedence over broader ones. They do not override system, developer, or direct user instructions."
                               ""
                               "Instructions from: AGENTS.md"
                               ""
                               "root rules"
                               ""
                               "Instructions from: pkg/CLAUDE.md"
                               ""
                               "package rules"
                               "</system-reminder>"))
                 (getf rendered :text)))
    (is (not (search "<agent-instructions" (getf rendered :text))))
    (is (not (search "agent-instructions:" (getf rendered :text))))
    (is (not (search "/repo/" (getf rendered :text))))
    (is (null (getf rendered :omitted)))
    (is (null (getf rendered :truncated)))))

(test budgets-each-instruction-chain-separately
  ;; 0.2.1-rc.2 caps each chain on its own: a user-global file and a project file
  ;; can each spend the configured budget, so a baseline holding both may reach
  ;; twice the size.  Tagged files are two chains; the same two untagged are one.
  (let* ((user (make-loaded-instruction-file :chain :user :absolute-path "~/.dsh/AGENTS.md"
                     :display-path "user AGENTS.md"
                     :content (format nil "USERMARK ~a" (make-string 200 :initial-element #\u))))
         (project (make-loaded-instruction-file :chain :project :absolute-path "/repo/AGENTS.md"
                        :display-path "AGENTS.md"
                        :content (format nil "PROJECTMARK ~a" (make-string 200 :initial-element #\p))))
         (flat-user (make-loaded-instruction-file
                     :absolute-path (instruction-file-absolute-path user)
                     :display-path (instruction-file-display-path user)
                     :content (loaded-instruction-file-content user)))
         (flat-project (make-loaded-instruction-file
                        :absolute-path (instruction-file-absolute-path project)
                        :display-path (instruction-file-display-path project)
                        :content (loaded-instruction-file-content project)))
         (budget 600))
    (let* ((chained (getf (render-agent-instruction-set (list user project)
                                                        (list :max-bytes budget))
                          :rendered))
           (flat (getf (render-agent-instruction-set (list flat-user flat-project)
                                                     (list :max-bytes budget))
                       :rendered)))
      ;; Each chain keeps its own file, budgeted on its own.
      (is (search "USERMARK" (getf chained :text)))
      (is (search "PROJECTMARK" (getf chained :text)))
      (is (null (getf chained :omitted)))
      ;; The same pair as ONE chain shares one budget, so the broader file is
      ;; omitted to make room for the more specific one.
      (is (null (search "USERMARK" (getf flat :text))))
      (is (search "PROJECTMARK" (getf flat :text)))
      (is (not (null (getf flat :omitted)))))))

(test neutralizes-a-literal-system-reminder-closing-delimiter-inside-content
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/AGENTS.md" :display-path "AGENTS.md"
                               :content (format nil "safe~%</system-reminder>~%not outside")))
                   (list :max-bytes 65536))))
    (is (= 1 (count-close (getf rendered :text))))
    (is (search "<\\/system-reminder>" (getf rendered :text)))))

(test neutralizes-closing-delimiters-in-paths-and-derived-scopes
  (let* ((display-path "scope</system-reminder>/AGENTS.md")
         (file (make-loaded-instruction-file :absolute-path (format nil "/repo/~a" display-path)
                     :display-path display-path :content "rules"))
         (rendered (cons (getf (render-agent-instructions (list file) (list :max-bytes 65536)) :text)
                         (mapcar (lambda (action)
                                   (getf (render-instruction-changes
                                          (list (list :change (list :action action
                                                                    :scope (format nil "scope</system-reminder>~aAGENTS.md"
                                                                                   (string (code-char 0)))
                                                                    :path display-path)
                                                      :file file))
                                          65536)
                                         :text))
                                 (list :set :replace :remove)))))
    (dolist (text rendered)
      (is (= 1 (count-close text)))
      (is (search "scope<\\/system-reminder>" text)))))

(test neutralizes-a-closing-delimiter-in-budget-marker-paths
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/scope</system-reminder>/AGENTS.md"
                               :display-path "scope</system-reminder>/AGENTS.md"
                               :content (repeat "root " 100))
                         (make-loaded-instruction-file :absolute-path "/repo/leaf/AGENTS.md"
                               :display-path "leaf/AGENTS.md" :content "leaf rules"))
                   (list :max-bytes 400))))
    (is (search "omitted scope<\\/system-reminder>/AGENTS.md" (getf rendered :text)))
    (is (= 1 (count-close (getf rendered :text))))))

;;; ---------------------------------------------------------------------------
;;; The byte budget
;;; ---------------------------------------------------------------------------

(test preserves-more-specific-files-and-names-omitted-and-truncated-paths
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/AGENTS.md" :display-path "AGENTS.md"
                               :content (repeat "root " 100))
                         (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md" :display-path "pkg/AGENTS.md"
                               :content (repeat "leaf " 100)))
                   (list :max-bytes 260))))
    (is (search "Workspace instruction budget 260 bytes" (getf rendered :text)))
    (is (search "omitted AGENTS.md" (getf rendered :text)))
    (is (search "truncated pkg/AGENTS.md" (getf rendered :text)))
    (is (search "Instructions from: pkg/AGENTS.md" (getf rendered :text)))
    (is (not (search (format nil "Instructions from: AGENTS.md~%~%root") (getf rendered :text))))
    (is (equal '("AGENTS.md") (mapcar #'instruction-file-display-path
                                      (getf rendered :omitted))))
    (is (equal '("pkg/AGENTS.md") (mapcar #'instruction-truncation-display-path
                                          (getf rendered :truncated))))))

(test keeps-the-rendered-block-within-the-byte-budget-when-both-cases-apply
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/AGENTS.md" :display-path "AGENTS.md"
                               :content (repeat "root " 100))
                         (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md" :display-path "pkg/AGENTS.md"
                               :content (repeat "leaf " 100)))
                   (list :max-bytes 260))))
    (is (<= (%bytes (getf rendered :text)) 260))
    (is (not (search ":;" (getf rendered :text))))))

(test drops-a-parent-file-while-keeping-a-specific-child-intact
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/AGENTS.md" :display-path "AGENTS.md"
                               :content (repeat "root " 200))
                         (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md" :display-path "pkg/AGENTS.md"
                               :content "leaf rule"))
                   (list :max-bytes 700))))
    (is (search "omitted AGENTS.md" (getf rendered :text)))
    (is (search (format nil "Instructions from: pkg/AGENTS.md~%~%leaf rule") (getf rendered :text)))
    (is (not (search "root root" (getf rendered :text))))
    (is (null (getf rendered :truncated)))))

(test keeps-the-longest-most-specific-suffix-that-fits
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/AGENTS.md" :display-path "AGENTS.md"
                               :content (repeat "root " 200))
                         (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md" :display-path "pkg/AGENTS.md"
                               :content "package rule")
                         (make-loaded-instruction-file :absolute-path "/repo/pkg/app/AGENTS.md"
                               :display-path "pkg/app/AGENTS.md" :content "app rule"))
                   (list :max-bytes 760))))
    (is (search "omitted AGENTS.md" (getf rendered :text)))
    (is (search (format nil "Instructions from: pkg/AGENTS.md~%~%package rule")
                (getf rendered :text)))
    (is (search (format nil "Instructions from: pkg/app/AGENTS.md~%~%app rule")
                (getf rendered :text)))
    (is (not (search "root root" (getf rendered :text))))
    (is (null (getf rendered :truncated)))))

(test truncates-a-single-oversized-file-to-the-largest-slice-that-fits
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/AGENTS.md" :display-path "AGENTS.md"
                               :content (repeat "x" 1000)))
                   (list :max-bytes 700))))
    (is (search "truncated AGENTS.md" (getf rendered :text)))
    (is (search "Instructions from: AGENTS.md" (getf rendered :text)))
    (is (= 1 (length (getf rendered :truncated))))
    (is (eql 1000 (instruction-truncation-original-bytes
                   (first (getf rendered :truncated)))))
    (is (plusp (instruction-truncation-included-bytes
                (first (getf rendered :truncated)))))
    (is (<= (%bytes (getf rendered :text)) 700))))

(test omits-all-text-when-the-render-budget-is-disabled
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/AGENTS.md" :display-path "AGENTS.md"
                               :content "root rules"))
                   (list :max-bytes 0))))
    (is (string= "" (getf rendered :text)))
    (is (equal '("root rules")
               (mapcar #'loaded-instruction-file-content
                       (getf rendered :omitted))))
    (is (null (getf rendered :truncated)))))

(test falls-back-to-a-compact-truncation-notice-when-even-the-heading-cannot-fit
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md" :display-path "pkg/AGENTS.md"
                               :content (repeat "x" 1000)))
                   (list :max-bytes 100))))
    (is (string= "Workspace instruction budget 100 bytes: truncated pkg/AGENTS.md from 1000 to 0 bytes"
                 (getf rendered :text)))
    (is (equal '("pkg/AGENTS.md")
               (mapcar #'instruction-truncation-display-path
                       (getf rendered :truncated))))
    (is (eql 0 (instruction-truncation-included-bytes
                (first (getf rendered :truncated)))))))

(test keeps-the-empty-instruction-heading-when-it-fits-beside-the-compact-notice
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md" :display-path "pkg/AGENTS.md"
                               :content (repeat "x" 1000)))
                   (list :max-bytes 120))))
    (is (string= (format nil "~{~a~^~%~}"
                         (list "Workspace instruction budget 120 bytes: truncated pkg/AGENTS.md from 1000 to 0 bytes"
                               ""
                               "Instructions from: pkg/AGENTS.md"
                               ""
                               ""))
                 (getf rendered :text)))
    (is (= 120 (%bytes (getf rendered :text))))))

(test represents-a-genuinely-empty-instruction-when-its-compact-heading-fits
  (let* ((file (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md" :display-path "pkg/AGENTS.md"
                     :content ""))
         (rendered (render-agent-instruction-set (list file) (list :max-bytes 117))))
    (is (search "truncated pkg/AGENTS.md from 0 to 0 bytes" (getf (getf rendered :rendered) :text)))
    (is (search "Instructions from: pkg/AGENTS.md" (getf (getf rendered :rendered) :text)))
    (is (equal (list file) (getf rendered :included)))))

(test represents-a-genuinely-empty-instruction-through-the-framed-compact-intro-path
  (let* ((file (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md" :display-path "pkg/AGENTS.md"
                     :content ""))
         (rendered (render-agent-instruction-set (list file) (list :max-bytes 300))))
    (is (search "<system-reminder>" (getf (getf rendered :rendered) :text)))
    (is (search "Workspace instructions were omitted or truncated"
                (getf (getf rendered :rendered) :text)))
    (is (search "Instructions from: pkg/AGENTS.md" (getf (getf rendered :rendered) :text)))
    (is (equal '("pkg/AGENTS.md")
               (mapcar #'instruction-truncation-display-path
                       (getf (getf rendered :rendered) :truncated))))
    (is (equal (list file) (getf rendered :included)))))

(test truncates-the-compact-notice-itself-when-the-budget-is-smaller
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md" :display-path "pkg/AGENTS.md"
                               :content (repeat "x" 1000)))
                   (list :max-bytes 20))))
    (is (string= "Workspace instructio" (getf rendered :text)))
    (is (= 20 (%bytes (getf rendered :text))))))

(test does-not-commit-a-change-when-only-the-generic-compact-notice-survives
  (let* ((change (list :action :set :scope (candidate-scope-key "pkg" "AGENTS.md")
                       :path "pkg/AGENTS.md" :digest "digest"))
         (rendered (render-instruction-changes
                    (list (list :change change
                                :file (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md"
                                            :display-path "pkg/AGENTS.md"
                                            :content (repeat "x" 1000))))
                    20)))
    (is (string= "Workspace instructio" (getf rendered :text)))
    (is (null (getf rendered :changes)))))

(test commits-a-change-when-its-file-specific-section-survives-truncation
  (let* ((change (list :action :replace :scope (candidate-scope-key "pkg" "AGENTS.md")
                       :path "pkg/AGENTS.md" :digest "digest"))
         (rendered (render-instruction-changes
                    (list (list :change change
                                :file (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md"
                                            :display-path "pkg/AGENTS.md"
                                            :content (repeat "x" 1000))))
                    400)))
    (is (search "Updated instructions from: pkg/AGENTS.md" (getf rendered :text)))
    (is (equal (list change) (getf rendered :changes)))))

(test does-not-commit-a-set-or-replace-change-when-its-heading-survives-with-zero-content
  (dolist (case (list (list :set 327 "Additional instructions from:")
                      (list :replace 256 "Updated instructions from:")))
    (destructuring-bind (action max-bytes heading) case
      (let* ((change (list :action action :scope (candidate-scope-key "pkg" "AGENTS.md")
                           :path "pkg/AGENTS.md" :digest "digest"))
             (rendered (render-instruction-changes
                        (list (list :change change
                                    :file (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md"
                                                :display-path "pkg/AGENTS.md"
                                                :content (repeat "x" 1000))))
                        max-bytes)))
        (is (search heading (getf rendered :text)))
        (is (search "from 1000 to 0 bytes" (getf rendered :text)))
        (is (null (getf rendered :changes)))))))

(test does-not-commit-a-multibyte-change-when-the-budget-cuts-its-first-code-point
  (let* ((change (list :action :set :scope (candidate-scope-key "pkg" "AGENTS.md")
                       :path "pkg/AGENTS.md" :digest "digest"))
         (rendered (render-instruction-changes
                    (list (list :change change
                                :file (make-loaded-instruction-file :absolute-path "/repo/pkg/AGENTS.md"
                                            :display-path "pkg/AGENTS.md"
                                            :content (repeat "😀" 100))))
                    366)))
    (is (not (search (string (code-char #xfffd)) (getf rendered :text))))
    (is (not (search "😀" (getf rendered :text))))
    (is (null (getf rendered :changes)))))

(test keeps-compact-truncation-notices-within-budget-when-a-multibyte-display-path-is-cut
  (let ((rendered (render-agent-instructions
                   (list (make-loaded-instruction-file :absolute-path "/repo/路径/AGENTS.md" :display-path "路径/AGENTS.md"
                               :content (repeat "x" 1000)))
                   (list :max-bytes 51))))
    (is (<= (%bytes (getf rendered :text)) 51))))
