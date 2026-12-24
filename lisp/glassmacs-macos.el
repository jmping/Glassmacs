;;; glassmacs-macos.el --- macOS application integration -*- lexical-binding: t; -*-

(require 'cl-lib)
(require 'glassmacs-frames)
(require 'glassmacs-native)
(require 'glassmacs-file-lifecycle)

(defvar glassmacs--hidden-final-frame nil
  "The final macOS graphical frame hidden to keep Glassmacs running.")

(defun glassmacs--show-hidden-final-frame ()
  "Restore the retained final frame; report success only if visible.
If the Cocoa show operation fails, retain the frame so the reopen
caller can create a replacement instead of claiming a hidden success."
  (let ((frame glassmacs--hidden-final-frame))
    (cond
     ((not (frame-live-p frame))
      (setq glassmacs--hidden-final-frame nil)
      nil)
     (t
      ;; A closed fullscreen Cocoa frame can remain hidden even after
      ;; make-frame-visible; restore it to windowed mode before showing.
      (when (and (framep frame)
                 (frame-parameter frame 'fullscreen)
                 (not (eq (frame-visible-p frame) t)))
        (set-frame-parameter frame 'fullscreen nil))
      (unless (eq (frame-visible-p frame) t)
        (make-frame-visible frame))
      (when (eq (frame-visible-p frame) t)
        ;; Focus is a separate Cocoa operation and can fail even though the
        ;; retained frame is visible.  Do not keep the frame marked hidden in
        ;; that case or create a redundant replacement.
        (setq glassmacs--hidden-final-frame nil)
        (condition-case err
            (select-frame-set-input-focus frame)
          (error
           (display-warning 'glassmacs
                            (format "Reopened frame is visible but could not gain focus: %s"
                                    (error-message-string err))
                            :warning)))
        t)))))

(defun glassmacs--macos-graphical-frames ()
  "Return live graphical frames in the current macOS Emacs process."
  (cl-remove-if-not
   (lambda (frame)
     (and (frame-live-p frame) (display-graphic-p frame)))
   (frame-list)))

;; Frames hidden by the final-window close stay selected, so a command run
;; with no visible frame would draw into an invisible window.
(defun glassmacs--no-visible-graphical-frame-p ()
  "Return non-nil on macOS when no graphical frame is visible."
  (and (eq system-type 'darwin)
       (display-graphic-p)
       (not (cl-some (lambda (frame)
                       (and (frame-visible-p frame)
                            (not (frame-parent frame))))
                     (glassmacs--macos-graphical-frames)))))

(defun glassmacs--ensure-visible-frame ()
  "Reveal the retained frame when no graphical frame is visible.
Return non-nil when a frame was revealed."
  (and (glassmacs--no-visible-graphical-frame-p)
       (glassmacs--show-hidden-final-frame)))

(defvar glassmacs--commands-that-stay-windowless
  '(save-buffers-kill-emacs glassmacs-recovery-quit kill-emacs ns-do-hide-emacs ns-do-hide-others
    ignore delete-frame handle-delete-frame glassmacs-close-document glassmacs-reopen
    glassmacs-new-window)
  "Commands that must not reveal the retained frame afterwards.")

(defvar glassmacs--command-started-windowless nil
  "Non-nil when the current command began with no visible frame.")

(defun glassmacs--note-windowless-command-start ()
  "Record whether the command about to run starts with no visible frame."
  (setq glassmacs--command-started-windowless
        (glassmacs--no-visible-graphical-frame-p)))

(defun glassmacs--reveal-frame-after-windowless-command ()
  "Show the retained frame after a menu or key command ran with none visible.
Commands such as buffer selection otherwise display into an invisible frame."
  (when (and glassmacs--command-started-windowless
             (not (memq this-command glassmacs--commands-that-stay-windowless)))
    (setq glassmacs--command-started-windowless nil)
    (glassmacs--ensure-visible-frame)))

(defun glassmacs--delete-frame-preserving-app (original &optional frame force)
  "Keep the final macOS graphical frame alive when closing its window.
ORIGINAL is the original `delete-frame' function.  FRAME and FORCE are
the arguments passed to it."
  (let* ((frame (or frame (selected-frame)))
         (frames (glassmacs--macos-graphical-frames)))
    (if (and (eq system-type 'darwin)
             (memq frame frames)
             (= (length frames) 1))
        (progn
          (make-frame-invisible frame t)
          (setq glassmacs--hidden-final-frame frame)
          nil)
      (funcall original frame force))))

;; Cocoa window-close events reach `handle-delete-frame', which calls
;; `save-buffers-kill-emacs' when no other frame is visible, bypassing
;; `delete-frame'.  Explicit Quit does not use this path.
(defun glassmacs--handle-delete-frame-preserving-app (original event)
  "Close the documents in a window, then hide or delete the window.
The window close button closes the documents shown only in that frame,
asking about unsaved changes first (see `glassmacs-close-frame-documents');
Cancel keeps the window open.  The final visible macOS frame is hidden
instead of killing Emacs.  ORIGINAL is `handle-delete-frame'; EVENT is
the delete-frame event."
  (let ((frame (posn-window (event-start event))))
    (cond
     ((not (glassmacs-close-frame-documents frame))
      (message "Close canceled")
      nil)
     ((and (eq system-type 'darwin)
           (frame-live-p frame)
           (display-graphic-p frame)
           (not (frame-parent frame))
           (not (cl-some
                 (lambda (other)
                   (and (not (eq other frame))
                        (frame-visible-p other)
                        (not (frame-parent other))
                        (not (frame-parameter other 'delete-before))))
                 (frame-list))))
      (make-frame-invisible frame t)
      (setq glassmacs--hidden-final-frame frame)
      nil)
     (t
      (funcall original event)))))

(defun glassmacs-new-window ()
  "Show the retained hidden frame, or create a new graphical frame.
The new frame displays an existing buffer; use `glassmacs-new-document'
for a distinct untitled buffer."
  (interactive)
  (unless (and (eq system-type 'darwin)
               (glassmacs--show-hidden-final-frame))
    ;; Do not treat the retained frame's liveness as visibility: the
    ;; fallback must create a usable window if Cocoa failed to reveal it.
    (make-frame-command)))

(defun glassmacs-open-preferences ()
  "Open categorized Glassmacs preferences."
  (interactive)
  (glassmacs-preferences))

(defun glassmacs--install-native-preferences-command ()
  "Route Cocoa's native Preferences item to Glassmacs settings."
  (when (eq system-type 'darwin)
    (define-key global-map [ns-show-prefs] #'glassmacs-open-preferences)))

(defun glassmacs-reveal-in-finder ()
  "Reveal the current local file in Finder."
  (interactive)
  (glassmacs-native--require-mac)
  (glassmacs-native--run-open "-R" (glassmacs-native--local-file)))

(defun glassmacs-select-opening-new-frame ()
  "Open documents in new frames." (interactive)
  (glassmacs-set-document-opening-policy 'new-frame))
(defun glassmacs-select-opening-new-tab ()
  "Open documents in new tabs." (interactive)
  (glassmacs-set-document-opening-policy 'new-tab))
(defun glassmacs-select-opening-reuse-current ()
  "Reuse the current window for document opens." (interactive)
  (glassmacs-set-document-opening-policy 'reuse-current))

(require 'recentf)

(defun glassmacs-open-recent-file (filename)
  "Open a recent FILENAME using the configured document policy."
  (interactive (list (completing-read "Open recent file: " recentf-list nil t)))
  (unless (member filename recentf-list)
    (user-error "Not a recent file: %s" filename))
  (unless (file-exists-p filename)
    (user-error "Recent file no longer exists: %s" filename))
  (glassmacs--open-file-with-policy filename nil t))

(defun glassmacs-clear-recent-files ()
  "Clear recent file history after explicit confirmation."
  (interactive)
  (when (yes-or-no-p "Clear recent file history? ")
    (setq recentf-list nil)
    (recentf-save-list)
    (message "Recent file history cleared")))

(defun glassmacs-recent-files-preferences ()
  "Customize recent-file history, exclusions, and limits."
  (interactive)
  (customize-group 'recentf))

(defun glassmacs-print-document ()
  "Print the current document using the available Emacs print command.
On the Cocoa port this is `ns-print-buffer' (defined in ns-win.el), which
asks for confirmation and then calls `print-buffer'; elsewhere it calls
`print-buffer' directly.  Both use the `lpr' spooler backend: GNU Emacs
does not provide a native macOS print dialog."
  (interactive)
  (when (derived-mode-p 'special-mode 'comint-mode)
    (user-error "Select a document buffer before printing"))
  (cond
   ((fboundp 'ns-print-buffer) (call-interactively #'ns-print-buffer))
   ((fboundp 'print-buffer) (call-interactively #'print-buffer))
   (t (user-error "No printing backend is available"))))

(defun glassmacs--install-macos-menus ()
  "Install Glassmacs menu items while preserving upstream menus."
  (when (and (eq system-type 'darwin) (display-graphic-p))
    (let ((glassmacs-menu (make-sparse-keymap "Glassmacs"))
          (keyboard-menu (make-sparse-keymap "Keyboard Profile"))
          (opening-menu (make-sparse-keymap "Document Opening"))
          (recent-menu (make-sparse-keymap "Recent Files"))
          (file-menu (lookup-key global-map [menu-bar file]))
          (window-menu (lookup-key global-map [menu-bar window])))
      (define-key glassmacs-menu [document-opening] opening-menu)
      (define-key opening-menu [new-frame]
        '(menu-item "New Frame" glassmacs-select-opening-new-frame
                    :button (:radio . (eq glassmacs-document-opening-policy 'new-frame))))
      (define-key opening-menu [new-tab]
        '(menu-item "New Tab" glassmacs-select-opening-new-tab
                    :button (:radio . (eq glassmacs-document-opening-policy 'new-tab))))
      (define-key opening-menu [reuse-current]
        '(menu-item "Reuse Current Window" glassmacs-select-opening-reuse-current
                    :button (:radio . (eq glassmacs-document-opening-policy 'reuse-current))))
      (define-key glassmacs-menu [restore-workspace]
        '(menu-item "Reopen Windows at Startup" glassmacs-toggle-restore-workspace
                    :button (:toggle . glassmacs-restore-workspace)
                    :help "Reopen the previous session's windows and local files"))
      (define-key glassmacs-menu [check-spelling]
        '(menu-item "Check Document Spelling…" glassmacs-check-spelling
                    :help "Review misspelled words; nothing changes unless you pick a correction"))
      (define-key glassmacs-menu [spell-while-typing]
        '(menu-item "Check Spelling by Default" glassmacs-toggle-spell-checking
                    :button (:toggle . glassmacs-check-spelling-while-typing)
                    :help "Underline misspelled words in prose; never changes text"))
      (define-key glassmacs-menu [buffer-spelling]
        '(menu-item "Check Spelling in This Buffer" glassmacs-toggle-buffer-spelling
                    :enable (glassmacs-spelling--prose-p)
                    :button (:toggle . (bound-and-true-p flyspell-mode))))
      (define-key glassmacs-menu [reset-buffer-spelling]
        '(menu-item "Use Default Spelling in This Buffer" glassmacs-reset-buffer-spelling
                    :enable (glassmacs-spelling--prose-p)))
      ;; Upstream Cocoa GNU Emacs already supplies its application Services
      ;; menu.  Explain/discover it instead of adding a second provider.
      (let ((appearance-menu (make-sparse-keymap "Appearance")))
        (define-key glassmacs-menu [appearance] appearance-menu)
        (define-key appearance-menu [system]
          '(menu-item "Follow macOS Appearance" glassmacs-appearance-follow-system
                      :button (:radio . (eq glassmacs-appearance-policy 'system))
                      :help "Follow macOS light/dark appearance when using Glassmacs themes"))
        (define-key appearance-menu [manual]
          '(menu-item "Preserve Current Emacs Theme" glassmacs-appearance-use-manual
                      :button (:radio . (eq glassmacs-appearance-policy 'manual))
                      :help "Never automatically replace the current Emacs theme"))
        (define-key appearance-menu [light]
          '(menu-item "Glassmacs Light" glassmacs-appearance-use-light
                      :button (:radio . (eq glassmacs-appearance-policy 'light))))
        (define-key appearance-menu [dark]
          '(menu-item "Glassmacs Dark" glassmacs-appearance-use-dark
                      :button (:radio . (eq glassmacs-appearance-policy 'dark))))
        (glassmacs-menu-install-dynamic-keys appearance-menu))
      (define-key glassmacs-menu [drag-drop-help]
        '(menu-item "About Drag & Drop…" glassmacs-native-drag-drop-help
                    :help "Explain upstream Emacs Finder drops and literal text handling"))
      (define-key glassmacs-menu [native-services-help]
        '(menu-item "About macOS Services…" glassmacs-macos-services-help
                    :help "Discover the upstream Emacs Services menu and commands"))
      (let ((share-menu (make-sparse-keymap "Share")))
        (define-key share-menu [selection]
          '(menu-item "Share Selected Text…" glassmacs-share-selection
                      :enable (and (glassmacs-sharing--available-p) (use-region-p))
                      :help "Open the macOS Share sheet for selected text only"))
        (define-key share-menu [document]
          '(menu-item "Share Saved Document…" glassmacs-share-document
                      :enable (and (glassmacs-sharing--available-p)
                                   buffer-file-name
                                   (not (file-remote-p buffer-file-name))
                                   (not (buffer-modified-p)))
                      :help "Share an existing saved local file; never save automatically"))
        ;; File > Share follows the macOS menu convention.  A fallback
        ;; remains available if an upstream build has no File menu.
        (if (keymapp file-menu)
            (define-key file-menu [glassmacs-share] share-menu)
          (define-key glassmacs-menu [share] share-menu))
        (glassmacs-menu-install-dynamic-keys share-menu))
      (define-key glassmacs-menu [install-packages]
        '(menu-item "Install R & Document Packages…"
                    glassmacs-install-optional-packages
                    :help "Install ESS, AUCTeX, Quarto and Markdown support"))
      (define-key glassmacs-menu [document-preferences]
        '(menu-item "Document Preferences…" glassmacs-open-document-preferences))
      (define-key glassmacs-menu [preserve-buffers]
        '(menu-item "Preserve Open Buffers on Quit"
                    glassmacs-recovery-toggle-preserve
                    :button (:toggle . glassmacs-preserve-open-buffers-on-quit)))
      (define-key glassmacs-menu [restore-buffers]
        '(menu-item "Restore Preserved Buffers…" glassmacs-recovery-restore))
      (define-key glassmacs-menu [restore-crash]
        '(menu-item "Restore Crash Snapshots…" glassmacs-recovery-restore-crash
                    :help "Reopen unsaved documents from a session that ended unexpectedly"))
      (define-key glassmacs-menu [keyboard-profile] keyboard-menu)
      (define-key keyboard-menu [hybrid]
        '(menu-item "Hybrid macOS / Emacs"
                    glassmacs-select-hybrid-keyboard-profile
                    :button (:radio .
                             (eq glassmacs-keyboard-profile
                                 'glassmacs-hybrid))))
      (define-key keyboard-menu [traditional]
        '(menu-item "Traditional Emacs"
                    glassmacs-select-traditional-keyboard-profile
                    :button (:radio .
                             (eq glassmacs-keyboard-profile
                                 'traditional-emacs))))
      (define-key keyboard-menu [right-option]
        '(menu-item "Right Option Types Special Characters"
                    glassmacs-toggle-right-option-types-characters
                    :button (:toggle . glassmacs-right-option-types-characters)))
      (define-key global-map [menu-bar glassmacs] glassmacs-menu)
      (when (keymapp file-menu)
        (define-key file-menu [glassmacs-rename-document]
          '(menu-item "Rename Saved Document…" glassmacs-file-lifecycle-rename
                      :enable (and buffer-file-name
                                   (not (file-remote-p buffer-file-name))
                                   (not (buffer-modified-p)))
                      :help "Rename local saved document without replacing another file"))
        (define-key file-menu [glassmacs-move-document]
          '(menu-item "Move Saved Document…" glassmacs-file-lifecycle-move
                      :enable (and buffer-file-name
                                   (not (file-remote-p buffer-file-name))
                                   (not (buffer-modified-p)))
                      :help "Move the visited file without overwriting or saving edits"))
        (define-key file-menu [glassmacs-reveal-in-finder]
          '(menu-item "Reveal in Finder" glassmacs-reveal-in-finder
                      :enable (and buffer-file-name
                                   (not (file-remote-p buffer-file-name)))))
        (define-key file-menu [glassmacs-print-document]
          '(menu-item "Print Document (Emacs Spooler)…" glassmacs-print-document))
        (define-key file-menu [glassmacs-print-native]
          '(menu-item "Print Saved PDF (macOS)…" glassmacs-native-print-saved-file
                      :enable (glassmacs-native-print-available-p)
                      :help "Open the system Print/PDF dialog for an existing saved PDF"))
        (define-key file-menu [glassmacs-open-default]
          '(menu-item "Open in Default App" glassmacs-open-in-default-app
                      :enable (and buffer-file-name (not (file-remote-p buffer-file-name))
                                   (not (buffer-modified-p)))))
        (define-key file-menu [glassmacs-open-with]
          '(menu-item "Open With Application…" glassmacs-open-with-application
                      :enable (and buffer-file-name
                                   (not (file-remote-p buffer-file-name))
                                   (not (buffer-modified-p)))
                      :help "Choose an installed .app for the unchanged saved file"))
        (define-key file-menu [glassmacs-quick-look]
          '(menu-item "Quick Look Saved Document…" glassmacs-quick-look-document
                      :enable (and buffer-file-name
                                   (not (file-remote-p buffer-file-name))
                                   (not (buffer-modified-p)))
                      :help "Preview an unchanged local file with macOS Quick Look"))
        (define-key file-menu [glassmacs-copy-path]
          '(menu-item "Copy File Path" glassmacs-copy-file-path
                      :enable (and buffer-file-name (not (file-remote-p buffer-file-name)))))
        ;; Recent-file commands belong to one submenu; New Window belongs
        ;; in Window, not alongside document creation in File.
        (define-key recent-menu [open]
          '(menu-item "Open Recent…" glassmacs-open-recent-file))
        (define-key recent-menu [clear]
          '(menu-item "Clear Recent Files…" glassmacs-clear-recent-files))
        (define-key recent-menu [preferences]
          '(menu-item "Recent Files Preferences…" glassmacs-recent-files-preferences))
        (define-key file-menu [glassmacs-recent-files] recent-menu)
        (dolist (obsolete '(glassmacs-open-recent glassmacs-clear-recent
                             glassmacs-recent-preferences glassmacs-new-window))
          (define-key file-menu (vector obsolete) nil)))
      (unless (keymapp window-menu)
        (setq window-menu (make-sparse-keymap "Window"))
        (define-key global-map [menu-bar window] window-menu))
      (define-key-after window-menu [glassmacs-new-window]
        '(menu-item "New Window" glassmacs-new-window
                    :enable (display-graphic-p)))
      (define-key-after window-menu [glassmacs-focus-open-document]
        '(menu-item "Show Open Document…" glassmacs-focus-open-document
                    :help "Focus an existing document window or tab without replacing another document")
        'glassmacs-new-window)
      (let ((edit-menu (lookup-key global-map [menu-bar edit])))
        (when (keymapp edit-menu)
          (define-key edit-menu [glassmacs-copy-plain]
            '(menu-item "Copy as Plain Text" glassmacs-copy-selection-plain
                        :enable (use-region-p)))
          (define-key edit-menu [glassmacs-paste-plain]
            '(menu-item "Paste as Plain Text" glassmacs-paste-plain))
          (glassmacs-menu-install-dynamic-keys
           edit-menu '(glassmacs-copy-plain glassmacs-paste-plain))))
      (glassmacs-menu-install-dynamic-keys glassmacs-menu)
      (glassmacs-menu-install-dynamic-keys recent-menu)
      (glassmacs-menu-install-dynamic-keys
       window-menu '(glassmacs-new-window glassmacs-focus-open-document))
      (when (keymapp file-menu)
        (glassmacs-menu-install-dynamic-keys
         file-menu '(glassmacs-rename-document glassmacs-move-document
                     glassmacs-reveal-in-finder glassmacs-print-document
                     glassmacs-print-native glassmacs-open-default glassmacs-open-with
                     glassmacs-quick-look glassmacs-copy-path))))))

(defun glassmacs--install-macos-menus-for-frame (&optional frame)
  "Install macOS menu entries when FRAME is graphical."
  (when (and (eq system-type 'darwin)
             (display-graphic-p (or frame (selected-frame))))
    (glassmacs--install-macos-menus)))

(defun glassmacs-reopen ()
  "Reopen Glassmacs, restoring its retained frame or creating a new one."
  (interactive)
  (glassmacs-new-window))

(defun glassmacs--install-reopen-event-handler ()
  "Route Cocoa's native new-frame event to `glassmacs-reopen'."
  (when (eq system-type 'darwin)
    (define-key global-map [ns-new-frame] #'glassmacs-reopen)))

(defun glassmacs--install-native-quit-event-handler ()
  "Make Cocoa's quit event use Glassmacs's reviewed quit path.
This preserves the Save/Discard/Cancel transaction for Dock and native
application menu quits, not only Command-Q in the Hybrid key profile."
  (when (eq system-type 'darwin)
    (define-key global-map [ns-power-off] #'glassmacs-recovery-quit)))

(defun glassmacs--load-native-reopen-bridge ()
  "Load the bundled Cocoa application-reopen callback when available.
This runs while `glassmacs' is being required, so a failure here must not
signal: an error would abort the rest of startup (later modules, the
user's `custom-file' and the keyboard profile).  Every failure, including
an Emacs built without module support or a module whose initialization
returns non-zero, is reported with `display-warning' instead, and
Glassmacs continues without Dock-reopen and windowless-menu support.
Return non-nil only when the module was loaded."
  (when (and (eq system-type 'darwin) (display-graphic-p))
    (let ((module
           (expand-file-name
            "macos/libglassmacs-lifecycle.dylib" glassmacs-root)))
      (cond
       ((not (file-readable-p module))
        (display-warning
         'glassmacs
         (format "Cocoa Dock reopen bridge is not built: %s" module)
         :warning)
        nil)
       ((not (fboundp 'module-load))
        (display-warning
         'glassmacs
         "Cocoa Dock reopen bridge requires an Emacs built with module support"
         :warning)
        nil)
       (t
        (condition-case error-data
            (progn (module-load module) t)
          (error
           (display-warning
            'glassmacs
            (format "Cocoa Dock reopen bridge failed to load (%s): %s"
                    module (error-message-string error-data))
            :warning)
           nil)))))))

(defun glassmacs--install-macos-frame-lifecycle ()
  "Install the macOS final-frame and application-reopen behavior."
  (when (eq system-type 'darwin)
    (advice-add 'delete-frame :around #'glassmacs--delete-frame-preserving-app)
    (advice-add 'handle-delete-frame :around
                #'glassmacs--handle-delete-frame-preserving-app)
    (add-hook 'pre-command-hook #'glassmacs--note-windowless-command-start)
    (add-hook 'post-command-hook
              #'glassmacs--reveal-frame-after-windowless-command)
    (with-eval-after-load 'ns-win
      (glassmacs--install-reopen-event-handler)
      (glassmacs--install-native-quit-event-handler)
      (glassmacs--install-native-preferences-command))
    (when (featurep 'ns-win)
      (glassmacs--install-reopen-event-handler)
      (glassmacs--install-native-quit-event-handler)
      (glassmacs--install-native-preferences-command))
    (glassmacs--load-native-reopen-bridge)
    (add-hook 'after-make-frame-functions
              #'glassmacs--install-macos-menus-for-frame)
    (with-eval-after-load 'menu-bar
      (glassmacs--install-macos-menus))))

(recentf-mode 1)
(glassmacs--install-macos-frame-lifecycle)

(provide 'glassmacs-macos)
;;; glassmacs-macos.el ends here
