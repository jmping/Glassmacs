;;; glassmacs-menu.el --- Dynamic key labels for Glassmacs menus -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'button)
(require 'wid-edit)

(defun glassmacs-menu-display-utility (buffer)
  "Select a separate view of utility BUFFER without replacing a document."
  (let* ((origin (selected-window))
         (existing (get-buffer-window buffer t))
         (window (or existing
                     (if (display-graphic-p)
                         (display-buffer-pop-up-frame buffer nil)
                       (display-buffer-pop-up-window
                        buffer '((inhibit-same-window . t)))))))
    (unless (and (window-live-p window)
                 (or (not (eq window origin))
                     (eq (window-buffer origin) buffer)))
      (user-error "Cannot display this utility without replacing the current window"))
    (when (display-graphic-p)
      (select-frame-set-input-focus (window-frame window)))
    (select-window window)
    window))

(defconst glassmacs-preferences--categories
  '(("Documents and windows" glassmacs-frames)
    ("R and consoles" glassmacs-r)
    ("R sessions and output" glassmacs-sessions)
    ("R controls" glassmacs-r-controls)
    ("R queues" glassmacs-r-queue)
    ("R graphics devices" glassmacs-r-graphics)
    ("Remote connections and R" glassmacs-remote)
    ("LaTeX and PDF" glassmacs-latex)
    ("Local Shiny" glassmacs-shiny)
    ("Spelling" glassmacs-spelling)
    ("Workspace restoration" glassmacs-workspace)
    ("Recovery" glassmacs-recovery)
    ("Appearance and window margins" glassmacs-window-chrome)
    ("Environment and tool paths" glassmacs-environment)
    ("Experimental research jobs" glassmacs-document-jobs)
    ("Remembered local build outputs" glassmacs-document-history))
  "Preferences categories and their Emacs Customize groups.")

(defconst glassmacs-preferences--fields
  '((glassmacs-keyboard-profile "Keyboard profile" choice
     (("Hybrid macOS / Emacs" glassmacs-hybrid)
      ("Traditional Emacs" traditional-emacs) ("Disabled" nil)))
    (glassmacs-document-opening-policy "Open documents in" choice
     (("New window" new-frame) ("New tab" new-tab) ("Current window" reuse-current)))
    (glassmacs-r-console-placement "R console placement" choice
     (("Separate window" separate-window) ("New tab" new-tab)
      ("Split below" split-below) ("Split right" split-right) ("Current window" current-window)))
    (glassmacs-r-help-placement "R help placement" choice
     (("Separate window" separate-window) ("Right pane" side-right) ("Bottom pane" side-bottom)))
    (glassmacs-r-executable "R executable (empty uses default)" optional-string)
    (glassmacs-restore-workspace "Reopen windows at startup" boolean)
    (glassmacs-check-spelling-while-typing "Check spelling while typing" boolean)
    (glassmacs-render-open-output "Open rendered output" boolean)
    (glassmacs-document-use-job-adapter "Experimental local research jobs" boolean)
    (glassmacs-document-remember-build-outputs "Remember local build outputs" boolean))
  "Common settings shown as editable controls.")

(defvar-local glassmacs-preferences--widgets nil
  "Alist of setting symbols and their current form widgets.")

(defun glassmacs-preferences--field-value (field)
  "Return the Lisp value represented by FIELD."
  (let ((value (widget-value field)))
    (if (and (eq (widget-get field :glassmacs-type) 'optional-string)
             (equal value ""))
        nil value)))

(defun glassmacs-preferences--reload ()
  "Reload settings, asking before discarding edits to the form."
  (when (or (not (cl-some
                  (lambda (item)
                    (not (equal (glassmacs-preferences--field-value (cdr item))
                                (widget-get (cdr item) :glassmacs-initial))))
                  glassmacs-preferences--widgets))
            (yes-or-no-p "Discard unsaved preference form edits? "))
    (setq glassmacs-preferences--widgets nil)
    (glassmacs-preferences)))

(defun glassmacs-preferences--save-field (field)
  "Save the preference represented by FIELD without overwriting external edits."
  (require 'cus-edit)
  (let* ((symbol (widget-get field :glassmacs-symbol))
         (initial (widget-get field :glassmacs-initial))
         (value (glassmacs-preferences--field-value field))
         (previous (default-value symbol))
         (properties (mapcar (lambda (property)
                               (cons property (copy-tree (get symbol property))))
                             '(saved-value theme-value customized-value)))
         (user-init-file (or user-init-file custom-file)))
    (unless (equal initial previous)
      (user-error "%s changed elsewhere; reload Preferences before saving" symbol))
    (unless (custom-file t)
      (user-error "Cannot save preferences without an Emacs customization file"))
    (condition-case error-data
        (customize-save-variable symbol value)
      (error
       (funcall (or (get symbol 'custom-set) #'set-default) symbol previous)
       (dolist (property properties)
         (put symbol (car property) (cdr property)))
       (signal (car error-data) (cdr error-data))))
    (widget-put field :glassmacs-initial value)
    (message "Saved %s" symbol)))

(defun glassmacs-preferences ()
  "Edit common settings, with links to the full Customize interface."
  (interactive)
  (let ((buffer (get-buffer-create "*Glassmacs Preferences*")))
    (unless (buffer-local-value 'glassmacs-preferences--widgets buffer)
      (with-current-buffer buffer
        (kill-all-local-variables)
        (setq-local default-directory (expand-file-name "~"))
	(let ((inhibit-read-only t))
          (erase-buffer)
          (remove-overlays)
          (use-local-map widget-keymap)
          (setq-local glassmacs-preferences--widgets nil)
          (insert "Glassmacs Preferences\n\n"
                  "Change a setting and choose its Save button. Changes are not applied until saved.\n\n")
          (dolist (spec glassmacs-preferences--fields)
            (pcase-let* ((`(,symbol ,label ,type . ,rest) spec)
			 (value (default-value symbol))
			 (field
                          (progn
                            (insert (format "%s: " label))
                            (pcase type
                              ('boolean (widget-create 'checkbox :value value))
                              ('optional-string
                               (widget-create 'editable-field :size 35 :value (or value "")))
                              ('choice
                               (apply #'widget-create 'menu-choice :value value
                                      (mapcar (lambda (option)
						(list 'const :tag (car option) (cadr option)))
                                              (car rest))))))))
              (widget-put field :glassmacs-symbol symbol)
              (widget-put field :glassmacs-type type)
              (widget-put field :glassmacs-initial value)
              (push (cons symbol field) glassmacs-preferences--widgets)
              (insert "  ")
              (widget-create 'push-button :notify
                             (lambda (&rest _) (glassmacs-preferences--save-field field))
                             "Save")
              (insert "\n")))
          (insert "\nAdvanced categories (Emacs Customize)\n\n")
          (dolist (category glassmacs-preferences--categories)
            (widget-create 'push-button
                           :notify (let ((group (cadr category)))
                                     (lambda (&rest _)
                                       (glassmacs-open-preferences-group group)))
                           (car category))
            (insert "\n"))
          (insert "\n")
          (widget-create 'push-button :notify
			 (lambda (&rest _) (glassmacs-preferences--reload)) "Reload settings")
          (insert "\n")
          (widget-create 'push-button :notify
			 (lambda (&rest _) (call-interactively #'glassmacs-load-theme))
			 "Choose light or dark theme (this session)")
          (insert "\n")
          (widget-create 'push-button :notify (lambda (&rest _) (customize))
			 "Advanced: all Emacs Customize settings")
          (insert "\n")
          (widget-setup)
          (goto-char (point-min)))))
    (glassmacs-menu-display-utility buffer)))

(defvar glassmacs-workflows-menu
  (let ((menu (make-sparse-keymap "Workflows"))
        (remote (make-sparse-keymap "Remote Connections"))
        (research (make-sparse-keymap "Research Documents"))
        (support (make-sparse-keymap "Help and Diagnostics")))
    (define-key menu [support] support)
    (define-key support [self-check]
      '(menu-item "Glassmacs Self Check" glassmacs-self-check))
    (define-key support [diagnostics]
      '(menu-item "Glassmacs Diagnostics" glassmacs-diagnostics))
    (define-key support [remote-tools]
      '(menu-item "Check Local Remote Tools" glassmacs-remote-check-tools))
    (define-key menu [research] research)
    (define-key research [recent-outputs]
      '(menu-item "Browse Remembered Local Outputs…" glassmacs-document-build-browse-recent-outputs
                  :help "Open an explicitly remembered local output"))
    (define-key research [jobs]
      '(menu-item "Current-Session Research Jobs…" glassmacs-document-jobs-show
                  :help "Experimental local job records, not durable remote jobs"))
    (define-key research [preferences]
      '(menu-item "Research Preferences…" glassmacs-preferences))
    (define-key menu [connections] remote)
    (define-key remote [cleanup]
      '(menu-item "Clean Up Current TRAMP Connection" glassmacs-remote-cleanup-connection
                  :enable (glassmacs-remote-context)))
    (define-key remote [inspect]
      '(menu-item "Inspect Current TRAMP Connection" glassmacs-remote-inspect
                  :enable (glassmacs-remote-context)))
    (define-key remote [mosh]
      '(menu-item "Mosh Terminal…" glassmacs-remote-mosh))
    (define-key remote [shell]
      '(menu-item "SSH Shell…" glassmacs-remote-shell))
    (define-key remote [open]
      '(menu-item "Open SSH File or Folder…" glassmacs-remote-open))
    (define-key remote [saved]
      '(menu-item "Saved Connections…" glassmacs-remote-connections))
    (define-key menu [sessions]
      '(menu-item "R Session Manager…" glassmacs-diagnostics-r-sessions))
    (define-key menu [preferences]
      '(menu-item "Preferences…" glassmacs-preferences))
    menu)
  "Glassmacs workflow entry points, alongside the standard Emacs menus.")

(defun glassmacs-menu-install-workflows ()
  "Install the Glassmacs workflow menu without modifying Emacs menus."
  (define-key-after (lookup-key global-map [menu-bar]) [glassmacs-workflows]
    (cons "Workflows" glassmacs-workflows-menu) 'tools)
  (glassmacs-menu-install-dynamic-keys glassmacs-workflows-menu))

(defun glassmacs-menu-effective-key-description (command)
  "Return an active keyboard binding for COMMAND, or the empty string.
Bindings that are shadowed in the current context and mouse/menu-bar
events are ignored.  The lookup is side-effect-free and is intended for
menu `:keys' functions, which Emacs calls whenever it computes a menu."
  (let ((bindings (where-is-internal command (current-active-maps))))
    (setq bindings
          (cl-remove-if-not
           (lambda (sequence)
             (and (vectorp sequence)
                  (not (cl-some
                        (lambda (event)
                          (or (memq (event-basic-type event)
                                    '(menu-bar tool-bar mode-line))
                              (mouse-event-p event)))
                        sequence))
                  (eq (key-binding sequence t) command)))
           bindings))
    (if bindings
        (key-description (car bindings))
      "")))

(defun glassmacs-menu--annotate-item (keymap event)
  "Install a dynamic key label on KEYMAP's menu item EVENT."
  (let (binding)
    (map-keymap (lambda (candidate-event candidate-binding)
                  (when (equal candidate-event event)
                    (setq binding candidate-binding)))
                keymap)
    (when (and (consp binding)
               (eq (car binding) 'menu-item))
      (let* ((copy (copy-tree binding))
             (command (glassmacs-menu--command-from-item (nth 2 copy)))
             (properties (nthcdr 3 copy)))
        (when (commandp command)
          (setcdr (nthcdr 2 copy)
                  (plist-put properties :keys
                             (let ((command command))
                               (lambda ()
                                 (glassmacs-menu-effective-key-description
                                  command))))))
        (when (commandp command)
          (define-key keymap (vector event) copy))))))

(defun glassmacs-menu--command-from-item (command)
  "Return the command symbol from a raw menu-item COMMAND field."
  (cond
   ((and (consp command)
         (eq (car command) 'command)
         (symbolp (cdr command)))
    (cdr command))
   ((and (consp command)
         (null (cdr command)))
    (glassmacs-menu--command-from-item (car command)))
   (t command)))

(defun glassmacs-menu--raw-binding (keymap event)
  "Return the raw KEYMAP binding for EVENT, retaining menu-item properties."
  (let (binding)
    (map-keymap (lambda (candidate-event candidate-binding)
                  (when (equal candidate-event event)
                    (setq binding candidate-binding)))
                keymap)
    binding))

(defun glassmacs-menu-install-dynamic-keys (keymap &optional events)
  "Install active-keymap labels on Glassmacs-owned items in KEYMAP.
If EVENTS is non-nil, update only those direct entries in a shared menu
such as the upstream File menu.  Otherwise recurse through KEYMAP, which
must be owned by Glassmacs.  Upstream and Cocoa-owned menus are never
walked implicitly."
  (if events
      (dolist (event events)
        (glassmacs-menu--annotate-item keymap event))
    (let (items submenus)
      (map-keymap
       (lambda (event binding)
         (cond
          ((keymapp binding)
           (push binding submenus))
          ((and (consp binding) (eq (car binding) 'menu-item))
           (push event items))))
       keymap)
      (dolist (event items)
        (glassmacs-menu--annotate-item keymap event))
      (dolist (submenu submenus)
        (glassmacs-menu-install-dynamic-keys submenu)))))

(provide 'glassmacs-menu)
;;; glassmacs-menu.el ends here
