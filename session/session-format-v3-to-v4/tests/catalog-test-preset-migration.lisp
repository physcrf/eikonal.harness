;;;; preset-migration.lisp --- every generation migrates its preset selections
;;;;
;;;; Port of tests/preset-migration.spec.ts.  The original is one `describe' of
;;;; two cases, the first an `it.each' over the three historical generations; the
;;;; same cases are the two tests below.

(in-package #:eikonal.harness.session.session-format-catalog/tests)

(in-suite catalog-suite)

(defparameter preset-selections '("code" "standard" "code" "minimal" "code")
  "The five selections every generation's case records.")

(defun preset-header (version)
  "One seeded header of VERSION naming the `code' preset."
  (append (list :type :session :version version :id "code" :created-at 1
                :parent-session "parent" :delegation-depth 0 :agent-preset "code")
          (if (= version 2) (list :is-seeded t) (list :seed-length 2))))

(defun preset-rows (version)
  "The selection rows of VERSION."
  (loop for selection in preset-selections
        for index from 0
        collect (event :agent-preset/selected
                       (+ index (if (and (= version 2) (>= index 2)) 1 0))
                       (1+ index)
                       (list :agent-preset selection))))

(defun preset-source (version)
  "VERSION's source rows, with the explicit end-seed a v2 source carries."
  (let ((rows (preset-rows version)))
    (if (= version 2)
        (append (subseq rows 0 2)
                (list (event :session/end-seed 2 2 (list :inherited t)))
                (subseq rows 2))
        rows)))

(defun selected-preset-data (artifact)
  "The `agent-preset/selected' payloads of ARTIFACT, in log order."
  (loop for row across (getf artifact :events)
        when (eq (getf row :type) :agent-preset/selected)
          collect (getf row :data)))

(test migrates-a-seeded-header-and-every-inherited-or-local-selection
  (dolist (version '(0 1 2))
    (let* ((header (preset-header version))
           (source (preset-source version))
           (before (json-stringify (list :header header :source (coerce source 'vector))))
           (restore (restore-of header)))
      (feed restore source)
      (let ((artifact (session-format-restore-finish restore)))
        (is (eql 4 (getf (getf artifact :header) :version)))
        (is (equal "code" (getf (getf artifact :header) :id)))
        (is (equal "ptc" (getf (getf artifact :header) :agent-preset)))
        (is (eq t (getf (getf artifact :header) :is-seeded)))
        (is (eql 2 (getf artifact :inherited-event-count)))
        (is (equal '(0 1 2 3 4 5)
                   (map 'list (lambda (row) (getf row :seq)) (getf artifact :events))))
        (is (same (mapcar (lambda (preset) (list :agent-preset preset))
                          '("ptc" "standard" "ptc" "minimal" "ptc"))
                  (selected-preset-data artifact)))
        (let ((marker (aref (getf artifact :events) 2)))
          (is (eq :session/end-seed (getf marker :type)))
          (is (eq t (getf (getf marker :data) :inherited))))
        (is (equal before
                   (json-stringify (list :header header :source (coerce source 'vector)))))))))

(test does-not-reinterpret-a-native-v3-custom-preset-named-code
  (let* ((header (list :type :session :version 4 :id "native" :created-at 1
                       :is-seeded nil :delegation-depth 0 :agent-preset "code"))
         (row (event :agent-preset/selected 0 1 (list :agent-preset "code")))
         (restore (restore-of header)))
    (session-format-restore-decode-row restore row)
    (let ((artifact (session-format-restore-finish restore)))
      (is (equal "code" (getf (getf artifact :header) :agent-preset)))
      (is (same (vector row) (getf artifact :events))))))


(defun eikonal.harness.session.session-format-v3-to-v4/tests::run-tests ()
  "Run V3, V2, V1, V0 and catalog suites."
  (let ((v3 (run 'eikonal.harness.session.session-format-v3-to-v4/tests::session-format-v3-to-v4-suite))
        (v2 (run 'eikonal.harness.session.session-format-v2-to-v3/tests::v2-to-v3-suite))
        (v1 (run 'eikonal.harness.session.session-format-v1-to-v2/tests::v1-to-v2-suite))
        (v0 (run 'eikonal.harness.session.session-format-v0-to-v1/tests::v0-to-v1-suite))
        (catalog (run 'eikonal.harness.session.session-format-catalog/tests::catalog-suite))
        (format (run 'eikonal.harness.session.session-format/tests::session-format-suite)))
    (explain! v3)
    (explain! v2)
    (explain! v1)
    (explain! v0)
    (explain! catalog)
    (explain! format)
    (unless (and (results-status v3) (results-status v2) (results-status v1)
                 (results-status v0) (results-status catalog) (results-status format))
      (error "session format tests failed."))))
