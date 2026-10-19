;;;; host-ui.lisp --- the `ui.*' ops that reach a host surface
;;;;
;;;; Port of the `ui.open', `ui.close', `ui.panes', and `ui.ask' ops of
;;;; `createHostOps' in `packages/experimental/claude-code-mods/src/host-ops.ts'.
;;;; The log-style calls (`ui.log', `ui.toast', `ui.status') are the `$' methods in
;;;; API.LISP and REDRAW is the band's own refresh; what is here is what a mod
;;;; asks a surface to do.
;;;;
;;;; Differences from the original:
;;;;   REDRAW and ASK are functions
;;;;     `redraw(agent)' refreshes the caller's band; here it is a function of the
;;;;     agent, and ASK is a function of one user-questions request answering its
;;;;     answer plist — so the composition decides which services those are, and a
;;;;     case passes stubs.
;;;;   No pane is placed, and the refusal says so
;;;;     `ui.open' answers `isPlaced: false' with the original's reason; a mod that
;;;;     degrades to the band is drawn there after the redraw.

(in-package #:eikonal.harness.experimental.claude-code-mods)

(defun %ui-agent (context op)
  (let ((agent (getf (getf context :binding) :agent)))
    (unless agent
      (error "$.~a needs a live agent, and this event has none" op))
    agent))

(defun %ui-invalidate (redraw context)
  (when redraw
    (funcall redraw (%ui-agent context "ui.invalidate"))))

(defun host-ui-ops (&key redraw ask)
  "The `ui.open'/`ui.close'/`ui.panes'/`ui.ask' handlers, as a function of the op name.

REDRAW is a function of the agent that refreshes its band, or NIL when the
composition has no band.  ASK is a function of one user-questions request
answering its answer plist; `ui.ask' refuses without it."
  (lambda (op)
    (cond
      ((equal op "ui.open")
       (lambda (input context)
         (let ((id (json-object-field input "id")))
           (unless (and (stringp id) (plusp (length id)))
             (error "$.ui.open id must be a non-empty string"))
           (%ui-invalidate redraw context)
           (list "id" id
                 "isPlaced" nil
                 "reason" "this host places no panes; draw in AbovePrompt"))))
      ((equal op "ui.close")
       (lambda (input context)
         (declare (ignore input))
         (%ui-invalidate redraw context)
         nil))
      ((equal op "ui.panes")
       (lambda (input context)
         (declare (ignore input context))
         (vector)))
      ((equal op "ui.ask")
       (lambda (input context)
         (let* ((agent (%ui-require-ask context ask))
                (question (json-object-field input "question"))
                (header (json-object-field input "header"))
                (labels (json-object-field input "options"))
                (multi (eq (json-object-field input "multiSelect") t)))
           (unless (and (stringp question) (plusp (length question)))
             (error "$.ui.ask question must be a non-empty string"))
           (when (and labels (not (every #'stringp (coerce labels 'list))))
             (error "$.ui.ask option must be a string"))
           (let* ((request
                    (list :questions
                          (vector (append (list :id "answer" :question question)
                                          (when (stringp header) (list :header header))
                                          (when (vectorp labels)
                                            (list :options
                                                  (coerce (map 'list
                                                               (lambda (label)
                                                                 (list :label label))
                                                               labels)
                                                          'vector)))
                                          (when multi (list :multi-select t))))
                          :agent agent
                          :signal (getf context :signal)))
                  (answer (funcall ask request))
                  (item (aref (getf answer :answers) 0)))
             (unless item
               (error "$.ui.ask: the user dismissed the question"))
             (or (getf item :custom)
                 (format nil "~{~a~^, ~}" (coerce (getf item :selected) 'list)))))))
      (t nil))))

(defun %ui-require-ask (context ask)
  (unless ask
    (error "$.ui.ask needs a user-questions service (dsh-user-questions), which this deployment did not compose"))
  (%ui-agent context "ui.ask"))
