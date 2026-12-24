;;; glassmacs-sessions.el --- ESS session registry and R command queue -*- lexical-binding: t; -*-

;; Session lifecycle tracking and a conservative per-session FIFO queue for
;; R commands.  ESS keeps ownership of processes, buffers and process
;; filters; this file only observes ESS processes (via the `busy' process
;; property ESS maintains), sends a short command through `ess-send-string',
;; and polls for completion without waiting synchronously for R evaluation.
;;
;; A submission to R on this computer is a private UTF-8 source file evaluated
;; as one unit.  R publishes its outcome to a private result file before
;; returning to the prompt, so prompt-shaped output alone cannot complete an
;; entry.  R anywhere else cannot read that file: there the code is typed into
;; the console, and completion only means that R returned to its prompt.
;; Uncertain work is never replayed automatically.

(require 'cl-lib)
(require 'comint)
(require 'project)
(require 'subr-x)
(require 'json)
(require 'glassmacs-presentation-model)
(require 'glassmacs-dialogs)
(require 'glassmacs-remote)

(defgroup glassmacs-sessions nil
  "R session registry and command queue."
  :group 'glassmacs-r)

(defcustom glassmacs-r-output-budget 1000000
  "Maximum characters displayed for one R command before suppression."
  :type 'integer
  :group 'glassmacs-sessions)

(defconst glassmacs-r-output-suppressed-marker
  "\n[Glassmacs: additional R output suppressed; output is not retained]\n"
  "Text shown when an R output budget is exceeded or display is stopped.")

(defcustom glassmacs-r-pause-queue-on-error t
  "Pause queued commands after an R evaluation error until Resume Queue."
  :type 'boolean
  :group 'glassmacs-sessions)

(defconst glassmacs-sessions-poll-interval 0.1
  "Seconds between nonblocking queue polls while work is outstanding.")

;;; Data model

(cl-defstruct (glassmacs-session (:constructor glassmacs-session--make)
                                 (:copier nil))
  id process buffer name directory display-label execution-identity
  ;; A lost remote transport is terminal for this ESS process incarnation.
  ;; This is deliberately not a durable-job or remote-R reattach handle.
  (disconnected nil)
  (disconnect-reason nil)
  (state 'ready)                        ; ready, terminated
  (paused nil)
  ;; Why PAUSED is set, in words shown to the user; never nil while paused.
  (pause-reason nil)
  (entries nil)                         ; all entries, oldest first
  started-at ended-at)

(cl-defstruct (glassmacs-entry (:constructor glassmacs-entry--make)
                               (:copier nil))
  id session-id source origin
  (state 'pending)   ; pending running completed failed uncertain orphaned removed
  ;; Non-nil for a pending entry that was queued behind an interrupted
  ;; command: it may depend on that command, so it waits for Resume while
  ;; commands submitted after the interrupt still run.
  (held nil)
  reason submitted-at started-at finished-at removed-at original-position
  job-directory
  ;; Non-nil when the source was typed into the console, not staged.
  typed)

(defvar glassmacs-sessions--list nil "Registered sessions, oldest first.")
(defvar glassmacs-sessions--counter 0)
(defvar glassmacs-sessions--entry-counter 0)
(defvar glassmacs-sessions--history nil
  "Newest-first list of lifecycle events (plists) for reproducibility.")
(defvar glassmacs-sessions--timer nil)
(defvar-local glassmacs-r-target-session nil
  "Session id explicitly selected for this buffer, or nil.")
(defvar-local glassmacs-r-cross-location-approval nil
  "Explicit approval (session id, source identity, target identity) or nil.")
(defvar-local glassmacs-r--output-count 0)
(defvar-local glassmacs-r--output-suppressed nil)
(defvar-local glassmacs-r--output-marker-pending nil)
(defcustom glassmacs-r-output-buffer-maximum-lines 10000
  "Maximum number of retained lines in an ESS R console.
Older lines are deleted by `comint-truncate-buffer'.  This bounds memory
and redisplay cost for long sessions; `glassmacs-r-output-budget'
separately bounds the output of a single command.  The default keeps
enough scrollback to review earlier results without unbounded growth."
  :type 'integer
  :group 'glassmacs-sessions)

(define-minor-mode glassmacs-r-target-indicator-mode
  "Show this buffer's explicitly selected R execution target."
  :lighter (:eval (glassmacs-r--target-lighter)))

(defun glassmacs-r--target-lighter ()
  "Return the modeline indicator for the current buffer's R target."
  (when glassmacs-r-target-session
    (let ((session (glassmacs-sessions-find glassmacs-r-target-session)))
      (format " R[%s%s%s]" glassmacs-r-target-session
              (if (and session
                       (eq (plist-get (glassmacs-r-session-execution-identity session)
                                      :kind)
                           'remote))
                  (concat "@" (glassmacs-remote-execution-label
                               (glassmacs-r-session-execution-identity session)))
                "")
              (if (and session
                       (eq (glassmacs-session-state session) 'ready)
                       (glassmacs-sessions--process-live-p
                        (glassmacs-session-process session)))
                  ""
                "!")))))

(defvar ess-process-name-list)
(defvar ess-local-process-name)
(defvar inferior-ess-r-program)
(defvar inferior-ess-primary-prompt)
(defvar inferior-ess-secondary-prompt)
(defvar glassmacs-r-executable)

(declare-function glassmacs-present-buffer "glassmacs-frames"
                  (buffer &optional intent placement destination))
(declare-function glassmacs-move-buffer-to "glassmacs-buffer-placement"
                  (placement &optional frame source))

(defcustom glassmacs-sessions-history-limit 10000
  "Maximum number of lifecycle events kept in the R execution history.
Submission and removal events carry the full submitted source, so an
unlimited history grows for as long as Emacs runs.  When the limit is
exceeded the oldest events are discarded.  nil keeps every event."
  :type '(choice (const :tag "Unlimited" nil) natnum)
  :group 'glassmacs-sessions)

(defcustom glassmacs-sessions-finished-entry-limit 1000
  "Maximum number of finished queue records kept per R session.
Finished records are entries in a final state: `completed', `failed',
`uncertain', `orphaned' or `removed'.  When a session has more, the oldest
are discarded.  Pending and running entries are never discarded.
nil keeps every record."
  :type '(choice (const :tag "Unlimited" nil) natnum)
  :group 'glassmacs-sessions)

(defvar glassmacs-queue-changed-functions nil
  "Abnormal hook run with a session id after its queue or state changes.
Every queue transition is recorded through `glassmacs-sessions--record',
so observers such as the queue inspector see exactly what the history
records.  Observers must not change the queue.")

(defun glassmacs-sessions--record (kind &rest plist)
  "Record a history event of KIND with PLIST and a timestamp.
Trim the history to `glassmacs-sessions-history-limit' events."
  (push (append (list :event kind :time (current-time)) plist)
        glassmacs-sessions--history)
  (when (and (natnump glassmacs-sessions-history-limit)
             (nthcdr glassmacs-sessions-history-limit
                     glassmacs-sessions--history))
    ;; The history is newest-first, so dropping the tail drops the oldest.
    (setq glassmacs-sessions--history
          (take glassmacs-sessions-history-limit
                glassmacs-sessions--history)))
  (when-let* ((id (plist-get plist :session)))
    (with-demoted-errors "Glassmacs queue observer: %S"
      (run-hook-with-args 'glassmacs-queue-changed-functions id))))

(defun glassmacs-sessions-history ()
  "Return the execution history, oldest first."
  (reverse glassmacs-sessions--history))

;;; Sessions

(defun glassmacs-sessions--process-live-p (process)
  (and (processp process) (eq (process-status process) 'run)))

(defun glassmacs-sessions--process-busy-p (process)
  "Return non-nil when ESS or a tracked submission is busy."
  (and process
       (or (process-get process 'busy)
           (process-get process 'glassmacs-interrupted-job)
           (when-let* ((session (glassmacs-sessions-find process)))
             (glassmacs-queue-running session)))))

(defun glassmacs-sessions--continuation-p (process)
  "Whether R in PROCESS is waiting for the rest of an incomplete expression.
ESS sets the `sec-prompt' property, but it reads the secondary-prompt
variable in whichever buffer is current when output arrives, so the
flag is missed unless that happens to be an R buffer.  Also accept a
console line that holds only R prompts and ends with the continuation
prompt, such as \"+ \" or \"> + \"."
  (or (process-get process 'sec-prompt)
      (let ((buffer (process-buffer process)))
        (and (buffer-live-p buffer)
             (with-current-buffer buffer
               ;; Like ESS, treat both prompts as regular expressions (ESS
               ;; releases differ, e.g. "+ " or "+ ?").  Grouping each keeps
               ;; a leading "+" literal rather than a repetition operator.
               (let* ((secondary (concat "\\(?:"
                                         (or (bound-and-true-p inferior-ess-secondary-prompt)
                                             "+ ")
                                         "\\)"))
                      (primary (concat "\\(?:"
                                       (or (bound-and-true-p inferior-ess-primary-prompt)
                                           "> ")
                                       "\\)"))
                      (mark (process-mark process)))
                 (and (marker-position mark)
                      (let ((case-fold-search nil))
                        (string-match-p
                         (concat "\\`\\(?:" primary "\\|" secondary "\\)*"
                                 secondary "\\'")
                         ;; `pos-bol' ignores comint's prompt fields.
                         (buffer-substring-no-properties
                          (save-excursion (goto-char mark) (pos-bol))
                          mark))))))))))

(defcustom glassmacs-r-echo-submitted-commands t
  "Whether to show source-submitted R commands in their console transcript."
  :type 'boolean
  :group 'glassmacs-r)

(defun glassmacs-r--echo-submitted-command (process source)
  "Display SOURCE at PROCESS's insertion marker as submitted input.
Use a distinct prefix to distinguish source submission from R output.
Do not change process markers or feed synthetic text through ESS filters."
  (when (and glassmacs-r-echo-submitted-commands
             (buffer-live-p (process-buffer process)))
    (with-current-buffer (process-buffer process)
      (let ((inhibit-read-only t)
            (text (concat
                   (mapconcat (lambda (line) (concat "> " line))
                              (split-string (string-trim-right
                                             (substring source 0 (min 4000 (length source)))) "\n")
                              "\n")
                   (when (> (length source) 4000)
                     "\n[Glassmacs: full submission available in queue history]")
                   "\n")))
        (save-excursion
          (goto-char (process-mark process))
          (insert-before-markers text))))))

(defun glassmacs-sessions--send (process string)
  "Send STRING to PROCESS through ESS."
  (unless (fboundp 'ess-send-string)
    (error "ESS is unavailable"))
  ;; ESS's presend hooks consult buffer-local state of the process buffer.
  (with-current-buffer (process-buffer process)
    (funcall (intern "ess-send-string") process string)))

(defun glassmacs-sessions--cleanup-job (entry)
  "Remove ENTRY's private staging directory after R is done using it."
  (when-let* ((directory (glassmacs-entry-job-directory entry)))
    (condition-case err
        (progn
          (when (file-directory-p directory)
            (delete-directory directory t))
          (setf (glassmacs-entry-job-directory entry) nil))
      (file-error (message "Glassmacs: cannot remove R submission files: %s"
                           (error-message-string err))))))

(defun glassmacs-sessions--job-write (path contents)
  (let ((coding-system-for-write 'utf-8-unix))
    (write-region contents nil path nil 'silent))
  (set-file-modes path #o600))

;; The code R evaluates for one staged submission.  It must behave like code
;; typed at the prompt: errors stay uncaught, so R reports the failing call,
;; `traceback()' works and `options(error=)' is honored.  `on.exit' publishes
;; the outcome however evaluation ends, including after leaving `browser()'.
;; Lines are marked as UTF-8 rather than converted, because R started without
;; a UTF-8 locale cannot represent them.
(defconst glassmacs-sessions--job-template
  "glassmacs_run <- function(source, pending, result, label) {
  status <- \"failed\"
  on.exit({
    writeLines(status, pending)
    if (!file.rename(pending, result)) warning(\"Glassmacs could not record the result\")
  })
  lines <- readLines(source, warn = FALSE, encoding = \"UTF-8\")
  code <- parse(text = lines, keep.source = TRUE, encoding = \"UTF-8\",
                srcfile = srcfilecopy(label, lines))
  value <- NULL
  withCallingHandlers(
    for (i in seq_along(code)) {
      this <- withVisible(eval(code[i], .GlobalEnv))
      value <- this$value
      if (this$visible) if (isS4(value)) methods::show(value) else print(value)
    },
    interrupt = function(e) status <<- \"interrupted\")
  status <- \"completed\"
  invisible(value)
}
glassmacs_run(%s, %s, %s, %s)
"
  "R program that evaluates one submission and publishes its outcome.")

(defun glassmacs-sessions--local-r-p (process)
  "Whether PROCESS is certainly R running on this computer.
Only such a process can read a file staged here.  Remote directories,
SSH or Mosh, and a shell in which the user started R (`ess-remote') all
answer nil, and so does a custom launcher, which may enter a container."
  (let* ((buffer (process-buffer process))
         (directory (and (buffer-live-p buffer)
                         (buffer-local-value 'default-directory buffer)))
         (command (process-command process))
         (case-fold-search nil))
    (and (not (and directory (file-remote-p directory)))
         (not (when-let* ((session (glassmacs-sessions-find process)))
                (glassmacs-r-session-remote-p session)))
         (not (process-get process 'remote))
         (consp command)
         (string-match-p "\\`R\\(?:term\\)?\\(?:[-.0-9]+\\)?\\(?:\\.exe\\)?\\'"
                         (file-name-nondirectory (car command))))))

(defun glassmacs-sessions--dispatch (process entry)
  "Send ENTRY's code to R in PROCESS as one unit when R can read it.
Stage it for R on this computer and send only a short command, so that a
long script neither blocks Emacs nor is cut off by the terminal.  Type it
into the console of any other R."
  (if (glassmacs-sessions--local-r-p process)
      (glassmacs-sessions--dispatch-staged process entry)
    (setf (glassmacs-entry-typed entry) t)
    (glassmacs-sessions--send process (glassmacs-entry-source entry))))

(defun glassmacs-sessions--dispatch-staged (process entry)
  "Write ENTRY's code to a private directory and have R in PROCESS run it."
  (let* ((default-directory temporary-file-directory)
         (job (make-temp-file "glassmacs-r-" t))
         (source (expand-file-name "source.R" job))
         (wrapper (expand-file-name "run.R" job))
         (command (format (concat "base::invisible(base::source(%s,"
                                  "local=base::new.env(parent=base::baseenv()))$value)")
                          (json-encode-string wrapper))))
    (setf (glassmacs-entry-job-directory entry) job)
    (set-file-modes job #o700)
    (unless (< (string-bytes (encode-coding-string command 'utf-8)) 1000)
      (error "R submission staging path is too long for the terminal"))
    (glassmacs-sessions--job-write source (glassmacs-entry-source entry))
    (glassmacs-sessions--job-write
     wrapper
     (format glassmacs-sessions--job-template
             (json-encode-string source)
             (json-encode-string (expand-file-name "result.pending" job))
             (json-encode-string (expand-file-name "result" job))
             (json-encode-string (or (glassmacs-entry-id entry) "submission"))))
    (glassmacs-sessions--send process command)))

(defun glassmacs-sessions--outcome (entry process)
  "Return (STATE . REASON) once ENTRY has ended in idle PROCESS, else nil."
  (if (glassmacs-entry-typed entry)
      ;; Nothing but the prompt tells how typed code ended.
      (if (glassmacs-sessions--continuation-p process)
          '(uncertain . "R is at a continuation prompt (incomplete expression?)")
        '(completed . "R returned to its prompt"))
    (pcase (glassmacs-sessions--submission-result entry)
      ('completed '(completed . "R confirmed successful evaluation"))
      ('failed '(failed . "R reported an evaluation error"))
      ('uncertain '(uncertain . "R evaluation was interrupted")))))

(defun glassmacs-sessions--submission-result (entry)
  "Return ENTRY's published R result, or nil while it is unknown.
A missing or malformed receipt never implies success."
  (when-let* ((job (glassmacs-entry-job-directory entry)))
    (let ((path (expand-file-name "result" job)))
      (when (and (not (file-symlink-p path)) (file-regular-p path))
        (condition-case nil
            (with-temp-buffer
              (insert-file-contents-literally path nil 0 32)
              (pcase (buffer-string)
                ("completed\n" 'completed)
                ("failed\n" 'failed)
                ("interrupted\n" 'uncertain)))
          (file-error nil))))))

(defun glassmacs-sessions--running-result (process)
  "Whether output from PROCESS may end the current submitted command."
  (let* ((session (glassmacs-sessions-find process))
         (entry (or (and session (glassmacs-queue-running session))
                    (process-get process 'glassmacs-interrupted-job))))
    (or (null entry)
        (glassmacs-entry-typed entry)
        (glassmacs-sessions--submission-result entry))))

(defun glassmacs-r--output-prompt-suffix (regexp string)
  "Return a final primary prompt matched by REGEXP in STRING, or nil.
Require the match to start the chunk or follow a newline, so ordinary text
ending in prompt-like characters cannot reset suppression."
  (when (and (stringp regexp) (not (string-empty-p regexp)))
    (let ((case-fold-search nil))
      (when (string-match (concat "\\(" regexp "\\)\\'") string)
        (let ((start (match-beginning 1)))
          (when (or (= start 0)
                    (= (aref string (1- start)) ?\n))
            (substring string start)))))))

(defun glassmacs-r--filter-output (string)
  "Bound displayed R output in STRING without changing ESS process state.
Treat a line-start primary prompt as a boundary only when ESS reports the
process idle. A prompt-like suffix in ordinary output is not enough."
  (let* ((process (get-buffer-process (current-buffer)))
         (primary-ready (and process (not (process-get process 'busy))
                             (glassmacs-sessions--running-result process)))
         (primary-prompt
          (and primary-ready
               (boundp 'inferior-ess-primary-prompt)
               (glassmacs-r--output-prompt-suffix
                inferior-ess-primary-prompt string)))
         (secondary-prompt
          (and process (process-get process 'sec-prompt)
               (boundp 'inferior-ess-secondary-prompt)
               (glassmacs-r--output-prompt-suffix
                inferior-ess-secondary-prompt string)))
         (prompt (or primary-prompt secondary-prompt))
         (prompt-length (length (or prompt "")))
         (output-length (max 0 (- (length string) prompt-length)))
         (output (if prompt (substring string 0 output-length) string))
         (limit (max 1 glassmacs-r-output-budget))
         (remaining (max 0 (- limit glassmacs-r--output-count)))
         (exceeds (and (not glassmacs-r--output-suppressed)
                       (> (+ glassmacs-r--output-count output-length) limit)))
         (result
          (cond
           (glassmacs-r--output-suppressed
            (concat (when glassmacs-r--output-marker-pending
                      glassmacs-r-output-suppressed-marker)
                    prompt))
           (exceeds
            (concat (substring output 0 (min output-length remaining))
                    glassmacs-r-output-suppressed-marker
                    prompt))
           (t string))))
    (cond
     (primary-prompt
      (setq glassmacs-r--output-count 0
            glassmacs-r--output-suppressed nil
            glassmacs-r--output-marker-pending nil))
     (glassmacs-r--output-suppressed
      (setq glassmacs-r--output-marker-pending nil))
     (t
      (setq glassmacs-r--output-count
            (+ glassmacs-r--output-count output-length))
      (when exceeds
        (setq glassmacs-r--output-suppressed t))))
    result))

(defun glassmacs-r--reset-submission-output (process)
  (when (buffer-live-p (process-buffer process))
    (with-current-buffer (process-buffer process)
      (glassmacs-r--reset-output-state))))

(defun glassmacs-r--reset-output-state ()
  "Reset output filtering state in the current process buffer."
  (setq-local glassmacs-r--output-count 0
              glassmacs-r--output-suppressed nil
              glassmacs-r--output-marker-pending nil))

(defun glassmacs-r--configure-output-protection ()
  "Install the bounded-output prefilter in this ESS R process buffer."
  (glassmacs-r--reset-output-state)
  (setq-local comint-buffer-maximum-size
              (max 1 glassmacs-r-output-buffer-maximum-lines))
  (add-hook 'comint-preoutput-filter-functions
            #'glassmacs-r--filter-output nil t)
  (add-hook 'comint-output-filter-functions
            #'comint-truncate-buffer nil t))

(defun glassmacs-r-stop-displaying-output (&optional session)
  "Stop displaying output from SESSION until its next primary R prompt.
R continues running and ESS continues consuming its process output."
  (interactive)
  (let* ((session (glassmacs-sessions-resolve session))
         (process (glassmacs-session-process session))
         (buffer (process-buffer process)))
    (unless (and (glassmacs-sessions--process-live-p process)
                 (glassmacs-sessions--process-busy-p process))
      (user-error "R session %s is not currently running a command"
                  (glassmacs-session-id session)))
    (unless (buffer-live-p buffer)
      (user-error "The console for R session %s no longer exists"
                  (glassmacs-session-id session)))
    (with-current-buffer buffer
      (setq glassmacs-r--output-suppressed t
            glassmacs-r--output-marker-pending t))
    (message "Stopped displaying output from %s; R continues running"
             (glassmacs-session-id session))))

(defun glassmacs-r-interrupt (&optional session)
  "Interrupt the current computation in SESSION without terminating R."
  (interactive)
  (let* ((session (glassmacs-sessions-resolve session))
         (process (glassmacs-session-process session)))
    (unless (glassmacs-sessions--process-live-p process)
      (user-error "R session %s is not live" (glassmacs-session-id session)))
    (if (glassmacs-queue-running session)
        (glassmacs-queue-interrupt session)
      (unless (process-get process 'busy)
        (user-error "R session %s is not running a command"
                    (glassmacs-session-id session)))
      (unless (or noninteractive
                  (y-or-n-p (format "Interrupt R in %s? Queued commands will be held until you resume. "
                                    (glassmacs-session-id session))))
        (user-error "Interrupt cancelled"))
      (glassmacs-queue--hold-pending session)
      (interrupt-process process))))

(defun glassmacs-r--session-at-risk-p (session)
  "Whether terminating SESSION would cut off running or queued work."
  (or (glassmacs-queue-running session)
      (glassmacs-queue-pending session)
      (glassmacs-sessions--process-busy-p (glassmacs-session-process session))))

(defun glassmacs-r-confirm-terminate (session)
  "Ask, natively where possible, whether to terminate SESSION.
Return non-nil only on an explicit Terminate.  Batch sessions cannot
confirm, so they signal a `user-error' rather than terminating R."
  (when noninteractive
    (user-error "Terminating an R session requires interactive confirmation"))
  (eq (glassmacs-dialog-choose
       (format "Terminate R session %s?" (glassmacs-sessions--label session))
       '((terminate "Terminate R" :key ?t :destructive t
                    :description "End the R process now")
         (cancel "Cancel" :key ?c :cancel t :default t
                 :description "Keep R running"))
       (concat (glassmacs-sessions-status-text session) "\n\n"
               "R objects that are not saved are lost.  A running command is "
               "recorded as uncertain and queued commands are kept as orphaned "
               "records; nothing is replayed."))
      'terminate))

(defun glassmacs-sessions-kill (session)
  "Terminate SESSION's R process without asking; callers must confirm.
Queue records are preserved: see `glassmacs-sessions--terminate'."
  (let ((process (glassmacs-session-process session)))
    (setf (glassmacs-session-paused session) t
          (glassmacs-session-pause-reason session) "the R session was terminated")
    (when (process-live-p process)
      (delete-process process))
    (glassmacs-sessions--terminate session)
    (message "Terminated R session %s" (glassmacs-session-id session))))

(defun glassmacs-r-terminate-session (&optional session)
  "Terminate SESSION after explicit confirmation, preserving queue records."
  (interactive)
  (let* ((session (glassmacs-sessions-resolve session))
         (process (glassmacs-session-process session)))
    (unless (glassmacs-sessions--process-live-p process)
      (user-error "R session %s is not live" (glassmacs-session-id session)))
    (when (glassmacs-r-confirm-terminate session)
      (glassmacs-sessions-kill session))))

(defun glassmacs-sessions-find (id-or-process)
  "Return the session for ID-OR-PROCESS, or nil."
  (cl-find-if (lambda (s)
                (or (equal (glassmacs-session-id s) id-or-process)
                    (eq (glassmacs-session-process s) id-or-process)))
              glassmacs-sessions--list))

(defun glassmacs-sessions--watch (session)
  "Observe termination of SESSION without replacing ESS's sentinel."
  (let ((process (glassmacs-session-process session)))
    (when (processp process)
      (add-function :after (process-sentinel process)
                    (lambda (proc _event)
                      (let ((s (glassmacs-sessions-find proc)))
                        (when (and s (not (glassmacs-sessions--process-live-p proc)))
                          (glassmacs-sessions--terminate s))))))))

(defun glassmacs-sessions-register (process)
  "Register PROCESS as an R session (idempotent) and return the session."
  (or (glassmacs-sessions-find process)
      (let* ((buffer (process-buffer process))
             (session (glassmacs-session--make
                       :id (format "R-%d" (cl-incf glassmacs-sessions--counter))
                       :process process :buffer buffer
                       :name (process-name process)
                       :directory (and (buffer-live-p buffer)
                                       (buffer-local-value 'default-directory buffer))
                       :execution-identity
                       (glassmacs-remote-execution-identity
                        (and (buffer-live-p buffer)
                             (buffer-local-value 'default-directory buffer)))
                       :started-at (current-time))))
        (setq glassmacs-sessions--list
              (append glassmacs-sessions--list (list session)))
        (when (buffer-live-p buffer)
          (with-current-buffer buffer
            (glassmacs-r--configure-output-protection)))
        (glassmacs-sessions--watch session)
        (glassmacs-sessions--record :session-started
                                    :session (glassmacs-session-id session))
        session)))

(defun glassmacs-sessions-refresh ()
  "Discover live ESS R processes and detect terminated ones.
Return the list of live sessions."
  (when (boundp 'ess-process-name-list)
    (dolist (entry ess-process-name-list)
      (let* ((name (if (consp entry) (car entry) entry))
             (process (and (stringp name) (get-process name))))
        (when (and (glassmacs-sessions--process-live-p process)
                   (glassmacs-sessions--r-process-p process))
          (glassmacs-sessions-register process)))))
  (dolist (s glassmacs-sessions--list)
    (when (and (eq (glassmacs-session-state s) 'ready)
               (not (glassmacs-sessions--process-live-p
                     (glassmacs-session-process s))))
      (glassmacs-sessions--terminate s)))
  (glassmacs-sessions-live))

(defun glassmacs-sessions--r-process-p (process)
  (let ((buffer (process-buffer process)))
    (or (not (buffer-live-p buffer))
        (not (boundp 'ess-dialect))
        (member (buffer-local-value 'ess-dialect buffer) '("R" nil)))))

(defun glassmacs-sessions-live ()
  "Return live registered sessions."
  (cl-remove-if-not
   (lambda (s) (and (eq (glassmacs-session-state s) 'ready)
                    (glassmacs-sessions--process-live-p
                     (glassmacs-session-process s))))
   glassmacs-sessions--list))

(defun glassmacs-sessions-ready-p (session)
  "Return non-nil when SESSION is live and at an idle prompt."
  (and (glassmacs-session-p session)
       (eq (glassmacs-session-state session) 'ready)
       (glassmacs-sessions--process-live-p (glassmacs-session-process session))
       (not (glassmacs-sessions--process-busy-p (glassmacs-session-process session)))))

(defun glassmacs-r-session-remote-p (session)
  "Whether SESSION is associated with a remote execution identity."
  (eq (plist-get (glassmacs-r-session-execution-identity session) :kind)
      'remote))

(defun glassmacs-r-session-connection-state (session)
  "Return SESSION's nonconnecting transport state.
For a remote ESS session, a lost transport is classified 'disconnected',
not 'reconnectable'.  Reconnection requires a new session incarnation."
  (cond
   ((glassmacs-session-disconnected session) 'disconnected)
   ((not (glassmacs-sessions--process-live-p
          (glassmacs-session-process session)))
    (if (glassmacs-r-session-remote-p session) 'disconnected 'terminated))
   ((glassmacs-r-session-remote-p session) 'remote-live)
   (t 'local-live)))

(defun glassmacs-r-list-disconnected-sessions ()
  "Show remote ESS sessions with a lost transport and their queue status."
  (interactive)
  (glassmacs-sessions-refresh)
  (let ((sessions (cl-remove-if-not
                   (lambda (session)
                     (glassmacs-session-disconnected session))
                   glassmacs-sessions--list)))
    (if (null sessions)
        (message "No disconnected remote R sessions recorded")
      (with-current-buffer (get-buffer-create "*Glassmacs Disconnected R*")
        (let ((inhibit-read-only t))
          (erase-buffer)
          (insert "Disconnected ESS sessions cannot be reattached automatically.\n"
                  "Uncertain and orphaned commands are never replayed.\n"
                  "Start a new remote R session explicitly when ready.\n\n")
          (dolist (session sessions)
            (insert (format "%s @ %s: %s\n"
                            (glassmacs-session-id session)
                            (glassmacs-remote-execution-label
                             (glassmacs-r-session-execution-identity session))
                            (glassmacs-sessions-status-text session))))
          (special-mode))
        (display-buffer (current-buffer))))))

(defun glassmacs-sessions--terminate (session)
  "Mark SESSION terminated, preserving its queue as unsafe-to-run records.
Running work becomes `uncertain'; pending work becomes `orphaned'.  Nothing is
deleted or replayed."
  (unless (eq (glassmacs-session-state session) 'terminated)
    (let ((buffer (glassmacs-session-buffer session)))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (glassmacs-r--reset-output-state))))
    (when-let* ((process (glassmacs-session-process session)))
      (process-put process 'glassmacs-interrupted-job nil))
    ;; Freeze the registration-time location before the console is lost.
    ;; Legacy sessions may not yet have a snapshot in the struct.
    (unless (glassmacs-session-execution-identity session)
      (setf (glassmacs-session-execution-identity session)
            (glassmacs-remote-execution-identity
             (glassmacs-session-directory session))))
    (let ((remote (glassmacs-r-session-remote-p session)))
      (setf (glassmacs-session-state session) 'terminated
            (glassmacs-session-ended-at session) (current-time)
            (glassmacs-session-paused session) t
            (glassmacs-session-disconnected session) remote
            (glassmacs-session-disconnect-reason session)
            (when remote "remote ESS process/transport is no longer live")
            (glassmacs-session-pause-reason session)
            (if remote "remote R transport disconnected; no commands replayed"
              "R session terminated")))
    (dolist (e (glassmacs-session-entries session))
      (glassmacs-sessions--cleanup-job e)
      (pcase (glassmacs-entry-state e)
        ('running
         (setf (glassmacs-entry-state e) 'uncertain
               (glassmacs-entry-reason e)
               (if (glassmacs-session-disconnected session)
                   "Remote ESS transport ended; execution outcome unknown"
                 "R terminated while running")
               (glassmacs-entry-finished-at e) (current-time))
         (glassmacs-sessions--record :uncertain :entry (glassmacs-entry-id e)
                                     :session (glassmacs-session-id session)))
        ('pending
         (setf (glassmacs-entry-state e) 'orphaned
               (glassmacs-entry-reason e)
               (if (glassmacs-session-disconnected session)
                   "Remote ESS transport ended before dispatch; not replayed"
                 "R terminated before dispatch"))
         (glassmacs-sessions--record :orphaned :entry (glassmacs-entry-id e)
                                     :session (glassmacs-session-id session)))))
    (glassmacs-sessions--record
     (if (glassmacs-session-disconnected session)
         :session-disconnected :session-terminated)
     :session (glassmacs-session-id session))))

(defun glassmacs-sessions--console-directory (session)
  "Return SESSION's current Emacs console directory, without querying R.
Unlike the registration snapshot, this reflects changes to the live
console buffer's `default-directory'.  It is not a claim about R's getwd()."
  (let ((buffer (glassmacs-session-buffer session)))
    (or (and (buffer-live-p buffer)
             (buffer-local-value 'default-directory buffer))
        (glassmacs-session-directory session))))

(defun glassmacs-r-session-execution-identity (session)
  "Return SESSION's registration-time identity, with a legacy fallback.
No network access is performed.  The identity describes the console's
directory at registration, not an independently verified remote process."
  (or (glassmacs-session-execution-identity session)
      (glassmacs-remote-execution-identity
       (glassmacs-session-directory session))))

(defun glassmacs-r-source-execution-identity ()
  "Return the current document's location identity without connecting."
  (let ((base (or (buffer-base-buffer) (current-buffer))))
    (with-current-buffer base
      (glassmacs-remote-execution-identity
       (or buffer-file-name default-directory)))))

(defun glassmacs-r--route-approval (session)
  "Return the identity-specific approval token for SESSION."
  (list (glassmacs-session-id session)
        (glassmacs-r-source-execution-identity)
        (glassmacs-r-session-execution-identity session)))

(defun glassmacs-r--approval-for-document ()
  "Return the current document's cross-location approval token."
  (with-current-buffer (or (buffer-base-buffer) (current-buffer))
    glassmacs-r-cross-location-approval))

(defun glassmacs-r--check-cross-location (session)
  "Refuse remote-source routing to a different execution context by default.
The approval is tied to a source location, process session ID, and
registration-time target location; stale approvals never silently apply."
  (let ((source (glassmacs-r-source-execution-identity))
        (target (glassmacs-r-session-execution-identity session)))
    (when (and (glassmacs-remote-cross-location-p source target)
               (not (equal (glassmacs-r--approval-for-document)
                           (glassmacs-r--route-approval session))))
      (user-error
       "Remote source at %s targets R at %s; use M-x glassmacs-r-approve-cross-location-target to authorize this document"
       (glassmacs-remote-execution-label source)
       (glassmacs-remote-execution-label target))))
  session)

(defun glassmacs-r-approve-cross-location-target ()
  "Explicitly authorize the current remote document's selected R target.
Permission is scoped to this document, session ID and both locations.
It does not change TRAMP connections, launch R, or transmit code."
  (interactive)
  (let* ((base (or (buffer-base-buffer) (current-buffer)))
         (id (with-current-buffer base glassmacs-r-target-session))
         (session (and id (glassmacs-sessions-find id))))
    (unless (and session (memq session (glassmacs-sessions-live)))
      (user-error "Select a live R target for this document first"))
    (let* ((source (glassmacs-r-source-execution-identity))
           (target (glassmacs-r-session-execution-identity session)))
      (unless (glassmacs-remote-cross-location-p source target)
        (user-error "This source and R target do not require cross-location approval"))
      (unless (yes-or-no-p
               (format "Allow this document at %s to send code to R at %s? "
                       (glassmacs-remote-execution-label source)
                       (glassmacs-remote-execution-label target)))
        (user-error "Cross-location R routing was not approved"))
      (let ((approval (glassmacs-r--route-approval session)))
        (dolist (buffer (glassmacs-r--document-buffers))
          (with-current-buffer buffer
            (setq glassmacs-r-cross-location-approval approval))))
      (message "Approved cross-location routing to %s for this document"
               (glassmacs-session-id session)))))

(defun glassmacs-sessions--describe (session)
  "Describe SESSION by identity and console directory, not just its number."
  (format "%s [%s] — Console: %s%s"
          (or (glassmacs-session-display-label session)
              (glassmacs-session-id session))
          (glassmacs-session-name session)
          (if-let* ((dir (glassmacs-sessions--console-directory session)))
              (abbreviate-file-name dir)
            "(unknown)")
          (if (glassmacs-session-paused session) " (paused)" "")))

(defun glassmacs-r-rename-console (session label)
  "Set SESSION's descriptive display LABEL without renaming its ESS process.
An empty LABEL clears the custom name."
  (interactive
   (let* ((live (glassmacs-sessions-live))
          (session (glassmacs-sessions--prompt
                    (or live (user-error "No live R console"))))
          (current (or (glassmacs-session-display-label session) "")))
     (list session (read-string "R console label (empty clears): " current))))
  (unless (and (glassmacs-session-p session)
               (memq session (glassmacs-sessions-live)))
    (user-error "R console is no longer live"))
  (setf (glassmacs-session-display-label session)
        (unless (string-empty-p (string-trim label))
          (string-trim label)))
  (message "R console: %s" (glassmacs-sessions--describe session))
  session)

(defun glassmacs-sessions-resolve (&optional session)
  "Return the session commands should go to, never guessing among several.
SESSION may be a session object or id.  Otherwise use the buffer's selected
session, the only live session, or the session matching ESS's
`ess-local-process-name'; with several candidates prompt interactively."
  (glassmacs-sessions-refresh)
  (let ((live (glassmacs-sessions-live)))
    (cond
     (session (or (glassmacs-sessions-find
                   (if (glassmacs-session-p session)
                       (glassmacs-session-id session) session))
                  (user-error "Unknown R session: %s" session)))
     (glassmacs-r-target-session
      (let ((target (glassmacs-sessions-find glassmacs-r-target-session)))
        (if (and target (memq target live))
            target
          (user-error "Selected R session %s is no longer live; clear or select its target explicitly"
                     glassmacs-r-target-session))))
     ((null live) (user-error "No live R session; start one with M-x glassmacs-r-start"))
     ((null (cdr live)) (car live))
     ((and (boundp 'ess-local-process-name) ess-local-process-name
           (cl-find-if (lambda (s) (equal (glassmacs-session-name s)
                                          ess-local-process-name))
                       live)))
     (t (glassmacs-sessions--prompt live)))))

(defun glassmacs-r-resolve-source-target ()
  "Resolve a source document's explicitly linked live R session.
If the document has no link, ask for a live console even if only one
exists, then persist the selection across the base and indirect buffers.
Never start R, guess from ESS process-local state, or fall back from a
stale explicit link.  Cancellation does not modify the document target."
  (glassmacs-sessions-refresh)
  (let* ((base (or (buffer-base-buffer) (current-buffer)))
         (id (with-current-buffer base glassmacs-r-target-session))
         (live (glassmacs-sessions-live)))
    (cond
     (id
      (let ((session (glassmacs-sessions-find id)))
        (unless (and session (memq session live))
          (user-error "Linked R session %s is no longer live; link another console explicitly" id))
        (glassmacs-r--check-cross-location session)))
     ((null live)
      (user-error "No live R console; create one with New R Console first"))
     (t
      (let ((session (glassmacs-sessions--prompt live)))
        ;; Keep the target unchanged when cross-location validation fails.
        (glassmacs-r--check-cross-location session)
        (glassmacs-r--set-document-target (glassmacs-session-id session))
        session)))))

(defun glassmacs-sessions--prompt (live)
  (when noninteractive
    (user-error "Several R sessions are live; select one explicitly"))
  (let* ((choices (mapcar (lambda (s) (cons (glassmacs-sessions--describe s) s)) live))
         (choice (completing-read "Send to R session: " choices nil t)))
    (or (cdr (assoc choice choices)) (user-error "No R session selected"))))

;; A document with R chunks (R Markdown, Quarto, Sweave) is edited by
;; polymode as one base buffer plus an indirect buffer per chunk mode, each
;; with its own buffer-local variables.  A target chosen while point is in a
;; chunk must apply to the whole document, so it is written to the base
;; buffer and all of its indirect buffers.  polymode also copies the base
;; buffer's value into chunk buffers it creates or switches to later.

(defun glassmacs-r--document-buffers ()
  "Return the current buffer's base buffer and all buffers sharing it."
  (let ((base (or (buffer-base-buffer) (current-buffer))))
    (cons base
          (cl-remove-if-not (lambda (buffer) (eq (buffer-base-buffer buffer) base))
                            (buffer-list)))))

(defun glassmacs-r--set-document-target (id)
  "Make ID the R target of the current document, in all of its buffers.
ID nil clears the target."
  (dolist (buffer (glassmacs-r--document-buffers))
    (with-current-buffer buffer
      (when (fboundp 'glassmacs-r-semantic-clear)
        (glassmacs-r-semantic-clear))
      (setq glassmacs-r-target-session id)
      (setq glassmacs-r-cross-location-approval nil)
      (glassmacs-r-target-indicator-mode (if id 1 -1)))))

(defvar polymode-move-these-vars-from-base-buffer)

(defun glassmacs-r--register-polymode-variables ()
  "Have polymode copy the R target into chunk buffers it creates."
  (add-to-list 'polymode-move-these-vars-from-base-buffer
               'glassmacs-r-target-session)
  (add-to-list 'polymode-move-these-vars-from-base-buffer
               'glassmacs-r-cross-location-approval))

(with-eval-after-load 'polymode-core
  (glassmacs-r--register-polymode-variables))

(defun glassmacs-r-select-session (id)
  "Select R session ID as the target for the current buffer.
In a document with R chunks, the target applies to the whole document."
  (interactive
   (list (let ((live (glassmacs-sessions-refresh)))
           (unless live (user-error "No live R session"))
           (glassmacs-session-id (glassmacs-sessions--prompt live)))))
  (let ((session (glassmacs-sessions-find id)))
    (unless (and session (eq (glassmacs-session-state session) 'ready)
                 (glassmacs-sessions--process-live-p
                  (glassmacs-session-process session)))
      (user-error "R session %s is not live" id)))
  (glassmacs-r--set-document-target id)
  (message "Buffer targets R session %s" id))

(defun glassmacs-r-clear-session-target ()
  "Clear the current buffer's explicit R target.
In a document with R chunks, the target is cleared for the whole document."
  (interactive)
  (glassmacs-r--set-document-target nil)
  (message "Cleared this buffer's R session target"))

(defcustom glassmacs-r-help-placement 'separate-window
  "Placement of ESS R Help buffers.
The graphical macOS default is a separate native frame; explicit side
placements remain available for users who prefer Emacs pane layouts."
  :type '(choice (const :tag "Separate native window" separate-window)
                 (const :tag "Right side pane" side-right)
                 (const :tag "Bottom side pane" side-bottom))
  :group 'glassmacs-r)

(defun glassmacs-r--help-buffer-p (buffer _action)
  "Recognize ESS R Help BUFFER, including before ESS sets its major mode."
  (let ((buffer (if (bufferp buffer) buffer (get-buffer buffer))))
    (and (buffer-live-p buffer)
         (or (with-current-buffer buffer
               (derived-mode-p 'ess-help-mode))
             (string-prefix-p "*help[R]" (buffer-name buffer))
             (string-prefix-p "*R Help" (buffer-name buffer))))))

(defun glassmacs-r--help-placement-side ()
  "Return the explicit Help side placement, or nil for native windows."
  (pcase glassmacs-r-help-placement
    ('side-right 'right)
    ('side-bottom 'bottom)
    (_ nil)))

(defun glassmacs-r--help-existing-side-view (buffer side)
  "Find an existing current-tab side window showing BUFFER on SIDE.
Other topics may occupy other Help windows; do not silently replace them."
  (cl-loop for frame in (cons (selected-frame)
                              (delq (selected-frame) (frame-list)))
           thereis (cl-find-if
                    (lambda (window)
                      (and (eq (window-parameter window 'window-side) side)
                           (glassmacs-presentation-view-suitable-p
                            window buffer 'open 'reuse-current)))
                    (window-list frame 'never))))

(defun glassmacs-r--display-help (buffer _alist)
  "Present exact ESS R Help BUFFER without replacing unrelated documents.
Repeated requests for the same topic focus its existing visible view.
Distinct topics receive distinct native windows by default on graphical
macOS; explicit side-window preferences retain upstream side placement."
  (let* ((side (glassmacs-r--help-placement-side))
         (native (and (display-graphic-p)
                      (null side)))
         (existing (if side
                       (glassmacs-r--help-existing-side-view buffer side)
                     (glassmacs-presentation-find-suitable-view
                      buffer 'open (if native 'new-frame 'reuse-current)))))
    (cond
     (existing
      (when native
        (select-frame-set-input-focus (window-frame existing))
        (select-window existing))
      existing)
     (native
      (display-buffer-pop-up-frame
       buffer '((inhibit-same-window . t) (reusable-frames . nil))))
     (side
      (display-buffer-in-side-window
       buffer (list (cons 'side side) (cons 'slot 0))))
     (t
      (display-buffer buffer)))))


(defun glassmacs-r-install-help-display ()
  "Install one authoritative ESS Help rule, ahead of generic display rules."
  (setq display-buffer-alist
        (cl-remove-if
         (lambda (entry)
           (or (eq (car-safe entry) 'glassmacs-r--help-buffer-p)
               (eq (car-safe entry) 'glassmacs-r-ui--ess-help-buffer-p)))
         display-buffer-alist))
  (push '(glassmacs-r--help-buffer-p glassmacs-r--display-help)
        display-buffer-alist))

(glassmacs-r-install-help-display)

(defcustom glassmacs-r-console-placement
  (if (eq system-type 'darwin) 'separate-window 'split-below)
  "How Glassmacs displays ESS R consoles."
  :type '(choice (const :tag "Separate macOS window" separate-window)
                 (const :tag "New tab" new-tab)
                 (const :tag "Split below" split-below)
                 (const :tag "Split right" split-right)
                 (const :tag "Current window" current-window))
  :group 'glassmacs-r)

(defun glassmacs-r--present-started-console (buffer origin-window origin-buffer)
  "Apply the configured presentation policy to a newly started R BUFFER.
ESS has already initialized and displayed BUFFER by the time `R' returns.
Restore the source if ESS replaced it, then move ESS's temporary view when
the configured policy calls for a dedicated frame or tab."
  (when (and (window-live-p origin-window)
             (buffer-live-p origin-buffer)
             (eq (window-buffer origin-window) buffer))
    (set-window-buffer origin-window origin-buffer))
  (pcase glassmacs-r-console-placement
    ((or 'separate-window 'new-tab)
     (let* ((placement (if (eq glassmacs-r-console-placement 'new-tab)
                           'new-tab 'new-frame))
            (source (get-buffer-window buffer t))
            (destination (and (eq placement 'new-tab)
                              (and (window-live-p origin-window)
                                   (window-frame origin-window)))))
       (if source
           (glassmacs-move-buffer-to placement destination source)
         (glassmacs-present-buffer buffer 'move placement destination))))
    (_ (glassmacs-r-display-console buffer))))

(defun glassmacs-r-display-console (buffer)
  "Show ESS console BUFFER according to the R window placement preference."
  (unless (buffer-live-p buffer)
    (user-error "The R console buffer no longer exists"))
  (let* ((placement (pcase glassmacs-r-console-placement
                      ('separate-window 'new-frame)
                      ('new-tab 'new-tab)
                      (_ 'reuse-current)))
         (existing (glassmacs-presentation-find-suitable-view
                    buffer 'focus placement)))
    (cond
     (existing
      (select-frame-set-input-focus (window-frame existing))
      (select-window existing))
     ((and (display-graphic-p)
           (eq glassmacs-r-console-placement 'separate-window))
      (glassmacs-present-buffer buffer 'open 'new-frame))
     ((eq glassmacs-r-console-placement 'new-tab)
      (glassmacs-present-buffer buffer 'open 'new-tab))
     ((eq glassmacs-r-console-placement 'split-right)
      (let ((window (split-window-right)))
        (set-window-buffer window buffer)
        (select-window window)))
     ((eq glassmacs-r-console-placement 'split-below)
      (let ((window (split-window-below)))
        (set-window-buffer window buffer)
        (select-window window)))
     (t (switch-to-buffer buffer)))))

(defun glassmacs-r-hide-console (&optional session)
  "Close SESSION's console view without terminating its R process.
Only the selected console window is affected.  A dedicated console frame
may be deleted when another live frame exists; otherwise the window
returns to its previous buffer.  Other views of the console are retained."
  (interactive)
  (let* ((session (glassmacs-sessions-resolve session))
         (buffer (glassmacs-session-buffer session))
         (window (and (buffer-live-p buffer) (get-buffer-window buffer t))))
    (unless (window-live-p window)
      (user-error "R console has no visible window"))
    (let* ((frame (window-frame window))
           (dedicated-frame (and (eq window (frame-root-window frame))
                                 (display-graphic-p frame)
                                 (cl-some (lambda (other)
                                            (and (not (eq other frame))
                                                 (frame-live-p other)
                                                 (frame-visible-p other)))
                                          (frame-list)))))
      (if dedicated-frame
          (delete-frame frame)
        (with-selected-window window
          (switch-to-prev-buffer window))
        (when (eq (window-buffer window) buffer)
          (set-window-buffer window (get-buffer-create "*scratch*")))))
    (message "Closed R console view; session %s remains running"
             (glassmacs-session-id session))
    session))

(defun glassmacs-r-move-console-to-new-frame ()
  "Move the current live R console to a separate graphical frame.
The process and buffer are retained; only the display window changes."
  (interactive)
  (unless (and (display-graphic-p)
               (derived-mode-p 'inferior-ess-r-mode))
    (user-error "Select an R console in the graphical app first"))
  (let* ((buffer (current-buffer))
         (old-window (selected-window))
         (frame (make-frame)))
    (with-selected-frame frame
      (switch-to-buffer buffer))
    (when (window-live-p old-window)
      (with-selected-window old-window
        (switch-to-prev-buffer old-window)))
    (select-frame-set-input-focus frame)))

(defun glassmacs-r-start-or-switch-console ()
  "Show a current R console, or start and target one if none exists."
  (interactive)
  (let ((session (condition-case nil
                     (glassmacs-sessions-resolve)
                   (user-error nil))))
    (if session
        (glassmacs-r-display-console (glassmacs-session-buffer session))
      (glassmacs-r-start-and-target-session)
      (glassmacs-r-inspect-session))))

(defun glassmacs-r-inspect-session ()
  "Display the selected or unambiguously resolved R session terminal."
  (interactive)
  (let ((session (glassmacs-sessions-resolve)))
   (unless (buffer-live-p (glassmacs-session-buffer session))
     (user-error "The terminal for R session %s no longer exists"
                 (glassmacs-session-id session)))
   (glassmacs-r-display-console (glassmacs-session-buffer session))))

(defun glassmacs-r--host-description (directory)
  "Describe the host represented by DIRECTORY without contacting it."
  (cond
   ((null directory) "(unknown)")
   ((file-remote-p directory))
   (t "local Emacs host")))

(defun glassmacs-r-inspect-directories ()
  "Display source, buffer, project, and selected R session directories.
This command does not query R or contact a remote host."
  (interactive)
  (let* ((source (and buffer-file-name (file-name-directory buffer-file-name)))
        (buffer-dir default-directory)
        (project-dir
         (and (not (file-remote-p default-directory))
              (fboundp 'project-current)
              (let ((project (project-current nil)))
                (and project (project-root project)))))
        (session (condition-case nil
                    (glassmacs-sessions-resolve)
                  (user-error nil)))
        (session-dir (and session (glassmacs-sessions--console-directory session)))
        (buffer (get-buffer-create "*Glassmacs R Directories*")))
   (with-current-buffer buffer
     (let ((inhibit-read-only t)
           (after-change-major-mode-hook nil))
       (special-mode)
       (erase-buffer)
       (insert (format "Document directory: %s\n"
                       (or source "(untitled)")))
       (insert (format "Document host: %s\n"
                       (glassmacs-r--host-description buffer-dir)))
       (insert (format "Buffer default-directory: %s\n" buffer-dir))
       (insert (format "Project root: %s\n"
                       (or project-dir
                           (if (file-remote-p default-directory)
                               "(remote; not queried)"
                             "(not in a project)"))))
       (insert (format "R session: %s\n"
                       (if session (glassmacs-session-id session) "(not selected)")))
       (insert (format "ESS console host (current): %s\n"
                       (glassmacs-r--host-description session-dir)))
       (insert (format "ESS console default-directory (current): %s\n"
                       (or session-dir "(unknown)")))
       (insert "\nNo live R getwd() query was made. Use "
               "`M-x glassmacs-r-show-r-working-directory' to request it explicitly.\n")))
   (display-buffer buffer)))

(defun glassmacs-r-show-r-working-directory ()
  "Explicitly ask the selected R session to print its current getwd()."
  (interactive)
  (glassmacs-queue-submit
   "cat(\"R getwd(): \", getwd(), \"\\n\", sep = \"\")" nil
   (list :buffer (buffer-name) :operation 'working-directory)))

(defun glassmacs-r-start-session ()
  "Start and register an independent ESS R process.
The originating document window is restored only if ESS replaced its
buffer; existing splits and other windows are never deleted."
  (interactive)
  (unless (locate-library "ess-site")
    (user-error "ESS is unavailable; install the ess package first"))
  (unless (executable-find (or (and (boundp 'glassmacs-r-executable)
                                    glassmacs-r-executable)
                               (and (boundp 'inferior-ess-r-program)
                                    inferior-ess-r-program)
                               "R"))
    (user-error "R executable not found; install R or set glassmacs-r-executable"))
  (let* ((origin-window (selected-window))
         (origin-buffer (window-buffer origin-window))
         (origin-frame (selected-frame)))
    (call-interactively (intern "R"))
    (let* ((console (current-buffer))
           (proc (and (boundp 'ess-local-process-name)
                      ess-local-process-name
                      (get-process ess-local-process-name))))
      (unless (glassmacs-sessions--process-live-p proc)
        (user-error "R started but no live ESS process was found"))
      (let ((id (glassmacs-session-id (glassmacs-sessions-register proc))))
        (when (or (eq glassmacs-r-console-placement 'new-tab)
                  (and (display-graphic-p)
                       (eq glassmacs-r-console-placement 'separate-window)))
          ;; ESS owns startup and may first display the process in a source
          ;; frame or split.  Once R returns, relocate that view through the
          ;; shared buffer-presentation layer.
          (glassmacs-r--present-started-console
           console origin-window origin-buffer)
          ;; If ESS selected another frame, retain the document frame's
          ;; layout and never collapse its splits as a side effect.
          (when (and (frame-live-p origin-frame)
                     (window-live-p origin-window))
            (set-window-prev-buffers
             origin-window (window-prev-buffers origin-window))))
        id))))


(defun glassmacs-r-start-remote-session (host directory)
  "Start an independent ESS R console on SSH HOST in remote DIRECTORY.
Only explicitly requested SSH/TRAMP contexts are eligible.  Register the
result in the existing ESS session registry and preserve source windows.
A failed launch never changes source targets or creates a queue entry."
  (interactive
   (list (glassmacs-remote--read-host)
         (read-string "Remote R working directory (absolute): " "/")))
  (let* ((context (glassmacs-remote-r-launch-context host directory))
         (remote-directory (plist-get context :directory))
         (origin-window (selected-window))
         (origin-buffer (window-buffer origin-window))
         (origin-frame (selected-frame)))
    (glassmacs-remote--require-executable "ssh")
    (let* ((console
            (condition-case error-data
                (glassmacs-remote-r--start-ess remote-directory)
              (file-error
               (user-error "Could not start ESS R on %s: %s"
                           host (error-message-string error-data)))))
           (proc (and (buffer-live-p console)
                      (with-current-buffer console
                        (and (boundp 'ess-local-process-name)
                             ess-local-process-name
                             (get-process ess-local-process-name))))))
      (glassmacs-remote-r--verify-process proc remote-directory)
      (let ((session (glassmacs-sessions-register proc)))
        ;; Refresh the authoritative location from the verified ESS process.
        (setf (glassmacs-session-directory session)
              (buffer-local-value 'default-directory console)
              (glassmacs-session-execution-identity session)
              (plist-get context :identity))
        (when (or (eq glassmacs-r-console-placement 'new-tab)
                  (and (display-graphic-p)
                       (eq glassmacs-r-console-placement 'separate-window)))
          (glassmacs-r--present-started-console
           console origin-window origin-buffer)
          (when (and (frame-live-p origin-frame)
                     (window-live-p origin-window))
            (set-window-prev-buffers
             origin-window (window-prev-buffers origin-window))))
        (message "Started remote R session %s on %s"
                 (glassmacs-session-id session)
                 (glassmacs-remote-execution-label
                  (glassmacs-session-execution-identity session)))
        (glassmacs-session-id session)))))

(defun glassmacs-r-start-remote-and-target (host directory)
  "Start an independent remote R console and link this source document.
Linking a source on another host still requires explicit route approval
before evaluation; the new session itself is never implicitly authorized."
  (interactive
   (list (glassmacs-remote--read-host)
         (read-string "Remote R working directory (absolute): " "/")))
  (let* ((source (current-buffer))
         (id (glassmacs-r-start-remote-session host directory)))
    (when (buffer-live-p source)
      (with-current-buffer source
        (when (derived-mode-p 'ess-r-mode 'R-mode)
          (glassmacs-r-select-session id))))
    id))

(defun glassmacs-r-new-console ()
  "Start a new independent R console, even when one already exists."
  (interactive)
  (glassmacs-r-start-and-target-session))

(defun glassmacs-r--live-console-choices ()
  "Return stable, unambiguous labels for registered live R consoles.
The list is derived from the registry, not from currently displayed
windows, and retains exact session identities even for same-named R
processes.  Calling this helper never changes ESS's selected process."
  (mapcar
   (lambda (session)
     (cons (format "%s — %s"
                   (glassmacs-session-id session)
                   (glassmacs-sessions--describe session))
           session))
   (glassmacs-sessions-live)))

(defun glassmacs-r--read-console-for-navigation ()
  "Choose a registered live console for navigation without retargeting R.
This operation never starts or terminates ESS processes or modifies the
origin document's explicit execution target."
  (glassmacs-sessions-refresh)
  (let ((choices (glassmacs-r--live-console-choices)))
    (unless choices
      (user-error "No live R console"))
    (or (cdr (assoc (completing-read "Show R console: " choices nil t)
                    choices))
        (user-error "No R console selected"))))

(defun glassmacs-r-switch-console ()
  "Focus a chosen live R console without changing source execution routing.
Selection is based on the exact registered session ID, independent of
buffer names or other live consoles.  It never retargets the invoking
source document."
  (interactive)
  (let ((session (glassmacs-r--read-console-for-navigation)))
    (glassmacs-r-display-console (glassmacs-session-buffer session))))

(defun glassmacs-r-show-target-console ()
  "Focus the current source document's explicitly selected R console.
Unlike choosing a console by name, this command refuses a stale target
and does not fall through to a different live R session.  It does not
change any document-to-session association."
  (interactive)
  (let* ((id (or (and (buffer-base-buffer)
                      (buffer-local-value
                       'glassmacs-r-target-session (buffer-base-buffer)))
                 glassmacs-r-target-session)))
    (unless id
      (user-error "This document has no explicitly linked R console"))
    (glassmacs-sessions-refresh)
    (let ((session (glassmacs-sessions-find id)))
      (unless (and session (memq session (glassmacs-sessions-live)))
        (user-error "Linked R console %s is no longer live" id))
      (glassmacs-r-display-console (glassmacs-session-buffer session)))))


(defun glassmacs-r-start-and-target-session ()
  "Start R and target the new session from the current source buffer.
Preserve the originating buffer even when ESS switches to its console.
If startup fails, leave the existing target unchanged."
  (interactive)
  (let ((origin (current-buffer))
        (id (glassmacs-r-start-session)))
    (when (buffer-live-p origin)
      (with-current-buffer origin
        (when (derived-mode-p 'ess-r-mode 'R-mode)
          (glassmacs-r-select-session id))))
    (message "Started R session %s%s" id
             (if (and (buffer-live-p origin)
                      (with-current-buffer origin
                        (equal glassmacs-r-target-session id)))
                 " and targeted it from this source buffer"
               ""))
    id))

(defun glassmacs-r-show-target-session ()
  "Show the R session explicitly targeted by this buffer, if any.
Without a target, describe whether the available sessions are ambiguous."
  (interactive)
  (glassmacs-sessions-refresh)
  (let* ((id glassmacs-r-target-session)
         (session (and id (glassmacs-sessions-find id)))
         (live (glassmacs-sessions-live)))
    (cond
     ((and session (memq session live))
      (message "This buffer targets %s" (glassmacs-sessions--describe session)))
     (id (message "This buffer targets %s, which is no longer live" id))
     ((null live) (message "No live R sessions; start one from the R menu"))
     ((null (cdr live))
      (message "No explicit target; commands use %s"
               (glassmacs-sessions--describe (car live))))
     (t (message "No explicit target; choose one of %d live R sessions"
                 (length live))))))

(defun glassmacs-r-list-sessions ()
  "Display registered R sessions."
  (interactive)
  (glassmacs-sessions-refresh)
  (with-current-buffer (get-buffer-create "*Glassmacs R Sessions*")
    (let ((inhibit-read-only t))
      (erase-buffer)
      (dolist (s glassmacs-sessions--list)
        (insert (format "%-6s %-10s %-10s pending:%d %s\n"
                        (glassmacs-session-id s) (glassmacs-session-state s)
                        (if (glassmacs-sessions-ready-p s) "idle" "-")
                        (length (glassmacs-queue-pending s))
                        (glassmacs-sessions--describe s))))
      (special-mode))
    (display-buffer (current-buffer))))

;;; Queue

(defun glassmacs-queue--entries (session states)
  (cl-remove-if-not (lambda (e) (memq (glassmacs-entry-state e) states))
                    (glassmacs-session-entries session)))

(defun glassmacs-queue-pending (session)
  "Return SESSION's pending entries in FIFO order."
  (glassmacs-queue--entries session '(pending)))

(defun glassmacs-queue-held (session)
  "Return SESSION's pending entries held since an interrupt."
  (cl-remove-if-not #'glassmacs-entry-held (glassmacs-queue-pending session)))

(defun glassmacs-queue--dispatchable (session)
  "Return SESSION's pending entries that may run now, in FIFO order.
Held entries wait for an explicit resume; a paused session runs nothing."
  (unless (glassmacs-session-paused session)
    (cl-remove-if #'glassmacs-entry-held (glassmacs-queue-pending session))))

(defun glassmacs-queue-running (session)
  "Return SESSION's running entry, or nil."
  (car (glassmacs-queue--entries session '(running))))

(defun glassmacs-queue-find (id)
  "Return the entry with identifier ID across all sessions, or nil."
  (cl-loop for s in glassmacs-sessions--list
           for e = (cl-find id (glassmacs-session-entries s)
                            :key #'glassmacs-entry-id :test #'equal)
           when e return e))

(defconst glassmacs-queue--finished-states
  '(completed failed uncertain orphaned removed)
  "Entry states that are final and are never dispatched again.")

(defun glassmacs-queue--prune-finished (session)
  "Drop SESSION's oldest finished entries beyond the configured limit.
See `glassmacs-sessions-finished-entry-limit'."
  (let ((limit glassmacs-sessions-finished-entry-limit))
    (when (natnump limit)
      (let ((excess (- (cl-count-if
                        (lambda (e) (memq (glassmacs-entry-state e)
                                          glassmacs-queue--finished-states))
                        (glassmacs-session-entries session))
                       limit)))
        (when (> excess 0)
          (setf (glassmacs-session-entries session)
                (cl-remove-if
                 (lambda (e)
                   (and (> excess 0)
                        (memq (glassmacs-entry-state e)
                              glassmacs-queue--finished-states)
                        (not (glassmacs-entry-job-directory e))
                        (cl-decf excess)
                        t))
                 (glassmacs-session-entries session))))))))

(defun glassmacs-queue-submit (source &optional session origin)
  "Queue SOURCE (a complete R expression or region text) for SESSION.
Return the new entry.  SOURCE is copied without text properties so later
buffer edits cannot change it.  Signals a `user-error' (queueing nothing)
when no live target exists or SOURCE is blank."
  (unless (and (stringp source) (string-match-p "[^ \t\n\r]" source))
    (user-error "Nothing to send to R"))
  (let ((session (glassmacs-sessions-resolve session)))
    (unless (eq (glassmacs-session-state session) 'ready)
      (user-error "R session %s has terminated; command not queued"
                  (glassmacs-session-id session)))
    ;; Origin metadata is optional for internal queue actions, but any
    ;; editor submission must resolve its source buffer before queue mutation.
    ;; An indirect polymode chunk may name its base document here.
    (when (plist-member origin :buffer)
      (let* ((source-name (plist-get origin :buffer))
             (source-buffer (and (stringp source-name)
                                 (get-buffer source-name))))
        (unless (buffer-live-p source-buffer)
          (user-error "R source buffer is no longer live; command not queued"))
        (with-current-buffer source-buffer
          (glassmacs-r--check-cross-location session))))
    (let ((entry (glassmacs-entry--make
                  :id (format "cmd-%d" (cl-incf glassmacs-sessions--entry-counter))
                  :session-id (glassmacs-session-id session)
                  :source (substring-no-properties source)
                  :origin origin :submitted-at (current-time))))
      (setf (glassmacs-session-entries session)
            (append (glassmacs-session-entries session) (list entry)))
      (glassmacs-queue--prune-finished session)
      (glassmacs-sessions--record :submitted :entry (glassmacs-entry-id entry)
                                  :session (glassmacs-session-id session)
                                  :source (glassmacs-entry-source entry))
      (glassmacs-sessions--pump session)
      (glassmacs-sessions--ensure-timer)
      (glassmacs-queue--report-waiting session entry)
      entry)))

(defconst glassmacs-queue--resume-hint
  "choose R > Resume Queue, or the Queue button"
  "Where to resume a queue; both are present in every Glassmacs frame.")

(defun glassmacs-queue--report-waiting (session entry)
  "Explain why ENTRY is not running, so a held queue is never silent."
  (let ((held (length (glassmacs-queue-held session))))
    (cond
     ((and (glassmacs-session-paused session)
           (eq (glassmacs-entry-state entry) 'pending))
      (message "R session %s is paused (%s); %s is queued.  To run it, %s"
               (glassmacs-session-id session)
               (or (glassmacs-session-pause-reason session) "paused")
               (glassmacs-entry-id entry) glassmacs-queue--resume-hint))
     ((> held 0)
      (message "%d command(s) queued before the interrupt in %s are held.  To run them, %s"
               held (glassmacs-session-id session) glassmacs-queue--resume-hint)))))

(defun glassmacs-sessions--finish (entry state reason)
  (setf (glassmacs-entry-state entry) state
        (glassmacs-entry-reason entry) reason
        (glassmacs-entry-finished-at entry) (current-time))
  (glassmacs-sessions--record state :entry (glassmacs-entry-id entry)
                              :session (glassmacs-entry-session-id entry)
                              :reason reason))

(defun glassmacs-sessions--pump (session)
  "Update SESSION's queue: detect completion, then dispatch at most one entry."
  (let ((process (glassmacs-session-process session))
        (running (glassmacs-queue-running session)))
    ;; A signal can arrive while R is still draining input. Do not dispatch
    ;; merely because ESS saw prompt-shaped output from an interrupted job.
    (when-let* ((interrupted (and process (process-get process 'glassmacs-interrupted-job))))
      (when (and (not (process-get process 'busy))
                 (glassmacs-sessions--submission-result interrupted))
        (glassmacs-sessions--cleanup-job interrupted)
        (process-put process 'glassmacs-interrupted-job nil)))
    (when (and running (glassmacs-sessions--process-live-p process)
               (not (process-get process 'busy)))
      (when-let* ((outcome (glassmacs-sessions--outcome running process)))
        (glassmacs-sessions--cleanup-job running)
        (glassmacs-sessions--finish running (car outcome) (cdr outcome))
        (when (or (eq (car outcome) 'uncertain)
                  (and (eq (car outcome) 'failed) glassmacs-r-pause-queue-on-error))
          (glassmacs-sessions--pause
           session
           (if (glassmacs-sessions--continuation-p process)
               (format "R is waiting for the rest of an incomplete expression after %s"
                       (glassmacs-entry-id running))
             (format "%s: %s" (glassmacs-entry-id running) (cdr outcome)))))
        (setq running nil)))
    (cond
     ((not (glassmacs-sessions--process-live-p process))
      (glassmacs-sessions--terminate session))
     ((and (not (glassmacs-queue-running session))
           (not (glassmacs-session-paused session))
           (not (glassmacs-sessions--process-busy-p process))
           ;; Never send a command into an unfinished expression.
           (not (glassmacs-sessions--continuation-p process)))
      (when-let* ((next (car (glassmacs-queue--dispatchable session))))
        (setf (glassmacs-entry-state next) 'running
              (glassmacs-entry-started-at next) (current-time))
        (condition-case err
            (progn
                   ;; A previously interrupted job can be reclaimed only once
                   ;; R is idle and another submission is safe to dispatch.
                   (dolist (entry (glassmacs-session-entries session))
                     (unless (eq entry next)
                       (glassmacs-sessions--cleanup-job entry)))
                   (glassmacs-r--reset-submission-output process)
                   (glassmacs-r--echo-submitted-command
                    process (glassmacs-entry-source next))
                   (glassmacs-sessions--dispatch process next)
                   (glassmacs-sessions--record
                    :dispatched :entry (glassmacs-entry-id next)
                    :session (glassmacs-session-id session)))
          (error
           ;; A failed send may or may not have reached R: stop the queue and
           ;; keep the snapshot rather than retrying or dropping it.
           (glassmacs-sessions--finish next 'failed (error-message-string err))
           (glassmacs-sessions--pause
            session (format "sending %s failed" (glassmacs-entry-id next)))
           (message "Glassmacs: sending %s to R failed: %s"
                    (glassmacs-entry-id next) (error-message-string err)))))))))

(defun glassmacs-sessions--tick ()
  "Timer function: advance every session's queue; stop timer when idle."
  (dolist (s glassmacs-sessions--list)
    (unless (eq (glassmacs-session-state s) 'terminated)
      (glassmacs-sessions--pump s)))
  (unless (cl-some (lambda (s)
                     (and (eq (glassmacs-session-state s) 'ready)
                          (or (glassmacs-queue-running s)
                              (glassmacs-queue--dispatchable s))))
                   glassmacs-sessions--list)
    (glassmacs-sessions--cancel-timer)))

(defun glassmacs-sessions--ensure-timer ()
  (unless (timerp glassmacs-sessions--timer)
    (setq glassmacs-sessions--timer
          (run-with-timer glassmacs-sessions-poll-interval
                          glassmacs-sessions-poll-interval
                          #'glassmacs-sessions--tick))))

(defun glassmacs-sessions--cancel-timer ()
  (when (timerp glassmacs-sessions--timer)
    (cancel-timer glassmacs-sessions--timer))
  (setq glassmacs-sessions--timer nil))

(defun glassmacs-sessions--pause (session reason)
  "Pause SESSION for REASON, a phrase shown to the user, and record it."
  (setf (glassmacs-session-paused session) t
        (glassmacs-session-pause-reason session) reason)
  (glassmacs-sessions--record :paused :session (glassmacs-session-id session)
                              :reason reason))

(defun glassmacs-queue--interactive-session ()
  "Return the session a queue command applies to.
Prefer the queue inspector's session, then normal resolution."
  (if-let* ((id (bound-and-true-p glassmacs-queue-inspector--session-id)))
      (or (glassmacs-sessions-find id)
          (user-error "This R session is no longer registered"))
    (glassmacs-sessions-resolve)))

(defun glassmacs-queue-pause (session)
  "Pause SESSION so no further pending commands are dispatched.
A running command continues; Resume Queue continues the rest."
  (interactive (list (glassmacs-queue--interactive-session)))
  (glassmacs-sessions--pause session "paused by you")
  (when (called-interactively-p 'interactive)
    (message "Paused the queue for %s; %d command(s) waiting.  To continue, %s"
             (glassmacs-session-id session)
             (length (glassmacs-queue-pending session))
             glassmacs-queue--resume-hint)))

(defvar glassmacs-queue-resume-continuation-function #'interrupt-process
  "Function that cancels R's incomplete input before a resume.
It receives the R process.  An interrupt at R's continuation prompt
discards only the unfinished expression; R keeps running.")

(defun glassmacs-queue--clear-continuation (session)
  "Offer to discard R's unfinished expression in SESSION.
Return non-nil when R is not at a continuation prompt or the user
chose to cancel that input; nil leaves the queue paused."
  (let ((process (glassmacs-session-process session)))
    (or (not (glassmacs-sessions--continuation-p process))
        (when (eq (glassmacs-dialog-choose
                   (format "R session %s is waiting for the rest of an incomplete expression."
                           (glassmacs-sessions--label session))
                   '((clear "Cancel Incomplete Input & Resume" :key ?r :default t
                            :description "Interrupt only the unfinished input, then resume")
                     (cancel "Keep Paused" :key ?c :cancel t
                             :description "Leave R and the queue as they are"))
                   (concat "Queued commands would otherwise be appended to that "
                           "unfinished expression.  Cancelling it sends R an "
                           "interrupt, which discards only the incomplete input."))
                  'clear)
          (funcall glassmacs-queue-resume-continuation-function process)
          ;; Keep dispatch blocked until ESS reports R's next prompt.
          (process-put process 'sec-prompt t)
          t))))

(defun glassmacs-queue--settle-interrupted (session)
  "Return non-nil once SESSION's interrupted submission no longer blocks it.
R normally confirms the end itself.  If it is idle but never did, only the
user can see whether it is ready, so ask instead of requiring a restart
that would lose every R object."
  (let* ((process (glassmacs-session-process session))
         (interrupted (process-get process 'glassmacs-interrupted-job)))
    (cond
     ((or (null interrupted) (glassmacs-sessions--submission-result interrupted)) t)
     ((process-get process 'busy)
      (user-error "R is still stopping %s; resume the queue when its prompt returns"
                  (glassmacs-entry-id interrupted)))
     ((eq (glassmacs-dialog-choose
           (format "R did not confirm that %s ended." (glassmacs-entry-id interrupted))
           '((resume "R Is Ready, Resume" :key ?r
                     :description "Continue with the queued commands")
             (cancel "Keep Paused" :key ?c :cancel t :default t
                     :description "Leave R and the queue as they are"))
           "Resume only if the console shows R's prompt (>) and nothing is running.")
          'resume)
      (glassmacs-sessions--cleanup-job interrupted)
      (process-put process 'glassmacs-interrupted-job nil)
      t))))

(defun glassmacs-queue-resume (session)
  "Resume dispatching pending commands for a live SESSION.
This also releases commands held since an interrupt.  If R is waiting
for the rest of an incomplete expression, offer to cancel that input
first instead of appending queued commands to it."
  (interactive (list (glassmacs-queue--interactive-session)))
  (unless (eq (glassmacs-session-state session) 'ready)
    (user-error "R session %s has terminated; its commands are not replayed"
                (glassmacs-session-id session)))
  (if (not (and (glassmacs-queue--settle-interrupted session)
                (glassmacs-queue--clear-continuation session)))
      (progn (message "The queue for %s stays paused" (glassmacs-session-id session))
             nil)
    (setf (glassmacs-session-paused session) nil
          (glassmacs-session-pause-reason session) nil)
    (dolist (entry (glassmacs-queue-pending session))
      (setf (glassmacs-entry-held entry) nil))
    (glassmacs-sessions--record :resumed :session (glassmacs-session-id session))
    (glassmacs-sessions--pump session)
    (glassmacs-sessions--ensure-timer)
    (when (called-interactively-p 'interactive)
      (message "Resumed the queue for %s" (glassmacs-session-id session)))
    t))

(defun glassmacs-queue-clear-and-resume (session)
  "Remove all of SESSION's pending commands after confirmation, then resume.
Declining the removal leaves the queue exactly as it was."
  (interactive (list (glassmacs-queue--interactive-session)))
  (let ((pending (glassmacs-queue-pending session)))
    (when (or (null pending)
              (glassmacs-queue--remove-entries pending "Clear queue and resume"))
      (glassmacs-queue-resume session))))

(defun glassmacs-queue-move (entry offset)
  "Move pending ENTRY OFFSET places among its session's pending commands.
Negative OFFSET runs it sooner.  Only pending commands are reordered;
running and finished records keep their place.  Return the new position."
  (unless (and entry (eq (glassmacs-entry-state entry) 'pending))
    (user-error "Only pending commands can be reordered"))
  (let* ((session (glassmacs-sessions-find (glassmacs-entry-session-id entry)))
         (pending (glassmacs-queue-pending session))
         (old (cl-position entry pending))
         (new (max 0 (min (1- (length pending)) (+ old offset)))))
    (unless (= old new)
      (let* ((order (let ((rest (remq entry pending)))
                      (append (take new rest) (list entry) (nthcdr new rest))))
             (cursor order))
        ;; Write the new pending order back into the pending slots only.
        (setf (glassmacs-session-entries session)
              (mapcar (lambda (e)
                        (if (eq (glassmacs-entry-state e) 'pending)
                            (prog1 (car cursor) (setq cursor (cdr cursor)))
                          e))
                      (glassmacs-session-entries session))))
      (glassmacs-sessions--record
       :reordered :entry (glassmacs-entry-id entry)
       :session (glassmacs-session-id session)
       :from (1+ old) :to (1+ new)))
    (1+ new)))

;;; Status (one description shared by menus, the inspector and dialogs)

(defun glassmacs-sessions--label (session)
  "Return SESSION's user-facing name."
  (or (glassmacs-session-display-label session)
      (glassmacs-session-id session)))

(defun glassmacs-sessions-status (session)
  "Return SESSION's state as a plist without changing anything.
:state is one of `terminated', `paused', `running', `busy' (R has not
returned to its prompt, for example after typed input or an interrupt),
`continuation' or `idle'.
Also :running (the running entry), :pending, :held and :reason."
  (let* ((process (glassmacs-session-process session))
         (live (glassmacs-sessions--process-live-p process))
         (running (glassmacs-queue-running session)))
    (list :state (cond
                  ((or (eq (glassmacs-session-state session) 'terminated)
                       (not live))
                   'terminated)
                  ((glassmacs-session-paused session) 'paused)
                  (running 'running)
                  ((glassmacs-sessions--continuation-p process) 'continuation)
                  ((glassmacs-sessions--process-busy-p process) 'busy)
                  (t 'idle))
          :running running
          :pending (length (glassmacs-queue-pending session))
          :held (length (glassmacs-queue-held session))
          :reason (glassmacs-session-pause-reason session))))

(defun glassmacs-sessions-status-text (session)
  "Describe SESSION's process and queue state in one sentence."
  (let* ((status (glassmacs-sessions-status session))
         (pending (plist-get status :pending))
         (held (plist-get status :held))
         (queued (cond ((zerop pending) "nothing is queued")
                       ((zerop held) (format "%d command%s queued" pending
                                             (if (= pending 1) " is" "s are")))
                       (t (format "%d command%s queued (%d held since an interrupt)"
                                  pending (if (= pending 1) " is" "s are") held)))))
    (format "%s %s; %s."
            (glassmacs-sessions--label session)
            (pcase (plist-get status :state)
              ('terminated "has terminated")
              ('paused (format "is paused (%s)" (plist-get status :reason)))
              ('running (format "is running %s"
                                (glassmacs-entry-id (plist-get status :running))))
              ('continuation "is waiting for the rest of an incomplete expression")
              ('busy "is busy and has not yet returned to its prompt")
              (_ "is idle"))
            queued)))

;;; Confirmed removal (the only path that discards pending commands)

(defun glassmacs-queue--preview (source)
  (let ((s (string-trim source)))
    (if (> (length s) 300) (concat (substring s 0 300) "...") s)))

(defun glassmacs-queue--ask (entries action)
  "Ask whether to remove ENTRIES for ACTION.  Return non-nil only on consent.
The default answer is \"Keep command\"; this function is the single
confirmation mechanism and is deliberately not user-configurable."
  (unless (or noninteractive (null entries))
    (with-current-buffer (get-buffer-create "*Glassmacs Queue Removal*")
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "%s\n\nRemoving pending R commands may change the results of\nlater commands: execution order, object dependencies,\nrandom-number state and other side effects.\n\n" action))
        (dolist (e entries)
          (insert (format "Session %s, queue position %d, %s:\n  %s\n\n"
                          (glassmacs-entry-session-id e)
                          (or (glassmacs-entry-original-position e) 0)
                          (glassmacs-entry-id e)
                          (replace-regexp-in-string
                           "\n" "\n  " (glassmacs-queue--preview
                                         (glassmacs-entry-source e))))))
        (special-mode))
      (display-buffer (current-buffer)))
    (let ((answer (completing-read
                   (format "Remove %d pending command(s)? " (length entries))
                   '("Keep command" "Remove command") nil t nil nil
                   "Keep command")))
      (equal answer "Remove command"))))

(defun glassmacs-queue--remove-entries (entries action)
  "Remove pending ENTRIES after explicit confirmation; return removed entries.
Every discarding operation must call this function.  Declined or
non-interactive requests leave the queue untouched.  Confirmed removals are
kept as `removed' records with their original position and source."
  (let ((entries (cl-remove-if-not
                  (lambda (e) (eq (glassmacs-entry-state e) 'pending))
                  entries)))
    (when entries
      (dolist (e entries)
        (setf (glassmacs-entry-original-position e)
              (1+ (cl-position
                   e (glassmacs-queue-pending
                      (glassmacs-sessions-find (glassmacs-entry-session-id e)))))))
      (if (not (glassmacs-queue--ask entries action))
          (progn (message "Glassmacs: kept %d pending command(s)" (length entries))
                 nil)
        (dolist (e entries)
          ;; Re-check: the command may have been dispatched while asking.
          (when (eq (glassmacs-entry-state e) 'pending)
            (setf (glassmacs-entry-state e) 'removed
                  (glassmacs-entry-removed-at e) (current-time)
                  (glassmacs-entry-reason e) action)
            (glassmacs-sessions--record
             :removed :entry (glassmacs-entry-id e)
             :session (glassmacs-entry-session-id e)
             :position (glassmacs-entry-original-position e)
             :source (glassmacs-entry-source e) :action action)))
        (cl-remove-if-not (lambda (e) (eq (glassmacs-entry-state e) 'removed))
                          entries)))))

(defun glassmacs-queue-remove (id)
  "Remove the pending command ID after confirmation (not an interrupt)."
  (interactive
   (list (completing-read
          "Pending command: "
          (cl-loop for s in glassmacs-sessions--list
                   append (mapcar #'glassmacs-entry-id (glassmacs-queue-pending s)))
          nil t)))
  (let ((entry (glassmacs-queue-find id)))
    (unless (and entry (eq (glassmacs-entry-state entry) 'pending))
      (user-error "%s is not a pending command" id))
    (glassmacs-queue--remove-entries (list entry) "Remove pending command")))

(defun glassmacs-queue-remove-entries (ids)
  "Remove the pending commands in IDS after one confirmation."
  (interactive (list (completing-read-multiple
                      "Pending commands: "
                      (cl-loop for s in glassmacs-sessions--list
                               append (mapcar #'glassmacs-entry-id
                                              (glassmacs-queue-pending s)))
                      nil t)))
  (glassmacs-queue--remove-entries
   (delq nil (mapcar #'glassmacs-queue-find ids)) "Remove selected pending commands"))

(defun glassmacs-queue-clear (session)
  "Remove all pending commands of SESSION after confirmation."
  (interactive (list (glassmacs-sessions-resolve)))
  (glassmacs-queue--remove-entries (glassmacs-queue-pending session)
                                   "Clear pending queue"))

;;; Interrupt (distinct from removal)

(defun glassmacs-queue--hold-pending (session)
  "Hold SESSION's pending entries behind an interrupt; return them.
They may depend on the interrupted command, so they never replay on
their own.  Commands submitted afterwards are not held and still run
and echo normally."
  (let ((entries (glassmacs-queue-pending session)))
    (dolist (entry entries)
      (setf (glassmacs-entry-held entry) t))
    (when entries
      (glassmacs-sessions--record
       :held :session (glassmacs-session-id session)
       :entries (mapcar #'glassmacs-entry-id entries)))
    entries))

(defun glassmacs-queue-interrupt (session)
  "Interrupt SESSION's running command, keeping all pending commands.
The interrupted command is recorded as `uncertain'.  Commands queued
behind it are held until you resume the queue; commands you submit after
the interrupt run (and are echoed) as usual."
  (interactive (list (glassmacs-sessions-resolve)))
  (let ((running (glassmacs-queue-running session)))
    (unless running (user-error "No running command in %s" (glassmacs-session-id session)))
    (unless (or noninteractive
                (y-or-n-p (format "Interrupt running command %s? Queued commands will be held until you resume. "
                                  (glassmacs-entry-id running))))
      (user-error "Interrupt cancelled"))
    (glassmacs-queue--hold-pending session)
    (when (glassmacs-entry-job-directory running)
      (process-put (glassmacs-session-process session)
                   'glassmacs-interrupted-job running))
    (glassmacs-sessions--finish running 'uncertain "interrupted by user")
    (if (glassmacs-sessions--process-live-p (glassmacs-session-process session))
        (let ((process (glassmacs-session-process session)))
          ;; A false prompt could already have cleared ESS's flag. Wait for
          ;; the interrupt's actual prompt before dispatching more work.
          (process-put process 'busy t)
          (interrupt-process process))
      (glassmacs-sessions--terminate session))))

(with-eval-after-load 'ess-inf
  (add-hook 'inferior-ess-r-mode-hook
            #'glassmacs-r--configure-output-protection))

;;; Inspection and submission commands

(defun glassmacs-r-submit-region (start end)
  "Queue the explicit region START..END for an R session as one command."
  (interactive "r")
  (glassmacs-queue-submit
   (buffer-substring-no-properties start end) nil
   (list :buffer (buffer-name) :start start :end end)))

(defun glassmacs-r-submit-buffer ()
  "Queue the whole buffer for an R session as one command."
  (interactive)
  (glassmacs-r-submit-region (point-min) (point-max)))

(defun glassmacs-r-submit-region-to-session (start end)
  "Queue region START..END to an explicitly chosen live R session."
  (interactive "r")
  (let* ((live (glassmacs-sessions-refresh))
         (session (or (and live (glassmacs-sessions--prompt live))
                      (user-error "No live R session"))))
    (glassmacs-queue-submit
     (buffer-substring-no-properties start end) session
     (list :buffer (buffer-name) :start start :end end :one-off t))))

(provide 'glassmacs-sessions)
;;; glassmacs-sessions.el ends here
