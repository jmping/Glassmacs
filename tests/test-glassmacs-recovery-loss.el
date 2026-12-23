;;; test-glassmacs-recovery-loss.el --- Unsaved work survives quit and crash -*- lexical-binding: t; -*-

;; Regression tests for findings C1 to C3 of docs/code-audit-2026-12-23.md:
;; quitting must ask about every unsaved document, a snapshot must hold the
;; whole text, and a new session must not replace a crashed session's list.

(require 'ert)
(require 'cl-lib)
(require 'glassmacs-recovery)

(defvar glassmacs-loss-test--asked nil "Names of the documents asked about.")
(defvar glassmacs-loss-test--quit nil "Non-nil once Emacs was told to quit.")

(defmacro glassmacs-loss-test--with (&rest body)
  "Run BODY with a private recovery directory and no unsaved documents.
Afterwards kill the buffers BODY created."
  (declare (indent 0) (debug t))
  `(let* ((glassmacs-recovery-directory
           (file-name-as-directory (make-temp-file "glassmacs-loss-" t)))
          (glassmacs-recovery--last-snapshots (make-hash-table :test 'equal))
          (glassmacs-recovery--session-index nil)
          (glassmacs-preserve-open-buffers-on-quit nil)
          (glassmacs-loss-test--asked nil)
          (glassmacs-loss-test--quit nil)
          (before (buffer-list))
          (hidden (mapcar (lambda (buffer) (cons buffer (buffer-modified-p buffer)))
                          before)))
     (unwind-protect
         (save-window-excursion
           (dolist (buffer before)
             (with-current-buffer buffer (set-buffer-modified-p nil)))
           ,@body)
       (glassmacs-loss-test--end-session before)
       (pcase-dolist (`(,buffer . ,modified) hidden)
         (when (buffer-live-p buffer)
           (with-current-buffer buffer (set-buffer-modified-p modified))))
       (delete-directory glassmacs-recovery-directory t))))

