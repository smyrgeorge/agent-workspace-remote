;;; agent-workspace-remote-test-machine.el --- A machine for Agent workspace remote's tests  -*- lexical-binding: t; -*-

;;; Commentary:

;; A Docker container that stands in for a remote machine, a small Linux with
;; an SSH server and rsync (tests/machine/Dockerfile), reached over SSH alone,
;; as a real one.  Its port is open on 127.0.0.1 only.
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

(defun agent-workspace-remote-test-machine-start (&optional host)
  "A new machine, once it answers over SSH.  Skips the test without Docker.
HOST: its name for ssh, \"buildbox\" without."
  (agent-workspace-remote-test-machine--skip-without-docker)
  (agent-workspace-remote-test-machine-docker
   "build" "--quiet" "--tag" agent-workspace-remote-test-machine--image
   (expand-file-name "machine" agent-workspace-remote-test-dir))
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
                     (agent-workspace-remote-test-machine-docker
                      "run" "--detach" "--rm" "--publish" "127.0.0.1::22" "--env"
                      (concat "AUTHORIZED_KEY=" (with-temp-buffer
                                                  (insert-file-contents (concat key ".pub"))
                                                  (string-trim (buffer-string))))
                      agent-workspace-remote-test-machine--image)))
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
    (let ((tries 0))
      (while (not (eql 0 (call-process ssh nil nil nil "-o" "ConnectTimeout=5" host "true")))
        (when (> (setq tries (1+ tries)) 100)
          (error "The machine doesn't answer over SSH: %s"
                 (agent-workspace-remote-test-machine-docker "logs" (plist-get machine :id))))
        (sleep-for 0.1)))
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

(provide 'agent-workspace-remote-test-machine)
;;; agent-workspace-remote-test-machine.el ends here
