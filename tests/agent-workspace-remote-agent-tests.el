;;; agent-workspace-remote-agent-tests.el --- Tests for Agent workspace remote: an agent on a machine  -*- lexical-binding: t; -*-

;;; Commentary:

;; bin/agent-workspace-remote agent: a program that runs on a machine, its
;; input and its output here, whole and in order, and how it ends.  On
;; containers.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-test-agent)
(require 'agent-workspace-remote-test-worktree)

(ert-deftest agent-workspace-remote-agent/answers ()
  "Each line reaches the program, and its answers come back, in order.
Many at once and 1 MB in one too; what it writes on stderr comes there."
  (let* ((big (apply #'concat (cl-loop for i below 131072 collect (format "%07d " i))))
         (agent (agent-workspace-remote-test-agent--start
                 (agent-workspace-remote-test-machine) agent-workspace-remote-test-agent--answers))
         lines)
    (agent-workspace-remote-test-agent--exchange agent 1 5)
    (process-send-string agent (concat big "\n"))
    (agent-workspace-remote-test-agent--answers agent 6)
    (process-send-string agent (mapconcat (lambda (i) (format "λ %d\n" i)) (number-sequence 7 500) ""))
    (setq lines (agent-workspace-remote-test-agent--answers agent 500))
    ;; Not `equal' on all of it: ERT would print it.
    (should (= (length lines) 500))
    (should (string= (nth 5 lines) (concat "answer " big)))
    (should (equal (append (take 5 lines) (nthcdr 6 lines))
                   (append (agent-workspace-remote-test-agent--numbered "answer line " 5)
                           (mapcar (lambda (i) (format "answer λ %d" i)) (number-sequence 7 500)))))
    (process-send-eof agent)
    (let ((end (agent-workspace-remote-test-agent--ends agent 0)))
      (should (equal (split-string (plist-get end :err) "\n" t)
                     (agent-workspace-remote-test-agent--numbered "note " 500))))))

(ert-deftest agent-workspace-remote-agent/bytes ()
  "What's no text goes there and back as it is, a NUL and no newline at its end."
  (let* ((bytes (apply #'unibyte-string (cl-loop for i below 200000 collect (% (* i 7) 256))))
         (agent (agent-workspace-remote-test-agent--start (agent-workspace-remote-test-machine) "exec cat")))
    (set-process-coding-system agent 'binary 'binary)
    (with-current-buffer (process-buffer agent) (set-buffer-multibyte nil))
    (process-send-string agent bytes)
    (process-send-eof agent)
    (should (string= (plist-get (agent-workspace-remote-test-agent--ends agent 0 "\\`\\'") :out) bytes))))

(ert-deftest agent-workspace-remote-agent/its-own-status-and-folder ()
  "It runs in an empty folder of the library's, and its exit status comes back.
Its last words too; its folder goes, and that of one nobody came back for."
  (let ((machine (agent-workspace-remote-test-machine))
        (runs "ls .cache/agent-workspace-remote/agents/runs"))
    (agent-workspace-remote-test-run--on-machine
     machine "mkdir -p .cache/agent-workspace-remote/agents/runs/left")
    (let ((end (agent-workspace-remote-test-agent--ends
                (agent-workspace-remote-test-agent--start
                 machine "pwd; ls -A; read -t 1 line; echo last; echo words >&2; exit 7")
                7 "\\`words\n\\'")))
      (should (string-match-p "\\`/home/builder/\\.cache/agent-workspace-remote/agents/runs/[A-Za-z0-9]+/files\nlast\n\\'"
                              (plist-get end :out)))
      (should-not (member "left" (split-string (agent-workspace-remote-test-run--on-machine machine runs))))
      (should-not (member (nth 7 (split-string (plist-get end :out) "/"))
                          (split-string (agent-workspace-remote-test-run--on-machine machine runs)))))))

(ert-deftest agent-workspace-remote-agent/stopped ()
  "Each signal, to all of its group as acp.el's, or to it alone, stops the program.
So does the end of its input.  All that it started goes too, in time for
acp.el, which kills what's here 5 seconds later."
  (let* ((machine (agent-workspace-remote-test-machine))
         (agents (cl-loop for how in '(INT TERM HUP group end)
                          for seconds from 1811
                          collect (list how seconds
                                        (agent-workspace-remote-test-agent--start
                                         machine (agent-workspace-remote-test-jobs--family seconds))))))
    (pcase-dolist (`(,_ ,_ ,agent) agents) (agent-workspace-remote-test-run--says agent "started"))
    (pcase-dolist (`(,how ,seconds ,agent) agents)
      (let ((since (float-time)))
        (pcase how
          ('end (process-send-eof agent))
          ('group (agent-workspace-remote-test-machine-call "/bin/kill" "-TERM" "--" (format "-%d" (process-id agent))))
          (_ (signal-process agent how)))
        (should (equal (list how "started\n")
                       (list how (plist-get (agent-workspace-remote-test-agent--ends agent 130) :out))))
        (unless (eq how 'end) (should (< (- (float-time) since) 5)))
        ;; One of its processes ignores TERM: the machine kills it by itself.
        (agent-workspace-remote-test-jobs--none-left machine (format "sleep %d" seconds))))
    ;; The machine removes them by itself, once it's told that they were read.
    (agent-workspace-remote-test-wait
     (lambda () (equal "" (agent-workspace-remote-test-run--on-machine
                           machine "ls .cache/agent-workspace-remote/agents/runs")))
     "a run is still on the machine")))

;; The script has the operation's own `carry' and `new', whose processes would
;; make it too slow to meet a size half written: `dd' says that 7 bytes came.
(defconst agent-workspace-remote-agent-tests--sizes
  "cd \"$(mktemp -d)\" && : >out && eval \"$1\" || exit 1
dir=. last='' seen=0 reads=0
wake() { :; }
dd() { echo '7 bytes copied' >&2; [ ! -e stop ]; }
carry out &
# On a busy computer the one that writes may get far behind.
while [ $reads -lt 20000 ] || { [ $seen -le 700 ] && [ $reads -lt 2000000 ]; }; do
  new out $seen
  [ $new -ge 0 ] || { echo \"$((seen + new)) read after $seen\"; break; }
  seen=$((seen + new)) reads=$((reads + 1))
done
: >stop
wait
[ $new -lt 0 ] || new out $seen
read -r size _ <out.size
[ $size -gt 700 ] || echo \"only $size written\"
echo \"$((size - seen - new)) not read\"
rm -r \"$PWD\"
"
  "What reads the size of an output while it's written over, for sh.")

(ert-deftest agent-workspace-remote-agent/a-size-being-written ()
  "How much output there is, read as it's written over: never a part of a number.
A size too small would have the program stopped, one too big its output skipped."
  (let ((functions (with-temp-buffer
                     (insert-file-contents agent-workspace-remote-test-command)
                     ;; A job's script has a `new' too, before.
                     (re-search-forward "^agent_script() {")
                     (mapconcat (lambda (name)
                                  (re-search-forward (format "^%s() {\\(?:.*\n\\)+?}" name))
                                  (match-string 0))
                                '("carry" "new") "\n")))
        (count "count() { size=$(($2 + ${said%% byte*})); }\n"))
    (should (equal "0 not read"
                   (string-trim (agent-workspace-remote-test-run--on-machine
                                 (agent-workspace-remote-test-machine) agent-workspace-remote-agent-tests--sizes
                                 (concat count functions)))))))

(ert-deftest agent-workspace-remote-agent/killed-here ()
  "Its processes here killed outright: the machine stops the program by itself."
  (let* ((machine (agent-workspace-remote-test-machine))
         (process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=5" process-environment))
         (agent (agent-workspace-remote-test-agent--start machine (agent-workspace-remote-test-jobs--family 1821))))
    (agent-workspace-remote-test-run--says agent "started")
    (agent-workspace-remote-test-machine-call "/bin/kill" "-KILL" "--" (format "-%d" (process-id agent)))
    (agent-workspace-remote-test-jobs--none-left machine "sleep 1821")
    (delete-process agent)))

(ert-deftest agent-workspace-remote-agent/in-a-worktree ()
  "With --folder it runs in that worktree there, with --env's variables.
One that was never sent: it doesn't run."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "one" "one\n"))
         (process-environment (append '("A=an a = b" "B=b") process-environment)))
    (cl-flet ((run ()
                (agent-workspace-remote-test-worktree--call
                 machine dir "agent" "--machine" "buildbox" "--folder" dir "--env" "A" "--env" "NONE"
                 "--" "sh" "-c" "pwd; cat one; echo \"$A-$B-${NONE-unset}\"")))
      (agent-workspace-remote-test-ends (run) 125 "the worktree isn't there, in ~/.*: send it first")
      (let ((there (agent-workspace-remote-test-worktree--send machine dir)))
        (agent-workspace-remote-test-ends (run) 0)
        (should (equal (plist-get (run) :out) (format "%s\none\nan a = b--unset\n" there)))))))

(ert-deftest agent-workspace-remote-agent/wrong-uses ()
  "A wrong use, a label no machine has, or one not reached: 125, saying so."
  (let ((project (agent-workspace-remote-test-buildbox-project)))
    (pcase-dolist (`(,why . ,args)
                   '(("agent: on which machine" "--" "true")
                     ("agent: which command" "--on" "heavy")
                     ("agent: unknown argument \"--get\"" "--on" "heavy" "--get" "a" "--" "true")
                     ("--on or --machine, one of them" "--on" "heavy" "--machine" "buildbox" "--" "true")
                     ("--env 1A: a variable's name" "--on" "heavy" "--env" "1A" "--" "true")
                     ("nosuch" "--on" "nosuch" "--" "true")
                     ("buildbox can't be reached over SSH" "--on" "heavy" "--" "true")))
      (agent-workspace-remote-test-ends
       (apply #'agent-workspace-remote-test-command
              (plist-get (agent-workspace-remote-test-machine-ssh) :path) project "agent" args)
       125 why))))

(provide 'agent-workspace-remote-agent-tests)
;;; agent-workspace-remote-agent-tests.el ends here