(defun glassmacs-loss-test--end-session (before)
  "Forget everything a session holds in memory: buffers not in BEFORE,
their edits, and the name of its crash index."
  (dolist (buffer (buffer-list))
    (unless (memq buffer before)
      (when (buffer-live-p buffer)
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (let ((kill-buffer-query-functions nil)) (kill-buffer buffer)))))
  ;; Buffers that outlive the pretend session must not look restored.
  (dolist (buffer before)
    (when (buffer-live-p buffer)
      (with-current-buffer buffer
        (kill-local-variable 'glassmacs-recovery--id))))
  (clrhash glassmacs-recovery--last-snapshots)
  (setq glassmacs-recovery--session-index nil))

(defun glassmacs-loss-test--document (name text &optional file)
  "Create a modified document NAME holding TEXT, visiting FILE if non-nil."
  (let ((buffer (generate-new-buffer name)))
    (with-current-buffer buffer
      (insert text)
      (setq buffer-file-name file)
      (set-buffer-modified-p t))
    buffer))

(defmacro glassmacs-loss-test--answering (action &rest body)
  "Run BODY, answering each save question with ACTION and recording it.
Quitting only sets `glassmacs-loss-test--quit'; any other question fails."
  (declare (indent 1) (debug t))
  `(cl-letf (((symbol-function 'glassmacs-recovery--quit-decision)
              (lambda (buffer)
                (push (buffer-name buffer) glassmacs-loss-test--asked)
                (cons ,action nil)))
             ((symbol-function 'yes-or-no-p)
              (lambda (prompt) (error "Unexpected question: %s" prompt)))
             ((symbol-function 'kill-emacs)
              (lambda (&rest _) (setq glassmacs-loss-test--quit t))))
     ,@body))

(defun glassmacs-loss-test--crash-names ()
  "Return the unsaved documents listed by unclaimed crash indexes."
  (cl-loop for index in (glassmacs-recovery--unclaimed-crash-indexes)
           append (cl-loop for record in (plist-get
                                          (glassmacs-recovery--read-index index)
                                          :buffers)
                           when (plist-get record :modified)
                           collect (plist-get record :name))))

;;; C1: quitting

(ert-deftest glassmacs-quit-asks-about-scratch-and-remote-documents ()
  (glassmacs-loss-test--with
    (let ((remote (glassmacs-loss-test--document
                   "remote.R" "x" "/ssh:host:/home/me/remote.R"))
          (internal (glassmacs-loss-test--document "*internal*" "x")))
      (with-current-buffer (get-buffer-create "*scratch*")
        (set-buffer-modified-p t))
      (glassmacs-loss-test--answering 'discard
        (glassmacs-recovery--quit-reviewed)
        (should glassmacs-loss-test--quit)
        (should (equal (sort (copy-sequence glassmacs-loss-test--asked) #'string<)
                       '("*scratch*" "remote.R"))))
      ;; The stubbed quit returned, as a vetoed one does: edits are kept.
      (should (buffer-modified-p remote))
      (should (buffer-modified-p (get-buffer "*scratch*")))
      (should (buffer-modified-p internal)))))

(ert-deftest glassmacs-quit-cancel-on-remote-document-stays-open ()
  (glassmacs-loss-test--with
    (let ((remote (glassmacs-loss-test--document
                   "remote.R" "x" "/ssh:host:/home/me/remote.R")))
      (dolist (quit '(glassmacs-recovery--quit-reviewed
                      glassmacs-recovery--quit-preserving))
        (glassmacs-loss-test--answering 'cancel
          (should-not (funcall quit))
          (should-not glassmacs-loss-test--quit)))
      (should (buffer-modified-p remote)))))

(ert-deftest glassmacs-preserving-quit-asks-only-about-what-it-cannot-keep ()
  "Local edits are preserved without a question, `*scratch*' included.
A remote file is asked about by name, and its text is never copied."
  (glassmacs-loss-test--with
    (let ((glassmacs-preserve-open-buffers-on-quit t)
          (before (buffer-list)))
      (glassmacs-loss-test--document "notes" "local edit")
      (glassmacs-loss-test--document
       "saved.txt" "file edit"
       (expand-file-name "saved.txt" glassmacs-recovery-directory))
      (glassmacs-loss-test--document
       "remote.R" "remote secret" "/ssh:host:/home/me/remote.R")
      (with-current-buffer (get-buffer-create "*scratch*")
        (insert "scratch edit"))
      (glassmacs-loss-test--answering 'discard
        (glassmacs-recovery--quit-preserving)
        (should glassmacs-loss-test--quit)
        (should (equal glassmacs-loss-test--asked '("remote.R"))))
      (let ((names (mapcar (lambda (record) (plist-get record :name))
                           (plist-get (glassmacs-recovery--read-manifest)
                                      :buffers))))
        (should (member "notes" names))
        (should (member "saved.txt" names))
        (should (member "*scratch*" names))
        (should-not (member "remote.R" names)))
      (with-current-buffer "*scratch*" (erase-buffer))
      (glassmacs-loss-test--end-session before)
      ;; The recovered text must itself count as a document.
      (glassmacs-recovery-restore)
      (with-current-buffer "scratch (Recovered)"
        (should (string-match-p "scratch edit" (buffer-string)))
        (should (glassmacs-recovery--document-p))))))

(ert-deftest glassmacs-direct-quit-refuses-an-unpreservable-document ()
  (glassmacs-loss-test--with
    (glassmacs-loss-test--document
     "remote.R" "x" "/ssh:host:/home/me/remote.R")
    (dolist (glassmacs-preserve-open-buffers-on-quit '(nil t))
      (should-not (glassmacs-recovery--quit-safety-check)))))

(ert-deftest glassmacs-quit-asks-once-about-buffers-sharing-text ()
  "Polymode's hidden base buffer and its views are one document."
  (glassmacs-loss-test--with
    (let* ((base (glassmacs-loss-test--document " report.Rmd" "text"))
           (view (make-indirect-buffer base "report.Rmd[R]"))
           (other (make-indirect-buffer base "report.Rmd")))
      (with-current-buffer base
        (setq buffer-file-name (expand-file-name
                                "report.Rmd" glassmacs-recovery-directory)))
      (should (= 1 (length (glassmacs-recovery--unsaved-documents))))
      (should-not (memq base (glassmacs-recovery--unsaved-documents)))
      (should (equal (with-current-buffer view (glassmacs-recovery--id))
                     (with-current-buffer other (glassmacs-recovery--id))))
      ;; With no view left, the hidden document still counts.
      (let ((kill-buffer-query-functions nil))
        (kill-buffer view)
        (kill-buffer other))
      (should (equal (glassmacs-recovery--unsaved-documents) (list base))))))

;;; C2: narrowing

(ert-deftest glassmacs-recovery-snapshots-the-whole-narrowed-document ()
  (glassmacs-loss-test--with
    (let ((before (buffer-list))
          (text "first\nsecond\nthird\n"))
      (with-current-buffer (glassmacs-loss-test--document "narrowed" text)
        (narrow-to-region 7 13)
        (glassmacs-recovery-preserve)
        ;; The user's view is left as it was.
        (should (equal (buffer-string) "second")))
      (glassmacs-loss-test--end-session before)
      (glassmacs-recovery-restore)
      (with-current-buffer "narrowed (Recovered)"
        (should (equal (buffer-string) text))))))

;;; C3: crash indexes

(ert-deftest glassmacs-recovery-new-session-keeps-a-crashed-sessions-list ()
  (glassmacs-loss-test--with
    (let ((before (buffer-list)))
      (glassmacs-loss-test--document "lost" "unsaved work")
      (should (glassmacs-recovery--periodic-snapshot))
      ;; A session never offers its own index.
      (should-not (glassmacs-recovery--unclaimed-crash-indexes))
      (glassmacs-loss-test--end-session before)
      ;; The next session snapshots before the user has restored anything.
      (glassmacs-loss-test--document "newer" "other work")
      (should (glassmacs-recovery--periodic-snapshot))
      (should (equal (glassmacs-loss-test--crash-names) '("lost")))
      ;; It crashes as well: both sessions are offered, and both restored.
      (glassmacs-loss-test--end-session before)
      (should (equal (sort (glassmacs-loss-test--crash-names) #'string<)
                     '("lost" "newer")))
      (should (= 2 (glassmacs-recovery-restore-crash)))
      (with-current-buffer "lost (Recovered)"
        (should (equal (buffer-string) "unsaved work")))
      ;; Restored lists are retired, because this session now covers them.
      (should-not (glassmacs-recovery--unclaimed-crash-indexes))
      (glassmacs-loss-test--end-session before)
      (should (= 2 (length (glassmacs-loss-test--crash-names)))))))

(ert-deftest glassmacs-recovery-offers-an-older-versions-crash-index ()
  (glassmacs-loss-test--with
    (glassmacs-recovery--ensure-directory)
    (glassmacs-recovery--write-private
     (expand-file-name "old.text" glassmacs-recovery-directory) "old text")
    (glassmacs-recovery--write-index-transaction
     "crash.eldata"
     '((:id "old" :name "old" :modified t :snapshot "old.text")))
    (should (member "old.text" (glassmacs-recovery--protected-files)))
    (should (= 1 (glassmacs-recovery-restore-crash)))
    (should-not (file-exists-p (expand-file-name
                                "crash.eldata" glassmacs-recovery-directory)))))

(ert-deftest glassmacs-recovery-restore-keeps-a-list-it-could-not-protect ()
  "The old list stays if this session cannot snapshot what it restored."
  (glassmacs-loss-test--with
    (let ((before (buffer-list)))
      (glassmacs-loss-test--document "lost" "unsaved work")
      (should (glassmacs-recovery--periodic-snapshot))
      (glassmacs-loss-test--end-session before)
      (cl-letf (((symbol-function 'glassmacs-recovery--periodic-snapshot)
                 #'ignore))
        (should (= 1 (glassmacs-recovery-restore-crash))))
      (should (equal (glassmacs-loss-test--crash-names) '("lost"))))))

(ert-deftest glassmacs-recovery-never-offers-a-running-sessions-index ()
  (glassmacs-loss-test--with
    (let* ((process (start-process "glassmacs-loss-owner" nil "sleep" "60"))
           (pid (process-id process))
           (start (glassmacs-recovery--process-start pid)))
      (set-process-query-on-exit-flag process nil)
      (unwind-protect
          (progn
            (should (glassmacs-recovery--owner-running-p
                     (list :pid pid :start start)))
            ;; The same process ID, reused by a later process.
            (when start
              (should-not (glassmacs-recovery--owner-running-p
                           (list :pid pid :start (- start 3600)))))
            (should-not (glassmacs-recovery--owner-running-p nil))
            (glassmacs-recovery--ensure-directory)
            (glassmacs-recovery--write-private
             (expand-file-name "crash-other.eldata" glassmacs-recovery-directory)
             (prin1-to-string
              (list :version 1 :buffers '((:id "b" :name "busy"))
                    :owner (list :pid pid :start start))))
            (should-not (glassmacs-recovery--unclaimed-crash-indexes)))
        (delete-process process)))))

(ert-deftest glassmacs-recovery-clean-exit-removes-only-its-own-index ()
  (glassmacs-loss-test--with
    (let ((before (buffer-list)))
      (glassmacs-loss-test--document "lost" "unsaved work")
      (should (glassmacs-recovery--periodic-snapshot))
      ;; Ended by a signal: unsaved work remains, so the list does too.
      (glassmacs-recovery--end-session)
      (glassmacs-loss-test--end-session before)
      (should (equal (glassmacs-loss-test--crash-names) '("lost")))
      ;; A later session with nothing unsaved leaves no list of its own.
      (let ((buffer (glassmacs-loss-test--document "saved" "x")))
        (should (glassmacs-recovery--periodic-snapshot))
        (with-current-buffer buffer (set-buffer-modified-p nil))
        (glassmacs-recovery--end-session)
        (glassmacs-loss-test--end-session before))
      (should (equal (glassmacs-loss-test--crash-names) '("lost"))))))

(ert-deftest glassmacs-recovery-startup-offers-both-lists ()
  "Restoring a preserved list must not hide a crashed session's list."
  (glassmacs-loss-test--with
    (let ((before (buffer-list))
          (questions nil))
      (glassmacs-loss-test--document "preserved" "one")
      (glassmacs-recovery-preserve)
      (glassmacs-loss-test--end-session before)
      (glassmacs-loss-test--document "crashed" "two")
      (should (glassmacs-recovery--periodic-snapshot))
      (glassmacs-loss-test--end-session before)
      (cl-letf (((symbol-function 'y-or-n-p)
                 (lambda (prompt) (push prompt questions) t)))
        (let ((noninteractive nil))
          (glassmacs-recovery--startup)
          (should (= 2 (length questions)))
          (should (get-buffer "preserved (Recovered)"))
          (should (get-buffer "crashed (Recovered)"))
          ;; Neither list is offered a second time.
          (glassmacs-recovery--startup)
          (should (= 2 (length questions))))))))

(provide 'test-glassmacs-recovery-loss)
;;; test-glassmacs-recovery-loss.el ends here
