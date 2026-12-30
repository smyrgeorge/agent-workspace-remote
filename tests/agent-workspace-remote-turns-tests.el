;;; agent-workspace-remote-turns-tests.el --- Tests for Agent workspace remote: files synced around turns  -*- lexical-binding: t; -*-

;;; Commentary:

;; The Emacs that sits between an agent and yours, with a stand-in for
;; bin/agent-workspace-remote: a test says what the agent writes, and how each
;; sync goes, and reads what came to the agent, and to Emacs.  On no machine.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-agents)
(require 'agent-workspace-remote-turns)

(defconst agent-workspace-remote-turns-tests--stand-in
  "#!/bin/sh
cd \"${0%/*}\" || exit 99
echo \"$*\" >>runs
echo $$ >>groups
case $1 in
  agent)
    # Over with the Emacs between, however the test ended: `say' may never be
    # written to again, and `cat' would wait for good.
    until_over() { while kill -0 $PPID; do sleep 0.1; done; kill -s KILL -- -$$; }
    if [ -e deaf ]; then
      exec <&-
      until_over </dev/null >/dev/null 2>&1 &
      : >input-ended
      exec cat say
    fi
    until_over </dev/null >/dev/null 2>&1 &
    # A command in the background reads nothing by itself.
    exec 3<&0
    { cat <&3 >>got; : >input-ended; } &
    cat say
    kill $! 2>/dev/null
    exit \"$(cat status)\" ;;
esac
if [ \"$1\" = background ]; then cat listed; else echo \"$1\" >>syncs; fi
if [ -e \"hold-$1\" ]; then
  trap 'echo stopped >>syncs; exit 130' TERM
  # Over with the Emacs between too: a test that failed never lets it go.  And
  # with the test's: killed, the one between waits for its sync to end.
  while [ -e \"hold-$1\" ]; do
    { kill -0 $PPID && kill -0 \"$(cat tests-emacs)\"; } 2>/dev/null || exit 99
    sleep 0.05
  done
fi
[ -e \"fail-$1\" ] || exit 0
read -r status <\"fail-$1\"
echo \"agent-workspace-remote: the $1 failed λ\" >&2
echo done >>\"failed-$1\"
exit \"$status\"
"
  "The command: `agent' has what the test says, a sync does as it's told.
`background' lists what the test says.")

(defvar agent-workspace-remote-turns-tests--dir nil "The stand-in's folder, while a test runs.")
(defvar agent-workspace-remote-turns-tests--process nil "The Emacs between, while a test runs.")
(defvar agent-workspace-remote-turns-tests--deaf nil "Non-nil for an agent that closes its input as it starts.")
(defvar agent-workspace-remote-turns-tests--others "/o" "The folder of the agent's worktrees of other repositories.")
(defvar agent-workspace-remote-turns-tests--say nil "What writes for the agent, while a test runs.")

(defun agent-workspace-remote-turns-tests--file (name)
  "The full path of NAME, in the stand-in's folder."
  (expand-file-name name agent-workspace-remote-turns-tests--dir))

(defun agent-workspace-remote-turns-tests--put (name &optional text)
  "Write TEXT to NAME, in the stand-in's folder."
  (write-region (or text "") nil (agent-workspace-remote-turns-tests--file name) nil 'silent))

(defun agent-workspace-remote-turns-tests--lines (name)
  "The lines of NAME, in the stand-in's folder; none if it isn't there."
  (let ((file (agent-workspace-remote-turns-tests--file name)))
    (when (file-exists-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (split-string (buffer-string) "\n" t)))))

(defun agent-workspace-remote-turns-tests--came ()
  "The lines that came to Emacs."
  (with-current-buffer (process-buffer agent-workspace-remote-turns-tests--process)
    (split-string (buffer-string) "\n" t)))

(defun agent-workspace-remote-turns-tests--emacs (line)
  "Emacs sends LINE."
  (process-send-string agent-workspace-remote-turns-tests--process (concat line "\n")))

(defun agent-workspace-remote-turns-tests--agent (line)
  "The agent writes LINE."
  (process-send-string agent-workspace-remote-turns-tests--say (concat line "\n")))

(defun agent-workspace-remote-turns-tests--prompt (id &optional text)
  "The line of a prompt ID, TEXT."
  (format "{\"jsonrpc\":\"2.0\",\"id\":%d,\"method\":\"session/prompt\",\"params\":{\"sessionId\":\"s\",\"prompt\":[{\"type\":\"text\",\"text\":%s}]}}"
          id (json-serialize (or text "go"))))

(defun agent-workspace-remote-turns-tests--answer (id)
  "The line that answers the prompt ID."
  (format "{\"jsonrpc\":\"2.0\",\"id\":%d,\"result\":{\"stopReason\":\"end_turn\"}}" id))

(defun agent-workspace-remote-turns-tests--update (update)
  "The line of UPDATE, JSON's text without its braces."
  (format "{\"jsonrpc\":\"2.0\",\"method\":\"session/update\",\"params\":{\"sessionId\":\"s\",\"update\":{%s}}}" update))

(defun agent-workspace-remote-turns-tests--until (function expected)
  "Wait until FUNCTION returns EXPECTED."
  (condition-case nil
      (agent-workspace-remote-test-wait (lambda () (equal (funcall function) expected)) "what was expected")
    (error nil))
  (should (equal (funcall function) expected)))

(defun agent-workspace-remote-turns-tests--got (&rest lines)
  "Wait until the agent got LINES, and no other."
  (agent-workspace-remote-turns-tests--until (lambda () (agent-workspace-remote-turns-tests--lines "got")) lines))

(defun agent-workspace-remote-turns-tests--synced (&rest syncs)
  "Wait until SYNCS began, and no other: \"send\"."
  (agent-workspace-remote-turns-tests--until (lambda () (agent-workspace-remote-turns-tests--lines "syncs")) syncs))

(defun agent-workspace-remote-turns-tests--shown (&rest lines)
  "Wait until LINES came to Emacs, and no other."
  (agent-workspace-remote-turns-tests--until #'agent-workspace-remote-turns-tests--came lines))

(defun agent-workspace-remote-turns-tests--error (id)
  "Wait for the error that answers ID, and return its text."
  (let ((line (agent-workspace-remote-test-wait
               (lambda ()
                 (seq-find (lambda (line) (and (string-search (format "\"id\":%d" id) line) (string-search "\"error\"" line)))
                           (agent-workspace-remote-turns-tests--came)))
               (format "the error of %d" id))))
    (plist-get (plist-get (json-parse-string line :object-type 'plist) :error) :message)))

(defun agent-workspace-remote-turns-tests--turn (id)
  "The prompt ID given to the agent, its turn begun."
  (agent-workspace-remote-turns-tests--emacs (agent-workspace-remote-turns-tests--prompt id))
  (agent-workspace-remote-test-wait
   (lambda () (member (agent-workspace-remote-turns-tests--prompt id) (agent-workspace-remote-turns-tests--lines "got")))
   "the prompt"))

(defun agent-workspace-remote-turns-tests--none-left ()
  "Wait until nothing of the stand-in is left: each run of it leads a group."
  (dolist (group (agent-workspace-remote-turns-tests--lines "groups"))
    (agent-workspace-remote-test-wait
     (lambda () (not (eql 0 (signal-process (- (string-to-number group)) 0)))) "the stand-in's end")))

(defmacro agent-workspace-remote-turns-tests--with (quiet &rest body)
  "Run BODY with an Emacs between, QUIET its seconds of quiet."
  (declare (indent 1) (debug t))
  `(let ((agent-workspace-remote-turns-tests--dir (make-temp-file "turns" t)))
     (agent-workspace-remote-turns-tests--put "remote" agent-workspace-remote-turns-tests--stand-in)
     (set-file-modes (agent-workspace-remote-turns-tests--file "remote") #o755)
     (agent-workspace-remote-turns-tests--put "tests-emacs" (number-to-string (emacs-pid)))
     (agent-workspace-remote-turns-tests--put "status" "0")
     (agent-workspace-remote-turns-tests--put "listed" "agent 1\n")
     (when agent-workspace-remote-turns-tests--deaf
       (agent-workspace-remote-turns-tests--put "deaf"))
     (call-process "mkfifo" nil nil nil (agent-workspace-remote-turns-tests--file "say"))
     (let* ((agent-workspace-remote-turns-tests--process
             (make-process
              :name "between" :buffer (generate-new-buffer " *between*") :noquery t :connection-type 'pipe
              :coding 'utf-8-unix :stderr (get-buffer-create " *between's errors*")
              :command (append (agent-workspace-remote--turns-command
                                "A=1" (agent-workspace-remote-turns-tests--file "remote")
                                "buildbox" "/w" "/p" agent-workspace-remote-turns-tests--others '_claude/origin ,quiet "\\`sh -c "
                                (agent-workspace-remote-turns-tests--file "count") '("ONE"))
                               '("the-agent" "--version" "a b"))))
            (agent-workspace-remote-turns-tests--say
             (make-process :name "say" :noquery t :connection-type 'pipe :coding 'utf-8-unix
                           :command (list "sh" "-c" "exec cat >\"$1\"" "sh" (agent-workspace-remote-turns-tests--file "say")))))
       (unwind-protect
           (progn ,@body)
         (delete-process agent-workspace-remote-turns-tests--say)
         (delete-process agent-workspace-remote-turns-tests--process))
       (agent-workspace-remote-turns-tests--none-left))))

(ert-deftest agent-workspace-remote-turns/a-turn ()
  "The files go first, then the prompt; the work is back, then the answer comes.
All else goes through as it came, whatever it is."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--emacs "{\"id\":1,\"method\":\"initialize\"}")
    (agent-workspace-remote-turns-tests--emacs "no JSON λ")
    (agent-workspace-remote-turns-tests--got "{\"id\":1,\"method\":\"initialize\"}" "no JSON λ")
    (should (equal (agent-workspace-remote-turns-tests--lines "runs")
                   '("agent --machine buildbox --folder /w --project /p --env ONE -- the-agent --version a b")))
    (agent-workspace-remote-turns-tests--put "hold-send")
    (agent-workspace-remote-turns-tests--put "hold-bring")
    (agent-workspace-remote-turns-tests--emacs (agent-workspace-remote-turns-tests--prompt 2))
    (agent-workspace-remote-turns-tests--synced "send")
    (should (equal (cdr (agent-workspace-remote-turns-tests--lines "runs"))
                   '("background --folder /w --project /p --machine buildbox"
                     "send --folder /w --project /p --others /o --machine buildbox --bring")))
    (should (= (length (agent-workspace-remote-turns-tests--lines "got")) 2))
    (delete-file (agent-workspace-remote-turns-tests--file "hold-send"))
    (agent-workspace-remote-turns-tests--got "{\"id\":1,\"method\":\"initialize\"}" "no JSON λ"
                                             (agent-workspace-remote-turns-tests--prompt 2))
    (agent-workspace-remote-turns-tests--agent "{ its own \\u03bb λ")
    (agent-workspace-remote-turns-tests--shown "{ its own \\u03bb λ")
    (agent-workspace-remote-turns-tests--agent (agent-workspace-remote-turns-tests--answer 2))
    (agent-workspace-remote-turns-tests--synced "send" "bring")
    (should (= (length (agent-workspace-remote-turns-tests--came)) 1))
    (delete-file (agent-workspace-remote-turns-tests--file "hold-bring"))
    (agent-workspace-remote-turns-tests--shown "{ its own \\u03bb λ" (agent-workspace-remote-turns-tests--answer 2))))

(ert-deftest agent-workspace-remote-turns/a-text-like-a-message ()
  "What a prompt, or an answer's text, looks like starts and ends no turn."
  (agent-workspace-remote-turns-tests--with 60
    (let ((like (agent-workspace-remote-turns-tests--update
                 (concat "\"sessionUpdate\":\"agent_message_chunk\",\"content\":{\"type\":\"text\",\"text\":"
                         (json-serialize (agent-workspace-remote-turns-tests--answer 2)) "}")))
          (prompt (agent-workspace-remote-turns-tests--prompt 2 (agent-workspace-remote-turns-tests--answer 2)))
          (command "{\"id\":7,\"method\":\"x\",\"params\":{\"method\":\"session/prompt\",\"id\":8}}"))
      (agent-workspace-remote-turns-tests--emacs command)
      (agent-workspace-remote-turns-tests--got command)
      (agent-workspace-remote-turns-tests--emacs prompt)
      (agent-workspace-remote-turns-tests--got command prompt)
      (agent-workspace-remote-turns-tests--agent like)
      (agent-workspace-remote-turns-tests--shown like)
      (agent-workspace-remote-turns-tests--synced "send")
      ;; The agent's own request has an id too, the prompt's by chance.
      (agent-workspace-remote-turns-tests--agent "{\"id\":2,\"method\":\"session/request_permission\"}")
      (agent-workspace-remote-turns-tests--emacs "{\"id\":2,\"result\":{}}")
      (agent-workspace-remote-turns-tests--got command prompt "{\"id\":2,\"result\":{}}")
      (agent-workspace-remote-turns-tests--synced "send"))))

(ert-deftest agent-workspace-remote-turns/a-long-line ()
  "A message of many reads is one."
  (agent-workspace-remote-turns-tests--with 60
    (let ((line (format "{\"id\":1,\"result\":\"%s\"}" (make-string 1000000 ?λ))))
      (agent-workspace-remote-turns-tests--agent line)
      (agent-workspace-remote-turns-tests--shown line))))

(ert-deftest agent-workspace-remote-turns/steered ()
  "A prompt in a turn goes on with it: the work is back at the last answer."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--turn 1)
    (agent-workspace-remote-turns-tests--turn 2)
    (agent-workspace-remote-turns-tests--agent (agent-workspace-remote-turns-tests--answer 1))
    (agent-workspace-remote-turns-tests--shown (agent-workspace-remote-turns-tests--answer 1))
    (agent-workspace-remote-turns-tests--synced "send")
    (agent-workspace-remote-turns-tests--agent (agent-workspace-remote-turns-tests--answer 2))
    (agent-workspace-remote-turns-tests--shown (agent-workspace-remote-turns-tests--answer 1)
                                               (agent-workspace-remote-turns-tests--answer 2))
    (agent-workspace-remote-turns-tests--synced "send" "bring")))

(ert-deftest agent-workspace-remote-turns/not-sent ()
  "The files not sent: the agent never gets the prompt, and it's said why.
The next one is a turn as any."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--put "fail-send" "125\n")
    (agent-workspace-remote-turns-tests--emacs (agent-workspace-remote-turns-tests--prompt 1))
    (should (equal (agent-workspace-remote-turns-tests--error 1)
                   "The files couldn't be sent to buildbox, so the agent didn't get this prompt:\nthe send failed λ"))
    (delete-file (agent-workspace-remote-turns-tests--file "fail-send"))
    (agent-workspace-remote-turns-tests--turn 2)
    (agent-workspace-remote-turns-tests--got (agent-workspace-remote-turns-tests--prompt 2))
    ;; Not tried again by itself: it may have asked the user something.
    (agent-workspace-remote-turns-tests--synced "send" "send")))

(ert-deftest agent-workspace-remote-turns/not-back ()
  "The work not back: the turn ends with why, a refusal at once."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--put "fail-bring" "1\n")
    (agent-workspace-remote-turns-tests--turn 1)
    (agent-workspace-remote-turns-tests--agent (agent-workspace-remote-turns-tests--answer 1))
    (should (equal (agent-workspace-remote-turns-tests--error 1)
                   "The turn is over, but its work couldn't be brought back from buildbox:\nthe bring failed λ\nNothing is lost: it stays there, and your next prompt brings it back first."))
    (agent-workspace-remote-turns-tests--synced "send" "bring")
    (should (= (length (agent-workspace-remote-turns-tests--came)) 1))))

(ert-deftest agent-workspace-remote-turns/brought-again ()
  "A failure to bring the work back that may pass is tried again."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--put "fail-bring" "125\n")
    (agent-workspace-remote-turns-tests--turn 1)
    (agent-workspace-remote-turns-tests--agent (agent-workspace-remote-turns-tests--answer 1))
    (agent-workspace-remote-test-wait (lambda () (agent-workspace-remote-turns-tests--lines "failed-bring")) "the first")
    (delete-file (agent-workspace-remote-turns-tests--file "fail-bring"))
    (agent-workspace-remote-turns-tests--shown (agent-workspace-remote-turns-tests--answer 1))
    (agent-workspace-remote-turns-tests--synced "send" "bring" "bring")))

(ert-deftest agent-workspace-remote-turns/cancelled-before ()
  "A prompt cancelled while its files are sent: the agent hears of neither."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--put "hold-send")
    (agent-workspace-remote-turns-tests--emacs (agent-workspace-remote-turns-tests--prompt 1))
    (agent-workspace-remote-turns-tests--synced "send")
    (agent-workspace-remote-turns-tests--emacs "{\"method\":\"session/cancel\",\"params\":{\"sessionId\":\"s\"}}")
    (agent-workspace-remote-turns-tests--shown "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"stopReason\":\"cancelled\"}}")
    (agent-workspace-remote-turns-tests--synced "send" "stopped")
    (agent-workspace-remote-turns-tests--emacs "{\"id\":5}")
    (agent-workspace-remote-turns-tests--got "{\"id\":5}")))

(ert-deftest agent-workspace-remote-turns/cut-off-as-files-are-sent ()
  "A test that ends while a sync is held leaves nothing of the stand-in."
  (let (dir)
    (catch 'cut-off
      (agent-workspace-remote-turns-tests--with 60
        (setq dir agent-workspace-remote-turns-tests--dir)
        (agent-workspace-remote-turns-tests--put "hold-send")
        (agent-workspace-remote-turns-tests--emacs (agent-workspace-remote-turns-tests--prompt 1))
        (agent-workspace-remote-turns-tests--synced "send")
        (throw 'cut-off nil)))
    (let ((agent-workspace-remote-turns-tests--dir dir))
      (should (file-exists-p (agent-workspace-remote-turns-tests--file "hold-send")))
      ;; The agent, what lists its commands, and the sync.
      (should (= (length (agent-workspace-remote-turns-tests--lines "groups")) 3))
      (agent-workspace-remote-turns-tests--none-left))))

(ert-deftest agent-workspace-remote-turns/killed-as-files-are-sent ()
  "A sync that's held ends once the tests' Emacs is gone, the one between there."
  (agent-workspace-remote-turns-tests--with 60
    (let* ((gone (make-process :name "gone" :command '("true") :connection-type 'pipe :noquery t))
           (pid (process-id gone)))
      (agent-workspace-remote-test-wait (lambda () (not (process-live-p gone))) "an end")
      (agent-workspace-remote-turns-tests--put "hold-send")
      (agent-workspace-remote-turns-tests--emacs (agent-workspace-remote-turns-tests--prompt 1))
      (agent-workspace-remote-turns-tests--synced "send")
      (agent-workspace-remote-turns-tests--put "tests-emacs" (number-to-string pid))
      (should (string-search "couldn't be sent" (agent-workspace-remote-turns-tests--error 1)))
      (should (process-live-p agent-workspace-remote-turns-tests--process)))))

(ert-deftest agent-workspace-remote-turns/its-own-turn ()
  "A turn that the agent started: the work is back before the update that ends it."
  (agent-workspace-remote-turns-tests--with 60
    (let ((tool (agent-workspace-remote-turns-tests--update "\"sessionUpdate\":\"tool_call\",\"toolCallId\":\"t\""))
          (usage (agent-workspace-remote-turns-tests--update "\"sessionUpdate\":\"usage_update\""))
          (end (agent-workspace-remote-turns-tests--update
                "\"sessionUpdate\":\"usage_update\",\"_meta\":{\"_claude/origin\":{\"kind\":\"task-notification\"}}")))
      (agent-workspace-remote-turns-tests--put "hold-bring")
      ;; With none begun, it ends none.
      (agent-workspace-remote-turns-tests--agent end)
      (agent-workspace-remote-turns-tests--agent tool)
      (agent-workspace-remote-turns-tests--agent usage)
      (agent-workspace-remote-turns-tests--agent end)
      (agent-workspace-remote-turns-tests--synced "bring")
      (agent-workspace-remote-turns-tests--shown end tool usage)
      (delete-file (agent-workspace-remote-turns-tests--file "hold-bring"))
      (agent-workspace-remote-turns-tests--shown end tool usage end)
      ;; Not back: said as the agent's own words, and the turn is over all the same.
      (agent-workspace-remote-turns-tests--put "fail-bring" "1\n")
      (sleep-for 2.2)
      (agent-workspace-remote-turns-tests--agent tool)
      (agent-workspace-remote-turns-tests--agent end)
      (agent-workspace-remote-test-wait (lambda () (= (length (agent-workspace-remote-turns-tests--came)) 7)) "why")
      (let ((said (nth 5 (agent-workspace-remote-turns-tests--came))))
        (should (string-search "\"agent_message_chunk\"" said))
        (should (string-search "the bring failed λ" said))))))

(ert-deftest agent-workspace-remote-turns/its-own-turn-meanwhile ()
  "A turn that the agent starts while the one before is brought back is one too.
Its work is back, and Emacs gets it late enough to see that the agent works."
  (agent-workspace-remote-turns-tests--with 60
    (let ((tool (agent-workspace-remote-turns-tests--update "\"sessionUpdate\":\"tool_call\",\"toolCallId\":\"t\""))
          (end (agent-workspace-remote-turns-tests--update
                "\"sessionUpdate\":\"usage_update\",\"_meta\":{\"_claude/origin\":{\"kind\":\"task-notification\"}}"))
          (answer (agent-workspace-remote-turns-tests--answer 1))
          told)
      (agent-workspace-remote-turns-tests--put "hold-bring")
      (agent-workspace-remote-turns-tests--turn 1)
      (agent-workspace-remote-turns-tests--agent answer)
      (agent-workspace-remote-turns-tests--synced "send" "bring")
      (sleep-for 2.2)
      (agent-workspace-remote-turns-tests--agent tool)
      (agent-workspace-remote-turns-tests--agent end)
      (sleep-for 0.3)
      (delete-file (agent-workspace-remote-turns-tests--file "hold-bring"))
      (agent-workspace-remote-turns-tests--shown answer)
      (setq told (float-time))
      (agent-workspace-remote-test-wait (lambda () (member tool (agent-workspace-remote-turns-tests--came))) "its turn")
      ;; agent-workspace's `agent-workspace--turn-late'.
      (should (> (- (float-time) told) 2))
      (agent-workspace-remote-turns-tests--shown answer tool end)
      (agent-workspace-remote-turns-tests--synced "send" "bring" "bring"))))

(ert-deftest agent-workspace-remote-turns/quiet ()
  "A turn that the agent started, and never said is over, is once it's quiet.
Not while a tool of it runs."
  (agent-workspace-remote-turns-tests--with 0.5
    (agent-workspace-remote-turns-tests--agent
     (agent-workspace-remote-turns-tests--update "\"sessionUpdate\":\"tool_call\",\"toolCallId\":\"t\",\"status\":\"in_progress\""))
    (sleep-for 1.5)
    (agent-workspace-remote-turns-tests--synced)
    (agent-workspace-remote-turns-tests--agent
     (agent-workspace-remote-turns-tests--update "\"sessionUpdate\":\"tool_call_update\",\"toolCallId\":\"t\",\"status\":\"completed\""))
    (agent-workspace-remote-turns-tests--synced "bring")))

(ert-deftest agent-workspace-remote-turns/no-turn ()
  "An old session told again, and what comes just after a turn, start none."
  (agent-workspace-remote-turns-tests--with 0.2
    (let ((chunk (agent-workspace-remote-turns-tests--update "\"sessionUpdate\":\"agent_message_chunk\"")))
      (agent-workspace-remote-turns-tests--emacs "{\"id\":1,\"method\":\"session/load\"}")
      (agent-workspace-remote-turns-tests--got "{\"id\":1,\"method\":\"session/load\"}")
      (agent-workspace-remote-turns-tests--agent chunk)
      (agent-workspace-remote-turns-tests--agent "{\"id\":1,\"result\":null}")
      (agent-workspace-remote-turns-tests--agent chunk)
      (agent-workspace-remote-turns-tests--shown chunk "{\"id\":1,\"result\":null}" chunk)
      (sleep-for 0.8)
      (agent-workspace-remote-turns-tests--synced))))

(ert-deftest agent-workspace-remote-turns/not-signed-in ()
  "An agent that isn't signed in is said to be so on its machine."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--agent "{\"id\":3,\"error\":{\"code\":-32000,\"message\":\"Authentication required\"}}")
    (should (equal (agent-workspace-remote-turns-tests--error 3)
                   "Authentication required\nThe agent isn't signed in on buildbox: sign in there once, in a terminal, with its own program."))))

(ert-deftest agent-workspace-remote-turns/the-agent-ends ()
  "The agent gone in a turn: its work is brought back, then its status is ours."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--put "status" "7")
    (agent-workspace-remote-turns-tests--turn 1)
    (process-send-eof agent-workspace-remote-turns-tests--say)
    (agent-workspace-remote-test-wait (lambda () (not (process-live-p agent-workspace-remote-turns-tests--process))) "its end")
    (should (= (process-exit-status agent-workspace-remote-turns-tests--process) 7))
    (agent-workspace-remote-turns-tests--synced "send" "bring")))

