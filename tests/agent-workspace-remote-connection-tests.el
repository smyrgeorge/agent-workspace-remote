;;; agent-workspace-remote-connection-tests.el --- Tests for Agent workspace remote: its connection  -*- lexical-binding: t; -*-

;;; Commentary:

;; The SSH connection that bin/agent-workspace-remote's commands share: one
;; for all, nothing forwarded over it, another once it's lost, and none waited
;; for long.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)

(ert-deftest agent-workspace-remote-connection/one-connection ()
  "Commands in a row, rsync's too, share one connection.
Its socket is in a folder of the user's alone; closed, neither it nor its
process is left."
  (agent-workspace-remote-test-with-machine machine
    (let ((project (agent-workspace-remote-test-buildbox-project))
          (before (agent-workspace-remote-test-machine-logins machine)))
      (dotimes (_ 2)
        (agent-workspace-remote-test-ends
         (agent-workspace-remote-test-command-on machine project "run" "--on" "heavy" "--" "true") 0))
      (should (equal (- (agent-workspace-remote-test-machine-logins machine) before) 1))
      (should (agent-workspace-remote-test-connections))
      (let ((dir (expand-file-name "aw-remote" server-socket-dir)))
        (should (equal (file-modes dir) #o700))
        (should (eql 0 (call-process "pgrep" nil nil nil "-f" dir)))
        (agent-workspace-remote-test-connections-close)
        (agent-workspace-remote-test-wait
         (lambda () (and (not (agent-workspace-remote-test-connections))
                         (eql 1 (call-process "pgrep" nil nil nil "-f" dir))))
         "A connection is left")))))

(ert-deftest agent-workspace-remote-connection/nothing-forwarded ()
  "No agent or port is forwarded, though the SSH configuration says so."
  (agent-workspace-remote-test-with-machine machine
    (let* ((project (agent-workspace-remote-test-buildbox-project))
           (config (expand-file-name "config" (plist-get machine :dir)))
           (ssh (expand-file-name "bin/ssh" (plist-get machine :dir)))
           (socket (expand-file-name "agent" (make-temp-file "/tmp/aw-agent-" t)))
           (agent (start-process "ssh-agent" nil "ssh-agent" "-D" "-a" socket))
           (process-environment (cons (concat "SSH_AUTH_SOCK=" socket) process-environment))
           (seen "echo \"agent:$SSH_AUTH_SOCK\"; netstat -ltn | grep -c :7654"))
      (set-process-query-on-exit-flag agent nil)
      (unwind-protect
          (progn
            (agent-workspace-remote-test-wait (lambda () (file-exists-p socket)) "No ssh-agent")
            (with-temp-buffer
              (insert-file-contents config)
              (while (search-forward "  IdentityAgent none\n" nil t) (replace-match ""))
              (goto-char (point-max))
              (insert "  ForwardAgent yes\n  RemoteForward 127.0.0.1:7654 127.0.0.1:9\n")
              (write-region nil nil config nil 'silent))
            ;; The machine allows both: they'd be there.
            (agent-workspace-remote-test-machine-exec
             machine "sh" "-c" "sed -i 's/^AllowTcpForwarding.*/AllowTcpForwarding yes/' /etc/ssh/sshd_config")
            (agent-workspace-remote-test-machine-restart machine)
            (let ((plain (agent-workspace-remote-test-machine-call ssh "buildbox" (concat seen "; true"))))
              (should (string-match-p "\\`agent:/.*\n1\\'" plain)))
            (let ((run (agent-workspace-remote-test-command-on
                        machine project "run" "--on" "heavy" "--" "sh" "-c" (concat seen "; true"))))
              (agent-workspace-remote-test-ends run 0)
              (should (equal (plist-get run :out) "agent:\n0\n"))))
        (delete-process agent)
        (delete-directory (file-name-directory socket) t)))))

(ert-deftest agent-workspace-remote-connection/connects-again ()
  "The machine restarted, the next command connects again.
So it does when the shared connection is dead and nothing here knows it."
  (agent-workspace-remote-test-with-machine machine
    (let ((project (agent-workspace-remote-test-buildbox-project)))
      (cl-flet ((runs ()
                  (let ((run (agent-workspace-remote-test-command-on
                              machine project "run" "--on" "heavy" "--" "echo" "ran")))
                    (agent-workspace-remote-test-ends run 0)
                    (should (equal (plist-get run :out) "ran\n")))))
        (runs)
        (agent-workspace-remote-test-machine-restart machine)
        (runs)
        ;; Its process there stopped: open, and silent.
        (let ((before (agent-workspace-remote-test-machine-logins machine)))
          (agent-workspace-remote-test-machine-exec machine "pkill" "-STOP" "-u" "builder" "sshd")
          (runs)
          (should (equal (- (agent-workspace-remote-test-machine-logins machine) before) 1)))))))

(ert-deftest agent-workspace-remote-connection/two-at-once ()
  "What ssh says when another job opened the connection first isn't shown.
What else it says is."
  (let* ((project (agent-workspace-remote-test-buildbox-project))
         (dir (make-temp-file (expand-file-name "ssh-" agent-workspace-remote-test-tmp) t))
         (ssh (expand-file-name "ssh" dir)))
    (with-temp-file ssh
      (insert "#!/bin/sh\ncase \" $* \" in *' -O '*) exit 255 ;; *' true ') ;; *) exec "
              (shell-quote-argument
               (expand-file-name "bin/ssh" (plist-get (agent-workspace-remote-test-machine) :dir)))
              " \"$@\" ;; esac\n"
              "printf 'ControlSocket /tmp/x/y already exists, disabling multiplexing\\r\\n' >&2\n"
              "echo 'Welcome' >&2\n"))
    (set-file-modes ssh #o755)
    (let ((run (agent-workspace-remote-test-command (concat dir path-separator (getenv "PATH")) project
                                                    "run" "--on" "heavy" "--" "echo" "ran")))
      (should (equal run '(:status 0 :out "ran\n" :err "Welcome\n"))))))

(ert-deftest agent-workspace-remote-connection/no-answer ()
  "A machine that takes the connection and says nothing: 125, in time."
  (agent-workspace-remote-test-with-machine machine
    (let ((project (agent-workspace-remote-test-buildbox-project))
          (start (float-time)))
      (agent-workspace-remote-test-machine-docker "pause" (plist-get machine :id))
      (let ((run (agent-workspace-remote-test-command-on machine project "run" "--on" "heavy" "--" "echo" "ran")))
        (agent-workspace-remote-test-ends run 125 "buildbox can't be reached over SSH")
        (should (equal (plist-get run :out) "")))
      (should (< (- (float-time) start) 20)))))

(ert-deftest agent-workspace-remote-connection/a-folder-for-the-socket ()
  "A link in the place of the socket's folder isn't used, nor changed.
The one in /tmp is, in its stead."
  (let* ((project (agent-workspace-remote-test-buildbox-project))
         (runtime (make-temp-file "/tmp/aw-runtime-" t))
         (other (make-temp-file "/tmp/aw-other-" t))
         (dir (make-temp-file (expand-file-name "ssh-" agent-workspace-remote-test-tmp) t))
         (log (expand-file-name "log" dir))
         (ssh (expand-file-name "ssh" dir)))
    (with-temp-file ssh (insert "#!/bin/sh\necho \"$@\" >>" (shell-quote-argument log) "\nexit 255\n"))
    (set-file-modes ssh #o755)
    (set-file-modes other #o755)
    (cl-flet ((path ()
                (write-region "" nil log nil 'silent)
                (let ((agent-workspace-remote-test-runtime-dir runtime))
                  (agent-workspace-remote-test-ends
                   (agent-workspace-remote-test-command (concat dir path-separator (getenv "PATH")) project
                                                        "run" "--on" "heavy" "--" "true")
                   125 "buildbox can't be reached"))
                (with-temp-buffer
                  (insert-file-contents log)
                  (and (re-search-forward "ControlPath=\\([^ ]+\\)/%C" nil t) (match-string 1)))))
      (unwind-protect
          (progn
            (should (equal (path) (concat runtime "/aw-remote")))
            (delete-directory (concat runtime "/aw-remote"))
            (make-symbolic-link other (concat runtime "/aw-remote"))
            (should (equal (path) (format "/tmp/aw-remote-%d" (user-uid))))
            (should (equal (file-modes other) #o755)))
        (delete-directory runtime t)
        (delete-directory other t)))))

(provide 'agent-workspace-remote-connection-tests)
;;; agent-workspace-remote-connection-tests.el ends here
