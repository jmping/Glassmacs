;;; test-glassmacs-menu.el --- Tests for dynamic menu key labels -*- lexical-binding: t; -*-

(require 'glassmacs-menu)
(require 'cus-edit)

(defun glassmacs-menu-test-command ()
  "Command used by dynamic menu key-label tests."
  (interactive))

(define-derived-mode glassmacs-menu-test-mode prog-mode "Glassmacs Menu Test"
  "Mode map used to verify context-specific menu shortcuts.")

(ert-deftest glassmacs-menu-keys-follow-active-profile-and-mode-map ()
  (let ((hybrid-map (make-sparse-keymap))
        (traditional-map (make-sparse-keymap))
        (original-global-map (current-global-map)))
    (define-key hybrid-map (kbd "s-o") #'glassmacs-menu-test-command)
    (define-key traditional-map (kbd "C-x C-o") #'glassmacs-menu-test-command)
    (unwind-protect
        (with-temp-buffer
          (glassmacs-menu-test-mode)
          (use-global-map hybrid-map)
          (should (equal (glassmacs-menu-effective-key-description
                          #'glassmacs-menu-test-command)
                         "s-o"))
          (use-global-map traditional-map)
          (should (equal (glassmacs-menu-effective-key-description
                          #'glassmacs-menu-test-command)
                         "C-x C-o"))
          (use-global-map hybrid-map)
          (define-key glassmacs-menu-test-mode-map (kbd "C-c C-o")
            #'glassmacs-menu-test-command)
          (should (equal (glassmacs-menu-effective-key-description
                          #'glassmacs-menu-test-command)
                         "C-c C-o"))
          (use-global-map traditional-map)
          (should (equal (glassmacs-menu-effective-key-description
                          #'glassmacs-menu-test-command)
                         "C-c C-o")))
      (use-global-map original-global-map))))

(ert-deftest glassmacs-menu-keys-respect-user-override-and-unbound-state ()
  (let ((user-map (make-sparse-keymap))
        (test-global-map (make-sparse-keymap))
        (original-global-map (current-global-map)))
    (define-key test-global-map (kbd "s-o") #'glassmacs-menu-test-command)
    (with-temp-buffer
      (use-global-map test-global-map)
      (use-local-map user-map)
      (define-key user-map (kbd "C-c o") #'glassmacs-menu-test-command)
      (should (equal (glassmacs-menu-effective-key-description
                      #'glassmacs-menu-test-command)
                     "C-c o"))
      (define-key user-map (kbd "C-c o") nil)
      (define-key test-global-map (kbd "s-o") nil)
      (should (equal (glassmacs-menu-effective-key-description
                      #'glassmacs-menu-test-command)
                     ""))
      (use-global-map original-global-map))))

(ert-deftest glassmacs-menu-keys-refresh-without-touching-upstream-menus ()
  (let ((glassmacs-menu (make-sparse-keymap "Glassmacs"))
        (upstream-menu (make-sparse-keymap "File"))
        (test-global-map (make-sparse-keymap))
        (original-global-map (current-global-map)))
    (define-key glassmacs-menu [open]
      '(menu-item "Open" glassmacs-menu-test-command :keys "stale"))
    (define-key upstream-menu [other]
      '(menu-item "Other" glassmacs-menu-test-command :keys "upstream"))
    (define-key test-global-map (kbd "s-o") #'glassmacs-menu-test-command)
    (with-temp-buffer
      (use-global-map test-global-map)
      (glassmacs-menu-install-dynamic-keys glassmacs-menu)
      (let* ((item (glassmacs-menu--raw-binding glassmacs-menu 'open))
             (keys (plist-get (nthcdr 3 item) :keys)))
        (should (functionp keys))
        (should (equal (funcall keys) "s-o"))
        (define-key test-global-map (kbd "s-o") nil)
        (should (equal (funcall keys) "")))
      (should (equal (plist-get
                      (nthcdr 3 (glassmacs-menu--raw-binding upstream-menu 'other))
                      :keys)
                     "upstream"))
      (use-global-map original-global-map))))

(ert-deftest glassmacs-menu-command-field-unwraps-emacs-command-form ()
  (should (eq (glassmacs-menu--command-from-item
               '(command . glassmacs-menu-test-command))
              #'glassmacs-menu-test-command))
  (should (eq (glassmacs-menu--command-from-item
               '((command . glassmacs-menu-test-command)))
              #'glassmacs-menu-test-command))
  (should (eq (glassmacs-menu--command-from-item
               '(((command . glassmacs-menu-test-command))))
              #'glassmacs-menu-test-command))
  (should (eq (glassmacs-menu--command-from-item
               #'glassmacs-menu-test-command)
              #'glassmacs-menu-test-command)))

(ert-deftest glassmacs-menu-keeps-ess-mode-bindings-authoritative ()
  (unless (locate-library "ess-r-mode")
    (ert-skip "ESS is not installed"))
  (require 'ess-r-mode)
  (with-temp-buffer
    (ess-r-mode)
    (let* ((region-binding (key-binding (kbd "C-c C-r")))
           (region-command (glassmacs-menu--command-from-item region-binding))
           (menu (make-sparse-keymap "Glassmacs test")))
      (define-key menu [run-region]
        '(menu-item "Run Region" ess-eval-region))
      (glassmacs-menu-install-dynamic-keys menu)
      (should (eq (key-binding (kbd "C-c C-r")) region-binding))
      (let ((expected (car (where-is-internal region-command
                                             (current-active-maps)))))
        (should expected)
        (should (equal
                 (funcall (plist-get
                           (nthcdr 3 (glassmacs-menu--raw-binding menu 'run-region))
                           :keys))
                 (key-description expected)))))))

(ert-deftest glassmacs-workflows-menu-preserves-upstream-menus ()
  (let ((file-menu (lookup-key global-map [menu-bar file]))
        (tools-menu (lookup-key global-map [menu-bar tools])))
    (glassmacs-menu-install-workflows)
    (should (eq file-menu (lookup-key global-map [menu-bar file])))
    (should (eq tools-menu (lookup-key global-map [menu-bar tools])))
    (should (eq (lookup-key glassmacs-workflows-menu [connections saved])
                'glassmacs-remote-connections))
    (should (eq (lookup-key glassmacs-workflows-menu [sessions])
                'glassmacs-diagnostics-r-sessions))
    (should-not (glassmacs-diagnostics-menu-problems))))

(ert-deftest glassmacs-preferences-display-does-not-connect ()
  (cl-letf (((symbol-function 'glassmacs-menu-display-utility) #'ignore)
            ((symbol-function 'find-file) (lambda (&rest _) (error "Unexpected file access")))
            ((symbol-function 'shell) (lambda (&rest _) (error "Unexpected shell"))))
    (unwind-protect
        (progn
          (glassmacs-preferences)
          (with-current-buffer "*Glassmacs Preferences*"
            (should (assq 'glassmacs-keyboard-profile glassmacs-preferences--widgets))
            (should (search-forward "Advanced: all Emacs Customize" nil t))))
      (when (get-buffer "*Glassmacs Preferences*")
        (kill-buffer "*Glassmacs Preferences*")))))

(ert-deftest glassmacs-preferences-category-buttons-open-their-own-groups ()
  (let (opened)
    (cl-letf (((symbol-function 'glassmacs-menu-display-utility) #'ignore)
              ((symbol-function 'glassmacs-open-preferences-group)
               (lambda (group) (push group opened))))
      (unwind-protect
          (progn
            (glassmacs-preferences)
            (with-current-buffer "*Glassmacs Preferences*"
              (setq-local case-fold-search nil)
              (dolist (category glassmacs-preferences--categories)
                (should (get (cadr category) 'custom-group))
                (goto-char (point-min))
                (search-forward (car category))
                (widget-apply (widget-at (1- (point))) :action)))
            (should (equal (nreverse opened)
                           (mapcar #'cadr glassmacs-preferences--categories))))
        (when (get-buffer "*Glassmacs Preferences*")
          (kill-buffer "*Glassmacs Preferences*"))))))

(ert-deftest glassmacs-preferences-edit-save-and-preserve-unsaved-fields ()
  (let ((glassmacs-keyboard-profile 'traditional-emacs)
          (glassmacs-r-executable nil)
          (custom-file "/tmp/glassmacs-test-custom.el")
          (user-init-file "/tmp/glassmacs-test-init.el")
          saved)
    (cl-letf (((symbol-function 'glassmacs-menu-display-utility) #'ignore)
                ((symbol-function 'customize-save-variable)
                 (lambda (symbol value &rest _)
                   (push (cons symbol value) saved)
                   (set-default symbol value))))
        (unwind-protect
            (progn
              (glassmacs-preferences)
              (with-current-buffer "*Glassmacs Preferences*"
                (let ((profile (alist-get 'glassmacs-keyboard-profile
                                          glassmacs-preferences--widgets))
                      (r-path (alist-get 'glassmacs-r-executable
                                         glassmacs-preferences--widgets)))
                  (widget-value-set profile 'glassmacs-hybrid)
                  (widget-value-set r-path "/usr/local/bin/R")
                  (goto-char (point-min))
                  (search-forward "Keyboard profile")
                  (search-forward "Save")
                  (widget-apply (widget-at (1- (point))) :action)
                  (should (equal saved '((glassmacs-keyboard-profile . glassmacs-hybrid))))
                  (should (equal (widget-value r-path) "/usr/local/bin/R"))
                  (glassmacs-preferences)
                  (should (equal (widget-value r-path) "/usr/local/bin/R"))
                  (setq glassmacs-r-executable "/different/R")
                  (should-error (glassmacs-preferences--save-field r-path) :type 'user-error)
                  (should (equal (widget-value r-path) "/usr/local/bin/R")))))
          (when (get-buffer "*Glassmacs Preferences*")
            (kill-buffer "*Glassmacs Preferences*"))))))

(ert-deftest glassmacs-preferences-field-save-survives-a-new-emacs ()
  (let* ((directory (make-temp-file "glassmacs-pref-form-" t))
         (custom-file (expand-file-name "custom.el" directory))
         (user-init-file custom-file)
         (previous-r (default-value 'glassmacs-r-executable))
         (glassmacs-r-executable nil)
         (properties (mapcar (lambda (property)
                                 (cons property (copy-tree
                                                 (get 'glassmacs-r-executable property))))
                               '(saved-value theme-value customized-value))))
    (unwind-protect
        (cl-letf (((symbol-function 'glassmacs-menu-display-utility) #'ignore))
            (glassmacs-preferences)
            (with-current-buffer "*Glassmacs Preferences*"
              (let ((field (alist-get 'glassmacs-r-executable glassmacs-preferences--widgets)))
                (widget-value-set field "/opt/example/R")
                (glassmacs-preferences--save-field field)))
            (let ((process-environment (copy-sequence process-environment)))
              (setenv "GLASSMACS_HOME" directory)
              (with-temp-buffer
                (should (zerop
                         (call-process (expand-file-name invocation-name invocation-directory)
                                       nil t nil "-Q" "--batch"
                                       "-l" (expand-file-name "init.el" glassmacs-root)
                                       "--eval" "(prin1 glassmacs-r-executable)")))
                (goto-char (point-min))
                (should (search-forward "\"/opt/example/R\"" nil t)))))
      (when (get-buffer "*Glassmacs Preferences*")
        (kill-buffer "*Glassmacs Preferences*"))
      (when-let ((buffer (get-file-buffer custom-file))) (kill-buffer buffer))
      (dolist (property properties) (put 'glassmacs-r-executable (car property) (cdr property)))
      ;; Restore the process-wide variable and ESS override, not just its
      ;; Custom metadata: real R integration tests run in this same process.
      (glassmacs-r--set-executable 'glassmacs-r-executable previous-r)
      (delete-directory directory t))))

(ert-deftest glassmacs-preferences-field-save-failure-restores-value-and-custom-state ()
  (let* ((glassmacs-r-executable nil)
         (custom-file "/tmp/glassmacs-test-custom.el")
         (user-init-file "/tmp/glassmacs-test-init.el")
         (properties (mapcar (lambda (property)
                               (cons property (copy-tree
                                               (get 'glassmacs-r-executable property))))
                             '(saved-value theme-value customized-value))))
    (cl-letf (((symbol-function 'glassmacs-menu-display-utility) #'ignore)
              ((symbol-function 'custom-save-all)
               (lambda () (error "Cannot write preferences"))))
      (unwind-protect
          (progn
            (glassmacs-preferences)
            (with-current-buffer "*Glassmacs Preferences*"
              (let ((field (alist-get 'glassmacs-r-executable glassmacs-preferences--widgets)))
                (widget-value-set field "/new/R")
                (should-error (glassmacs-preferences--save-field field))
                (should-not glassmacs-r-executable)
                (should (equal (widget-value field) "/new/R"))
                (dolist (property properties)
                  (should (equal (get 'glassmacs-r-executable (car property))
                                 (cdr property)))))))
        (when (get-buffer "*Glassmacs Preferences*")
          (kill-buffer "*Glassmacs Preferences*"))))))

(defmacro glassmacs-test-with-loaded-ess (program &rest body)
  "Run BODY with a simulated loaded ESS whose program is PROGRAM."
  (declare (indent 1))
  `(let ((had-program (default-boundp 'inferior-ess-r-program))
         (old-program (and (default-boundp 'inferior-ess-r-program)
                           (default-value 'inferior-ess-r-program)))
         (original-featurep (symbol-function 'featurep)))
     (unwind-protect
         (progn
           (set-default 'inferior-ess-r-program ,program)
           (cl-letf (((symbol-function 'featurep)
                      (lambda (feature &optional subfeature)
                        (if (eq feature 'ess-r-mode)
                            t
                          (funcall original-featurep feature subfeature)))))
             ,@body))
       (if had-program
           (set-default 'inferior-ess-r-program old-program)
         (makunbound 'inferior-ess-r-program)))))

(ert-deftest glassmacs-preferences-r-executable-updates-loaded-ess-and-reset ()
  (glassmacs-test-with-loaded-ess "R"
   (let ((glassmacs-r-executable nil)
        (glassmacs-r--ess-previous-program nil)
        (glassmacs-r--ess-applied-program nil)
        (custom-file "/tmp/glassmacs-test-custom.el")
        (user-init-file "/tmp/glassmacs-test-init.el")
        seen checked)
    (cl-letf (((symbol-function 'glassmacs-menu-display-utility) #'ignore)
              ((symbol-function 'customize-save-variable)
               (lambda (symbol value &rest _)
                 (funcall (get symbol 'custom-set) symbol value)))
              ((symbol-function 'locate-library) (lambda (&rest _) "/tmp/ess-site.el"))
              ((symbol-function 'executable-find)
               (lambda (program &rest _) (push program checked) "/tmp/R"))
              ((symbol-function 'call-interactively)
               (lambda (&rest _)
                 (push (default-value 'inferior-ess-r-program) seen)
                 (user-error "Test stops before launching R"))))
      (unwind-protect
          (progn
            (glassmacs-preferences)
            (with-current-buffer "*Glassmacs Preferences*"
              (let ((field (alist-get 'glassmacs-r-executable
                                      glassmacs-preferences--widgets)))
                (widget-value-set field "/opt/other/R")
                (glassmacs-preferences--save-field field)
                (should-error (glassmacs-r-start-session) :type 'user-error)
                (widget-value-set field "")
                (glassmacs-preferences--save-field field)
                (should-error (glassmacs-r-start-session) :type 'user-error)
                (should (equal (nreverse checked) '("/opt/other/R" "R")))
                (should (equal (nreverse seen) '("/opt/other/R" "R"))))))
        (when (get-buffer "*Glassmacs Preferences*")
          (kill-buffer "*Glassmacs Preferences*")))))))

(ert-deftest glassmacs-r-executable-override-preserves-independent-ess-setting ()
  (glassmacs-test-with-loaded-ess "/custom/R"
   (let ((glassmacs-r-executable "/saved/R")
        (glassmacs-r--ess-previous-program nil)
        (glassmacs-r--ess-applied-program nil))
    (glassmacs-r--configure-ess)
    (should (equal (default-value 'inferior-ess-r-program) "/saved/R"))
    (glassmacs-r--set-executable 'glassmacs-r-executable nil)
    (should (equal (default-value 'inferior-ess-r-program) "/custom/R"))
    (glassmacs-r--set-executable 'glassmacs-r-executable "/another/R")
    (set-default 'inferior-ess-r-program "/independent/R")
    (glassmacs-r--set-executable 'glassmacs-r-executable nil)
    (should (equal (default-value 'inferior-ess-r-program) "/independent/R")))))

(ert-deftest glassmacs-preferences-r-executable-failed-save-restores-ess ()
  (glassmacs-test-with-loaded-ess "R"
    (let ((glassmacs-r-executable nil)
          (glassmacs-r--ess-previous-program nil)
          (glassmacs-r--ess-applied-program nil)
          (custom-file "/tmp/glassmacs-test-custom.el")
          (user-init-file "/tmp/glassmacs-test-init.el"))
      (glassmacs-r--set-executable 'glassmacs-r-executable "/original/R")
      (cl-letf (((symbol-function 'glassmacs-menu-display-utility) #'ignore)
                ((symbol-function 'customize-save-variable)
                 (lambda (symbol value &rest _)
                   (funcall (get symbol 'custom-set) symbol value)
                   (error "Simulated save failure"))))
        (unwind-protect
            (progn
              (glassmacs-preferences)
              (with-current-buffer "*Glassmacs Preferences*"
                (let ((field (alist-get 'glassmacs-r-executable
                                        glassmacs-preferences--widgets)))
                  (widget-value-set field "/other/R")
                  (should-error (glassmacs-preferences--save-field field))
                  (should (equal glassmacs-r-executable "/original/R"))
                  (should (equal (default-value 'inferior-ess-r-program) "/original/R"))
                  (glassmacs-r--set-executable 'glassmacs-r-executable nil)
                  (should (equal (default-value 'inferior-ess-r-program) "R")))))
          (when (get-buffer "*Glassmacs Preferences*")
            (kill-buffer "*Glassmacs Preferences*")))))))

(ert-deftest glassmacs-utilities-preserve-originating-document-window ()
  (save-window-excursion
    (let ((source (generate-new-buffer " *utility source*")))
        (unwind-protect
            (progn
              (delete-other-windows)
              (switch-to-buffer source)
              (let ((origin (selected-window)))
                (dolist (command '(glassmacs-preferences
                                   glassmacs-remote-connections
                                   glassmacs-remote-edit-connection
                                   glassmacs-diagnostics-r-sessions))
                  (select-window origin)
                  (delete-other-windows)
                  (funcall command)
                  (should (eq (window-buffer origin) source))
                  (should-not (eq (selected-window) origin)))))
          (when (get-buffer "*Glassmacs Preferences*")
            (kill-buffer "*Glassmacs Preferences*"))
          (dolist (name '("*Glassmacs Connections*" "*Glassmacs Connection Editor*"
                          "*Glassmacs R Health*"))
            (when (get-buffer name) (kill-buffer name)))
          (kill-buffer source)))))

(ert-deftest glassmacs-preferences-persistence-does-not-poison-real-r ()
  "A saved R preference must not remain in the parent Emacs process."
  (let ((initial (default-value 'glassmacs-r-executable))
        (initial-ess (and (boundp 'inferior-ess-r-program)
                          (default-value 'inferior-ess-r-program))))
    (unwind-protect
        (progn
          (glassmacs-preferences-field-save-survives-a-new-emacs)
          (should (equal (default-value 'glassmacs-r-executable) initial))
          (when (boundp 'inferior-ess-r-program)
            (should (equal (default-value 'inferior-ess-r-program)
                           initial-ess))))
      (glassmacs-r--set-executable 'glassmacs-r-executable initial))))

(ert-deftest glassmacs-utilities-use-local-directories-from-remote-documents ()
  (require 'tramp)
  (cl-letf (((symbol-function 'glassmacs-menu-display-utility) #'ignore)
              ((symbol-function 'tramp-maybe-open-connection)
               (lambda (&rest _) (error "Unexpected remote connection"))))
    (unwind-protect
          (with-temp-buffer
            (setq default-directory "/ssh:source-host:/work/"
                  buffer-file-name "/ssh:source-host:/work/source.R")
            (glassmacs-preferences)
            (glassmacs-remote-connections)
            (glassmacs-remote-edit-connection)
            (glassmacs-diagnostics-r-sessions)
            (dolist (name '("*Glassmacs Preferences*" "*Glassmacs Connections*"
                            "*Glassmacs Connection Editor*" "*Glassmacs R Health*"))
              (should-not (file-remote-p
                           (buffer-local-value 'default-directory (get-buffer name))))))
      (dolist (name '("*Glassmacs Preferences*" "*Glassmacs Connections*"
                        "*Glassmacs Connection Editor*" "*Glassmacs R Health*"))
          (when (get-buffer name) (kill-buffer name))))))

(provide 'test-glassmacs-menu)
;;; test-glassmacs-menu.el ends here
