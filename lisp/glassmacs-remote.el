;;; glassmacs-remote.el --- Remote file and terminal helpers -*- lexical-binding: t; -*-

(defgroup glassmacs-remote nil
  "Remote file and terminal workflows for Glassmacs."
  :group 'glassmacs)

(eval-when-compile
  (require 'term)
  (require 'tramp))

(require 'cl-lib)
(require 'subr-x)
(require 'button)
(require 'wid-edit)
(require 'glassmacs-menu)

(defcustom glassmacs-remote-connections nil
  "Saved remote folders as (NAME SSH-ALIAS ABSOLUTE-FOLDER) entries.
These contain no passwords and do not change SSH configuration."
  :type '(repeat (list (string :tag "Name")
                       (string :tag "SSH host or alias")
                       (string :tag "Absolute remote folder")))
  :group 'glassmacs-remote)

(defcustom glassmacs-remote-r-executable "R"
  "Remote R command or absolute path used for SSH-hosted ESS sessions.
This is independent of `glassmacs-r-executable', which configures local R."
  :type 'string
  :group 'glassmacs-remote)

(defvar inferior-ess-r-program)

(defun glassmacs-remote--validate-connection (entry)
  "Validate saved connection ENTRY and return it."
  (unless (and (proper-list-p entry) (= (length entry) 3)
               (stringp (car entry))
               (not (string-empty-p (string-trim (car entry))))
               (not (string-match-p "[\n\r]" (car entry))))
    (user-error "A connection needs a nonempty single-line name, host and folder"))
  (glassmacs-remote--validate-host (nth 1 entry))
  (glassmacs-remote--validate-path (nth 2 entry))
  (when (or (file-remote-p (nth 2 entry))
            (string-match-p "[\n\r]" (nth 2 entry)))
    (user-error "Use a local-style absolute remote folder, without a TRAMP prefix"))
  entry)

(defun glassmacs-remote--save-connections (entries)
  "Validate and persist ENTRIES without changing them on failure."
  (require 'cus-edit)
  (let (names)
    (dolist (entry entries)
      (glassmacs-remote--validate-connection entry)
      (when (member (car entry) names)
        (user-error "Connection name already exists: %s" (car entry)))
      (push (car entry) names)))
  (let ((previous (default-value 'glassmacs-remote-connections))
        (properties (mapcar (lambda (property)
                              (cons property (copy-tree
                                              (get 'glassmacs-remote-connections property))))
                            '(saved-value theme-value customized-value)))
        (user-init-file (or user-init-file custom-file)))
    (unless (custom-file t)
      (user-error "Cannot save connections without an Emacs customization file"))
    (condition-case error-data
        (customize-save-variable 'glassmacs-remote-connections entries)
      (error
       (set-default 'glassmacs-remote-connections previous)
       (dolist (property properties)
         (put 'glassmacs-remote-connections (car property) (cdr property)))
       (signal (car error-data) (cdr error-data))))))

(defun glassmacs-remote--connection (name)
  "Find and validate saved connection NAME."
  (let ((entry (assoc name glassmacs-remote-connections)))
    (unless entry (user-error "Connection no longer exists: %s" name))
    (glassmacs-remote--validate-connection entry)))

(defvar-local glassmacs-remote--editor-fields nil
  "Widgets for the connection currently being edited.")
(defvar-local glassmacs-remote--editor-original nil
  "Original saved connection, or nil when adding one.")

(defun glassmacs-remote--editor-save ()
  "Validate and save the connection in the current editor."
  (let* ((old glassmacs-remote--editor-original)
         (name (car old))
         (entry (mapcar (lambda (key)
                          (widget-value (alist-get key glassmacs-remote--editor-fields)))
                        '(name host folder))))
    (when (and old (not (equal old (assoc name glassmacs-remote-connections))))
      (user-error "This connection changed elsewhere; reopen the editor"))
    (glassmacs-remote--save-connections
     (append (cl-remove name glassmacs-remote-connections :key #'car :test #'equal)
             (list entry)))
    (quit-window t)
    (glassmacs-remote-connections)))

(defun glassmacs-remote-edit-connection (&optional name)
  "Open an editable form to add or edit saved connection NAME."
  (interactive)
  (let ((existing (get-buffer "*Glassmacs Connection Editor*")))
    (if existing
        (progn
          (glassmacs-menu-display-utility existing)
          (message "Finish or cancel the open connection editor first"))
      (let* ((old (and name (copy-tree (glassmacs-remote--connection name))))
             (buffer (get-buffer-create "*Glassmacs Connection Editor*")))
        (with-current-buffer buffer
          (setq-local default-directory (expand-file-name "~"))
          (let ((inhibit-read-only t))
            (erase-buffer)
            (use-local-map widget-keymap)
            (setq-local glassmacs-remote--editor-original old)
            (insert (if old "Edit SSH connection\n\n" "Add SSH connection\n\n"))
            (insert "Saved locally; this form does not connect or store passwords.\n\n")
            (setq-local glassmacs-remote--editor-fields
                        (cl-loop for (key label value) in
                                 `((name "Name" ,(or (car old) ""))
                                   (host "SSH host or alias" ,(or (nth 1 old) ""))
                                   (folder "Absolute remote folder" ,(or (nth 2 old) "/")))
                                 collect
                                 (progn
                                   (insert (format "%s: " label))
                                   (prog1
                                       (cons key (widget-create 'editable-field
                                                                :size 45 :value value))
                                     (insert "\n")))))
            (insert "\n")
            (widget-create 'push-button :notify
                           (lambda (&rest _) (glassmacs-remote--editor-save)) "Save")
            (insert "  ")
            (widget-create 'push-button :notify (lambda (&rest _) (quit-window t)) "Cancel")
            (insert "\n")
            (widget-setup)
            (goto-char (point-min))))
        (glassmacs-menu-display-utility buffer)))))

(defun glassmacs-remote-remove-connection (name)
  "Remove saved connection NAME after confirmation."
  (glassmacs-remote--connection name)
  (when (yes-or-no-p (format "Remove saved connection %s? " name))
    (glassmacs-remote--save-connections
     (cl-remove name glassmacs-remote-connections :key #'car :test #'equal))
    (glassmacs-remote-connections)))

(defun glassmacs-remote--connection-action (name action)
  "Perform ACTION on saved connection NAME."
  (let ((entry (glassmacs-remote--connection name)))
    (pcase action
      ('open (glassmacs-remote-open (nth 1 entry) (nth 2 entry)))
      ('shell (glassmacs-remote-shell (nth 1 entry) (nth 2 entry)))
      ('edit (glassmacs-remote-edit-connection name))
      ('remove (glassmacs-remote-remove-connection name)))))

(defun glassmacs-remote-connections ()
  "Show saved SSH folders without contacting any host."
  (interactive)
  (let ((buffer (get-buffer-create "*Glassmacs Connections*")))
    (with-current-buffer buffer
      (setq-local default-directory (expand-file-name "~"))
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "Saved SSH connections\n\n")
        (insert-text-button "[Add connection]"
                            'action (lambda (_) (glassmacs-remote-edit-connection)))
        (insert "\n\nOpening a folder or shell connects using your SSH configuration.\n"
                "Passwords are not saved here. Remote R requires a separate experimental action;\n"
                "these connections do not provide remote rendering or Shiny.\n\n")
        (dolist (entry glassmacs-remote-connections)
          (glassmacs-remote--validate-connection entry)
          (let ((name (car entry)))
            (insert (format "%s  —  %s:%s\n  " name (nth 1 entry) (nth 2 entry)))
            (dolist (action '((open . "Open folder") (shell . "Shell")
                              (edit . "Edit") (remove . "Remove")))
              (insert-text-button
               (format "[%s]" (cdr action))
               'action (let ((name name) (operation (car action)))
                         (lambda (_) (glassmacs-remote--connection-action name operation))))
              (insert " "))
            (insert "\n\n")))
        (special-mode)
        (goto-char (point-min))
        (setq-local default-directory (expand-file-name "~"))))
    (glassmacs-menu-display-utility buffer)))

(defconst glassmacs-remote--local-tools '("ssh" "mosh" "tmux")
  "Optional remote-workflow executables checked on the local machine.")

(defun glassmacs-remote--validate-host (host)
  "Return HOST when it is a simple SSH host name or alias."
  (unless (and (stringp host)
               (string-match-p "\\`[[:alnum:]_.-]+\\'" host))
    (user-error "Use an SSH host name or alias without user@, wildcards, or separators"))
  host)

(defun glassmacs-remote--validate-path (path)
  "Return PATH when it is an absolute remote POSIX path."
  (unless (and (stringp path) (file-name-absolute-p path))
    (user-error "Remote path must be absolute: %s" path))
  path)

(defun glassmacs-remote-make-path (host path)
  "Construct a TRAMP SSH path for HOST and absolute remote PATH.
HOST is an SSH host name or alias, so OpenSSH continues to apply the
user's existing SSH configuration and authentication settings."
  (require 'tramp)
  (tramp-make-tramp-file-name
   (make-tramp-file-name
    :method "ssh"
    :host (glassmacs-remote--validate-host host)
    :localname (glassmacs-remote--validate-path path))))

(defun glassmacs-remote-context (&optional path)
  "Return remote context for PATH, or the current buffer when PATH is nil.
The returned plist contains :method, :user, :host, :port, and :localname.
It is nil for a local path.  This read-only interface is available to
future integrations without coupling them to remote process management."
  (let* ((path
          (or path
              (and buffer-file-name
                   (file-remote-p buffer-file-name)
                   buffer-file-name)
              default-directory))
         (remote (and path (file-remote-p path))))
    (when remote
      (require 'tramp)
      (let ((vector (tramp-dissect-file-name path)))
        (list :method (tramp-file-name-method vector)
              :user (tramp-file-name-user vector)
              :host (tramp-file-name-host vector)
              :port (tramp-file-name-port vector)
              :localname (tramp-file-name-localname vector))))))

(defun glassmacs-remote--require-executable (program)
  "Return the local executable path for PROGRAM or signal a user error."
  (or (executable-find program)
      (user-error "Required local executable not found on PATH: %s" program)))


(defun glassmacs-remote-execution-identity (&optional directory)
  "Return a stable, path-free identity for DIRECTORY's execution context.
This only parses a directory's TRAMP syntax.  It neither connects nor
asserts that any remote R process has been successfully started."
  (let ((context (and directory (file-remote-p directory)
                      (glassmacs-remote-context directory))))
    (if context
        (list :kind 'remote
              :method (plist-get context :method)
              :host (plist-get context :host)
              :user (plist-get context :user)
              :port (plist-get context :port))
      (list :kind 'local))))

(defun glassmacs-remote-execution-label (identity)
  "Return a concise location label for path-free IDENTITY."
  (if (eq (plist-get identity :kind) 'local)
      "local"
    (format "%s:%s%s%s"
            (or (plist-get identity :method) "remote")
            (if-let* ((user (plist-get identity :user)))
                (concat user "@") "")
            (or (plist-get identity :host) "?")
            (if-let* ((port (plist-get identity :port)))
                (format "#%s" port) ""))))

(defun glassmacs-remote-cross-location-p (source target)
  "Whether remote SOURCE and TARGET identities conflict.
A local source is intentionally permitted to target a remote process.
A remote source requires a matching method, host, user and port unless
the user explicitly approves a specific cross-location R target."
  (and (eq (plist-get source :kind) 'remote)
       (not (equal source target))))


;;; Explicit remote ESS startup over SSH/TRAMP.

(defun glassmacs-remote-r-directory (host directory)
  "Return an SSH TRAMP directory for HOST and absolute DIRECTORY.
Reject malformed names before establishing any connection."
  (file-name-as-directory
   (glassmacs-remote-make-path host directory)))

(defun glassmacs-remote-r-launch-context (host directory)
  "Return a validated, network-free remote ESS launch descriptor.
Only SSH aliases and absolute remote directories are supported.
A descriptor is not proof of a connection or of an executable R."
  (let ((path (glassmacs-remote-r-directory host directory)))
    (list :directory path
          :identity (glassmacs-remote-execution-identity path))))

(defun glassmacs-remote-r--ensure-ess ()
  "Require ESS R startup support or signal a clear error."
  (unless (locate-library "ess-site")
    (user-error "Remote R requires ESS; install the ess package first"))
  (require 'ess-site)
  (require 'ess-r-mode)
  (unless (fboundp 'R)
    (user-error "ESS does not provide the R startup command")))

(defun glassmacs-remote-r--start-ess (directory)
  "Launch ESS R in remote DIRECTORY and return its new console.
ESS owns the process, filters and terminal.  Never reuse a preexisting R
process; do not infer a remote process from the source buffer alone."
  (glassmacs-remote-r--ensure-ess)
  (unless (and (stringp glassmacs-remote-r-executable)
               (not (string-empty-p (string-trim glassmacs-remote-r-executable))))
    (user-error "Set a nonempty remote R executable command"))
  (let ((inferior-ess-r-program glassmacs-remote-r-executable)
        (launch-buffer (generate-new-buffer " *Glassmacs remote R launch*"))
        (before (process-list))
        console)
    (unwind-protect
        (with-current-buffer launch-buffer
          (setq default-directory directory)
          (call-interactively #'R)
          (let ((new (cl-remove-if (lambda (proc) (memq proc before))
                                   (process-list))))
            (dolist (proc new)
              (let ((buffer (process-buffer proc)))
                (when (and (process-live-p proc)
                           (buffer-live-p buffer)
                           (with-current-buffer buffer
                             (and (boundp 'ess-local-process-name)
                                  (stringp ess-local-process-name)
                                  (eq (get-process ess-local-process-name) proc)))
                           (equal (glassmacs-remote-execution-identity
                                   (buffer-local-value 'default-directory buffer))
                                  (glassmacs-remote-execution-identity directory)))
                  (when console
                    (user-error "Remote R launch created multiple matching ESS processes"))
                  (setq console buffer))))))
      (when (buffer-live-p launch-buffer)
        (kill-buffer launch-buffer)))
    (unless (buffer-live-p console)
      (user-error "ESS did not create a new R process on the requested host"))
    console))

(defun glassmacs-remote-r--verify-process (process directory)
  "Ensure PROCESS is live and associated with remote DIRECTORY.
Never relabel a local R process as remote.  The ESS console's remote
directory is a location check, not an independent query to R getwd()."
  (unless (and (processp process) (process-live-p process))
    (user-error "ESS did not start a live remote R process"))
  (let* ((buffer (process-buffer process))
         (actual (and (buffer-live-p buffer)
                      (buffer-local-value 'default-directory buffer)))
         (expected-id (glassmacs-remote-execution-identity directory))
         (actual-id (glassmacs-remote-execution-identity actual)))
    (unless (and actual
                 (file-remote-p actual)
                 (equal expected-id actual-id))
      (user-error
       "ESS R process was not created on the requested remote execution host"))
    process))

(defun glassmacs-remote-tool-status ()
  "Return local availability of SSH, Mosh, and tmux executables."
  (mapcar (lambda (program)
            (cons program (executable-find program)))
          glassmacs-remote--local-tools))

(defun glassmacs-remote-check-tools ()
  "Display local availability of SSH, Mosh, and tmux."
  (interactive)
  (with-current-buffer (get-buffer-create "*Glassmacs Remote Tools*")
    (let ((inhibit-read-only t))
      (erase-buffer)
      (insert "Local remote-workflow tools\n\n")
      (dolist (tool (glassmacs-remote-tool-status))
        (insert (format "%-6s %s\n"
                        (car tool)
                        (or (cdr tool) "not found on local PATH"))))
      (insert "\nThis does not probe remote hosts or install software.\n")
      (special-mode))
    (display-buffer (current-buffer))))

(defun glassmacs-remote--read-host ()
  "Read and validate an SSH host name or alias."
  (glassmacs-remote--validate-host (read-string "SSH host name or alias: ")))

(defun glassmacs-remote-open (host path)
  "Open remote PATH on SSH HOST using ordinary Emacs file commands."
  (interactive
   (list (glassmacs-remote--read-host)
         (read-string "Absolute remote file or directory: " "/")))
  (let ((remote-path (glassmacs-remote-make-path host path)))
    (glassmacs-remote--require-executable "ssh")
    (condition-case error-data
        (find-file remote-path)
      (file-error
       (user-error "TRAMP could not open %s: %s"
                   remote-path (error-message-string error-data))))))

(defun glassmacs-remote-shell (host directory)
  "Open an Emacs shell in remote DIRECTORY on SSH HOST."
  (interactive
   (list (glassmacs-remote--read-host)
         (read-string "Absolute remote working directory: " "/")))
  (let* ((remote-directory
          (file-name-as-directory
           (glassmacs-remote-make-path host directory)))
         (buffer-name (generate-new-buffer-name
                       (format "Glassmacs Shell %s" host))))
    (glassmacs-remote--require-executable "ssh")
    (condition-case error-data
        (let ((default-directory remote-directory))
          (shell buffer-name))
      (file-error
       (user-error "TRAMP could not start a shell on %s: %s"
                   remote-directory (error-message-string error-data))))))

(defun glassmacs-remote--current-path ()
  "Return the current remote file or directory, or signal a user error."
  (let ((context (glassmacs-remote-context)))
    (unless context
      (user-error "The current buffer is not associated with a TRAMP path"))
    (or (and buffer-file-name
             (file-remote-p buffer-file-name)
             buffer-file-name)
        default-directory)))

(defun glassmacs-remote-inspect ()
  "Show the current TRAMP host and whether its connection is active.
This inspects only Emacs' existing TRAMP connection buffer and does not
initiate a network connection."
  (interactive)
  (let* ((path (glassmacs-remote--current-path))
         (context (glassmacs-remote-context path)))
    (require 'tramp)
    (let* ((vector (tramp-dissect-file-name path))
           (connection (tramp-get-connection-buffer vector t))
           (process (and connection (get-buffer-process connection)))
           (status
            (cond
             ((and process (process-live-p process))
              (format "live (%s)" (process-status process)))
             (connection "connection buffer exists without a live process")
             (t "no existing connection buffer"))))
      (with-current-buffer (get-buffer-create "*Glassmacs Remote*")
        (let ((inhibit-read-only t))
          (erase-buffer)
          (insert (format "TRAMP method: %s\nHost: %s\nUser: %s\nPort: %s\n"
                          (plist-get context :method)
                          (plist-get context :host)
                          (or (plist-get context :user) "(SSH default)")
                          (or (plist-get context :port) "(SSH default)")))
          (insert (format "Remote path: %s\nConnection: %s\n"
                          (plist-get context :localname) status))
          (special-mode))
        (display-buffer (current-buffer))))))

(defun glassmacs-remote-cleanup-connection ()
  "Clean up the current TRAMP connection without changing SSH settings.
The TRAMP password cache is preserved.  The next explicit access to the
remote path can establish a new connection; no commands are replayed."
  (interactive)
  (let* ((path (glassmacs-remote--current-path)))
    (require 'tramp)
    (tramp-cleanup-connection (tramp-dissect-file-name path) nil t)
    (message "Cleaned up the TRAMP connection for %s"
             (file-remote-p path 'host))))

(defun glassmacs-remote-mosh (host)
  "Start an optional Mosh terminal to SSH HOST using Emacs `term'."
  (interactive (list (glassmacs-remote--read-host)))
  (let ((host (glassmacs-remote--validate-host host)))
    (glassmacs-remote--require-executable "ssh")
    (let* ((mosh (glassmacs-remote--require-executable "mosh"))
           (buffer
            (make-term (generate-new-buffer-name
                        (format "Glassmacs Mosh %s" host))
                       mosh nil host)))
      (with-current-buffer buffer
        (term-char-mode))
      (pop-to-buffer buffer))))

(provide 'glassmacs-remote)
;;; glassmacs-remote.el ends here
