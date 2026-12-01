;;;; assembly.lisp --- the reviewer snapshot and the messages it sends
;;;;
;;;; Port of the snapshot assembly in `packages/experimental/auto-review/src/index.ts'
;;;; for NATIVE calls: the pending call, the retained history in Session order,
;;;; the source roles, and the messages a reviewer request carries.
;;;;
;;;; Differences from the original:
;;;;   Native calls only
;;;;     A PTC inner call (`exec.parent` set) is refused with a clear reason
;;;;     instead of being assembled: the port's PTC executor does not carry the
;;;;     scoped parent bindings the original reads.
;;;;   The answer is plists
;;;;     The snapshot and its messages are string-keyed plists, which is what the
;;;;     JSON renderer and the request builder both read.

(in-package #:eikonal.harness.experimental.auto-review)

(defun auto-review-input-error (format-string &rest arguments)
  (error 'simple-error
         :format-control format-string
         :format-arguments arguments))

(defun parse-logged-arguments (raw)
  "Recreate the agent-loop's parse of one native call's logged raw arguments.

An empty string is an empty object; a string that does not parse stays the raw
string, which is how the loop records a malformed call."
  (cond
    ((equal raw "") +empty-object+)
    (t (handler-case
           (let ((parsed (json-parse raw)))
             ;; This port's reader represents JSON null as the symbol NULL; the
             ;; original's JSON.parse answers null, which is NIL here.
             (if (and (symbolp parsed) (string-equal (symbol-name parsed) "NULL"))
                 nil
                 parsed))
         (error () raw)))))

(defun json-pretty (value &key (depth 0) (indent 2))
  "VALUE rendered as indented JSON, as `JSON.stringify(value, null, 2)' does.

