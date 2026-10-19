;;;; compatibility-preflight.lisp --- the row policy that denies incompatible plugins

(in-package #:eikonal.harness.boot.app-boot/tests)

(in-suite app-boot-suite)

(defun denial-for (incompatible &optional (reason "incompatible"))
  "A denial function refusing the rows whose name is in INCOMPATIBLE."
  (lambda (row base)
    (declare (ignore base))
    (when (member (getf row :name) incompatible :test #'equal) reason)))

(test a-conflicting-row-is-disabled-and-reported
  (let ((reports '()))
    (multiple-value-bind (rows blocked)
        (prepare-profile-entries
         (list (list :id "good" :name "good-plugin")
               (list :id "bad" :name "bad-plugin"))
         (denial-for '("bad-plugin") "requires dsh 9")
         :report (lambda (row reason) (push (list (getf row :id) reason) reports)))
      (is (not (null blocked)))
      (is (eq t (getf (second rows) :disabled)))
      (is (null (getf (first rows) :disabled)))
      (is (equal '(("bad" "requires dsh 9")) reports)))))

(test an-already-disabled-row-is-left-alone
  (let ((denied '()))
    (multiple-value-bind (rows blocked)
        (prepare-profile-entries
         (list (list :id "off" :name "bad-plugin" :disabled t))
         (lambda (row base)
           (declare (ignore base))
           (push (getf row :id) denied)
           "incompatible"))
      (declare (ignore rows))
      (is (null blocked))
      (is (null denied)))))

(test a-group-row-is-walked-and-a-denial-clears-its-group-flag
  (multiple-value-bind (rows blocked)
      (prepare-profile-entries
       (list (list :id "grp" :group t
                   :config (list (list :id "inner" :name "bad-plugin"))))
       (denial-for '("bad-plugin")))
    (is (not (null blocked)))
    ;; The group itself did not conflict, so its flag stays.
    (is (eq t (getf (first rows) :group)))
    ;; The inner row is disabled.
    (is (eq t (getf (first (getf (first rows) :config)) :disabled))))
  ;; A conflicting group row loses its group flag, because a denied carrier must
  ;; not create its children.
  (multiple-value-bind (rows blocked)
      (prepare-profile-entries
       (list (list :id "grp" :group t :name "cordis:group"
                   :config '()))
       (denial-for '("cordis:group")))
    (is (not (null blocked)))
    (is (null (getf (first rows) :group)))
    (is (eq t (getf (first rows) :disabled)))))

(test an-include-reaching-a-denied-plugin-is-denied-whole
  (multiple-value-bind (rows blocked)
      (prepare-profile-entries
       (list (list :id "inc" :name "cordis:include"
                   :config (list :path "hooks.yml")))
       (denial-for '("bad-plugin"))
       :includes (lambda (row base)
                   (declare (ignore row base))
                   (list (list :id "inner" :name "bad-plugin"))))
    (is (not (null blocked)))
    (is (eq t (getf (first rows) :disabled))))
  ;; An Include whose rows are all admitted stays mounted.
  (multiple-value-bind (rows blocked)
      (prepare-profile-entries
       (list (list :id "inc" :name "cordis:include"
                   :config (list :path "hooks.yml")))
       (denial-for '("bad-plugin"))
       :includes (lambda (row base)
                   (declare (ignore row base))
                   (list (list :id "inner" :name "good-plugin"))))
    (is (null blocked))
    (is (null (getf (first rows) :disabled))))
  ;; An Include the walk cannot judge keeps the Loader's own diagnosis.
  (multiple-value-bind (rows blocked)
      (prepare-profile-entries
       (list (list :id "inc" :name "cordis:include"
                   :config (list :path "dynamic.yml")))
       (denial-for '("bad-plugin"))
       :includes (lambda (row base)
                   (declare (ignore row base))
                   nil))
    (declare (ignore rows))
    (is (null blocked))))

(test unreadable-requirements-are-refused-rather-than-admitted
  (multiple-value-bind (rows blocked)
      (prepare-profile-entries
       (list (list :id "row" :name "plugin"))
       (lambda (row base)
         (declare (ignore row base))
         (error "bad manifest")))
    (is (not (null blocked)))
    (is (eq t (getf (first rows) :disabled)))))
