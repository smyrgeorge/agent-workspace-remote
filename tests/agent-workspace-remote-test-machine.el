;;; agent-workspace-remote-test-machine.el --- A machine for Agent workspace remote's tests  -*- lexical-binding: t; -*-

;;; Commentary:

;; A Docker container that stands in for a remote machine, a small Linux with
;; an SSH server, rsync and bash (tests/machine/Dockerfile), reached over SSH
;; alone, as a real one.  Its port is open on 127.0.0.1 only.
;;
;; Each machine has a key and an SSH configuration of its own, in the run's
;; temp folder: an `ssh' first in PATH uses that configuration, so the user's
;; ~/.ssh is neither read nor changed.  All of it goes as Emacs exits, a
;; failed run's too; the image stays, for the next run.
;;
;; Without Docker, a test that asks for a machine is skipped, saying so.

;;; Code:

(require 'agent-workspace-remote-test-helper)

(defconst agent-workspace-remote-test-machine--image "agent-workspace-remote-tests"
  "The machines' image.")

(defvar agent-workspace-remote-test-machine--all nil
  "The machines started and not removed yet, a plist each.
Its `:host' (its name for ssh), `:id' (its container's) and `:dir' (its
key, its SSH configuration and its `ssh').")

(defvar agent-workspace-remote-test-machine--shared nil
  "The machine that the tests share.")

(defun agent-workspace-remote-test-machine--docker ()
  "The docker program, DOCKER's when it's set."
  (or (getenv "DOCKER") "docker"))

(defun agent-workspace-remote-test-machine-call (program &rest args)
  "The output of PROGRAM run with ARGS, trimmed; an error if it fails."
  (with-temp-buffer
    (unless (eql 0 (apply #'call-process program nil t nil args))
      (error "%s %s failed: %s" program (string-join args " ") (buffer-string)))
    (string-trim (buffer-string))))

(defun agent-workspace-remote-test-machine-docker (&rest args)
  "The output of docker run with ARGS; an error if it fails."
  (apply #'agent-workspace-remote-test-machine-call (agent-workspace-remote-test-machine--docker) args))

(defun agent-workspace-remote-test-machine--skip-without-docker ()
  "Skip the test when Docker isn't there or doesn't run."
  (unless (and (executable-find (agent-workspace-remote-test-machine--docker))
               (eql 0 (call-process (agent-workspace-remote-test-machine--docker) nil nil nil "info")))
    ;; For scripts/test.sh to say: ERT doesn't, in batch.
    (message "Skipped: no Docker here, and the tests' machine is a container")
    (ert-skip "No Docker here: the tests' machine is a container")))

(defun agent-workspace-remote-test-machine--port ()
  "A port of 127.0.0.1 that's free, as text.
Named to Docker, which gives a machine restarted another one otherwise."
  (let ((server (make-network-process :name "port" :server t :host "127.0.0.1" :service t :family 'ipv4)))
    (unwind-protect (number-to-string (process-contact server :service))
      (delete-process server))))

(defconst agent-workspace-remote-test-machine--bases
  '("alpine:3" "public.ecr.aws/docker/library/alpine:3" "mirror.gcr.io/library/alpine:3")
  "Where the Linux that the image is built on comes from, each tried in turn.
Docker Hub refuses a download now and then; the others have the same one.")

(defvar agent-workspace-remote-test-machine--built nil
  "t once the image is there; the error, once it couldn't be built.")

(defun agent-workspace-remote-test-machine--build ()
  "Build the machines' image, or find it built, once for this Emacs.
Each of the `agent-workspace-remote-test-machine--bases' is tried twice.
Built the first time by several test files at once, Docker may refuse its
name to all but one: it's there then, and found by the next try."
  (unless agent-workspace-remote-test-machine--built
    (let ((bases (append agent-workspace-remote-test-machine--bases agent-workspace-remote-test-machine--bases)))
      (while (not (eq agent-workspace-remote-test-machine--built t))
        (condition-case err
            (progn (agent-workspace-remote-test-machine-docker
                    "build" "--quiet" "--tag" agent-workspace-remote-test-machine--image
                    "--build-arg" (concat "BASE=" (car bases))
                    (expand-file-name "machine" agent-workspace-remote-test-dir))
                   (setq agent-workspace-remote-test-machine--built t))
          (error
           (message "The machine's image wasn't built from %s: %s" (car bases) (error-message-string err))
           (unless (setq bases (cdr bases))
             (setq agent-workspace-remote-test-machine--built err)
             (signal (car err) (cdr err)))
           (sleep-for 0.5))))))
  ;; Not tried again by each test.
  (when (consp agent-workspace-remote-test-machine--built)
    (signal (car agent-workspace-remote-test-machine--built) (cdr agent-workspace-remote-test-machine--built))))

(defun agent-workspace-remote-test-machine--container (key options)
  "A new container that lets KEY, a public one, log in: its id.
OPTIONS: more of docker run's, a list.
Its port may be taken between its choice and Docker's use of it, by another
test's: another is chosen then."
  (let ((tries 0) id)
    (while (not id)
      (condition-case err
          (setq id (apply #'agent-workspace-remote-test-machine-docker
                          `("run" "--detach" "--rm" "--publish"
                            ,(format "127.0.0.1:%s:22" (agent-workspace-remote-test-machine--port))
                            "--env" ,(concat "AUTHORIZED_KEY=" key) ,@options
                            ,agent-workspace-remote-test-machine--image)))
        (error (when (or (> (setq tries (1+ tries)) 5)
                         (not (string-match-p "address already in use\\|port is already allocated"
                                              (error-message-string err))))
                 (signal (car err) (cdr err))))))
    id))

(defun agent-workspace-remote-test-machine--wait (machine)
  "Wait until MACHINE answers over SSH."
  (let ((tries 0))
    (while (not (eql 0 (call-process (expand-file-name "bin/ssh" (plist-get machine :dir)) nil nil nil
                                     "-o" "ConnectTimeout=5" (plist-get machine :host) "true")))
      (when (> (setq tries (1+ tries)) 100)
        (error "The machine doesn't answer over SSH: %s"
               (agent-workspace-remote-test-machine-docker "logs" (plist-get machine :id))))
      (sleep-for 0.1))))

(defun agent-workspace-remote-test-machine-restart (machine)
  "Restart MACHINE, and wait until it answers over SSH again."
  (agent-workspace-remote-test-machine-docker "restart" "--time" "1" (plist-get machine :id))
  (agent-workspace-remote-test-machine--wait machine))

(defun agent-workspace-remote-test-machine-logins (machine)
  "How many connections MACHINE has accepted since it was made."
  (with-temp-buffer
    (call-process (agent-workspace-remote-test-machine--docker) nil t nil "logs" (plist-get machine :id))
    (how-many "^Accepted publickey" (point-min))))

(defun agent-workspace-remote-test-machine-start (&optional host &rest options)
  "A new machine, once it answers over SSH.  Skips the test without Docker.
HOST: its name for ssh, \"buildbox\" without.  OPTIONS: more of docker run's."
  (agent-workspace-remote-test-machine--skip-without-docker)
  (agent-workspace-remote-test-machine--build)
  (let* ((dir (file-name-as-directory
               (make-temp-file (expand-file-name "machine-" agent-workspace-remote-test-tmp) t)))
         (key (expand-file-name "key" dir))
         (config (expand-file-name "config" dir))
         (ssh (expand-file-name "bin/ssh" dir))
         (host (or host "buildbox"))
         (machine (list :host host :dir dir)))
    (push machine agent-workspace-remote-test-machine--all)
    (agent-workspace-remote-test-machine-call "ssh-keygen" "-q" "-t" "ed25519" "-N" "" "-f" key)
    (setq machine
          (plist-put machine :id
                     (agent-workspace-remote-test-machine--container
                      (with-temp-buffer
                        (insert-file-contents (concat key ".pub"))
                        (string-trim (buffer-string)))
                      options)))
    (with-temp-file config
      (insert "Host " host "\n"
              "  HostName 127.0.0.1\n"
              "  Port " (car (last (split-string (agent-workspace-remote-test-machine-docker
                                                  "port" (plist-get machine :id) "22")
                                                 ":")))
              "\n  User builder\n"
              "  IdentityFile \"" key "\"\n"
              "  IdentitiesOnly yes\n"
              "  IdentityAgent none\n"
              "  UserKnownHostsFile \"" (expand-file-name "known_hosts" dir) "\"\n"
              "  GlobalKnownHostsFile /dev/null\n"
              "  StrictHostKeyChecking no\n"
              "  LogLevel ERROR\n"))
    (make-directory (file-name-directory ssh))
    (with-temp-file ssh
      (insert "#!/bin/sh\nexec " (shell-quote-argument (executable-find "ssh"))
              " -F " (shell-quote-argument config) " \"$@\"\n"))
    (set-file-modes ssh #o755)
    (agent-workspace-remote-test-machine--wait machine)
    machine))

(defun agent-workspace-remote-test-machine ()
  "The machine that the tests share, started by the first that asks."
  (or agent-workspace-remote-test-machine--shared
      (setq agent-workspace-remote-test-machine--shared (agent-workspace-remote-test-machine-start))))

(defun agent-workspace-remote-test-machine-stop (machine)
  "Stop MACHINE, its container removed: it can't be reached any more."
  (when-let* ((id (plist-get machine :id)))
    (agent-workspace-remote-test-machine-docker "rm" "--force" id)))

(defun agent-workspace-remote-test-machine-remove (machine)
  "Remove MACHINE: its container, its key and its SSH configuration."
  (setq agent-workspace-remote-test-machine--all (delq machine agent-workspace-remote-test-machine--all))
  (delete-directory (plist-get machine :dir) t)
  (agent-workspace-remote-test-machine-stop machine))

(defun agent-workspace-remote-test-machine--remove-all-h ()
  "Remove every machine, as Emacs exits: one that fails keeps no other."
  (dolist (machine agent-workspace-remote-test-machine--all)
    (with-demoted-errors "A machine of the tests couldn't be removed: %S"
      (agent-workspace-remote-test-machine-remove machine))))

(add-hook 'kill-emacs-hook #'agent-workspace-remote-test-machine--remove-all-h)

(defun agent-workspace-remote-test-machine-path (machine)
  "PATH with MACHINE's `ssh' first."
  (concat (expand-file-name "bin" (plist-get machine :dir)) path-separator (getenv "PATH")))

(defun agent-workspace-remote-test-machine-ssh (&rest machines)
  "An `ssh' that notes each connection and reaches MACHINES, their hosts host-*.
Any other host can't be reached.  A plist: `:path', a PATH with it first,
and `:log', the file with a host a line."
  (let* ((dir (file-name-as-directory (make-temp-file (expand-file-name "ssh-" agent-workspace-remote-test-tmp) t)))
         (ssh (expand-file-name "ssh" dir))
         (log (expand-file-name "log" dir)))
    (write-region "" nil log nil 'silent)
    (with-temp-file ssh
      (insert "#!/bin/sh\n"
              "for arg; do case $arg in host-*) echo \"$arg\" >>" (shell-quote-argument log) "\ncase $arg in\n"
              (mapconcat (lambda (machine)
                           (format "%s) exec %s \"$@\" ;;\n" (plist-get machine :host)
                                   (shell-quote-argument (expand-file-name "bin/ssh" (plist-get machine :dir)))))
                         machines "")
              "esac; exit 255 ;; esac; done\nexit 255\n"))
    (set-file-modes ssh #o755)
    (list :path (concat dir path-separator (getenv "PATH")) :log log)))

(defmacro agent-workspace-remote-test-with-machine (machine &rest body)
  "Run BODY with MACHINE bound to a machine of its own, removed after.
MACHINE: its variable, or (VARIABLE HOST OPTION...), as
`agent-workspace-remote-test-machine-start' takes them."
  (declare (indent 1))
  (pcase-let ((`(,machine . ,args) (ensure-list machine)))
    `(let ((,machine (agent-workspace-remote-test-machine-start ,@args)))
       (unwind-protect (progn ,@body)
         (agent-workspace-remote-test-machine-remove ,machine)))))

(defun agent-workspace-remote-test-machine-exec (machine &rest command)
  "Run COMMAND on MACHINE as root, not over SSH."
  (apply #'agent-workspace-remote-test-machine-docker "exec" (plist-get machine :id) command))

(provide 'agent-workspace-remote-test-machine)
;;; agent-workspace-remote-test-machine.el ends here