Objects and arrays put one member per line, indented by DEPTH levels of INDENT
spaces; an empty object or array stays on one line."
  (let ((padding (make-string (* depth indent) :initial-element #\Space))
        (inner (make-string (* (1+ depth) indent) :initial-element #\Space)))
    (cond
      ((json-object-p value)
       (if (equal "{}" (json-stringify value))
           "{}"
           (with-output-to-string (out)
             (write-string "{" out)
             (loop for (key member) on value by #'cddr
                   for first = t then nil
                   do (unless first (write-string "," out))
                      (format out "~%~a~a: ~a" inner (json-stringify key)
                              (json-pretty member :depth (1+ depth) :indent indent)))
             (format out "~%~a}" padding))))
      ((and (vectorp value) (not (stringp value)))
       (if (zerop (length value))
           "[]"
           (with-output-to-string (out)
             (write-string "[" out)
             (loop for index from 0 below (length value)
                   do (unless (zerop index) (write-string "," out))
                      (format out "~%~a~a" inner
                              (json-pretty (aref value index)
                                           :depth (1+ depth) :indent indent)))
             (format out "~%~a]" padding))))
      (t (json-stringify value)))))

(defun %jsonable (value)
  "VALUE with keyword keys and keyword values turned into their wire names."
  (cond
    ((null value) nil)
    ((stringp value) value)
    ((keywordp value) (string-downcase (symbol-name value)))
    ((and (listp value) (keywordp (first value)))
     (loop for (key item) on value by #'cddr
           append (list (string-downcase (symbol-name key)) (%jsonable item))))
    ((vectorp value) (map 'vector #'%jsonable value))
    ((listp value) (mapcar #'%jsonable value))
    (t value)))

(defun %block-type (block)
  (let ((type (or (getf block :type) (json-object-field block "type"))))
    (and type (string-downcase (string type)))))

(defun %field (object name)
  "NAME's value in OBJECT, trying the keyword and the wire spelling."
  (or (and (listp object) (getf object (intern (string-upcase name) :keyword)))
      (and (listp object) (json-object-field object name))))

(defun %header-tools (header)
  (let ((tools (getf header :tools)))
    (cond ((null tools) '())
          ((vectorp tools) (coerce tools 'list))
          (t tools))))

(defun %schema-name (schema) (%field schema "name"))
(defun %schema-description (schema) (%field schema "description"))
(defun %schema-parameters (schema) (%field schema "parameters"))

(defun %schema-entry (schema name)
  "One tool-schema history entry over SCHEMA, named NAME."
  (unless (and (stringp (%schema-description schema))
               (%schema-parameters schema))
    (auto-review-input-error "the pending native tool schema is incomplete"))
  (list "kind" "tool-schema" "role" "fact" "mode" "native"
        "name" name
        "description" (%schema-description schema)
        "parameters" (%jsonable (%schema-parameters schema))))

(defun %open-step (events)
  "The step identity the log leaves open, or NIL."
  (let ((step nil))
    (loop for event across events
          do (case (event-type event)
               ((:turn/start :turn/end :step/end)
                (setf step nil))
               (:step/start
                (setf step (list :turn (step-start-event-turn event)
                                 :step (step-start-event-step event))))))
    step))

(defun %same-step-p (turn step-value step)
  "Whether TURN/STEP-VALUE name the same step as STEP's `(:turn … :step …)'."
  (and step
       (eql turn (getf step :turn))
       (eql step-value (getf step :step))))

(defun %logged-native-call (events step call-id)
  "The single :tool/call event of STEP carrying CALL-ID."
  (let ((found '()))
    (loop for event across events
          when (and (eq (event-type event) :tool/call)
                    (%same-step-p (tool-call-event-turn event)
                                  (tool-call-event-step event) step)
                    (equal (tool-call-event-call-id event) call-id))
            do (push event found))
    (cond ((null found) nil)
          ((cdr found)
           (auto-review-input-error "the native call identity is ambiguous in the session log"))
          (t (first found)))))

(defun %arguments-match-p (logged exec)
  (equal (json-stringify (%jsonable (parse-logged-arguments logged)))
         (json-stringify (%jsonable (execution-arguments exec)))))

(defun review-snapshot (agent exec &key cwd (shown nil))
  "The reviewer snapshot for AGENT's pending native EXEC.

CWD is the Session's working directory; SHOWN is an optional table of schemas
earlier reviews of the Session showed, keyed by scoped call identity.  Answers a
string-keyed plist `(:provider … :model … :cwd … :history … :pending …)`."
  (declare (ignore shown))
  (when (execution-parent exec)
    (auto-review-input-error
     "auto-review: PTC inner calls are not assembled by this port"))
  (let* ((session (agent-session agent))
         (events (session-events session 0 nil :decode nil))
         (header (session-request-header session))
         (config (and header (getf header :config)))
         (provider (and config (getf config :provider)))
         (model (and config (getf config :model))))
    (unless (and (stringp provider) (plusp (length provider))
                 (stringp model) (plusp (length model)))
      (auto-review-input-error "no complete request-header route is available"))
    (let* ((step (%open-step events))
           (call-id (or (execution-root-call-id exec) (execution-call-id exec)))
           (logged (%logged-native-call events step call-id)))
      (unless step
        (auto-review-input-error "the pending call has no open step in the session log"))
      (unless logged
        (auto-review-input-error "the pending root call is missing from the session log"))
      (when (or (not (equal (tool-call-event-name logged) (execution-name exec)))
                (not (%arguments-match-p (tool-call-event-arguments logged)
                                         exec)))
        (auto-review-input-error "the pending native call disagrees with its logged action"))
      (let* ((prompts (creation-prompts agent (coerce events 'list)))
             (nodes (getf (fold-surface events) :nodes))
             (history '())
             (passed-root nil))
        (loop for seq across nodes
              for event = (session-at session seq :decode nil)
              when event
                do (case (event-type event)
                     (:user/message
                      (let* ((message (event-message event))
                             (source (message-source message))
                             (kind (getf source :kind)))
                        (unless (eq kind :tool)
                          (if (eq kind :agent-instructions)
                              (let ((content (message-content message)))
                                (when (and content (plusp (length content)))
                                  (push (list "kind" "user-message" "role" "constraint"
                                              "source" (%jsonable source)
                                              "content" (%jsonable content))
                                        history)))
                              (let ((entries
                                      (filtered-user-entries
                                       (event-seq event) source (message-content message)
                                       prompts session)))
                                (dolist (entry (coerce entries 'list))
                                  (push (list "kind" "user-message"
                                              "role" (%field entry "role")
                                              "source" (%jsonable (%field entry "source"))
                                              "content" (%jsonable (%field entry "content")))
                                        history)))))))
                     (:assistant/message
                      (let* ((message (event-message event))
                             (current-p (%same-step-p (message-event-turn event)
                                                      (message-event-step event) step)))
                        (loop for block across (or (message-content message) #())
                              when (equal (%block-type block) "tool-call")
                                do (let ((id (%field block "id")))
                                     (if (and current-p (equal id call-id))
                                         (setf passed-root t)
                                         (push (list "kind" "tool-call" "role" "fact"
                                                     "mode" "native"
                                                     "name" (%field block "name")
                                                     "arguments" (or (%field block "arguments") ""))
                                               history))))))))
        (unless passed-root
          (auto-review-input-error "the pending root call is missing from the current surface"))
        (let* ((schemas (remove-if-not
                         (lambda (schema) (equal (%schema-name schema) (execution-name exec)))
                         (%header-tools header)))
               (schema (and schemas (first schemas))))
          (when (or (null schema) (cdr schemas))
            (auto-review-input-error "the pending native tool schema is missing or ambiguous"))
          (let* ((pending-schema (%schema-entry schema (execution-name exec)))
                 (key (format nil "native~c~a~c~a~c~a"
                              (code-char 0) (getf step :turn)
                              (code-char 0) (getf step :step)
                              (code-char 0) call-id)))
            (list "provider" provider
                  "model" model
                  "cwd" cwd
                  "history" (coerce (nreverse history) 'vector)
                  "pending" (list "key" key
                                  "schema" pending-schema
                                  "name" (execution-name exec)
                                  "arguments" (tool-call-event-arguments logged)))))))))

(defun review-messages (snapshot)
  "SNAPSHOT rendered as the reviewer request's messages.

The environment comes first, then one message per retained history item, then the
pending action.  Each message is a string-keyed plist with one text block."
  (labels ((message (text)
             (list :role "user"
                   :content (vector (list :type :text :text text)))))
    (let ((entries (append (list (list "cwd" (json-object-field snapshot "cwd")))
                           (coerce (json-object-field snapshot "history") 'list)
                           (list (json-object-field snapshot "pending")))))
      (coerce
       (cons (message (format nil "ENVIRONMENT~%~a" (json-pretty (first entries))))
             (mapcar (lambda (entry) (message (json-pretty entry)))
                     (rest entries)))
       'vector))))

(defun review-request (snapshot)
  "The request body a reviewer call sends: SYSTEM policy, messages, and route."
  (list "model" (json-object-field snapshot "model")
        "messages" (review-messages snapshot)
        "system" +review-policy+))
