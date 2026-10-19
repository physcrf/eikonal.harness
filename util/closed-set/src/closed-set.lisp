;;;; closed-set.lisp --- sets whose members must all be handled
;;;;
;;;; A dynamic language has no exhaustiveness check: a `case' with a `t' fallback silently answers
;;;; for a member nobody wrote a clause for, and the symptom is a wrong answer rather than a crash.
;;;; This module gives a closed set two things a type checker would give it — a predicate that
;;;; rejects an unknown value at the boundary, and a dispatcher that refuses to compile when a
;;;; member has no clause.
;;;;
;;;; It is opt-in on purpose.  Some dispatch tables *want* a fallback (`turn-end->stop-reason'
;;;; answers `end_turn' for an unknown ending, because the upstream type is merge-extensible), and
;;;; forcing them through an exhaustive dispatcher would make a merge-extensible set fail to load.
;;;;
;;;; Differences from the original: none — upstream has no counterpart module.  The `z.enum' calls
;;;; in the TypeScript packages are the nearest thing, and they check **values**, not handlers.

(in-package #:eikonal.harness.util.closed-set)

(define-condition closed-set-error (error)
  ((message-text :initarg :message-text :reader closed-set-error-message)
   (value :initarg :value :reader closed-set-error-value))
  (:report (lambda (condition stream)
             (write-string (closed-set-error-message condition) stream))))

(defun %literal-p (value)
  (or (stringp value) (keywordp value) (and (symbolp value) (not (null value)))))

(defun %test-for (value)
  "The comparison a generated clause uses for VALUE's type."
  (if (stringp value) 'equal 'eq))

(defmacro define-closed-set (members-name predicate-name members)
  "Define MEMBERS-NAME as MEMBERS and PREDICATE-NAME as its membership test.

MEMBERS are strings or keywords; the set is available at compile time, so
DEFINE-CLOSED-DISPATCH can check a dispatch against it while the dispatcher is being compiled."
  (unless (and (listp members) (plusp (length members)) (every #'%literal-p members))
    (error "define-closed-set needs a non-empty literal list of strings or keywords"))
  `(eval-when (:compile-toplevel :load-toplevel :execute)
     (defparameter ,members-name ',members
       ,(format nil "The members of ~(~a~), in the order refusals list them." predicate-name))
     (defun ,predicate-name (value)
       ,(format nil "Whether VALUE is one of ~(~a~)." members-name)
       (member value ,members-name :test #'equal))
     ',members-name))

(defmacro define-closed-dispatch (name (value-var &rest more-vars) set-name &body clauses)
  "Define NAME dispatching VALUE-VAR over SET-NAME's members, all of which must have a clause.

The completeness check runs at macroexpansion: adding a member to SET-NAME without extending this
dispatcher is a compile-time error naming the members nobody handled.  A value outside the set
signals CLOSED-SET-ERROR instead of falling through — that is what turns 'silently wrong' into
'loudly broken'.
"
  (unless (and (boundp set-name) (listp (symbol-value set-name)))
    (error "~s is not a closed set defined before this dispatcher" set-name))
  (let* ((members (symbol-value set-name))
         (heads (mapcar #'first clauses)))
    (dolist (clause clauses)
      (unless (%literal-p (first clause))
        (error "~s: every clause must start with a member of ~s" name set-name)))
    ;; Completeness, in both directions: a member without a clause fails, and a clause naming
    ;; something that is not a member fails too (a typo would otherwise never fire).
    (let ((missing (remove-if (lambda (member) (member member heads :test #'equal)) members))
          (extra (remove-if (lambda (head) (member head members :test #'equal)) heads)))
      (when missing
        (error "~s does not handle ~{~s~^, ~} of ~s" name missing set-name))
      (when extra
        (error "~s handles ~{~s~^, ~}, which ~s does not contain" name extra set-name)))
    `(defun ,name (,value-var ,@more-vars)
       (cond
         ,@(loop for clause in clauses
                 collect `((,(%test-for (first clause)) ,value-var ,(first clause))
                           ,@(rest clause)))
         (t (error 'closed-set-error
                   :value ,value-var
                   :message-text (format nil "~a: ~s is not one of ~s"
                                         ',name ,value-var ',members)))))))
