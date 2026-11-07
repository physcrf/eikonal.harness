;;;; utils.lisp --- collections, text helpers, and the bail predicate

(in-package #:cordis/tests)

(in-suite cordis-suite)

;;; ---------------------------------------------------------------------------
;;; DISPOSABLE-LIST
;;; ---------------------------------------------------------------------------
;;; The original is a Map from serial number to value plus a WeakMap from value
;;; back to the serial number.  The tests below pin the three behaviours the
;;; callers depend on: insertion order, removal by value, and teardown order.

(test disposable-list-keeps-insertion-order
  (let ((list (make-disposable-list)))
    (dl-push list :first)
    (dl-push list :second)
    (dl-push list :third)
    (is (equal '(:first :second :third) (dl-values list)))
    (is (= 3 (dl-length list)))))

(test disposable-list-removes-by-value
  (let ((list (make-disposable-list)))
    (dl-push list :kept)
    (dl-push list :dropped)
    (is (eq t (dl-delete list :dropped)))
    (is (equal '(:kept) (dl-values list)))
    (is (= 1 (dl-length list)))
    ;; a second removal reports that there was nothing left to remove
    (is (null (dl-delete list :dropped)))))

(test disposable-list-disposer-removes-its-own-entry
  (let ((list (make-disposable-list)))
    (let ((undo-first (dl-push list :first))
          (undo-second (dl-push list :second)))
      (funcall undo-first)
      (is (equal '(:second) (dl-values list)))
      (is (= 1 (dl-length list)))
      (funcall undo-second)
      (is (null (dl-values list)))
      (is (zerop (dl-length list))))))

(test disposable-list-clears-in-reverse-insertion-order
  (let ((list (make-disposable-list)))
    (dl-push list :first)
    (dl-push list :second)
    (dl-push list :third)
    (is (equal '(:third :second :first) (dl-clear list)))
    (is (null (dl-values list)))
    (is (zerop (dl-length list)))))

(test disposable-list-tracks-one-entry-per-value
  ;; the back-map is overwritten by a repeated push, so only the newest entry
  ;; is reachable by value; the earlier one is still removable through the
  ;; disposer it was pushed with
  (let ((list (make-disposable-list))
        (value :repeated))
    (let ((undo-first (dl-push list value)))
      (dl-push list value)
      (is (= 2 (dl-length list)))
      (funcall undo-first)
      (is (equal '(:repeated) (dl-values list)))
      (is (eq t (dl-delete list value)))
      (is (zerop (dl-length list))))))

;;; ---------------------------------------------------------------------------
;;; Text helpers
;;; ---------------------------------------------------------------------------

(test split-lines-handles-lf-and-crlf
  ;; the original splits on /\r?\n/, so a CRLF pair is one break, not two
  (is (equal '("a" "b") (split-lines (format nil "a~%b"))))
  (is (equal '("a" "b") (split-lines (format nil "a~c~%b" #\Return))))
  (is (equal '("a" "" "b") (split-lines (format nil "a~%~%b")))))

(test split-lines-keeps-trailing-empty-strings
  ;; regex split keeps them, and the logger truncates per element, so dropping
  ;; them would silently change the reported line count
  (is (equal '("a" "b" "") (split-lines (format nil "a~%b~%")))))

(test hyphenate-derives-a-logger-name
  (is (equal "foo-bar-baz" (hyphenate "Foo Bar_Baz")))
  (is (equal "registry-plain-plugin" (hyphenate 'registry-plain-plugin))))

;;; ---------------------------------------------------------------------------
;;; Small predicates
;;; ---------------------------------------------------------------------------

(test membership-is-not-truthiness
  (let ((table (make-hash-table :test 'eq)))
    (is (null (hash-has-key-p table :missing)))
    (setf (gethash :present table) nil)
    (is (hash-has-key-p table :present))))

(test only-a-non-nil-result-bails-a-dispatch
  ;; NIL is both null and false in this port, so the guard collapses to
  ;; "not NIL" -- 0 and the empty string still stop a bail chain
  (is (null (bailed-p nil)))
  (is (bailed-p 0))
  (is (bailed-p ""))
  (is (bailed-p :stop)))
