;;;; catalog.lisp --- the account catalog
;;;;
;;;; Port of `packages/llm/llm-deepseek-account/src/resolve-catalog.ts'.
;;;;
;;;; Differences from the original:
;;;;   A catalog is a plist
;;;;     `(:offered #() :resolution #() :refusals ((ID . REFUSAL) …) :problems (…) :override-errors (…))'
;;;;     and each model is the port's keyword plist.
;;;;   Version comparison is local
;;;;     The original uses `semver'; this port compares `x.y.z[-pre]' with the
;;;;     operator precedence the release notes need: numeric cores, then the
;;;;     prerelease rule where a version without one outranks one with it.
;;;;   Validation reuses the protocol resolver
;;;;     An override is accepted only when the protocol resolver accepts the layered
;;;;     model, which is where the cross-field rules live.

(in-package #:eikonal.harness.llm.llm-deepseek-account)

;;; ---------------------------------------------------------------------------
;;; Versions
;;; ---------------------------------------------------------------------------

(defun %version-core (text)
  "TEXT's numeric core as a list of three integers, or NIL when unreadable."
  (let* ((minus (position #\- text))
         (core (if minus (subseq text 0 minus) text))
         (parts (uiop:split-string core :separator ".")))
    (when (and (= 3 (length parts))
               (every (lambda (part)
                        (and (plusp (length part)) (every #'digit-char-p part)))
                      parts))
      (mapcar #'parse-integer parts))))

(defun %version-prerelease (text)
  (let ((minus (position #\- text)))
    (and minus (subseq text (1+ minus)))))

(defun %prerelease-less-p (left right)
  "Whether prerelease LEFT sorts before RIGHT, by the semver rules."
  (cond
    ((null left) nil)
    ((null right) t)
    (t (let ((left-parts (uiop:split-string left :separator "."))
             (right-parts (uiop:split-string right :separator ".")))
         (loop for l in left-parts
               for r in right-parts
               do (cond
                    ((equal l r) nil)
                    ((and (every #'digit-char-p l) (every #'digit-char-p r))
                     (return (< (parse-integer l) (parse-integer r))))
                    ((every #'digit-char-p l) (return t))
                    ((every #'digit-char-p r) (return nil))
                    (t (return (string< l r))))
               finally (return (< (length left-parts) (length right-parts))))))))

(defun version-at-least-p (candidate required)
  "Whether CANDIDATE is at or above REQUIRED in semver order.

An unreadable version on either side answers NIL, which the caller reports as an
unreadable requirement."
  (let ((candidate-core (%version-core candidate))
        (required-core (%version-core required)))
    (and candidate-core required-core
         (cond
           ((not (equal candidate-core required-core))
            (loop for c in candidate-core
                  for r in required-core
                  when (/= c r)
                    return (> c r)))
           (t
            (let ((candidate-pre (%version-prerelease candidate))
                  (required-pre (%version-prerelease required)))
              (cond
                ((and (null candidate-pre) (null required-pre)) t)
                ((null candidate-pre) t)
                ((null required-pre) nil)
                (t (not (%prerelease-less-p candidate-pre required-pre))))))))))

;;; ---------------------------------------------------------------------------
;;; Models and overrides
;;; ---------------------------------------------------------------------------

(defun %image-capable-p (model)
  (let ((modalities (getf model :input-modalities)))
    (and modalities (find :image modalities :test #'eq))))

(defun layered (model layer)
  "MODEL with LAYER's declared fields replaced.

A text-only result drops the image limits it inherited, unless the layer restates
them: those limits describe an image path the model no longer takes."
  (let ((merged (copy-list model)))
    (loop for (key value) on layer by #'cddr
          do (setf (getf merged key) value))
    (unless (%image-capable-p merged)
      (unless (member :image-pixel-budget layer :test #'eq)
        (remf merged :image-pixel-budget))
      (unless (member :image-max-bytes layer :test #'eq)
        (remf merged :image-max-bytes)))
    merged))

(defun %known-model-p (model)
  "Whether MODEL passes the protocol resolver, which is what an override must keep."
  (handler-case
      (progn (resolve-adapter-options (list :models (vector model)) nil) t)
    (error () nil)))

(defun listed (base entry facts route-max-tokens)
  "BASE layered with one usable listing ENTRY's FACTS.

A `leading-only' entry never inherits the base's `system-prompt-update', because the
listing states where the prompt belongs for this model."
  (let* ((leading-only (equal (getf facts :system-prompt-update) :leading-only))
         (start (if leading-only
                    (let ((copy (copy-list base)))
                      (remf copy :system-prompt-update)
                      copy)
                    base)))
    (layered start
             (append (when (getf entry :name) (list :name (getf entry :name)))
                     (when (getf facts :context-window)
                       (list :context-window (getf facts :context-window)))
                     (when (getf facts :max-output-tokens)
                       (list :max-tokens (min route-max-tokens (getf facts :max-output-tokens))))
                     (when (equal (getf facts :system-prompt-update) :in-history)
                       (list :system-prompt-update :in-history))
                     ;; A usable selector badge rides the catalog entry to the
                     ;; model info; an invalid declaration is a diagnostic, not a
                     ;; field, and never hides the model.
                     (when (equal :badge (getf (getf entry :badge) :kind))
                       (list :badge (getf entry :badge)))
                     (list :input-modalities (getf facts :input-modalities))))))

(defun gate-of (entry known client-version problems-cell)
  "The refusal one listing ENTRY earns before any network I/O, or NIL.

PROBLEMS-CELL is a cons whose car collects diagnostics."
  (let ((requirement (getf entry :requirement)))
    (case (getf requirement :kind)
      (:none (unless known (list :kind :unsupported)))
      (:min-version
       (let ((version (getf requirement :version)))
         (cond
           ((null (%version-core version))
            (push (format nil "model ~s declares an unreadable client requirement"
                          (getf entry :id))
                  (car problems-cell))
            (list :kind :unsupported))
           ((version-at-least-p client-version version) nil)
           (t (list :kind :upgrade-required :required-version version)))))
      (t
       (push (format nil "model ~s declares an unreadable client requirement" (getf entry :id))
             (car problems-cell))
       (list :kind :unsupported)))))

(defun resolve-account-catalog (input)
  "INPUT resolved to the account catalog.

INPUT is `(:listing ENTRIES-OR-NIL :supported (MODEL …) :overrides ((ID . FIELDS) …)
:route-max-tokens N :client-version STRING)'."
  (let* ((supported (getf input :supported))
         (overrides (getf input :overrides))
         (listing (getf input :listing))
         (problems-cell (list '()))
         (override-errors '())
         (with-override
           (lambda (model)
             (let ((override (cdr (assoc (getf model :id) overrides :test #'equal))))
               (if (null override)
                   model
                   (let ((candidate (layered model override)))
                     (if (%known-model-p candidate)
                         candidate
                         (progn
                           (push (format nil "modelOverrides.~a does not apply"
                                         (getf model :id))
                                 override-errors)
                           model))))))))
    (if (null listing)
        (let ((resolution (coerce (mapcar with-override supported) 'vector)))
          (list :offered resolution :resolution resolution :refusals '()
                :problems (nreverse (car problems-cell))
                :override-errors (nreverse override-errors)))
        (let ((offered '())
              (refusals '()))
          (dolist (entry listing)
            (let ((refusal (gate-of entry
                                    (not (null (find (getf entry :id) supported
                                                     :key (lambda (model) (getf model :id))
                                                     :test #'equal)))
                                    (getf input :client-version)
                                    problems-cell)))
              (cond
                (refusal
                 (push (cons (getf entry :id) refusal) refusals))
                ((not (getf (getf entry :capabilities) :usable))
                 (push (format nil "model ~s ~a" (getf entry :id)
                               (or (getf (getf entry :capabilities) :reason) "is not usable"))
                       (car problems-cell))
                 (push (cons (getf entry :id) (list :kind :unsupported)) refusals))
                (t
                 (let ((base (or (find (getf entry :id) supported
                                       :key (lambda (model) (getf model :id))
                                       :test #'equal)
                                 (list :id (getf entry :id)))))
                   (push (funcall with-override
                                  (listed base entry
                                          (getf (getf entry :capabilities) :facts)
                                          (getf input :route-max-tokens)))
                         offered))))))
          (setf offered (nreverse offered))
          (let ((offered-ids (mapcar (lambda (model) (getf model :id)) offered))
                (listed-ids (mapcar (lambda (entry) (getf entry :id)) listing)))
            (dolist (override overrides)
              (let ((id (car override)))
                (unless (or (member id listed-ids :test #'equal)
                            (find id supported :key (lambda (model) (getf model :id))
                                  :test #'equal))
                  (push (format nil "modelOverrides names ~s, which neither the account listing nor the built-in catalog describes"
                                id)
                        override-errors))))
            (let ((resolution
                    (coerce (append offered
                                    (mapcar with-override
                                            (remove-if (lambda (model)
                                                         (member (getf model :id) offered-ids
                                                                 :test #'equal))
                                                       supported)))
                            'vector)))
              (list :offered (subseq resolution 0 (length offered))
                    :resolution resolution
                    :refusals (nreverse refusals)
                    :problems (nreverse (car problems-cell))
                    :override-errors (nreverse override-errors))))))))