(ert-deftest agent-workspace-remote-turns/no-more-input ()
  "Emacs's end of the input is the agent's."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--emacs "last")
    (process-send-eof agent-workspace-remote-turns-tests--process)
    (agent-workspace-remote-test-wait
     (lambda () (file-exists-p (agent-workspace-remote-turns-tests--file "input-ended"))) "the end")
    (agent-workspace-remote-turns-tests--got "last")))

(ert-deftest agent-workspace-remote-turns/the-agent-reads-no-more ()
  "The agent ends as it's given a prompt: its work is brought back all the same."
  (let ((agent-workspace-remote-turns-tests--deaf t))
    (agent-workspace-remote-turns-tests--with 60
      (agent-workspace-remote-test-wait
       (lambda () (file-exists-p (agent-workspace-remote-turns-tests--file "input-ended"))) "its input closed")
      (agent-workspace-remote-turns-tests--emacs (agent-workspace-remote-turns-tests--prompt 1))
      (agent-workspace-remote-test-wait
       (lambda () (not (process-live-p agent-workspace-remote-turns-tests--process))) "its end")
      (agent-workspace-remote-turns-tests--synced "send" "bring")
      (should (= (process-exit-status agent-workspace-remote-turns-tests--process) 255)))))

;; ====== THE COMMANDS IT LEFT RUNNING ======

