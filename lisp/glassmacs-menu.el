;;; glassmacs-menu.el --- Dynamic key labels for Glassmacs menus -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'button)

(defconst glassmacs-preferences--categories
  '(("Documents and windows" glassmacs-frames)
    ("R and consoles" glassmacs-r)
    ("R sessions and output" glassmacs-sessions)
    ("R controls" glassmacs-r-controls)
    ("R queues" glassmacs-r-queue)
    ("R graphics devices" glassmacs-r-graphics)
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

(defun glassmacs-preferences--option (option)
  "Open Customize OPTION respecting the preferences window policy."
  (if (and (display-graphic-p)
           (eq glassmacs-preferences-opening-policy 'new-frame))
      (let ((frame (make-frame)))
        (select-frame-set-input-focus frame)
        (with-selected-frame frame (customize-variable option)))
    (customize-variable option)))

(defun glassmacs-preferences ()
  "Show categorized preferences and the full Emacs Customize interface."
  (interactive)
  (let ((buffer (get-buffer-create "*Glassmacs Preferences*")))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "Glassmacs Preferences\n\n"
                "Choose a category, then use Customize's Apply and Save controls.\n"
                "Existing Emacs preferences and key bindings remain available.\n\n")
        (dolist (category glassmacs-preferences--categories)
          (insert-text-button (car category)
                              'action (let ((group (cadr category)))
                                        (lambda (_)
                                          (glassmacs-open-preferences-group group))))
          (insert "\n"))
        (insert "\nFrequently used options\n\n")
        (dolist (option '(("Keyboard profile" glassmacs-keyboard-profile)
                          ("R console window placement" glassmacs-r-console-placement)
                          ("R help window placement" glassmacs-r-help-placement)
                          ("R executable" glassmacs-r-executable)
                          ("Document rendering: experimental local jobs"
                           glassmacs-document-use-job-adapter)
                          ("Open rendered output" glassmacs-render-open-output)))
          (insert-text-button (car option)
                              'action (let ((symbol (cadr option)))
                                        (lambda (_) (glassmacs-preferences--option symbol))))
          (insert "\n"))
        (insert "\n")
        (insert-text-button "Choose Glassmacs light or dark theme (this session)"
                            'action (lambda (_) (call-interactively #'glassmacs-load-theme)))
        (insert "\n")
        (insert-text-button "Advanced: all Emacs Customize settings"
                            'action (lambda (_) (customize)))
        (insert "\n")
        (special-mode)
        (goto-char (point-min))
        (setq-local default-directory (expand-file-name "~"))))
    (pop-to-buffer buffer)))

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
