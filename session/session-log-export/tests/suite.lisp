;;;; suite.lisp --- the exported text and its paths

(in-package #:eikonal.harness.session.session-log-export/tests)

(def-suite session-log-export-suite :description "The session log export's archive text.")

(in-suite session-log-export-suite)

(defun header (&key (version 4) (id "s1") (created-at 0) cwd parent is-seeded origin
                    delegation-depth agent-preset)
  (append (list :version version :id id :created-at created-at :is-seeded (and is-seeded t))
          (when cwd (list :cwd cwd))
          (when parent (list :parent-session parent))
          (when origin (list :origin origin))
          (when delegation-depth (list :delegation-depth delegation-depth))
          (when agent-preset (list :agent-preset agent-preset))))

(test the-log-is-the-header-line-then-one-line-per-event
  (let* ((events (vector (list :type :user/message :seq 0 :time 1)
                         (list :type :turn/end :seq 1 :time 2)))
         (text (serialize-session-log (header) events))
         (lines (uiop:split-string text :separator '(#\Newline))))
    ;; The header line, two event lines, and the trailing newline's empty tail.
    (is (equal 4 (length lines)))
    (is (equal "" (car (last lines))))
    (let ((parsed (eikonal.harness.util.json:json-parse (first lines))))
      (is (equal "session" (eikonal.harness.util.json:json-object-field parsed "type")))
      (is (equal "s1" (eikonal.harness.util.json:json-object-field parsed "id")))
      ;; delegationDepth is always written.
      (is (= 0 (eikonal.harness.util.json:json-object-field parsed "delegationDepth"))))
    (is (equal "user/message"
               (eikonal.harness.util.json:json-object-field (eikonal.harness.util.json:json-parse (second lines))
                                                "type")))))

(test optional-header-members-appear-only-when-stated
  (let* ((text (serialize-session-log (header :cwd "/w" :parent "p" :delegation-depth 2
                                              :agent-preset "standard")
                                      #()))
         (parsed (eikonal.harness.util.json:json-parse text)))
    (is (equal "/w" (eikonal.harness.util.json:json-object-field parsed "cwd")))
    (is (equal "p" (eikonal.harness.util.json:json-object-field parsed "parentSession")))
    (is (= 2 (eikonal.harness.util.json:json-object-field parsed "delegationDepth")))
    (is (equal "standard" (eikonal.harness.util.json:json-object-field parsed "agentPreset"))))
  ;; An unstated cwd is absent, not null.
  (let* ((text (serialize-session-log (header) #()))
         (parsed (eikonal.harness.util.json:json-parse text)))
    (is (null (eikonal.harness.util.json:json-object-field parsed "cwd")))
    (is (not (member "cwd" (loop for (key nil) on parsed by #'cddr collect key)
                     :test #'equal)))))

(test the-archive-name-sanitizes-the-session-id
  (is (equal "dsh-session-s1.zip" (session-log-zip-filename "s1")))
  ;; Separators, dot segments, and anything else collapse to underscores.
  ;; Each separator and dot becomes one underscore: "../../etc/passwd".
  (is (equal "dsh-session-______etc_passwd.zip"
             (session-log-zip-filename "../../etc/passwd")))
  (is (equal "dsh-session-a_b_c.zip" (session-log-zip-filename "a b/c"))))

(test media-entries-are-content-addressed
  (is (equal "media/att-1.png"
             (media-entry-path (list :attachment-id "att-1" :media-type "image/png"))))
  (is (equal "media/att-1.jpg"
             (media-entry-path (list :attachment-id "att-1" :media-type "image/jpeg"))))
  (is (equal "media/att-1.webp"
             (media-entry-path (list :attachment-id "att-1" :media-type "image/webp"))))
  (is (equal "media/att-1.gif"
             (media-entry-path (list :attachment-id "att-1" :media-type "image/gif"))))
  ;; A media type the archive cannot name is refused.
  (let ((caught nil))
    (handler-case (media-entry-path (list :attachment-id "x" :media-type "image/tiff"))
      (error () (setf caught t)))
    (is (not (null caught)))))

(test file-entries-keep-the-digest-and-a-safe-name
  (is (equal "files/ab/abcdef012345/report.pdf"
             (file-entry-path (list :attachment-id "sha256:abcdef012345" :name "report.pdf"))))
  ;; Separators and control characters become underscores.
  (is (equal "files/ab/abcdef012345/a_b_c.txt"
             (file-entry-path (list :attachment-id "sha256:abcdef012345" :name "a/b\\c.txt"))))
  ;; A dot segment or an empty name would shape the archive, so it becomes `file'.
  (dolist (name '("." ".." ""))
    (is (equal "files/ab/abcdef012345/file"
               (file-entry-path (list :attachment-id "sha256:abcdef012345" :name name))))))

(eikonal.harness.util.test-support:define-test-runner run-tests session-log-export-suite "Harness session log export Common Lisp port")
