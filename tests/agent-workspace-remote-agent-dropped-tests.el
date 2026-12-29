;;; agent-workspace-remote-agent-dropped-tests.el --- Tests for Agent workspace remote: an agent's connection drops  -*- lexical-binding: t; -*-

;;; Commentary:

;; A program of bin/agent-workspace-remote agent goes on when the connection
;; drops, and nothing of its input or its output is lost or repeated; the
;; machine stops it if the connection stays lost.  On containers whose network
;; is cut.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-test-agent)

(ert-deftest agent-workspace-remote-agent-dropped/the-connection-comes-back ()
  "The network cut during an exchange: no line is lost or repeated, either way.
The process here is the same.  Twice, and lines are sent while it's cut."
  (agent-workspace-remote-test-with-machine started
    (let* ((machine (agent-workspace-remote-test-jobs--quick started))
           ;; It writes while it's cut, too.
           (agent (agent-workspace-remote-test-agent--start
                   machine (concat "(i=0; while [ $i -lt 400 ]; do i=$((i + 1)); echo \"own $i\"; sleep 0.1; done) & "
                                   agent-workspace-remote-test-agent--answers "; wait")))
           (line 0))
      (cl-flet* ((own (prefix) (agent-workspace-remote-test-agent--of agent prefix))
                 (send (count)
                   (dotimes (_ count)
                     (process-send-string agent (format "line %d\n" (cl-incf line)))
                     (accept-process-output nil 0.02))))
        (send 5)
        (agent-workspace-remote-test-wait (lambda () (= (length (own "answer ")) 5)) "No answer")
        (dotimes (time 2)
          (send 20)
          (agent-workspace-remote-test-jobs--network machine "down")
          (send 20)
          (agent-workspace-remote-test-wait
           (lambda () (= (agent-workspace-remote-test-agent--said agent "was lost; trying again for 5 minutes") (1+ time)))
           "The lost connection wasn't seen")
          (send 20)
          (agent-workspace-remote-test-jobs--network machine "up")
          (agent-workspace-remote-test-wait (lambda () (= (length (own "answer ")) line)) "Not all the answers came")
          (should (= (agent-workspace-remote-test-agent--said agent "buildbox: connected again") (1+ time)))
          (should (process-live-p agent)))
        (agent-workspace-remote-test-wait (lambda () (= (length (own "own ")) 400)) "Not all it wrote came")
        (should (equal (own "own ") (agent-workspace-remote-test-agent--numbered "own " 400)))
        (should (equal (own "answer ") (agent-workspace-remote-test-agent--numbered "answer line " line)))
        (process-send-eof agent)
        (should (equal (agent-workspace-remote-test-jobs--lines
                        (plist-get (agent-workspace-remote-test-agent--ends agent 0) :err) "note ")
                       (agent-workspace-remote-test-agent--numbered "note " line)))))))

