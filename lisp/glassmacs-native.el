;;; glassmacs-native.el --- Conservative macOS document actions -*- lexical-binding: t; -*-

;; Emacs owns buffers and editing state.  These optional integrations call
;; system facilities on explicit user request, without changing buffers,
;; connecting to remote hosts or silently exporting source documents.

(require 'cl-lib)
(require 'subr-x)

(defgroup glassmacs-native nil
  "Opt-in system services on graphical macOS."
  :group 'glassmacs)

(defun glassmacs-native--mac-p ()
  "Non-nil when Apple's graphical application facilities are usable."
  (and (eq system-type 'darwin) (display-graphic-p)))

(defun glassmacs-native--require-mac ()
  "Refuse to invoke macOS GUI services from another environment."
  (unless (glassmacs-native--mac-p)
    (user-error "This action requires graphical macOS")))

(defun glassmacs-native--local-file ()
  "Return the visited existing local file, refusing remote and unsaved files."
  (unless (and buffer-file-name (stringp buffer-file-name))
    (user-error "Visit a local file before using this action"))
  (when (file-remote-p buffer-file-name)
    (user-error "This action does not support remote files"))
  (unless (file-regular-p buffer-file-name)
    (user-error "The local file is not an existing regular file; save it first"))
  (expand-file-name buffer-file-name))

(defun glassmacs-native--run-open (&rest arguments)
  "Run macOS open with ARGUMENTS, signaling a user-facing error on failure."
  (glassmacs-native--require-mac)
  (let ((open (or (executable-find "open")
                  (and (file-executable-p "/usr/bin/open") "/usr/bin/open"))))
    (unless open (user-error "The macOS open command is unavailable"))
    (unless (zerop (apply #'call-process open nil nil nil arguments))
      (user-error "macOS could not complete the requested action"))))

(defun glassmacs-open-in-default-app ()
  "Open the current *saved local file* in its macOS default application.
This command never saves modifications or exports an Emacs buffer.  A
modified buffer is refused because the on-disk document would be stale."
  (interactive)
  (glassmacs-native--require-mac)
  (when (buffer-modified-p)
    (user-error "Save changes explicitly before opening this file externally"))
  (let ((file (glassmacs-native--local-file)))
    (unless (verify-visited-file-modtime (current-buffer))
      (user-error "The file changed on disk; reopen it before opening externally"))
    (glassmacs-native--run-open file)))

(defun glassmacs-copy-file-path ()
  "Copy the visited local file's absolute path as plain text.
No contact is made with remote/TRAMP paths."
  (interactive)
  (let ((file (glassmacs-native--local-file)))
    (kill-new file)
    (message "Copied local file path")))

(defun glassmacs-copy-selection-plain ()
  "Copy the exact active region without fontification or text properties.
The selection must be active; code, paths and command tokens are unchanged."
  (interactive)
  (unless (use-region-p)
    (user-error "Select text before copying it as plain text"))
  (let ((text (buffer-substring-no-properties
               (region-beginning) (region-end))))
    (kill-new text)
    (message "Copied selected text without formatting")))

(defun glassmacs-paste-plain ()
  "Paste literal clipboard text, without invoking smart punctuation.
Uses Emacs' normal clipboard integration and the current insertion rules.
This command does not change an Emacs user keybinding."
  (interactive)
  (let ((text (if (and (display-graphic-p)
                       (fboundp 'gui-get-selection))
                  (gui-get-selection 'CLIPBOARD 'STRING)
                nil)))
    ;; Fall back to ordinary Emacs kill-ring semantics, e.g. on terminal
    ;; frames or when the platform clipboard has no plain text.
    (unless (stringp text)
      (setq text (current-kill 0 t)))
    (unless (stringp text)
      (user-error "No plain text is available to paste"))
    (insert-for-yank (substring-no-properties text))))

(defun glassmacs-native--print-helper ()
  "Locate the bundled native Print/PDF helper, without launching it."
  (when (and (boundp 'glassmacs-root)
             (stringp glassmacs-root))
    (let ((path (expand-file-name "macos/GlassmacsPrint" glassmacs-root)))
      (and (file-executable-p path) path))))

(defun glassmacs-native-print-available-p ()
  "Non-nil if a native macOS print dialog can be shown."
  (and (glassmacs-native--mac-p)
       (glassmacs-native--print-helper)))

(defun glassmacs-native-print-saved-file ()
  "Show the native macOS Print/PDF dialog for an unchanged local PDF.
The user must explicitly export/render other source formats first.
No source code is converted, printed, shared or staged silently."
  (interactive)
  (glassmacs-native--require-mac)
  (when (buffer-modified-p)
    (user-error "Save changes explicitly before printing this file"))
  (let ((file (glassmacs-native--local-file))
        (helper (glassmacs-native--print-helper)))
    (unless (verify-visited-file-modtime (current-buffer))
      (user-error "The PDF changed on disk; reopen it before printing"))
    (unless (string-equal (downcase (or (file-name-extension file) "")) "pdf")
      (user-error "Native printing requires a PDF; explicitly export or render it first"))
    (unless helper (user-error "This build does not include native PDF printing"))
    (make-process :name "glassmacs-native-print"
                  :buffer nil :noquery t
                  :command (list helper "--pdf" file))
    (message "Requested the native macOS Print/PDF dialog")))


(defun glassmacs-native--unchanged-local-file ()
  "Return the saved, unchanged local file, refusing stale or dirty buffers.
Never stat, open or refresh a TRAMP path."
  (when (buffer-modified-p)
    (user-error "Save changes explicitly before handing the file to macOS"))
  (let ((file (glassmacs-native--local-file)))
    (unless (verify-visited-file-modtime (current-buffer))
      (user-error "The file changed on disk; reopen it first"))
    file))

(defun glassmacs-quick-look-document ()
  "Preview the current saved local document using macOS Quick Look.
Uses the system viewer, never an editor replacement.  Does not save,
render, export or share Emacs text or remote/TRAMP contents."
  (interactive)
  (glassmacs-native--require-mac)
  (let ((file (glassmacs-native--unchanged-local-file))
        (qlmanage (or (executable-find "qlmanage")
                      (and (file-executable-p "/usr/bin/qlmanage")
                           "/usr/bin/qlmanage"))))
    (unless qlmanage
      (user-error "macOS Quick Look is not available"))
    (make-process :name "glassmacs-quick-look"
                  :buffer nil :noquery t
                  :command (list qlmanage "-p" file))
    (message "Requested macOS Quick Look for the saved document")))

(defun glassmacs-native--application-path (path)
  "Return absolute PATH only if it is a local macOS .app bundle.
Applications are selected explicitly and must exist on this Mac.
Refuse TRAMP paths and applications that are actually symlinks."
  (unless (and (stringp path) (not (file-remote-p path))
               (string-match-p "\\.app\\'"
                               (directory-file-name path))
               (file-directory-p path)
               (not (file-symlink-p (directory-file-name path)))
               (file-regular-p (expand-file-name "Contents/Info.plist" path)))
    (user-error "Choose an existing local macOS application (.app)"))
  (expand-file-name path))

(defun glassmacs-open-with-application (application)
  "Open the current saved local document in selected APPLICATION.
This delegates to macOS LaunchServices and leaves the Emacs buffer
untouched.  The app must be an existing .app bundle selected by the
user; no project script, remote host or inferred application runs."
  (interactive
   (list (read-file-name "Choose macOS application (.app): "
                         "/Applications/" nil t nil)))
  (glassmacs-native--require-mac)
  (let ((file (glassmacs-native--unchanged-local-file))
        (app (glassmacs-native--application-path application)))
    (glassmacs-native--run-open "-a" app file)))

(defun glassmacs-macos-services-help ()
  "Explain upstream GNU Emacs macOS Services and their availability.
The Cocoa app menu Services item is provided by upstream Emacs.
Do not register a duplicate Services provider or take over key maps."
  (interactive)
  (glassmacs-native--require-mac)
  (let ((commands (and (featurep 'ns-win)
                       (apropos-internal "\\`ns-service-" #'commandp))))
    (with-help-window "*Glassmacs Services*"
      (princ "macOS Services in Glassmacs\n\n")
      (princ "Open the application menu > Services to use available system services.\n")
      (princ "GNU Emacs already provides this Cocoa menu and its service commands;\n")
      (princ "Glassmacs does not install a separate provider or rewrite your text.\n\n")
      (princ (if (featurep 'ns-win)
                 "Upstream Cocoa NS integration: loaded.\n"
               "Upstream Cocoa NS integration: unavailable.\n"))
      (princ (format "Available ns-service-* commands: %d\n"
                     (length commands)))
      (dolist (command commands)
        (princ (format "  M-x %s\n" command)))
      (princ "\nA service can change or transmit selected content only if\n")
      (princ "you explicitly invoke that service; inspect its destination first.\n")
      (princ "Service availability and accessibility require a physical Mac.\n"))))


(defun glassmacs-native-open-dropped-files (files)
  "Open FILES provided by the system in ordinary Emacs buffers.
This explicit command is also available to users receiving file paths
from Finder; it does not register a new Cocoa drag handler or modify
existing Emacs mouse bindings.  Refuse remote paths to avoid silently
starting SSH connections.  Deduplicate paths without reordering them."
  (interactive (list (list (read-file-name "Open dropped local file: "))))
  (unless (and (listp files) files
               (cl-every #'stringp files))
    (user-error "Select one or more existing local files"))
  (let ((seen (make-hash-table :test 'equal))
        (safe nil))
    ;; Validate *all* files before opening any.  A mixed local/remote
    ;; drag must never partially open the local half then contact TRAMP.
    (dolist (file files)
      (when (or (file-remote-p file)
                (not (file-regular-p file)))
        (user-error "Dropped paths must be existing local regular files"))
      (let ((expanded (expand-file-name file)))
        (unless (gethash expanded seen)
          (puthash expanded t seen)
          (push expanded safe))))
    (dolist (file (nreverse safe))
      (find-file file))))

(defun glassmacs-native-drag-drop-help ()
  "Describe built-in Cocoa Emacs drag/drop and clipboard behavior.
This is discovery, not a second text transformation or event system."
  (interactive)
  (with-help-window "*Glassmacs Drag and Drop*"
    (princ "Drag & Drop and Pasteboard in Glassmacs\n\n")
    (princ "GNU Emacs's Cocoa backend handles native Finder file drops.\n")
    (princ "Files open as ordinary Emacs buffers and remain user-editable.\n")
    (princ "Use M-x glassmacs-native-open-dropped-files for an explicit\n")
    (princ "one-file fallback when macOS file-drop routing is unavailable.\n")
    (princ "This command never opens remote/TRAMP paths.\n\n")
    (princ "File > Share, Edit > Copy as Plain Text and Paste as Plain\n")
    (princ "Text are user-invoked. Glassmacs never enables automatic\n")
    (princ "spelling correction or smart punctuation in code or commands.\n")
    (princ "Physical Cocoa drag, multi-file drops, text drops and\n")
    (princ "cross-application Pasteboard formats remain manual gates.\n")))

(provide 'glassmacs-native)
;;; glassmacs-native.el ends here
