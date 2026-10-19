;;;; index.lisp --- the remote access decisions
;;;;
;;;; Port of the decision half of `packages/api/remote-access/src/index.ts': canonical
;;;; principals, resource and action equality, the access decision, the snapshot a page
;;;; opens with, and the frames a changed snapshot produces.
;;;;
;;;; Differences from the original:
;;;;   A policy is data
;;;;     The original registers a policy object whose `bindings()' is called per decision.
;;;;     `DECIDE-ACCESS' takes the bindings it would answer, plus the call's arguments, so
;;;;     the rule — owner and `remoteAccess/follow' allowed, everything else only when
;;;;     every resource has an allowing binding — is stated once and testable.
;;;;   A decision is a keyword or a reason
;;;;     `:allow', `:no-allow', `:policy-failed', or `(:refuse REASON)'.

(in-package #:eikonal.harness.api.remote-access)

(defparameter +follow-action+ "remoteAccess/follow"
  "The one action every peer may perform on its own snapshot.")

;;; ---------------------------------------------------------------------------
;;; Identity
;;; ---------------------------------------------------------------------------

(defun %json-string (text)
  "TEXT quoted as a JSON string, escaping quotes, backslashes, and controls."
  (with-output-to-string (out)
    (write-char #\" out)
    (loop for character across text
          do (case character
               (#\" (write-string "\\\"" out))
               (#\\ (write-string "\\\\" out))
               (t (if (< (char-code character) 32)
                      (format out "\u~4,'0x" (char-code character))
                      (write-char character out)))))
    (write-char #\" out)))

(defun canonical-json (value)
  "VALUE as JSON text whose object members are sorted by name.

Two principals compare equal exactly when their canonical text does, whatever order
their members arrived in."
  (cond
    ;; A string is a vector, so it is answered before the vector branch.
    ((stringp value) (%json-string value))
    ((vectorp value)
     (format nil "[~{~a~^,~}]" (map 'list #'canonical-json value)))
    ((and (consp value) (keywordp (first value)))
     ;; A keyword-keyed plist is this port's principal, not a wire object: its member
     ;; names are the keywords' lower-case spellings.
     (let ((entries '()))
       (loop for (key item) on value by #'cddr
             do (push (cons (string-downcase (symbol-name key)) item) entries))
       (setf entries (sort entries (lambda (left right) (string< (car left) (car right)))))
       (format nil "{~{~a~^,~}}"
               (mapcar (lambda (entry)
                         (format nil "~a:~a"
                                 (%json-string (car entry))
                                 (canonical-json (cdr entry))))
                       entries))))
    ((and (consp value) (eikonal.harness.util.json:json-object-p value))
     (let ((entries '()))
       (loop for (key item) on value by #'cddr
             do (push (cons key item) entries))
       (setf entries (sort entries (lambda (left right) (string< (car left) (car right)))))
       (format nil "{~{~a~^,~}}"
               (mapcar (lambda (entry)
                         (format nil "~a:~a"
                                 (%json-string (car entry))
                                 (canonical-json (cdr entry))))
                       entries))))
    ((eq value eikonal.harness.util.json:+empty-object+) "{}")
    ((null value) "null")
    ((keywordp value) (%json-string (string-downcase (symbol-name value))))
    ((numberp value) (princ-to-string value))
    (t (eikonal.harness.util.json:json-stringify value))))

(defun same-resource-p (left right)
  "Whether two resources name the same kind and id; `global' carries no id."
  (and (equal (getf left :kind) (getf right :kind))
       (equal (getf left :id) (getf right :id))))

(defun same-actions-p (left right)
  "Whether two action lists are equal in order and content."
  (and (= (length left) (length right))
       (every #'equal left right)))

;;; ---------------------------------------------------------------------------
;;; The decision
;;; ---------------------------------------------------------------------------

(defun %evaluate (binding action resource args)
  "One BINDING's answer for ACTION on RESOURCE.

Answers `:allow', `:refuse' with the condition's reason, or `:pass' when the binding
does not name the resource, does not list the action, or its condition refuses."
  (unless (and (some (lambda (candidate) (same-resource-p candidate resource))
                     (getf binding :resources))
               (member action (getf binding :actions) :test #'equal))
    (return-from %evaluate :pass))
  (let ((condition (getf binding :condition)))
    (if (null condition)
        :allow
        (let ((answer (funcall condition action resource args)))
          (cond
            ((eq answer :allow) :allow)
            ((eq answer :refuse) (list :refuse nil))
            ((and (consp answer) (eq (first answer) :refuse))
             (list :refuse (second answer)))
            (t :pass))))))

(defun decide-access (principal action resources bindings &optional args)
  "The decision for PRINCIPAL's ACTION on RESOURCES.

PRINCIPAL is `(:kind …)'; BINDINGS is the policy's binding list.  The owner and the
follow action are always allowed.  Otherwise every resource must have an allowing
binding; the first resource without one decides the refusal — its condition's reason
when a condition refused, else the caller's own explanation, else no allowance at all.
A policy that fails while answering is a policy failure, not a denial."
  (when (or (eq (getf principal :kind) :owner) (equal action +follow-action+))
    (return-from decide-access :allow))
  (when (null bindings)
    (return-from decide-access :no-allow))
  (handler-case
      (dolist (resource resources :allow)
        (let ((allowed nil)
              (reason nil))
          (dolist (binding bindings)
            (let ((answer (%evaluate binding action resource args)))
              (cond
                ((eq answer :allow) (setf allowed t))
                ((and (consp answer) (eq (first answer) :refuse) (null reason))
                 (setf reason (second answer))))))
          (unless allowed
            (return-from decide-access (if reason (list :refuse reason) :no-allow)))))
    (error () :policy-failed)))

;;; ---------------------------------------------------------------------------
;;; Snapshots
;;; ---------------------------------------------------------------------------

(defun snapshot-for (principal grants)
  "The baseline a page opens with.

The owner's baseline carries no grants: the owner is allowed everything, so a grant
list would only invite a client to compute what it need not."
  (if (eq (getf principal :kind) :owner)
      (list :type :baseline :owner t)
      (list :type :baseline :owner nil :grants grants)))

(defun grant-frames (previous next)
  "The frames a change from PREVIOUS to NEXT grants produces.

A grant whose resource was absent, or whose actions changed, is an upsert; a resource
that disappeared is a removal.  A grant whose actions are unchanged produces nothing."
  (let ((frames '()))
    (dolist (grant next)
      (let ((before (find (getf grant :resource) previous
                          :key (lambda (other) (getf other :resource))
                          :test #'same-resource-p)))
        (when (or (null before)
                  (not (same-actions-p (getf before :actions) (getf grant :actions))))
          (push (list :type :upsert :grant grant) frames))))
    (dolist (grant previous)
      (unless (find (getf grant :resource) next
                    :key (lambda (other) (getf other :resource))
                    :test #'same-resource-p)
        (push (list :type :remove :resource (getf grant :resource)) frames)))
    (nreverse frames)))
