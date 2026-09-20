;;;; patches.lisp --- the patch semantics

(in-package #:cordis-include/tests)

(in-suite include-suite)

(defvar *warnings* '()
  "What the last patch application reported, most recent first.")

(defun collect-warnings (control &rest arguments)
  "A warn sink that records instead of logging."
  (push (apply #'format nil control arguments) *warnings*))

(defmacro with-warnings (&body body)
  "Bind *WARNINGS* to a fresh list around BODY."
  `(let ((*warnings* '()))
     (declare (special *warnings*))
     ,@body))

(test a-patch-overrides-the-fields-it-names
  (with-warnings
    (let ((data (list (list :id "a" :name "demo" :config '(:level 1)))))
      (is (equal '((:id "a" :name "demo" :config (:level 2) :disabled t))
                 (apply-entry-patches
                  data (list (list :id "a" :name "demo"
                                   :config '(:level 2) :disabled t))
                  #'collect-warnings)))
      (is (null *warnings*)))))

(test an-insert-patch-appends-to-the-list-or-to-a-group-row
  (with-warnings
    (let ((data (list (list :id "group" :name "group" :group t
                            :config (list (list :id "row" :name "demo"))))))
      ;; without an id the rows land at the top level, with one they land in the
      ;; group the id names
      (is (equal '((:id "group" :name "group" :group t
                    :config ((:id "row" :name "demo")))
                   (:id "top" :name "other"))
                 (apply-entry-patches
                  data (list (list :insert (list (list :id "top" :name "other"))))
                  #'collect-warnings)))
      (is (equal '((:id "row" :name "demo") (:id "inner" :name "other"))
                 (getf (first (apply-entry-patches
                               data
                               (list (list :id "group"
                                           :insert (list (list :id "inner"
                                                               :name "other"))))
                               #'collect-warnings))
                       :config)))
      (is (null *warnings*)))))

(test a-later-patch-reaches-a-row-an-earlier-one-inserted
  ;; One layer may configure what another added, which is why the rows a patch
  ;; inserts are indexed as they arrive.
  (with-warnings
    (is (equal '((:id "added" :name "demo" :disabled t))
               (apply-entry-patches
                '()
                (list (list :insert (list (list :id "added" :name "demo")))
                      (list :id "added" :disabled t))
                #'collect-warnings)))
    (is (null *warnings*))))

(test a-patch-that-matches-nothing-is-reported
  ;; A layer that no longer matches the file it patches has to say so rather than
  ;; write into whatever now holds that id.
  (with-warnings
    (let ((data (list (list :id "a" :name "demo" :group t :config '())
                      (list :id "plain" :name "demo"))))
      (apply-entry-patches
       data
       (list (list :id "missing" :config '(:level 1))          ; no such row
             (list :id "a" :name "other" :config '(:level 1))  ; names another plugin
             (list :config '(:level 1))                        ; no id at all
             (list :id "plain" :insert (list (list :id "b" :name "demo"))))
       #'collect-warnings)
      (is (= 4 (length *warnings*)))
      ;; and the rows they named kept their own fields
      (is (equal '() (getf (first data) :config)))
      (is (null (getf (second data) :config))))))

(test the-entry-list-is-never-mutated
  ;; Patching a parsed list in place would bake one layer's values into the cache a
  ;; repeated read hands back, so a configuration edit could never take a removed or
  ;; changed patch back out.
  (let ((data (list (list :id "a" :name "demo" :config '(:level 1)))))
    (apply-entry-patches data
                         (list (list :id "a" :config '(:level 2))
                               (list :insert (list (list :id "b" :name "other"))))
                         #'collect-warnings)
    (is (equal '((:id "a" :name "demo" :config (:level 1))) data))))
