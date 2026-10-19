;;;; extraction.lisp --- the text one first-party event contributes
;;;;
;;;; Port of `packages/session-query/session-query/src/extraction.ts': which events carry
;;;; searchable semantics, and exactly which parts of them do.
;;;;
;;;; Differences from the original:
;;;;   An event is a plist
;;;;     `(:type :user/message :data (:content #(BLOCK …)))' etc.; a content block is
;;;;     `(:type :text :text "…")', `(:type :reasoning …)', `(:type :tool-call :name …
;;;;     :arguments …)'.
;;;;   Only named first-party events are searchable
;;;;     The original's switch lists the events whose owner defined semantics.  The same
;;;;     list is here, and everything else — structural boundaries, request envelopes,
;;;;     unknown declaration-merged events — contributes nothing, because a payload that
;;;;     happens to contain strings is not a definition.

(in-package #:eikonal.harness.session-query.session-query)

(defun %join-text (parts)
  "PARTS trimmed, with empty parts dropped, joined by a newline."
  (let ((kept (remove-if (lambda (part) (zerop (length part)))
                         (mapcar (lambda (part)
                                   (string-trim '(#\Space #\Tab #\Newline #\Return)
                                                (if (stringp part) part "")))
                                 parts))))
    (format nil "~{~a~^~%~}" kept)))

(defun %block-text (block)
  "BLOCK's contribution, as a list of strings."
  (case (getf block :type)
    (:text (list (or (getf block :text) "")))
    (:reasoning '())
    (:tool-call (list (or (getf block :name) "")
                      (or (getf block :arguments) "")))
    (t '())))

(defun %content-text (content)
  "CONTENT's searchable text."
  (%join-text (mapcan #'%block-text (coerce (or content '()) 'list))))

(defun %turn-end-text (reason)
  "The text one turn-ending REASON contributes."
  (case (getf reason :kind)
    (:error (%join-text (list "error" (getf (getf reason :error) :message))))
    (:aborted "aborted")
    (:max-tokens "max-tokens")
    (:interrupted "interrupted")
    (:completed "")
    (t "")))

(defun extract-session-event-text (event)
  "EVENT's searchable text, or the empty string when it has none."
  (let ((data (getf event :data)))
    (case (getf event :type)
      (:user/message (%content-text (getf data :content)))
      (:assistant/message (%content-text (getf (getf data :message) :content)))
      (:tool/call (%join-text (list (getf data :name) (getf data :arguments))))
      (:tool/result (%join-text (list (%content-text (getf (getf data :message) :content))
                                      (getf (getf data :error) :name)
                                      (getf (getf data :error) :code))))
      (:todo/write (%join-text (mapcan (lambda (todo)
                                         (list (getf todo :status)
                                               (getf todo :content)))
                                       (coerce (getf (getf data :todos) :todos) 'list))))
      (:turn/end (%turn-end-text (getf data :reason)))
      ((:turn/start :step/start :step/end :assistant/attempt :request/header) "")
      (t ""))))