(defconst agent-workspace-remote-turns-tests--helpers
  "agent 1\nprocess 2 1 node server.js\nprocess 3 2 sh -c helper\n"
  "What runs under the agent from its start.")

(defun agent-workspace-remote-turns-tests--count (expected)
  "Wait until the file for Emacs says EXPECTED."
  (agent-workspace-remote-turns-tests--until
   (lambda () (car (agent-workspace-remote-turns-tests--lines "count"))) expected))

(defun agent-workspace-remote-turns-tests--left (id &rest processes)
  "The turn ID, that leaves PROCESSES running, is over."
  (agent-workspace-remote-turns-tests--put "listed" agent-workspace-remote-turns-tests--helpers)
  (agent-workspace-remote-turns-tests--turn id)
  (agent-workspace-remote-turns-tests--put
   "listed" (concat agent-workspace-remote-turns-tests--helpers (string-join processes "\n") "\n"))
  (agent-workspace-remote-turns-tests--agent (agent-workspace-remote-turns-tests--answer id)))

(ert-deftest agent-workspace-remote-turns/commands-left ()
  "The commands left are counted as a turn ends, and hold the files there.
Not the agent's helpers, nor what a command started.  A prompt goes without
a send.  Once they're over their work comes back, and then it's said."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--count "0")
    (agent-workspace-remote-turns-tests--left
     1 "process 9 8 sh -c inner" "process 8 1 sh -c make" "process 7 2 sh -c watch" "process 6 1 make sh -c"
     ;; A helper's number, another process now; and one that isn't the agent's.
     "process 3 1 sh -c other" "process 5 4 sh -c not its own")
    (agent-workspace-remote-turns-tests--shown (agent-workspace-remote-turns-tests--answer 1))
    ;; Said before the turn is.
    (should (equal (agent-workspace-remote-turns-tests--lines "count") '("3")))
    (agent-workspace-remote-turns-tests--synced "send" "bring")
    (agent-workspace-remote-turns-tests--turn 2)
    (agent-workspace-remote-turns-tests--synced "send" "bring")
    (agent-workspace-remote-turns-tests--agent (agent-workspace-remote-turns-tests--answer 2))
    (agent-workspace-remote-turns-tests--synced "send" "bring" "bring")
    (agent-workspace-remote-turns-tests--put "hold-bring")
    (agent-workspace-remote-turns-tests--put "listed" agent-workspace-remote-turns-tests--helpers)
    (agent-workspace-remote-turns-tests--synced "send" "bring" "bring" "bring")
    (should (equal (agent-workspace-remote-turns-tests--lines "count") '("3")))
    (delete-file (agent-workspace-remote-turns-tests--file "hold-bring"))
    (agent-workspace-remote-turns-tests--count "0")
    ;; A turn as any again.
    (agent-workspace-remote-turns-tests--turn 3)
    (agent-workspace-remote-turns-tests--synced "send" "bring" "bring" "bring" "send")))

(ert-deftest agent-workspace-remote-turns/commands-left-another-repository ()
  "While commands run, a worktree that isn't whole there is sent, and no other.
One that can't be is named, and the agent doesn't get the prompt."
  (let ((agent-workspace-remote-turns-tests--others (make-temp-file "others" t)))
    (cl-flet ((worktree (name &rest notes)
                (let ((dir (expand-file-name name agent-workspace-remote-turns-tests--others))
                      (git (make-temp-file "git" t)))
                  (make-directory dir)
                  (write-region (format "gitdir: %s\n" git) nil (expand-file-name ".git" dir) nil 'silent)
                  (dolist (note notes)
                    (let ((file (expand-file-name (concat "agent-workspace-remote/" note) git)))
                      (make-directory (file-name-directory file) t)
                      (write-region "buildbox\n" nil file nil 'silent)))))
              (sent (name)
                (format "send --folder %s/%s --project /p --other --machine buildbox --bring"
                        agent-workspace-remote-turns-tests--others name)))
      (worktree "there" "now/machine" "now/owner")
      (make-directory (expand-file-name "no-worktree" agent-workspace-remote-turns-tests--others))
      (agent-workspace-remote-turns-tests--with 60
        (agent-workspace-remote-turns-tests--left 1 "process 8 1 sh -c make")
        (agent-workspace-remote-turns-tests--shown (agent-workspace-remote-turns-tests--answer 1))
        (worktree "a-new%s")
        (worktree "half" "now/machine" "now/owner" "sending")
        (agent-workspace-remote-turns-tests--put "fail-send" "125\n")
        (agent-workspace-remote-turns-tests--emacs (agent-workspace-remote-turns-tests--prompt 2))
        (should (equal (agent-workspace-remote-turns-tests--error 2)
                       (concat "a-new%s, the agent's worktree of another repository, couldn't be sent to buildbox,"
                               " so the agent didn't get this prompt:\nthe send failed λ")))
        (delete-file (agent-workspace-remote-turns-tests--file "fail-send"))
        (agent-workspace-remote-turns-tests--turn 3)
        (should (equal (seq-filter (lambda (line) (string-search " --other " line))
                                   (agent-workspace-remote-turns-tests--lines "runs"))
                       (list (sent "a-new%s") (sent "a-new%s") (sent "half"))))))))

(ert-deftest agent-workspace-remote-turns/commands-not-counted ()
  "The machine doesn't answer: the last count stays, and a prompt still goes.
As a turn ends, it's not known, and the next prompt asks first."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--left 1 "process 8 1 sh -c make")
    (agent-workspace-remote-turns-tests--shown (agent-workspace-remote-turns-tests--answer 1))
    (agent-workspace-remote-turns-tests--put "listed" agent-workspace-remote-turns-tests--helpers)
    (agent-workspace-remote-turns-tests--put "fail-background" "125\n")
    (agent-workspace-remote-test-wait
     (lambda () (agent-workspace-remote-turns-tests--lines "failed-background")) "a count that failed")
    (sleep-for 0.3)
    (should (equal (agent-workspace-remote-turns-tests--lines "count") '("1")))
    (agent-workspace-remote-turns-tests--turn 2)
    (agent-workspace-remote-turns-tests--agent (agent-workspace-remote-turns-tests--answer 2))
    (agent-workspace-remote-turns-tests--shown (agent-workspace-remote-turns-tests--answer 1)
                                               (agent-workspace-remote-turns-tests--answer 2))
    (should (equal (agent-workspace-remote-turns-tests--lines "count") '("unknown")))
    (agent-workspace-remote-turns-tests--emacs (agent-workspace-remote-turns-tests--prompt 3))
    (should (string-prefix-p "What runs on buildbox couldn't be listed, so the agent didn't get this prompt:\n"
                             (agent-workspace-remote-turns-tests--error 3)))
    (agent-workspace-remote-turns-tests--synced "send" "bring" "bring")
    (delete-file (agent-workspace-remote-turns-tests--file "fail-background"))
    (agent-workspace-remote-turns-tests--count "0")
    (agent-workspace-remote-turns-tests--synced "send" "bring" "bring" "bring")))

(ert-deftest agent-workspace-remote-turns/commands-left-not-back ()
  "The work not back while commands run is no failed turn: it's tried again.
Refused once they're over, it's a notice, and the agent is free."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--put "fail-bring" "125\n")
    (agent-workspace-remote-turns-tests--left 1 "process 8 1 sh -c make")
    (agent-workspace-remote-turns-tests--shown (agent-workspace-remote-turns-tests--answer 1))
    (agent-workspace-remote-turns-tests--synced "send" "bring")
    (delete-file (agent-workspace-remote-turns-tests--file "fail-bring"))
    ;; The command still runs.
    (agent-workspace-remote-turns-tests--synced "send" "bring" "bring")
    (agent-workspace-remote-turns-tests--put "fail-bring" "1\n")
    (agent-workspace-remote-turns-tests--put "listed" agent-workspace-remote-turns-tests--helpers)
    (agent-workspace-remote-turns-tests--count "0")
    (agent-workspace-remote-turns-tests--synced "send" "bring" "bring" "bring")
    (agent-workspace-remote-turns-tests--shown (agent-workspace-remote-turns-tests--answer 1))
    (with-current-buffer " *between's errors*"
      (agent-workspace-remote-test-wait
       (lambda ()
         (string-search "are over, but their work couldn't be brought back from buildbox:\nthe bring failed λ"
                        (buffer-string)))
       "the notice"))))

(ert-deftest agent-workspace-remote-turns/commands-left-tried-again ()
  "Failures while commands ran leave as many tries once they're over."
  (let ((agent-workspace-remote-turns--machine "buildbox")
        (agent-workspace-remote-turns--file (make-temp-file "count"))
        (agent-workspace-remote-turns--commands 1)
        (agent-workspace-remote-turns--owed 0)
        (agent-workspace-remote-turns--syncing nil)
        (looks 0)
        (inhibit-message t))
    (cl-letf (((symbol-function 'agent-workspace-remote-turns--look-soon) (lambda () (cl-incf looks))))
      (dotimes (_ 5) (agent-workspace-remote-turns--left-back 1 125 "lost"))
      (dotimes (_ 2) (agent-workspace-remote-turns--left-back 0 125 "lost"))
      (should (= looks 7))
      (should (eql agent-workspace-remote-turns--commands 1))
      (agent-workspace-remote-turns--left-back 0 125 "lost")
      (should (= looks 7))
      (should (eql agent-workspace-remote-turns--commands 0)))))

(ert-deftest agent-workspace-remote-turns/commands-left-as-the-agent-ends ()
  "The agent gone while a command of it ran: what that changed is brought back."
  (agent-workspace-remote-turns-tests--with 60
    (agent-workspace-remote-turns-tests--left 1 "process 8 1 sh -c make")
    (agent-workspace-remote-turns-tests--shown (agent-workspace-remote-turns-tests--answer 1))
    (process-send-eof agent-workspace-remote-turns-tests--say)
    (agent-workspace-remote-test-wait (lambda () (not (process-live-p agent-workspace-remote-turns-tests--process))) "its end")
    (agent-workspace-remote-turns-tests--synced "send" "bring" "bring")
    (should-not (file-exists-p (agent-workspace-remote-turns-tests--file "count")))))

(provide 'agent-workspace-remote-turns-tests)

;;; agent-workspace-remote-turns-tests.el ends here
