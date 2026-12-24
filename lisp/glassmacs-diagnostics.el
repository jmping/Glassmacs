;;; glassmacs-diagnostics.el --- Local Glassmacs diagnostics -*- lexical-binding: t; -*-

;; `glassmacs-diagnostics' reports what Glassmacs found on this machine.
;; `glassmacs-self-check' runs the acceptance checks that can be made from
;; inside a running Glassmacs (see docs/acceptance-matrix.md), so that a
;; maintainer can run them on any Mac; the GUI acceptance harness in CI
;; (scripts/macos-gui-acceptance) runs the same checks against the packaged
;; app.  Neither runs R or other programs, changes files or settings, or
;; touches the clipboard.

(require 'cl-lib)
(require 'subr-x)
(require 'tabulated-list)
(require 'button)
(require 'glassmacs-menu)

(defvar-local glassmacs-diagnostics-r-session-source nil
  "Source buffer from which the R session manager was opened.")

(defun glassmacs-diagnostics-r-session-summary ()
  "Return a read-only summary of registered local R sessions.
Do not include command text, process output, paths, or environment values."
  (if (not (require 'glassmacs-sessions nil t))
      "R sessions: session support unavailable\n"
    (let ((live 0) (paused 0) (pending 0) (held 0) (running 0))
      (dolist (session (glassmacs-sessions-live))
        (cl-incf live)
        (when (glassmacs-session-paused session)
          (cl-incf paused))
        (let ((entries (glassmacs-queue-pending session)))
          (cl-incf pending (length entries))
          (cl-incf held (cl-count-if #'glassmacs-entry-held entries)))
        (when (glassmacs-queue-running session)
          (cl-incf running)))
      (concat
       (format "R sessions: %d live, %d paused; commands: %d running, %d pending (%d held)\n"
               live paused running pending held)
       (when (> (+ paused held) 0)
         "Queue needs attention: use R > Show R Queue… to inspect, then Resume Queue when appropriate.\n")))))


;;; Read-only per-session R health overview.

(defun glassmacs-diagnostics-r-session-rows ()
  "Return tabulated status rows for live R sessions."
  (when (require 'glassmacs-sessions nil t)
    (mapcar
     (lambda (session)
       (let* ((pending (glassmacs-queue-pending session))
              (held (cl-count-if #'glassmacs-entry-held pending))
              (process (glassmacs-session-process session))
              (activity (cond ((glassmacs-queue-running session) "running")
                              ((and process (glassmacs-sessions--process-busy-p process))
                               "busy")
                              ((glassmacs-sessions-ready-p session) "idle")
                              (t "waiting"))))
         (list (glassmacs-session-id session)
               (vector (format "%s @ %s" (glassmacs-session-id session)
                               (glassmacs-remote-execution-label
                                (glassmacs-r-session-execution-identity session)))
                       activity
                       (if (glassmacs-session-paused session) "paused" "active")
                       (number-to-string (length pending))
                       (number-to-string held)
                       (or (glassmacs-session-display-label session) "")))))
     (glassmacs-sessions-live))))

(defun glassmacs-diagnostics-r-session--source-summary ()
  "Describe the originating document and its explicit target, without I/O."
  (let ((source glassmacs-diagnostics-r-session-source))
    (if (not (buffer-live-p source))
        "Originating document: none (open the manager from a document to link it)\n"
      (with-current-buffer source
        (let* ((file buffer-file-name)
               (directory (and file (file-name-directory file)))
               (target glassmacs-r-target-session)
               (session (and target (glassmacs-sessions-find target))))
          (format "Document: %s\nDocument host: %s\nDocument directory: %s\nLinked R target: %s%s\n"
                  (or file "(unsaved)")
                  (glassmacs-r--host-description directory)
                  (or directory "(unknown)")
                  (or target "(none)")
                  (if (and target (not (memq session (glassmacs-sessions-live))))
                      " (not live)" "")))))))

(defun glassmacs-diagnostics-r-session--button-action (id action)
  "Perform ACTION on the exact live session ID associated with a row."
  (let ((session (glassmacs-sessions-find id)))
    (unless (and session (memq session (glassmacs-sessions-live)))
      (user-error "R session %s is no longer live" id))
    (pcase action
      ('console
       (let ((buffer (glassmacs-session-buffer session)))
         (unless (buffer-live-p buffer) (user-error "The R console no longer exists"))
         (glassmacs-r-display-console buffer)))
      ('queue (glassmacs-r-show-queue session))
      ('link (glassmacs-diagnostics-r-session--link session))
      ('rename (glassmacs-diagnostics-r-session--rename session))
      ('terminate (glassmacs-r-terminate-session session)))
    (when (memq action '(link rename terminate))
      (glassmacs-diagnostics-r-session-refresh))))

(defun glassmacs-diagnostics-r-session-refresh ()
  "Refresh the R health overview from current in-memory session state."
  (interactive)
  (unless (derived-mode-p 'glassmacs-diagnostics-r-sessions-mode)
    (user-error "Not in the R session health overview"))
  (glassmacs-sessions-refresh)
  (let ((inhibit-read-only t)
        (manager (current-buffer))
        (selected (tabulated-list-get-id))
        selected-position)
    (erase-buffer)
    (insert (glassmacs-diagnostics-r-session--source-summary)
            "\nConsole location is Emacs's directory, not R's getwd(). "
            "Remote R is not established by this view.\n\n")
    (dolist (row (glassmacs-diagnostics-r-session-rows))
      (let* ((id (car row))
             (values (cadr row))
             (session (glassmacs-sessions-find id))
             (directory (glassmacs-sessions--console-directory session))
             (start (point)))
        (when (equal id selected) (setq selected-position start))
        (insert (format "%s  %s  %s  pending:%s  held:%s  %s\n"
                        (aref values 0) (aref values 1) (aref values 2)
                        (aref values 3) (aref values 4) (aref values 5)))
        (insert (format "  Console host: %s\n  Console directory: %s\n  "
                        (glassmacs-r--host-description directory)
                        (or directory "(unknown)")))
        (dolist (action '((console . "Console") (queue . "Queue")
                          (link . "Link") (rename . "Rename")
                          (terminate . "Terminate")))
          (insert-text-button
           (format "[%s]" (cdr action))
           'follow-link t
           'action (let ((id id) (operation (car action)))
                     (lambda (_)
                       (with-current-buffer manager
                         (glassmacs-diagnostics-r-session--button-action id operation)))))
          (insert " "))
        (insert "\n\n")
        (put-text-property start (point) 'tabulated-list-id id)))
    (goto-char (or selected-position (point-min)))))

(defun glassmacs-diagnostics-r-session-at-point ()
  "Resolve the live R session on the current overview row."
  (let* ((id (tabulated-list-get-id))
         (session (and id (glassmacs-sessions-find id))))
    (unless (and session (memq session (glassmacs-sessions-live)))
      (user-error "Select a live R session row"))
    session))

(defun glassmacs-diagnostics-r-session-open-queue ()
  "Open the queue inspector for the selected R session."
  (interactive)
  (let ((session (glassmacs-diagnostics-r-session-at-point)))
    (require 'glassmacs-r-queue)
    (glassmacs-r-show-queue session)))

(defun glassmacs-diagnostics-r-session-open-console ()
  "Open the console for the selected R session."
  (interactive)
  (let* ((session (glassmacs-diagnostics-r-session-at-point))
         (buffer (glassmacs-session-buffer session)))
    (unless (buffer-live-p buffer)
      (user-error "The selected R console buffer no longer exists"))
    (glassmacs-r-display-console buffer)))

(defun glassmacs-diagnostics-r-session--link (session)
  "Link the manager's originating document to SESSION."
  (let ((source glassmacs-diagnostics-r-session-source))
    (unless (and (buffer-live-p source)
                 (buffer-local-value 'buffer-file-name source))
      (user-error "Open the session manager from a source document to link it"))
    (with-current-buffer source
      (glassmacs-r-select-session (glassmacs-session-id session)))))

(defun glassmacs-diagnostics-r-session-link-source ()
  "Link the originating document to the selected live session."
  (interactive)
  (glassmacs-diagnostics-r-session--link (glassmacs-diagnostics-r-session-at-point))
  (glassmacs-diagnostics-r-session-refresh))

(defun glassmacs-diagnostics-r-session--rename (session)
  "Prompt for a label for SESSION."
  (let ((label (read-string "R console label (empty clears): "
                            (or (glassmacs-session-display-label session) ""))))
    (glassmacs-r-rename-console session label)))

(defun glassmacs-diagnostics-r-session-rename ()
  "Rename the selected R console without changing its identity."
  (interactive)
  (glassmacs-diagnostics-r-session--rename (glassmacs-diagnostics-r-session-at-point))
  (glassmacs-diagnostics-r-session-refresh))

(defun glassmacs-diagnostics-r-session-terminate ()
  "Ask before terminating the selected R session."
  (interactive)
  (glassmacs-r-terminate-session (glassmacs-diagnostics-r-session-at-point))
  (glassmacs-diagnostics-r-session-refresh))

(defvar glassmacs-diagnostics-r-sessions-mode-map
  (let ((map (make-sparse-keymap)))
    (set-keymap-parent map special-mode-map)
    (define-key map (kbd "g") #'glassmacs-diagnostics-r-session-refresh)
    (define-key map (kbd "RET") #'glassmacs-diagnostics-r-session-open-queue)
    (define-key map (kbd "c") #'glassmacs-diagnostics-r-session-open-console)
    (define-key map (kbd "l") #'glassmacs-diagnostics-r-session-link-source)
    (define-key map (kbd "r") #'glassmacs-diagnostics-r-session-rename)
    (define-key map (kbd "k") #'glassmacs-diagnostics-r-session-terminate)
    (define-key map (kbd "q") #'quit-window)
    (let ((menu (make-sparse-keymap "Session")))
      (define-key menu [refresh] '(menu-item "Refresh" glassmacs-diagnostics-r-session-refresh))
      (define-key menu [terminate] '(menu-item "Terminate Session…" glassmacs-diagnostics-r-session-terminate))
      (define-key menu [rename] '(menu-item "Rename Console…" glassmacs-diagnostics-r-session-rename))
      (define-key menu [link] '(menu-item "Link Originating Document" glassmacs-diagnostics-r-session-link-source))
      (define-key menu [queue] '(menu-item "Show Queue" glassmacs-diagnostics-r-session-open-queue))
      (define-key menu [console] '(menu-item "Show Console" glassmacs-diagnostics-r-session-open-console))
      (define-key map [menu-bar glassmacs-session-manager] (cons "Session" menu)))
    map)
  "Keymap for the R session health overview.")

(define-derived-mode glassmacs-diagnostics-r-sessions-mode special-mode
  "R-Health"
  "Manage selected live R sessions using the Session menu or keyboard."
  (setq-local revert-buffer-function
              (lambda (&rest _) (glassmacs-diagnostics-r-session-refresh))))

(defun glassmacs-diagnostics-r-sessions ()
  "Manage live R sessions without displaying command source or output.
The originating file buffer can be explicitly linked to a selected session."
  (interactive)
  (let* ((base (or (buffer-base-buffer) (current-buffer)))
         (source (and (buffer-local-value 'buffer-file-name base) base))
        (buffer (get-buffer-create "*Glassmacs R Health*")))
    (with-current-buffer buffer
      ;; Mode hooks may inspect the current directory (ESS package support,
      ;; for example).  Establish a local directory before changing modes:
      ;; a remote source must never trigger SSH merely by opening R Health.
      (setq-local default-directory (file-name-as-directory
                                     (expand-file-name "~")))
      (glassmacs-diagnostics-r-sessions-mode)
      (setq-local default-directory (file-name-as-directory
                                     (expand-file-name "~")))
      (setq-local glassmacs-diagnostics-r-session-source source)
      (glassmacs-diagnostics-r-session-refresh))
    (glassmacs-menu-display-utility buffer)))

;; EP-01: report observed runtime capabilities, not release certification.
(defun glassmacs-build-capabilities ()
  "Return an alist of runtime observations without paths or environment data.
No compiler, external program, network operation or GUI probe is run.
An available API is not evidence of a successful end-to-end workflow."
  (let ((features (split-string (or system-configuration-features "") " " t)))
    (cl-labels ((probe (fn &rest args)
                  (if (not (fboundp fn)) "unavailable"
                    (condition-case nil
                        (if (apply fn args) "available" "unavailable")
                      (error "probe-error"))))
                (flag (name)
                  (if (member name features) "advertised" "not-advertised")))
      (list
       (cons 'emacs-version emacs-version)
       (cons 'system-type (symbol-name system-type))
       (cons 'architecture (car (split-string system-configuration "-")))
       (cons 'window-system (if window-system (symbol-name window-system) "none"))
       (cons 'build-features (sort (copy-sequence features) #'string-lessp))
       (cons 'native-compilation (probe 'native-comp-available-p))
       (cons 'native-jit (if (bound-and-true-p native-comp-jit-compilation) "enabled" "disabled"))
       (cons 'native-trampolines (if (bound-and-true-p native-comp-enable-subr-trampolines) "enabled" "disabled"))
       (cons 'tree-sitter (probe 'treesit-available-p))
       (cons 'sqlite (probe 'sqlite-available-p))
       (cons 'gnutls (probe 'gnutls-available-p))
       (cons 'svg (flag "RSVG"))
       (cons 'xml (flag "LIBXML2"))
       (cons 'json (if (fboundp 'json-parse-string) "api-present" "unavailable"))
       (cons 'dynamic-modules (if (fboundp 'module-load) "api-present" "unavailable"))
       (cons 'xwidgets (flag "XWIDGETS"))
       (cons 'system-appearance-hook (if (boundp 'ns-system-appearance-change-functions) "api-present" "unavailable"))
       (cons 'color-management (flag "LCMS2"))))))

(defun glassmacs-build-capabilities-json ()
  "Return the runtime capability inventory as JSON, suitable for batch output."
  (require 'json)
  (let ((json-encoding-pretty-print t))
    (json-encode (mapcar (lambda (entry)
                           (if (eq (car entry) 'build-features)
                               (cons (car entry) (vconcat (cdr entry)))
                             entry))
                         (glassmacs-build-capabilities)))))

(defun glassmacs-show-build-capabilities ()
  "Display a read-only runtime capability inventory."
  (interactive)
  (let ((buffer (get-buffer-create "*Glassmacs Build Capabilities*")))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (glassmacs-build-capabilities-json) "\n")
        (special-mode)))
    (display-buffer buffer)))

(defun glassmacs-diagnostics ()
  "Display local startup and optional R/ESS availability information."
  (interactive)
  (let ((buffer (get-buffer-create "*Glassmacs Diagnostics*")))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert
         (format "Glassmacs diagnostics\n\nEmacs: %s\nOperating system: %s\nWindow system: %s\nGlassmacs home: %s\n\n"
                 emacs-version system-type
                 (if (display-graphic-p) (or window-system "graphical") "terminal")
                 glassmacs-home)
         (format "Shell environment: %s\n"
                 (if (boundp 'glassmacs-environment-status)
                     glassmacs-environment-status
                   "unknown"))
         (format "Spell checker: %s\n"
                 (or (and (fboundp 'glassmacs-spelling-program)
                          (glassmacs-spelling-program))
                     "not found (brew install enchant or hunspell)"))
         (format "ESS: %s\nR: %s\nRscript: %s\n\n"
                 (if (locate-library "ess-site") "available" "not found")
                 (if (executable-find "R") "available" "not found")
                 (if (executable-find "Rscript") "available" "not found"))
         "Build capabilities: M-x glassmacs-show-build-capabilities\n\n"
         (glassmacs-diagnostics-r-session-summary)
         "Open the per-session overview: M-x glassmacs-diagnostics-r-sessions\n"
         "\nGraphics guidance:\n"
         (if (and (eq system-type 'darwin) (display-graphic-p))
             (concat
              "In an ESS session, evaluate plot(cars) to check the R build's native macOS graphics device. "
              "If available, try ggplot2 separately. Use X11() only when XQuartz and its display are explicitly configured; Glassmacs does not select it automatically.\n")
           (concat
            "Graphics-device behavior depends on the R installation and display. "
            "A native macOS GUI graphics check requires graphical macOS Emacs and an ESS R session; X11 is optional and must be configured explicitly.\n"))
         "\nThis report is local. It does not include environment variables, credentials, process output, or project contents.\n")
        (special-mode)))
    (display-buffer buffer)))

;;; Menus

;; Emacs evaluates each menu item's :enable, :visible and :button forms and
;; calls its :filter whenever it builds the menu bar, which on macOS happens
;; when the Cocoa menu is updated.  GNU Emacs catches errors there, but the
;; item then silently disappears or empties and the error is logged on
;; every update; in Aquamacs, some modes' menus crashed the app (Aquamacs
;; issues #180, #256).  This walks the menus active in a buffer the same
;; way and reports errors and missing Glassmacs commands, without running
;; any command.

(defconst glassmacs-diagnostics--menu-depth-limit 8
  "Deepest submenu level checked.")

(defun glassmacs-diagnostics--menu-name (name)
  "Return NAME, a menu item name that may be a form, as a string."
  (cond ((stringp name) name)
        (t (condition-case nil (format "%s" (eval name t))
             (error (format "%S" name))))))

(defun glassmacs-diagnostics--check-form (form what path problems)
  "Evaluate FORM, a menu item's WHAT property, at PATH.
Return (VALUE . PROBLEMS): FORM's value, or nil with a description of
the error added to PROBLEMS when FORM signals one."
  (condition-case err
      (cons (eval form t) problems)
    (error (cons nil (cons (format "%s: %s signals %s" path what
                                   (error-message-string err))
                           problems)))))

(defun glassmacs-diagnostics--walk-menu (keymap path depth seen problems)
  "Check the items of menu KEYMAP at PATH; return PROBLEMS with any found.
DEPTH is the submenu level and SEEN the keymaps already checked.  As
when Emacs builds the menu, a hidden item is not looked at further, and
a disabled item's command and submenu are never used, so neither is
checked."
  (if (or (> depth glassmacs-diagnostics--menu-depth-limit) (memq keymap seen))
      problems
    (push keymap seen)
    (map-keymap
     (lambda (event binding)
       (let ((name (format "%s" event))
             (definition binding)
             (properties nil)
             (shown t)
             (enabled t))
         (pcase binding
           (`(menu-item ,item-name ,item-definition . ,item-properties)
            (setq name (glassmacs-diagnostics--menu-name item-name)
                  definition item-definition
                  properties item-properties))
           (`(,(and (pred stringp) item-name) . ,rest)
            (setq name item-name
                  definition (if (stringp (car-safe rest)) (cdr rest) rest))))
         (let ((item-path (concat path " > " name)))
           (when (plist-member properties :visible)
             (pcase-let ((`(,value . ,found) (glassmacs-diagnostics--check-form
                                              (plist-get properties :visible)
                                              :visible item-path problems)))
               (setq shown value problems found)))
           (when shown
             (when (plist-member properties :enable)
               (pcase-let ((`(,value . ,found) (glassmacs-diagnostics--check-form
                                                (plist-get properties :enable)
                                                :enable item-path problems)))
                 (setq enabled value problems found)))
             (when-let* ((button (plist-get properties :button)))
               (setq problems (cdr (glassmacs-diagnostics--check-form
                                    (cdr button) :button item-path problems))))
             (when-let* ((filter (plist-get properties :filter)))
               (condition-case err
                   (setq definition (funcall filter definition))
                 (error (push (format "%s: :filter signals %s" item-path
                                      (error-message-string err))
                              problems))))
             (cond
              ((not enabled))
              ((and (symbolp definition) definition
                    (autoloadp (symbol-function definition))))
              ((keymapp definition)
               (setq problems (glassmacs-diagnostics--walk-menu
                               (if (symbolp definition)
                                   (indirect-function definition)
                                 definition)
                               item-path (1+ depth) seen problems)))
              ;; Upstream menus name commands of libraries loaded on
              ;; demand (elp, for example); only Glassmacs's own must exist.
              ((and (symbolp definition) definition
                    (string-prefix-p "glassmacs-" (symbol-name definition))
                    (not (fboundp definition)))
               (push (format "%s: command %s does not exist" item-path definition)
                     problems)))))))
     keymap)
    problems))

(defun glassmacs-diagnostics-menu-problems (&optional buffer)
  "Return problems in the menu bar as it is built for BUFFER.
BUFFER defaults to the current buffer.  Each problem is a string naming
the menu item: a :visible, :enable, :button or :filter that signals an
error anywhere, or a Glassmacs command that does not exist.  The menu
bar update hook runs first, as when Emacs updates the menu bar."
  (with-current-buffer (or buffer (current-buffer))
    (let ((problems nil))
      (condition-case err
          (run-hooks 'menu-bar-update-hook)
        (error (push (format "menu-bar-update-hook signals %s"
                             (error-message-string err))
                     problems)))
      (dolist (map (current-active-maps t))
        (let ((menu (lookup-key map [menu-bar])))
          (when (keymapp menu)
            (setq problems (glassmacs-diagnostics--walk-menu
                            menu (buffer-name) 0 nil problems)))))
      (nreverse (delete-dups problems)))))

;;; Self-check

(defvar glassmacs-root)
(defvar glassmacs-follow-file-changes)

(defun glassmacs-diagnostics--native-code-check ()
  "Return (STATUS . DETAIL) for the native-code policy."
  (if (not (and (fboundp 'native-comp-available-p) (native-comp-available-p)))
      '(info . "this Emacs has no native compilation")
    (let* ((jit (bound-and-true-p native-comp-jit-compilation))
           ;; Inside the app bundle, the bundle's own signed native-lisp
           ;; directory is the policy (init.el); its files are writable by
           ;; whoever installed the app, which is expected.
           (contents (file-name-as-directory
                      (file-truename (expand-file-name "../../" data-directory))))
           (bundle (and (file-readable-p (expand-file-name "Info.plist" contents))
                        contents))
           (writable (cl-remove-if
                      (lambda (directory)
                        (or (not (file-writable-p directory))
                            (and bundle (string-prefix-p
                                         bundle (file-truename directory)))))
                      (bound-and-true-p native-comp-eln-load-path))))
      (cond (jit '(fail . "just-in-time native compilation is on"))
            (writable (cons 'fail (format "user-writable native code directories: %s"
                                          (string-join writable ", "))))
            (t '(pass . "compilation off; only bundled or read-only native code"))))))

(defun glassmacs-diagnostics--literal-text-check ()
  "Return (STATUS . DETAIL) for the literal text entry policy."
  (let ((on (cl-remove-if-not
             (lambda (variable) (and (boundp variable) (symbol-value variable)))
             '(electric-quote-mode abbrev-mode
               markdown-gfm-use-electric-backquote))))
    (if on
        (cons 'fail (format "text transformations on: %s"
                            (mapconcat #'symbol-name on ", ")))
      '(pass . "no automatic text transformations are on"))))

(defun glassmacs-self-check-results ()
  "Run the in-app acceptance checks and return their results.
Each result is a list (CHECK STATUS DETAIL), where CHECK names the check,
STATUS is `pass', `fail', `warn' or `info', and DETAIL explains it."
  (let* ((graphical (display-graphic-p))
         (macos (eq system-type 'darwin))
         (menus (glassmacs-diagnostics-menu-problems))
         (warnings (when-let* ((buffer (get-buffer "*Warnings*")))
                     (with-current-buffer buffer
                       (cl-remove-if-not
                        (lambda (line) (string-match-p "glassmacs" line))
                        (split-string (buffer-string) "\n" t)))))
         (results
          (list
           (list "Graphical macOS session"
                 (if (and macos graphical (eq window-system 'ns)) 'pass 'info)
                 (format "system %s, window system %s" system-type window-system))
           (list "Startup warnings"
                 (if warnings 'warn 'pass)
                 (if warnings (string-join warnings "; ") "none from Glassmacs"))
           (cons "Native code policy" (let ((check (glassmacs-diagnostics--native-code-check)))
                                        (list (car check) (cdr check))))
           (cons "Literal text entry" (let ((check (glassmacs-diagnostics--literal-text-check)))
                                        (list (car check) (cdr check))))
           (list "Follow file changes"
                 (if (or noninteractive
                         (not glassmacs-follow-file-changes)
                         (bound-and-true-p global-auto-revert-mode))
                     'pass 'fail)
                 (format "%s; notifications: %s"
                         (if (bound-and-true-p global-auto-revert-mode) "on" "off")
                         (or (bound-and-true-p file-notify--library) "polling")))
           (list "Shell environment"
                 (if (string-match-p "failed" (format "%s" (bound-and-true-p
                                                          glassmacs-environment-status)))
                     'warn 'pass)
                 (format "%s" (bound-and-true-p glassmacs-environment-status)))
           (list "Spell checker"
                 (if (and (fboundp 'glassmacs-spelling-program)
                          (glassmacs-spelling-program))
                     'pass 'info)
                 (or (and (fboundp 'glassmacs-spelling-program)
                          (glassmacs-spelling-program))
                     "none found; spelling is unavailable but editing is unaffected"))
           (list (format "Menus in %s" (buffer-name))
                 (if menus 'fail 'pass)
                 (if menus (string-join menus "; ") "every item evaluates")))))
    results))

(defun glassmacs-self-check ()
  "Run Glassmacs's in-app acceptance checks and show the results.
The checks look at the running session only: no programs are run and no
files, settings or clipboard contents change.  Menus are checked for the
buffer that was current, so run this from the kind of document to check.
See docs/acceptance-matrix.md for the checks that need a person."
  (interactive)
  (let ((results (glassmacs-self-check-results))
        (buffer (get-buffer-create "*Glassmacs Self-Check*")))
    (with-current-buffer buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert (format "Glassmacs self-check — %s\n\n"
                        (format-time-string "%F %T")))
        (dolist (result results)
          (insert (format "%-5s %s: %s\n"
                          (upcase (symbol-name (nth 1 result)))
                          (nth 0 result) (nth 2 result))))
        (insert "\nChecks that need a person (Dock, Finder, dialogs, keyboard layouts,\n"
                "displays, signing) are listed in docs/macos-acceptance-checklist.md.\n")
        (special-mode)))
    (display-buffer buffer)
    results))

(provide 'glassmacs-diagnostics)
;;; glassmacs-diagnostics.el ends here