;; What comes is passed on until 1000 bytes after the line "cut", then the
;; connection, whose process is $1, ends.  What still comes by it is
;; passed on once ~/late is there, until nobody reads it.
(defconst agent-workspace-remote-agent-dropped-tests--relay
  "while IFS= read -r line; do
  printf '%s\\n' \"$line\"
  [ \"$line\" != cut ] || break
done
dd bs=1 count=1000
kill -KILL \"$1\"
until [ -e late ]; do sleep 0.1; done
trap '' PIPE
while echo late; do sleep 0.1; done
: >unread
"
  "What passes a stream's input on, on a machine, for sh.")

(defun agent-workspace-remote-agent-dropped-tests--cutting (machine)
  "MACHINE with an `ssh' whose first stream is cut inside a piece."
  (agent-workspace-remote-test-run--on-machine
   machine "printf %s \"$1\" >relay; mkfifo held" agent-workspace-remote-agent-dropped-tests--relay)
  (let* ((machine (agent-workspace-remote-test-jobs--quick machine))
         (ssh (expand-file-name "bin/ssh" (plist-get machine :dir)))
         (real (concat ssh "-real")))
    (rename-file ssh real)
    (with-temp-file ssh
      (insert "#!/bin/sh\n"
              "for last; do :; done\n"
              "case $last in *aw-remote-stream-*) if mkdir \"$0.cut\" 2>/dev/null; then\n"
              ;; Every ssh of the command ends with the address and what to run.
              "  while [ \"$1\" != -- ]; do set -- \"$@\" \"$1\"; shift; done\n"
              "  host=$2; shift 3\n"
              "  exec " (shell-quote-argument real) " \"$@\" -- \"$host\" "
              (shell-quote-argument "exec 3<&0; sh relay $PPID <&3 >held 2>/dev/null & exec <held 3<&-; ") "\"$last\"\n"
              "fi ;; esac\n"
              "exec " (shell-quote-argument real) " \"$@\"\n"))
    (set-file-modes ssh #o755)
    machine))

(ert-deftest agent-workspace-remote-agent-dropped/cut-inside-a-piece ()
  "A connection lost partway through a piece, whose last bytes come late.
The piece was sent again meanwhile, and the program gets it once, whole."
  (agent-workspace-remote-test-with-machine started
    (let* ((agent (agent-workspace-remote-test-agent--start
                   (agent-workspace-remote-agent-dropped-tests--cutting started)
                   ;; It reads nothing at first: the pieces wait there.
                   "echo started; until [ -e ~/go ]; do sleep 0.1; done; exec cat"))
           (lines (lambda (text count) (mapconcat (lambda (i) (format "%s %d\n" text i)) (number-sequence 1 count) "")))
           ;; More than a pipe holds.
           (sent (concat (funcall lines "before" 20000) "cut\n" (funcall lines "after" 3000) "end\n")))
      (cl-flet ((there (script) (agent-workspace-remote-test-run--on-machine started script)))
        (agent-workspace-remote-test-run--says agent "started")
        (process-send-string agent sent)
        (agent-workspace-remote-test-wait
         (lambda () (equal "yes" (there "! grep -qx end .cache/agent-workspace-remote/agents/runs/*/in/* || echo yes")))
         "What was sent didn't come")
        (should (= (agent-workspace-remote-test-agent--said agent "buildbox: connected again") 1))
        (there ": >late")
        (agent-workspace-remote-test-wait (lambda () (equal "yes" (there "[ ! -e unread ] || echo yes")))
                                          "The late bytes were read to no end")
        (there ": >go")
        (process-send-eof agent)
        ;; Not `equal': ERT would print it.
        (should (string= (plist-get (agent-workspace-remote-test-agent--ends agent 0) :out)
                         (concat "started\n" sent)))))))

(ert-deftest agent-workspace-remote-agent-dropped/a-piece-nobody-was-told-of ()
  "A connection lost once a piece came whole, before the program's side was told.
The program gets it as the connection is back, not with the next piece."
  (agent-workspace-remote-test-with-machine started
    (let ((agent (agent-workspace-remote-test-agent--start
                  (agent-workspace-remote-test-jobs--quick started) agent-workspace-remote-test-agent--answers)))
      (cl-flet ((there (script)
                  (agent-workspace-remote-test-run--on-machine
                   started (concat "cd .cache/agent-workspace-remote/agents/runs/* && " script))))
        (agent-workspace-remote-test-agent--exchange agent 1 1)
        ;; The line that tells of it goes to a pipe nobody reads.
        (there "mv fed told && mkfifo fed")
        (process-send-string agent "line 2\n")
        (agent-workspace-remote-test-wait (lambda () (equal "yes" (there "[ ! -e in/2.whole ] || echo yes")))
                                          "The piece didn't come")
        (there "mv told fed && kill -KILL $(ps -A -o pid=,args= | awk '/[a]w-remote-stream-/ { print $1 }')")
        (should (equal (agent-workspace-remote-test-agent--answers agent 2) '("answer line 1" "answer line 2")))
        (process-send-eof agent)
        (agent-workspace-remote-test-agent--ends agent 0 "buildbox: connected again")))))

(ert-deftest agent-workspace-remote-agent-dropped/the-connection-stays-lost ()
  "The network cut for longer than the limit: 125, saying why.
The machine stops the program, with all it started.  One whose connection
comes back too late, its computer asleep meanwhile, says so."
  (agent-workspace-remote-test-with-machine started
    (let* ((machine (agent-workspace-remote-test-jobs--quick started))
           ;; The machine waits for twice that.
           (process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=10" process-environment))
           (agents (mapcar (lambda (seconds)
                             (agent-workspace-remote-test-agent--start
                              machine (agent-workspace-remote-test-jobs--family seconds)))
                           '(1801 1802))))
      (dolist (agent agents) (agent-workspace-remote-test-run--says agent "started"))
      (cl-flet ((asleep (signal)
                  (agent-workspace-remote-test-machine-call
                   "/bin/kill" (concat "-" signal) "--" (format "-%d" (process-id (cadr agents))))))
        (asleep "STOP")
        (unwind-protect
            (progn
              (agent-workspace-remote-test-jobs--network machine "down")
              (agent-workspace-remote-test-agent--ends
               (car agents) 125 "the connection to buildbox was lost, and didn't come back in 10 seconds")
              (dolist (seconds '(1801 1802))
                (agent-workspace-remote-test-jobs--none-left machine (format "sleep %d" seconds)))
              (agent-workspace-remote-test-jobs--network machine "up"))
          (asleep "CONT")))
      (agent-workspace-remote-test-agent--ends
       (cadr agents) 125 "buildbox stopped the command, as it hadn't heard from here for 20 seconds")
      (agent-workspace-remote-test-jobs--none-left machine "aw-remote-"))))

(ert-deftest agent-workspace-remote-agent-dropped/the-machine-restarted ()
  "The machine restarted meanwhile: 125, as the program is gone."
  (agent-workspace-remote-test-with-machine started
    (let ((agent (agent-workspace-remote-test-agent--start
                  (agent-workspace-remote-test-jobs--quick started) "echo started; sleep 300")))
      (agent-workspace-remote-test-run--says agent "started")
      (agent-workspace-remote-test-machine-restart started)
      (agent-workspace-remote-test-agent--ends
       agent 125 "buildbox: the command is gone, and how it ended isn't known: the machine was started again$"))))

(provide 'agent-workspace-remote-agent-dropped-tests)
;;; agent-workspace-remote-agent-dropped-tests.el ends here
