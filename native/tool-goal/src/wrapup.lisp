;;;; wrapup.lisp --- the model-visible wrap-up instruction for a terminal goal update
;;;;
;;;; Port of `goal/tool-goal/src/wrapup.ts'.  When an autonomous goal round reports
;;;; `complete' or `blocked', the closing turn is not stopped outright: one context
;;;; block is deferred telling the model to address the user once before the run
;;;; ends, and to ground that message in what the session actually establishes.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The echoed values are JSON-escaped strings, and the lines are CONCATENATEd
;;;;     `JSON.stringify(objective)' is JSON-STRINGIFY here, which is what makes the
;;;;     echoed objective a quoted, escaped literal rather than raw text.  The
;;;;     template is assembled with CONCATENATE and `(STRING #\Newline)' rather than
;;;;     a FORMAT control, so an objective or a blocker report — arbitrary model
;;;;     text that may contain a tilde — can never be read as a directive.
;;;;   The absent blocker is a supplied flag, not the value
;;;;     `blockedReason === undefined' decides which template is chosen, and NIL is
;;;;     JSON false here, so the choice is made by a separate supplied-p flag: a
;;;;     `complete' call passes no blocker at all rather than an empty one.

(in-package #:eikonal.harness.native.tool-goal)

(defparameter +grounding+
  (concatenate 'string
               "Report only what earlier rounds and tool results in this session actually establish; "
               "when a detail is not in the session, say so instead of inventing it. ")
  "The grounding reminder shared by both wrap-up templates, verbatim.")

(defun render-wrapup-context (objective &optional (blocked-reason nil blocked-reason-p))
  "Render the closing-message instruction for a terminal autonomous goal update.

OBJECTIVE is echoed for grounding, JSON-escaped.  BLOCKED-REASON, when supplied,
selects the `blocked' template and is echoed the same way; an omitted one selects
`complete'.  Answers a fresh one-block context vector for `defer-context'."
  (let* ((newline (string #\Newline))
         (heading (concatenate 'string "Objective: " (json-stringify objective) newline))
         (text
          (if blocked-reason-p
              (concatenate 'string
                           "<goal_blocked>" newline
                           heading
                           "Blocked: " (json-stringify blocked-reason) newline
                           "The goal is marked blocked and this autonomous run is ending. Write the "
                           "closing message to the user now: state what has been completed so far, "
                           "describe the concrete blocking condition and what you tried, and say exactly "
                           "what you need from the user to continue. "
                           +grounding+
                           "Address the user directly. Do not call any more tools in this run; further "
                           "work waits for the user's next instruction." newline
                           "</goal_blocked>")
              (concatenate 'string
                           "<goal_complete>" newline
                           heading
                           "The goal is marked complete and this autonomous run is ending. Write the closing "
                           "message to the user now: state the outcome, summarize what was done and how it was "
                           "verified, and point to the concrete results (files, commits, or other artifacts). "
                           +grounding+
                           "Note anything the user should review or do next. Address the user directly. Do not "
                           "call any more tools in this run; further work waits for the user's next instruction."
                           newline
                           "</goal_complete>"))))
    (vector (list :type :text :text text))))
