(:tool_count 21 :tools
 ((:name "ask_user_question" :safety :read :approval :deployment :description
   "Ask the user a concise question when you need confirmation, a choice, or missing information before proceeding. Send one or more questions, each with a stable id that will be echoed in the answer."
   :parameters
   ("type" "object" "properties"
    ("questions"
     ("type" "array" "description"
      "Questions to ask the user before continuing." "items"
      ("type" "object" "additionalProperties" t "properties"
       ("id"
        ("type" "string" "description"
         "Stable id for this question; echoed in the answer.")
        "question"
        ("type" "string" "description"
         "The specific question to ask the user.")
        "header"
        ("type" "string" "description"
         "Optional short heading for the question, such as \"Confirm\" or \"Choose Mode\".")
        "options"
        ("type" "array" "description"
         "Optional choices to show the user. If you recommend one, put it first and append \"(Recommended)\" to that label."
         "items"
         ("type" "object" "additionalProperties" t "properties"
          ("label"
           ("type" "string" "description" "Short user-facing option label.")
           "description"
           ("type" "string" "description"
            "One sentence explaining the tradeoff or impact."))
          "required" #("label")))
        "multi_select"
        ("type" "boolean" "description"
         "Whether the user may select more than one option. Defaults to false."))
       "required" #("id" "question"))))
    "required" #("questions")))
  (:name "bash" :safety :execute :approval :deployment :description
   "Execute a bash command (`bash -c`) and return its stdout/stderr. Each call runs in a fresh shell: no state (cwd, variables, functions) persists between calls — pass `workdir` instead of using `cd`. Under the file sandbox each call also gets a fresh `/tmp`: a scratch file written there is gone on the next call, so keep multi-call scratch files under the workspace. Non-zero exits are reported as `[exit code: N]`. Current harness environment facts are exposed through managed `$DSH_*` variables; inspect them when needed. Commands may run under a file sandbox; a blocked file operation is reported as `[sandbox: file access denied under <mode> mode]` — a policy denial, not a bug in the command; do not retry another way. Long output is truncated to its tail; the full output is saved to a file whose path is reported when available. Set `run_in_background: true` for long-running commands: the call returns a job id immediately; read its output with `job_output` and stop it with `job_kill`. Attempting a command the sandbox may deny is safe and expected: run it and read the marker rather than assuming the denial. When a command is denied and a wider mode would let it succeed, escalate immediately in the same turn — the one sanctioned exception to a denial: retry the exact same command once with `sandbox_permissions` (the narrowest wider mode that suffices) plus a one-sentence `justification`. Do not detour through chat to ask permission first — the approval prompt raised by that retry is how the user consents. If the session states approval prompts are disabled, there is no exception: a denial is final — do not set `sandbox_permissions`. Never escalate speculatively: ground the request in a real denial — normally the one this command just hit; escalating up front is fine only when this session already denied the same access. A rejected escalation is final for that command — stop and explain, never work around it — but it does not forbid attempting or escalating other commands later."
   :parameters
   ("type" "object" "properties"
    ("command" ("type" "string" "description" "The bash command to execute.")
     "description"
     ("type" "string" "description"
      "Clear, concise description of what this command does in active voice, 5-10 words (shown in the UI). Examples: \"ls\" → \"List files in current directory\"; \"git status\" → \"Show working tree status\"; \"npm install\" → \"Install package dependencies\".")
     "timeoutMs"
     ("type" "number" "description"
      "Timeout in milliseconds. The executor applies its configured default and cap, and kills the command on expiry.")
     "workdir"
     ("type" "string" "description"
      "Working directory for this command. Defaults to the session workspace; a relative path is resolved against it.")
     "run_in_background"
     ("type" "boolean" "description"
      "Run in the background and return a job id immediately (collect with job_output, stop with job_kill). No timeout applies.")
     "sandbox_permissions"
     ("type" "string" "description"
      "The wider sandbox mode this command needs. Only valid as a one-shot retry of a command the sandbox just denied; requires justification and user approval."
      "enum" #("workspace-write" "danger-full-access"))
     "justification"
     ("type" "string" "description"
      "Required with sandbox_permissions: one sentence for the user explaining why this exact command needs the wider access."))
    "required" #("command" "description")))
  (:name "create_goal" :safety :write :approval :deployment :description
   "Create one persisted same-session completion goal when the current direct human request is a long-running objective that should continue across autonomous goal rounds. You may infer that intent without requiring the user to say \"create a goal\". Do not use this for trivial single-turn work. Execution rejects non-human and subagent authority."
   :parameters
   ("type" "object" "properties"
    ("objective"
     ("type" "string" "description"
      "The concrete completion objective inferred from the direct human request.")
     "max_goal_rounds"
     ("type" "number" "description"
      "Optional positive safe-integer limit on automatic continuation rounds."))
    "required" #("objective")))
  (:name "edit" :safety :write :approval :deployment :description
   "Edit an existing UTF-8 text file by replacing literal text." :parameters
   ("type" "object" "properties"
    ("file_path"
     ("type" "string" "description"
      "Path to edit, resolved by the filesystem backend.")
     "old_string"
     ("type" "string" "description"
      "Literal text to replace. Must match exactly.")
     "new_string"
     ("type" "string" "description"
      "Literal replacement text. Use an empty string to delete the match.")
     "replace_all"
     ("type" "boolean" "description"
      "Replace all matches. Defaults to false; when false, old_string must appear exactly once.")
     "sandbox_permissions"
     ("type" "string" "description"
      "The wider sandbox mode this file operation needs. Only valid as a one-shot retry of an operation the sandbox just denied; requires justification and user approval."
      "enum" #("workspace-write" "danger-full-access"))
     "justification"
     ("type" "string" "description"
      "Required with sandbox_permissions: one sentence for the user explaining why this exact file operation needs the wider access."))
    "required" #("file_path" "old_string" "new_string")))
  (:name "exit_plan_mode" :safety :write :approval :deployment :description
   "Use only in plan mode. Present your plan for the user's review and, on approval, leave plan mode. Send the COMPLETE plan as markdown, starting with a # heading that names it. The user may approve (carry out the plan from your next step) or keep planning — their feedback comes back in the tool result; revise and present again."
   :parameters
   ("type" "object" "properties"
    ("plan"
     ("type" "string" "description"
      "The complete plan, as markdown, starting with a # heading that names it."))
    "required" #("plan")))
  (:name "get_goal" :safety :read :approval :deployment :description
   "Read the current same-session goal, including its exact id/revision, objective, phase, completed continuation rounds, round limit, blocker reason when present, and whether another continuation is armed. Call this before updating a goal."
   :parameters ("type" "object" "properties" :empty-object))
  (:name "glob" :safety :read :approval :deployment :description
   "Find files whose paths match a glob pattern. Returns matching file paths — never directories — including hidden and ignored files (VCS metadata directories are excluded). Up to 100 paths come back in modification-time order; a larger result returns the first 100 paths in modification-time order, says so, and reports where the complete sorted list was saved. This tool does not enumerate directory entries."
   :parameters
   ("type" "object" "properties"
    ("pattern"
     ("type" "string" "description"
      "Glob pattern to match file paths against (e.g. \"**/*.ts\", \"src/**/*.test.js\"). A pattern with no \"/\" matches the basename at any depth, so \"*\" and \"*.ts\" both search the whole tree; include a separator to anchor the depth.")
     "path"
     ("type" "string" "description"
      "Directory to search in. Defaults to the session workspace; a relative path resolves against it."))
    "required" #("pattern")))
  (:name "grep" :safety :read :approval :deployment :description
   "Search file contents with a ripgrep regular expression. Returns matching lines with line numbers, grouped by file. Returns the first 250 matches inline; a capped result reports where the complete match list was saved. Use read on a matched file for surrounding context."
   :parameters
   ("type" "object" "properties"
    ("pattern"
     ("type" "string" "description"
      "Regular expression to search for (ripgrep syntax).")
     "path"
     ("type" "string" "description"
      "File or directory to search. Defaults to the session workspace; a relative path resolves against it.")
     "include"
     ("type" "string" "description"
      "One glob filter for which files to search (e.g. \"*.ts\", \"*.{js,jsx}\"). Not a list; negation is not supported."))
    "required" #("pattern")))
  (:name "job_kill" :safety :execute :approval :deployment :description
   "Request cancellation of a running background job by job id. Returns immediately; the job settles as killed once its work actually stops."
   :parameters
   ("type" "object" "properties"
    ("job_id"
     ("type" "string" "description"
      "Job id returned by the tool that started the background work.")
     "reason"
     ("type" "string" "description"
      "Optional short reason, recorded in the log and forwarded to the job."))
    "required" #("job_id")))
  (:name "job_list" :safety :read :approval :deployment :description
   "List your background jobs (running and finished) with their ids, kinds, and statuses."
   :parameters ("type" "object" "properties" :empty-object))
  (:name "job_output" :safety :read :approval :deployment :description
   "Read a background job. Stream jobs return only output since the previous read; final-output jobs return their result after settlement. Every response ends with `[status: ...]`. Reads are non-blocking unless `wait: true`, which waits up to the configured cap."
   :parameters
   ("type" "object" "properties"
    ("job_id"
     ("type" "string" "description"
      "Job id returned by the tool that started the background work.")
     "wait"
     ("type" "boolean" "description"
      "Block until the job reaches a terminal status or the timeout expires. A timed-out wait returns [status: running] and leaves the job alive.")
     "timeout_ms"
     ("type" "number" "description"
      "Max wait in milliseconds (only meaningful with wait: true). Defaults to the configured wait timeout; capped by the configured maximum."))
    "required" #("job_id")))
  (:name "present" :safety :write :approval :deployment :description
   "Declare existing files accessible through the Session filesystem as final deliverables. When a file you create or update is an output the user asked to receive, you must call present after writing it and before your final response, including files created through Bash or code execution. Mentioning its path in your reply does not replace this call. The files must already exist. The user opens the current source files; their contents are not copied or preserved."
   :parameters
   ("type" "object" "properties"
    ("files"
     ("type" "array" "items"
      ("type" "object" "additionalProperties" nil "properties"
       ("path"
        ("type" "string" "description"
         "Path of an existing regular file. Relative paths use the Session working directory.")
        "description"
        ("type" "string" "description" "Brief description for the user."))
       "required" #("path"))))
    "required" #("files")))
  (:name "read" :safety :read :approval :deployment :description
   "Read a UTF-8 text file and return line-numbered content." :parameters
   ("type" "object" "properties"
    ("file_path"
     ("type" "string" "description"
      "Path to read, resolved by the filesystem backend.")
     "offset"
     ("type" "number" "description"
      "1-based first line to return. Defaults to 1.")
     "limit"
     ("type" "number" "description"
      "Maximum number of lines to return. Defaults to 2000."))
    "required" #("file_path")))
  (:name "read_image" :safety :read :approval :deployment :description
   "Read a PNG/JPEG/WebP/GIF file and return the image itself. A path without a file extension is accepted; the format is detected from the file content, so normalized attachment paths can be passed directly without copying or renaming. Harness validates and downscales large supported images before the next model request, so use this tool directly instead of installing image libraries or creating thumbnails merely to inspect an image. Independent files may be read concurrently in small batches. Requires the current model to accept image input."
   :parameters
   ("type" "object" "properties"
    ("file_path"
     ("type" "string" "description"
      "Path to the image file, resolved by the filesystem backend."))
    "required" #("file_path")))
  (:name "skill" :safety :read :approval :deployment :description
   "Load the full instructions for an available skill. Call this with the exact skill name from the session skill catalog before acting on a task that names or clearly matches that skill."
   :parameters
   ("type" "object" "properties"
    ("name"
     ("type" "string" "description"
      "The exact skill name from the available skills list."))
    "required" #("name")))
  (:name "todo_write" :safety :write :approval :deployment :description
   "Record and update a structured task list for the current work. Send the ENTIRE list every call — it REPLACES the previous list (there are no partial updates, no per-item edits). Use it to plan multi-step work and show progress: add one todo per concrete step before you start. Mark every todo being actively worked on `in_progress` — several at once when work genuinely runs in parallel (e.g. concurrent subagents or background commands), one for sequential work; while work remains, at least one task should be `in_progress`. Mark a todo `completed` the moment it is done (do not batch completions), and allow no `in_progress` item only once all work is complete. Skip the list for trivial single-step tasks. Statuses: `pending` (not started), `in_progress` (being worked on now), `completed` (finished)."
   :parameters
   ("type" "object" "properties"
    ("todos"
     ("type" "array" "description"
      "The COMPLETE task list, replacing any previous list." "items"
      ("type" "object" "additionalProperties" nil "properties"
       ("content" ("type" "string" "description" "A short imperative line.")
        "status"
        ("type" "string" "description" "pending | in_progress | completed."
         "enum" #("pending" "in_progress" "completed")))
       "required" #("content" "status"))))
    "required" #("todos")))
  (:name "update_goal" :safety :write :approval :deployment :description
   "Update the exact current goal revision. edit, pause, and resume require a direct top-level human request. During an automatic continuation of the current goal, complete and blocked are also allowed. blocked is rejected before the configured minimum round count; the model remains responsible for judging that the same condition persisted across those rounds and must explain it in blocked_reason."
   :parameters
   ("type" "object" "properties"
    ("goal_id" ("type" "string" "description" "Exact id returned by get_goal.")
     "revision"
     ("type" "number" "description"
      "Exact positive revision returned by get_goal.")
     "action"
     ("type" "string" "description"
      "edit | pause | resume | complete | blocked" "enum"
      #("edit" "pause" "resume" "complete" "blocked"))
     "objective"
     ("type" "string" "description"
      "Replacement objective; valid only with action edit.")
     "max_goal_rounds"
     ("type" "number" "description"
      "Replacement cap; valid only with action edit.")
     "blocked_reason"
     ("type" "string" "description"
      "Concrete blocking condition; required only with action blocked."))
    "required" #("goal_id" "revision" "action")))
  (:name "web_fetch" :safety :network :approval :deployment :description
   "Fetch the content of a specific HTTP(S) URL and return it decoded to text."
   :parameters
   ("type" "object" "properties"
    ("url" ("type" "string" "description" "The HTTP(S) URL to fetch."))
    "required" #("url")))
  (:name "web_search" :safety :network :approval :deployment :description
   "Search the web for current information. Provide 1–4 queries in the required queries array. Returns an optional summary answer and a list of source URLs."
   :parameters
   ("type" "object" "properties"
    ("queries"
     ("type" "array" "description"
      "Required search queries; accepts 1–4 items and merges their results."
      "items" ("type" "string")))
    "required" #("queries")))
  (:name "working_directory" :safety :write :approval :deployment :description
   "Read the current working directory, or change it with cd. Relative paths use the current directory. Existing shells and running processes keep their own directories."
   :parameters
   ("type" "object" "properties"
    ("cd"
     ("type" "string" "description"
      "Directory to change to: absolute, or relative to the current working directory."))))
  (:name "write" :safety :write :approval :deployment :description
   "Create or fully replace a UTF-8 text file." :parameters
   ("type" "object" "properties"
    ("file_path"
     ("type" "string" "description"
      "Path to write, resolved by the filesystem backend.")
     "content"
     ("type" "string" "description" "Full UTF-8 text content to write.")
     "sandbox_permissions"
     ("type" "string" "description"
      "The wider sandbox mode this file operation needs. Only valid as a one-shot retry of an operation the sandbox just denied; requires justification and user approval."
      "enum" #("workspace-write" "danger-full-access"))
     "justification"
     ("type" "string" "description"
      "Required with sandbox_permissions: one sentence for the user explaining why this exact file operation needs the wider access."))
    "required" #("file_path" "content")))))
