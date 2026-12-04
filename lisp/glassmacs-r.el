;;; glassmacs-r.el --- R and ESS integration -*- lexical-binding: t; -*-

(require 'glassmacs-packages)

(defgroup glassmacs-r nil
  "R and ESS integration for Glassmacs."
  :group 'glassmacs)

(defvar inferior-ess-r-program)
(defvar glassmacs-r--ess-previous-program nil
  "ESS program in use before the current Glassmacs override.")
(defvar glassmacs-r--ess-applied-program nil
  "Last program applied to ESS by Glassmacs, or nil.")

(defun glassmacs-r--sync-executable (value)
  "Apply executable override VALUE to loaded ESS without starting a process.
When the override is cleared, restore the previous ESS program unless
the user changed it independently while the override was active."
  (when (and (featurep 'ess-r-mode) (boundp 'inferior-ess-r-program))
    (let ((current (default-value 'inferior-ess-r-program)))
      (cond
       (value
        (unless (and glassmacs-r--ess-applied-program
                     (equal current glassmacs-r--ess-applied-program))
          (setq glassmacs-r--ess-previous-program current))
        (set-default 'inferior-ess-r-program value)
        (setq glassmacs-r--ess-applied-program value))
       (glassmacs-r--ess-applied-program
        (when (equal current glassmacs-r--ess-applied-program)
          (set-default 'inferior-ess-r-program glassmacs-r--ess-previous-program))
        (setq glassmacs-r--ess-applied-program nil
              glassmacs-r--ess-previous-program nil))))))

(defun glassmacs-r--set-executable (symbol value)
  "Set SYMBOL to VALUE and update ESS if it is already loaded."
  (set-default symbol value)
  (glassmacs-r--sync-executable value))

(defcustom glassmacs-r-executable nil
  "Optional path or command name for the local R executable.
When nil, use ESS's own setting, normally R discovered on PATH.
Changing this preference affects future R starts, not running sessions.
SSH-hosted sessions use `glassmacs-remote-r-executable' instead."
  :type '(choice (const :tag "Discover on PATH" nil) file)
  :set #'glassmacs-r--set-executable
  :group 'glassmacs-r)

(defvar ess-local-process-name)

(defun glassmacs-r--configure-ess ()
  "Configure ESS without replacing its keymaps."
  (glassmacs-r--sync-executable (default-value 'glassmacs-r-executable)))

(defun glassmacs-r-mode ()
  "Use ESS's R mode when available, otherwise fall back to `fundamental-mode'.
Without ESS, offer once per session to install the optional packages."
  (interactive)
  (cond
   ((fboundp 'ess-r-mode) (ess-r-mode))
   ((fboundp 'R-mode) (R-mode))
   (t (fundamental-mode)
      (glassmacs-packages-offer-installation "R editing (ESS)"))))

(when (locate-library "ess-r-mode")
  (autoload 'ess-r-mode "ess-r-mode" "Major mode for editing R source." t)
  (autoload 'R-mode "ess-r-mode" "Major mode for editing R source." t)
  (autoload 'R "ess-site" "Start an interactive R session." t))

(add-to-list 'auto-mode-alist '("\\.[Rr]\\'" . glassmacs-r-mode))

(with-eval-after-load 'ess-r-mode
  (glassmacs-r--configure-ess))

(defun glassmacs-r-start ()
  "Start an interactive R session with ESS."
  (interactive)
  (unless (locate-library "ess-site")
    (user-error "ESS is unavailable; install the ess package first"))
  (call-interactively (intern "R")))

(defun glassmacs-r--with-target (operation)
  "Invoke OPERATION with the document's linked live ESS process.
An unlinked source prompts for a console and retains the link."
  (unless (fboundp 'glassmacs-r-resolve-source-target)
    (user-error "Glassmacs R session management is unavailable"))
  (let* ((session (glassmacs-r-resolve-source-target))
         (ess-local-process-name (glassmacs-session-name session)))
    (funcall operation)))

(defcustom glassmacs-r-queue-editor-submissions t
  "When non-nil, submit editor commands through the per-session FIFO queue.
This keeps editing responsive while R is busy.  The ESS console retains its
native interactive input; commands typed directly there are not queued."
  :type 'boolean
  :group 'glassmacs-r)

(defun glassmacs-r--send-source (source operation fallback)
  "Send SOURCE with OPERATION metadata, using FALLBACK only when opted out."
  (if glassmacs-r-queue-editor-submissions
      (progn
        (unless (fboundp 'glassmacs-queue-submit)
          (user-error "Glassmacs R execution queue is unavailable"))
        (let ((session (glassmacs-r-resolve-source-target)))
          (glassmacs-queue-submit
           source session (list :buffer (buffer-name) :operation operation))))
    (glassmacs-r--with-target fallback)))

(defun glassmacs-r-send-region (start end)
  "Queue the region START..END for the selected R session."
  (interactive "r")
  (glassmacs-r--send-source
   (buffer-substring-no-properties start end) 'region
   (lambda () (ess-eval-region start end))))

(defun glassmacs-r-send-line ()
  "Queue the current line without blocking while R is executing."
  (interactive)
  (let* ((start (line-beginning-position))
         (end (line-end-position))
         (source (buffer-substring-no-properties start end)))
    (prog1 (glassmacs-r--send-source
            source 'line (lambda () (ess-eval-line)))
      (when (derived-mode-p 'ess-r-mode 'R-mode)
        (forward-line 1)))))

(defun glassmacs-r-send-paragraph ()
  "Queue the R paragraph at point without moving the source cursor."
  (interactive)
  (save-excursion
    (let ((start (progn (backward-paragraph)
                        (skip-chars-forward " \t\n")
                        (point)))
          (end (progn (forward-paragraph) (point))))
      (when (<= end start)
        (user-error "No R paragraph at point"))
      (glassmacs-r--send-source
       (buffer-substring-no-properties start end) 'paragraph
       (lambda () (ess-eval-region start end))))))

(defun glassmacs-r--function-source ()
  "Copy the current R function using ESS's defun navigation.
Signal a user error when the current buffer has no navigable definition."
  (save-excursion
    (condition-case nil
        (let ((end (progn (end-of-defun) (point)))
              (start (progn (beginning-of-defun) (point))))
          (when (<= end start)
            (user-error "No R function at point"))
          (buffer-substring-no-properties start end))
      (error (user-error "No R function at point")))))

(defun glassmacs-r-send-function ()
  "Queue the R function at point, preserving ESS's native opt-out path."
  (interactive)
  (if glassmacs-r-queue-editor-submissions
      (glassmacs-r--send-source
       (glassmacs-r--function-source) 'function
       (lambda () (ess-eval-function)))
    (glassmacs-r--with-target (lambda () (ess-eval-function)))))

(defun glassmacs-r-send-buffer ()
  "Queue the current R source buffer for the selected session."
  (interactive)
  (glassmacs-r--send-source
   (buffer-substring-no-properties (point-min) (point-max)) 'buffer
   (lambda () (ess-eval-buffer))))


;;; Aquamacs-compatible R assignment entry.

(defcustom glassmacs-r-aquamacs-assignment-key t
  "Enable the Aquamacs-style hyphen key in R source buffers.
One hyphen keypress inserts <- in R code.  An immediate second hyphen
changes that pair to a single literal hyphen.  Strings and comments always
receive literal hyphens.  This affects neither R consoles nor other modes.
Turn off the buffer-local minor mode to restore normal literal typing."
  :type 'boolean :group 'glassmacs-r)

(defvar-local glassmacs-r--assignment-pending nil
  "The (END-POSITION . MODIFICATION-TICK) of the last <- insertion.")

(defun glassmacs-r-insert-assignment-or-hyphen ()
  "Insert <- in R code; pressing hyphen immediately again inserts - instead.
Preserve native literal typing inside comments and strings.  Never
perform whitespace cleanup, autocorrection or surrounding text edits."
  (interactive)
  (let* ((pending glassmacs-r--assignment-pending)
         (again (and (eq last-command 'glassmacs-r-insert-assignment-or-hyphen)
                     (consp pending)
                     (= (car pending) (point))
                     (= (cdr pending) (buffer-chars-modified-tick))
                     (>= (- (point) (point-min)) 2)
                     (equal (buffer-substring-no-properties
                             (- (point) 2) (point))
                            "<-")))
         (parse (syntax-ppss)))
    (setq glassmacs-r--assignment-pending nil)
    (cond
     (again
      (delete-region (- (point) 2) (point))
      (insert "-"))
     ((or (nth 3 parse) (nth 4 parse) (eq (char-before) ?<))
      (insert "-"))
     (t
      (insert "<-")
      (setq glassmacs-r--assignment-pending
            (cons (point) (buffer-chars-modified-tick)))))))

;; Respect delete-selection-mode without overriding ESS's keymap globally.
(put 'glassmacs-r-insert-assignment-or-hyphen 'delete-selection t)

(defun glassmacs-r-insert-assignment ()
  "Insert an R <- operator explicitly from a native menu."
  (interactive)
  (insert "<-"))
(put 'glassmacs-r-insert-assignment 'delete-selection t)
(defvar glassmacs-r-assignment-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "-") #'glassmacs-r-insert-assignment-or-hyphen)
    map)
  "One-key assignment operator in source buffers only.")

(define-minor-mode glassmacs-r-assignment-mode
  "Aquamacs-style <- entry for R source, switchable in each buffer.
Press - once for <-; press - again immediately for a literal -.
Normal hyphen entry is preserved in strings and comments."
  :init-value nil :lighter "" :keymap glassmacs-r-assignment-mode-map
  (setq glassmacs-r--assignment-pending nil))

(defun glassmacs-r--maybe-enable-assignment ()
  "Apply the R-specific default without changing console/keymaps globally."
  (when (and glassmacs-r-aquamacs-assignment-key
             (derived-mode-p 'ess-r-mode 'R-mode)
             (not (derived-mode-p 'inferior-ess-r-mode)))
    (glassmacs-r-assignment-mode 1)))

(add-hook 'ess-r-mode-hook #'glassmacs-r--maybe-enable-assignment)
(add-hook 'R-mode-hook #'glassmacs-r--maybe-enable-assignment)

(provide 'glassmacs-r)
;;; glassmacs-r.el ends here
