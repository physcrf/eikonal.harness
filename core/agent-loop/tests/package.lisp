;;;; package.lisp --- test package
;;;;
;;;; CORDIS and the three neighbour packages are used rather than qualified: every
;;;; case mounts a session store and a projection registry, mints sessions, and
;;;; dispatches agent events.  The module under test is used too, so its classes
;;;; and operations read unqualified, as a consumer of the loop would spell them.

(defpackage #:dsh.core.agent-loop/tests
  (:use #:cl #:fiveam #:cordis
        #:dsh.core.session
        #:dsh.core.agent
        #:dsh.session.session-projection
        #:dsh.core.agent-loop)
  (:import-from #:dsh.llm.llm
                #:content-block-text
                #:create-system-message
                #:create-user-message
                #:message-content
                #:message-id
                #:message-source
                #:message-source-form
                #:message-source-kind
                #:message-source-plugin
                #:message-source-sections)
  (:import-from #:dsh.util.json
                #:json-object-field)
  (:export #:run-tests))