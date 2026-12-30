;;; agent-workspace-remote-test-emacs.el --- An Emacs for bin/agent-workspace-remote to ask  -*- lexical-binding: t; -*-

;;; Commentary:

;; bin/agent-workspace-remote asks an Emacs for a project's machines.  In the
;; tests it asks this one: its server, on a socket of the run's own, answers
;; while the command runs.  Projects that list machines, and a crew for one.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'server)
(require 'agent-workspace-parts)
(require 'agent-workspace-remote-trust)

(defconst agent-workspace-remote-test-command
  (expand-file-name "bin/agent-workspace-remote" agent-workspace-remote-test-root))

;; ====== THE SERVER ======

(defun agent-workspace-remote-test-connections ()
  "The sockets of the command's SSH connections that are open."
  (let ((dir (expand-file-name "aw-remote" server-socket-dir)))
    (and (file-directory-p dir) (directory-files dir t "\\`[^.]"))))

(defun agent-workspace-remote-test-connections-close ()
  "Close the command's SSH connections, as they'd stay for 5 minutes."
  (dolist (socket (agent-workspace-remote-test-connections))
    ;; A host's name is wanted, and not used.
    (call-process "ssh" nil nil nil "-F" "/dev/null" "-o" (concat "ControlPath=" socket) "-O" "exit" "none")))

(defun agent-workspace-remote-test-emacs--stop-h ()
  "Stop this Emacs's server, its socket's folder removed.
The command's connections are closed first: their sockets are there."
  (agent-workspace-remote-test-connections-close)
  (server-force-delete)
  (delete-directory server-socket-dir t))

(defvar agent-workspace-remote-test-runtime-dir nil
  "The command's XDG_RUNTIME_DIR, where its connections' sockets are.
nil: the folder of this Emacs's own socket.")

(defun agent-workspace-remote-test-environment (&optional path)
  "The environment to run the command in, this Emacs's server started.
PATH in place of its own, if given."
  (unless server-process
    ;; In /tmp: a socket's path has at most about 104 characters.
    (setq server-socket-dir (make-temp-file "/tmp/aw-remote-" t)
          server-name "test")
    (server-start nil t)
    (add-hook 'kill-emacs-hook #'agent-workspace-remote-test-emacs--stop-h))
  (append (list (concat "EMACS_SOCKET_NAME=" (expand-file-name server-name server-socket-dir))
                (concat "XDG_RUNTIME_DIR=" (or agent-workspace-remote-test-runtime-dir
                                               (directory-file-name server-socket-dir))))
          (and path (list (concat "PATH=" path)))
          process-environment))

(defun agent-workspace-remote-test-wait (function what &optional seconds)
  "Wait until FUNCTION returns non-nil, and return that; fail with WHAT.
SECONDS: how long at most, 60 by default."
  (let ((deadline (+ (float-time) (or seconds 60))) value)
    (while (not (setq value (funcall function)))
      (when (> (float-time) deadline) (ert-fail what))
      (accept-process-output nil 0.02))
    value))

(defun agent-workspace-remote-test-command-start (path dir &rest args)
  "Start the command in DIR with ARGS, PATH in place of its own if non-nil.
Its process, for `agent-workspace-remote-test-command-end'."
  (let* ((default-directory dir)
         (process-environment (agent-workspace-remote-test-environment path))
         (err (make-temp-file "err"))
         (process (make-process :name "agent-workspace-remote" :buffer (generate-new-buffer " *remote*")
                                :connection-type 'pipe :noquery t :sentinel #'ignore
                                :command (append (list "sh" "-c" "exec \"$@\" 2>\"$0\" </dev/null" err
                                                       agent-workspace-remote-test-command)
                                                 args))))
    (process-put process 'err err)
    (process-put process 'dir dir)
    process))

(defun agent-workspace-remote-test-command-err (process)
  "What PROCESS, a command started, said on stderr so far."
  (with-temp-buffer
    (insert-file-contents (process-get process 'err))
    (buffer-string)))

(defun agent-workspace-remote-test-command-end (process)
  "Wait for PROCESS, a command started, to end: `:status', `:out' and `:err'."
  (unwind-protect
      (progn
        (agent-workspace-remote-test-wait (lambda () (not (process-live-p process))) "The command didn't end")
        ;; Its last output, read after its end.
        (while (accept-process-output process 0.05))
        (list :status (process-exit-status process)
              :out (with-current-buffer (process-buffer process) (buffer-string))
              :err (agent-workspace-remote-test-command-err process)))
    (delete-process process)
    (kill-buffer (process-buffer process))))

(defun agent-workspace-remote-test-command (path dir &rest args)
  "Run the command in DIR with ARGS, PATH in place of its own if non-nil.
A plist: `:status', `:out' and `:err'."
  (agent-workspace-remote-test-command-end
   (apply #'agent-workspace-remote-test-command-start path dir args)))

;; ====== PROJECTS ======

(defun agent-workspace-remote-test-list (project machines &optional mine)
  "Write MACHINES, `machines' as JSON has it, to PROJECT's crew.json.
The committed one, or with MINE non-nil the one in .agent-shell/.  A string
is the file's whole text."
  (let ((file (expand-file-name (if mine ".agent-shell/agent-workspace/crew.json" ".agent-workspace/crew.json")
                                project)))
    (make-directory (file-name-directory file) t)
    (with-temp-file file
      (insert (if (stringp machines)
                  machines
                (json-serialize `(:version 2 :agents [] :settings (:remote (:machines ,machines)))))))))

(defun agent-workspace-remote-test-project (machines)
  "A new project, a git checkout, whose crew.json lists MACHINES.
MACHINES as `agent-workspace-remote-test-list' takes them."
  (let ((dir (file-name-as-directory
              (file-truename (make-temp-file (expand-file-name "project-" agent-workspace-remote-test-tmp) t)))))
    (agent-workspace-remote-test-list dir machines)
    (dolist (args '(("init" "--quiet") ("add" ".")
                    ("-c" "user.name=Test" "-c" "user.email=test@example.com" "commit" "--quiet" "-m" "First")))
      (unless (eql 0 (apply #'call-process "git" nil nil nil "-C" dir args))
        (error "git %s failed" (string-join args " "))))
    dir))

(defun agent-workspace-remote-test-machine-of (project name)
  "PROJECT's machine NAME, as its crew.json lists it now."
  (seq-find (lambda (machine) (equal (plist-get machine :name) name))
            (car (agent-workspace-remote--machines project))))

(defun agent-workspace-remote-test-trust (project name)
  "Trust PROJECT's machine NAME, as its crew.json lists it now."
  (agent-workspace-remote--trust project (agent-workspace-remote-test-machine-of project name)))

(defun agent-workspace-remote-test-buildbox-project (&optional needs &rest others)
  "A project that lists the machine buildbox, trusted, then OTHERS.
OTHERS as `machines' in crew.json has them; NEEDS: its `needs', a list."
  (let ((project (agent-workspace-remote-test-project
                  (json-serialize
                   `(:version 2 :agents []
                     :settings (:remote (:machines (:buildbox (:host "buildbox" :labels ["heavy"]) ,@others)
                                         :needs ,(vconcat needs))))))))
    (agent-workspace-remote-test-trust project "buildbox")
    project))

(defun agent-workspace-remote-test-command-on (machine project &rest args)
  "Run the command in PROJECT with ARGS, MACHINE's `ssh' in PATH."
  (apply #'agent-workspace-remote-test-command (agent-workspace-remote-test-machine-path machine) project args))

(defun agent-workspace-remote-test-ends (run status &optional err)
  "RUN, a command's, ended with STATUS and said ERR, a regexp (nil: nothing)."
  (should (equal (list status (plist-get run :out) (plist-get run :err))
                 (list (plist-get run :status) (plist-get run :out) (plist-get run :err))))
  (if err
      (should (string-match-p err (plist-get run :err)))
    (should (equal (plist-get run :err) ""))))

(defmacro agent-workspace-remote-test-with-crew (project &rest body)
  "Run BODY with a crew open in PROJECT, no agent of it running."
  (declare (indent 1))
  `(cl-letf (((symbol-function 'agent-workspace-crews) (lambda () (list ,project))))
     (unwind-protect (progn ,@body)
       (setq agent-workspace-remote--asked nil))))

(provide 'agent-workspace-remote-test-emacs)
;;; agent-workspace-remote-test-emacs.el ends here
