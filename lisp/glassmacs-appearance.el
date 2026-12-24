;;; glassmacs-appearance.el --- Glassmacs light and dark themes -*- lexical-binding: t; -*-

(require 'cl-lib)

(deftheme glassmacs-dark "A readable dark theme for scientific programming.")
(custom-theme-set-faces
 'glassmacs-dark
 '(default ((t (:foreground "#e6e6e6" :background "#20242b"))))
 '(cursor ((t (:background "#f0c674"))))
 '(region ((t (:background "#3e5368"))))
 '(highlight ((t (:background "#343b46"))))
 '(fringe ((t (:background "#20242b" :foreground "#7b8491"))))
 '(link ((t (:foreground "#81a2be" :underline t))))
 '(match ((t (:background "#4b5632" :foreground "#e6e6e6"))))
 '(show-paren-match ((t (:background "#46545f" :weight bold))))
 '(font-lock-builtin-face ((t (:foreground "#b294bb"))))
 '(font-lock-comment-face ((t (:foreground "#8b949e" :slant italic))))
 '(font-lock-constant-face ((t (:foreground "#de935f"))))
 '(font-lock-function-name-face ((t (:foreground "#81a2be"))))
 '(font-lock-keyword-face ((t (:foreground "#b294bb"))))
 '(font-lock-string-face ((t (:foreground "#b5bd68"))))
 '(font-lock-type-face ((t (:foreground "#8abeb7"))))
 '(font-lock-variable-name-face ((t (:foreground "#f0c674")))))
(provide-theme 'glassmacs-dark)

(deftheme glassmacs-light "A readable light theme for scientific programming.")
(custom-theme-set-faces
 'glassmacs-light
 '(default ((t (:foreground "#263238" :background "#fafafa"))))
 '(cursor ((t (:background "#ad5c00"))))
 '(region ((t (:background "#c9dff0"))))
 '(highlight ((t (:background "#e8edf2"))))
 '(fringe ((t (:background "#f3f5f7" :foreground "#65727e"))))
 '(link ((t (:foreground "#1769aa" :underline t))))
 '(match ((t (:background "#fff0a8" :foreground "#263238"))))
 '(show-paren-match ((t (:background "#d5e8da" :weight bold))))
 '(font-lock-builtin-face ((t (:foreground "#7040a0"))))
 '(font-lock-comment-face ((t (:foreground "#68737d" :slant italic))))
 '(font-lock-constant-face ((t (:foreground "#a04b00"))))
 '(font-lock-function-name-face ((t (:foreground "#075b91"))))
 '(font-lock-keyword-face ((t (:foreground "#7040a0"))))
 '(font-lock-string-face ((t (:foreground "#39733b"))))
 '(font-lock-type-face ((t (:foreground "#006b68"))))
 '(font-lock-variable-name-face ((t (:foreground "#805500")))))
(provide-theme 'glassmacs-light)

(defun glassmacs-load-theme (variant)
  "Load Glassmacs theme VARIANT, either `dark' or `light'."
  (interactive
   (list (intern (completing-read "Glassmacs theme: " '("dark" "light")
                                  nil t))))
  (let ((theme (intern (format "glassmacs-%s" variant))))
    (unless (memq theme '(glassmacs-dark glassmacs-light))
      (user-error "Unknown Glassmacs theme: %s" variant))
    (dolist (enabled custom-enabled-themes)
      (when (memq enabled '(glassmacs-dark glassmacs-light))
        (disable-theme enabled)))
    (enable-theme theme)))

;; System appearance is optional and reads only Apple's appearance setting.
;; Keep Emacs' theme customization authoritative unless the user explicitly
;; selects the system-following mode.  Automatic switches never replace a
;; user-selected third-party theme.
(defgroup glassmacs-appearance nil
  "Optional integration with macOS system appearance."
  :group 'glassmacs)

(defcustom glassmacs-appearance-policy 'manual
  "How Glassmacs follows the macOS Light/Dark appearance.
`manual' leaves all themes alone.  `system' follows macOS using the
built-in Glassmacs themes only when no other theme is active.  `light'
and `dark' select a specific Glassmacs theme.  System appearance
detection is graphical-macOS-only and never changes source text."
  :type '(choice (const :tag "Manual (preserve Emacs themes)" manual)
                 (const :tag "Follow macOS appearance" system)
                 (const :tag "Glassmacs Light" light)
                 (const :tag "Glassmacs Dark" dark))
  :group 'glassmacs-appearance)

(defcustom glassmacs-appearance-poll-interval 15
  "Seconds between system appearance checks while following macOS.
Set to zero to disable polling; appearance can still be refreshed
explicitly with `glassmacs-appearance-refresh'."
  :type '(choice (const :tag "No automatic checks" 0)
                 (integer :tag "Seconds" 1 3600))
  :group 'glassmacs-appearance)

(defvar glassmacs-appearance--timer nil
  "Timer for following appearance changes, or nil.")
(defvar glassmacs-appearance--last-variant nil
  "Most recently observed system appearance.")

(defun glassmacs-appearance--mac-gui-p ()
  "Whether this is a graphical macOS Emacs frame."
  (and (eq system-type 'darwin) (display-graphic-p)))

(defun glassmacs-appearance--system-variant ()
  "Return `dark', `light' or nil using macOS' global preference.
Calls the system `defaults' tool without a shell.  A missing value
normally denotes Light appearance.  Other errors preserve the theme."
  (when (glassmacs-appearance--mac-gui-p)
    (let ((program (or (and (file-executable-p "/usr/bin/defaults")
                            "/usr/bin/defaults")
                       (executable-find "defaults"))))
      (when program
        (with-temp-buffer
          (let ((status (condition-case nil
                            (call-process program nil (current-buffer) nil
                                          "read" "-g" "AppleInterfaceStyle")
                          (file-error nil))))
            (cond
             ((eq status 0)
              (if (string-match-p "\\bDark\\b" (buffer-string))
                  'dark 'light))
             ((and (eq status 1)
                   (string-match-p
                    "does not exist\\|not found"
                    (downcase (buffer-string))))
              'light)
             (t nil))))))))

(defun glassmacs-appearance--glassmacs-themes-only-p ()
  "Whether theme switching would leave custom third-party themes intact."
  (cl-every (lambda (theme)
              (memq theme '(glassmacs-light glassmacs-dark)))
            custom-enabled-themes))

(defun glassmacs-appearance-refresh ()
  "Apply the chosen appearance policy when it is safe to do so.
Return a theme variant when set, or nil if no action was taken."
  (interactive)
  (let ((variant (pcase glassmacs-appearance-policy
                   ('light 'light)
                   ('dark 'dark)
                   ('system (glassmacs-appearance--system-variant))
                   (_ nil))))
    (when (and variant
               (glassmacs-appearance--glassmacs-themes-only-p))
      (let ((theme (intern (format "glassmacs-%s" variant))))
        (unless (and (memq theme custom-enabled-themes)
                     (= (length custom-enabled-themes) 1))
          (glassmacs-load-theme variant)))
      (setq glassmacs-appearance--last-variant variant)
      variant)))

(defun glassmacs-appearance-stop ()
  "Stop monitoring macOS appearance without changing the current theme."
  (interactive)
  (when (timerp glassmacs-appearance--timer)
    (cancel-timer glassmacs-appearance--timer))
  (setq glassmacs-appearance--timer nil))

(defun glassmacs-appearance-initialize ()
  "Enable the explicitly selected appearance behavior, if appropriate."
  (glassmacs-appearance-stop)
  (unless (eq glassmacs-appearance-policy 'manual)
    (glassmacs-appearance-refresh)
    (when (and (eq glassmacs-appearance-policy 'system)
               (glassmacs-appearance--mac-gui-p)
               (> glassmacs-appearance-poll-interval 0))
      (setq glassmacs-appearance--timer
            (run-with-timer glassmacs-appearance-poll-interval
                            glassmacs-appearance-poll-interval
                            #'glassmacs-appearance-refresh)))))

(defun glassmacs-appearance-set-policy (policy)
  "Select appearance POLICY and refresh without overriding third-party themes."
  (interactive
   (list (intern (completing-read
                  "Appearance policy: "
                  '("manual" "system" "light" "dark")
                  nil t nil nil (symbol-name glassmacs-appearance-policy)))))
  (unless (memq policy '(manual system light dark))
    (user-error "Unsupported appearance policy %s" policy))
  (setq glassmacs-appearance-policy policy)
  (glassmacs-appearance-initialize)
  (message "Glassmacs appearance: %s" policy))

(defun glassmacs-appearance-follow-system ()
  "Follow the macOS appearance without replacing third-party themes."
  (interactive)
  (glassmacs-appearance-set-policy 'system))

(defun glassmacs-appearance-use-manual ()
  "Stop automatic changes and retain the currently enabled theme."
  (interactive)
  (glassmacs-appearance-set-policy 'manual))

(defun glassmacs-appearance-use-light ()
  "Select the Glassmacs light appearance when no third-party theme is active."
  (interactive)
  (glassmacs-appearance-set-policy 'light))

(defun glassmacs-appearance-use-dark ()
  "Select the Glassmacs dark appearance when no third-party theme is active."
  (interactive)
  (glassmacs-appearance-set-policy 'dark))

(defgroup glassmacs-window-chrome nil
  "Subtle spacing around native Glassmacs document windows."
  :group 'faces)

(defcustom glassmacs-window-content-inset 10
  "Interior padding in pixels between a graphical frame and its contents.
Set to zero for the original edge-to-edge presentation.  This is an
Emacs internal border, not an operating-system window decoration."
  :type '(integer :tag "Inset (pixels)" 0 40)
  :group 'glassmacs-window-chrome
  :set (lambda (symbol value)
         (set-default symbol value)
         (when (and (eq system-type 'darwin) (integerp value))
           (setf (alist-get 'internal-border-width default-frame-alist) value)
           (dolist (frame (frame-list))
             (when (display-graphic-p frame)
               (set-frame-parameter frame 'internal-border-width value))))))

(defun glassmacs-apply-window-content-inset ()
  "Apply the configured document-window padding on graphical macOS."
  (when (and (eq system-type 'darwin)
             (integerp glassmacs-window-content-inset))
    (setf (alist-get 'internal-border-width default-frame-alist)
          glassmacs-window-content-inset)
    (dolist (frame (frame-list))
      (when (display-graphic-p frame)
        (set-frame-parameter frame 'internal-border-width
                             glassmacs-window-content-inset)))))

(glassmacs-apply-window-content-inset)

(provide 'glassmacs-appearance)
;;; glassmacs-appearance.el ends here
