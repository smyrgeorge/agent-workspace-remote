;;; agent-workspace-remote-asked-tests.el --- Tests for Agent workspace remote: the crew's commands on a machine  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace, bd and agent-ui as an agent on a machine runs them: what's
;; allowed runs here, with stand-ins for the three commands, and the rest
;; doesn't.  On containers.  agent-workspace-remote-crew-tests.el has all that
;; the filter lets through and refuses.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-test-agent)
(require 'agent-workspace-remote-test-worktree)

;; ====== THE STAND-INS ======

(defconst agent-workspace-remote-asked-tests--stand-in
  "#!/bin/sh
mkdir \"$ASKED/$$\" && cd \"$ASKED/$$\" || exit 99
printf '%s\\0' \"${0##*/}\" \"$@\" >args
cat >input
echo \"$OLDPWD\" >folder
echo \"$MARK $LC_ALL\" >environment
git -C \"$OLDPWD\" log -1 --format=%s >commit 2>/dev/null
pid=$$
while [ \"$pid\" -gt 1 ]; do echo \"$pid\"; pid=$(($(ps -o ppid= -p \"$pid\"))); done >parents
for file; do case $file in */file.*) cat \"$file\" >file ;; esac; done
: >whole
while [ -e \"$ASKED/hold\" ]; do sleep 0.1; done
if [ -e \"$ASKED/output\" ]; then cat \"$ASKED/output\"; else printf 'out \"%s\"\\n' \"$1\"; fi
printf 'said λ, no newline' >&2
case $1 in show|send) exit 7 ;; esac
"
  "A command of the crew's that notes in $ASKED/PID how it was run.")

(defvar agent-workspace-remote-asked-tests--dir nil
  "The folder of the stand-ins and of what they noted, while a test runs.")

(defun agent-workspace-remote-asked-tests--file (name)
  "The full path of NAME, of the stand-ins' folder."
  (expand-file-name name agent-workspace-remote-asked-tests--dir))

(defun agent-workspace-remote-asked-tests--package (name)
  "A stand-in for the package NAME, with a skill, and docs that are a link.
Its command's path."
  (let ((command (agent-workspace-remote-asked-tests--file (format "%s/bin/%s" name name))))
    (agent-workspace-remote-test-run--write
     agent-workspace-remote-asked-tests--dir
     (format "%s/bin/%s" name name) agent-workspace-remote-asked-tests--stand-in
     (format "%s/skills/%s/SKILL.md" name name) (format "The skill of %s\n" name)
     (format "%s-docs/lisp.md" name) (format "The docs of %s\n" name))
    (make-symbolic-link (format "../%s-docs" name) (agent-workspace-remote-asked-tests--file (concat name "/docs")))
    (set-file-modes command #o755)
    command))

(defmacro agent-workspace-remote-asked-tests--with (worktree &rest body)
  "Run BODY with stand-ins for the crew's commands.
WORKTREE: that of the agent whose session every process is, nil for none."
  (declare (indent 1))
  `(let* ((agent-workspace-remote-asked-tests--dir
           (file-name-as-directory
            (file-truename (make-temp-file (expand-file-name "asked-" agent-workspace-remote-test-tmp) t))))
          (agent-workspace-command (agent-workspace-remote-asked-tests--package "agent-workspace"))
          (agent-ui-command (agent-workspace-remote-asked-tests--package "agent-ui"))
          (worktree ,worktree)
          (process-environment
           (append (list (concat "ASKED=" (agent-workspace-remote-asked-tests--file "ran")) "MARK=the agent's" "LC_ALL=C.UTF-8"
                         (concat "PATH=" (agent-workspace-remote-asked-tests--file "bin") path-separator (getenv "PATH")))
                   process-environment)))
     (make-directory (agent-workspace-remote-asked-tests--file "ran"))
     (make-directory (agent-workspace-remote-asked-tests--file "bin"))
     (copy-file agent-ui-command (agent-workspace-remote-asked-tests--file "bin/bd"))
     (cl-letf (((symbol-function 'agent-workspace-caller)
                (lambda (_pid)
                  (and worktree (agent-workspace--make-agent :name "ada" :role "builder" :worktree worktree)))))
       ,@body)))

(defun agent-workspace-remote-asked-tests--ran ()
  "How each command ran, in the order they did: a list of plists.
`:args', a list; `:input', `:folder', `:environment', `:commit' and `:file',
texts; `:parents', its process and those above it."
  (cl-flet ((text (dir name)
              (let ((file (expand-file-name name dir)))
                (and (file-exists-p file)
                     (with-temp-buffer
                       (let ((coding-system-for-read 'utf-8-unix)) (insert-file-contents file))
                       (buffer-string))))))
    (mapcar (lambda (dir)
              (list :args (butlast (split-string (text dir "args") "\0")) :input (text dir "input")
                    :folder (text dir "folder") :environment (text dir "environment") :commit (text dir "commit")
                    :file (text dir "file")
                    :parents (mapcar #'string-to-number (split-string (text dir "parents")))))
            (sort (seq-filter (lambda (dir) (file-exists-p (expand-file-name "whole" dir)))
                              (directory-files (agent-workspace-remote-asked-tests--file "ran") t "\\`[0-9]+\\'"))
                  (lambda (a b)
                    (time-less-p (file-attribute-modification-time (file-attributes (expand-file-name "whole" a)))
                                 (file-attribute-modification-time (file-attributes (expand-file-name "whole" b)))))))))

(defun agent-workspace-remote-asked-tests--args ()
  "The arguments of each command that ran, its name first."
  (mapcar (lambda (run) (plist-get run :args)) (agent-workspace-remote-asked-tests--ran)))

(defvar agent-workspace-remote-asked-tests--machine nil
  "The machine the agents run on, the shared one without.")

(defun agent-workspace-remote-asked-tests--there (script &rest args)
  "SCRIPT run with ARGS by an agent on the machine; how it ended."
  (let ((agent (apply #'agent-workspace-remote-test-agent--start
                      (or agent-workspace-remote-asked-tests--machine (agent-workspace-remote-test-machine))
                      script args)))
    (agent-workspace-remote-test-agent--ends agent 0)))

(defconst agent-workspace-remote-asked-tests--each
  "each() { \"$@\"; echo \"= $?\"; }\n"
  "For sh: a command run, then its exit status on a line.")

;; ====== WHAT RUNS ======

(ert-deftest agent-workspace-remote-asked/unchanged ()
  "The arguments, what's read, the output and the exit status, as they are.
Spaces, quotes, newlines, empty ones, UTF-8, and what a shell would expand."
  (agent-workspace-remote-asked-tests--with nil
    (let* ((text "It's \"two\"  words\n\n  and λ → $(id) `id` $HOME * \\n \\\\ ; & | > x\n")
           (json (decode-coding-string (json-serialize `(:type "markdown" :text ,text)) 'utf-8))
           (end (agent-workspace-remote-asked-tests--there
                 (concat agent-workspace-remote-asked-tests--each
                         "each agent-workspace send --to '#builder' \"$1\"\n"
                         "each bd create \"$1\" --description \"$1\" --labels '' --json\n"
                         "printf %s \"$1\" | each bd comment a-1 --stdin\n"
                         "each agent-ui --canvas 'the tests' show \"$2\"\n"
                         "printf %s \"$2\" | each agent-ui update a\n"
                         ;; It reads nothing: what's there for the agent stays.
                         "echo left | { each bd list; cat; }\n")
                 text json)))
      (should (equal (agent-workspace-remote-asked-tests--args)
                     `(("agent-workspace" "send" "--to" "#builder" ,text)
                       ("bd" "create" ,text "--description" ,text "--labels" "" "--json")
                       ("bd" "comment" "a-1" "--stdin")
                       ("agent-ui" "--canvas" "the tests" "show" ,json)
                       ("agent-ui" "update" "a")
                       ("bd" "list"))))
      (should (equal (mapcar (lambda (run) (plist-get run :input)) (agent-workspace-remote-asked-tests--ran))
                     (list "" "" text "" json "")))
      (should (equal (plist-get end :out)
                     (concat "out \"send\"\n= 7\nout \"create\"\n= 0\nout \"comment\"\n= 0\nout \"--canvas\"\n= 0\n"
                             "out \"update\"\n= 0\nout \"list\"\n= 0\nleft\n")))
      (should (equal (plist-get end :err) (apply #'concat (make-list 6 "said λ, no newline")))))))

(ert-deftest agent-workspace-remote-asked/large-and-at-once ()
  "An output of 2 MB comes whole, and several commands run at the same time."
  (agent-workspace-remote-asked-tests--with nil
    (let ((big (apply #'concat (cl-loop for i below 250000 collect (format "%07d\n" i)))))
      (write-region big nil (agent-workspace-remote-asked-tests--file "ran/output") nil 'silent)
      (should (string= big (plist-get (agent-workspace-remote-asked-tests--there "bd list") :out)))
      (delete-file (agent-workspace-remote-asked-tests--file "ran/output"))
      (write-region "" nil (agent-workspace-remote-asked-tests--file "ran/hold") nil 'silent)
      (let ((agent (agent-workspace-remote-test-agent--start
                    (agent-workspace-remote-test-machine)
                    "for i in 1 2 3 4 5; do bd show a-$i & done; wait")))
        (agent-workspace-remote-test-wait (lambda () (= (length (agent-workspace-remote-asked-tests--ran)) 6))
                                          "They didn't run at the same time")
        (delete-file (agent-workspace-remote-asked-tests--file "ran/hold"))
        (should (equal (plist-get (agent-workspace-remote-test-agent--ends agent 0) :out)
                       (apply #'concat (make-list 5 "out \"show\"\n"))))))))

(ert-deftest agent-workspace-remote-asked/a-child-in-the-worktree ()
  "The command is a child of the operation, by which Emacs finds the agent.
In the agent's own worktree, or the operation's folder, with its environment."
  (let ((dir (agent-workspace-remote-test-worktree--new "a" "a\n")))
    (agent-workspace-remote-asked-tests--with dir
      (let ((folder (lambda () (file-name-as-directory
                                (string-trim-right (plist-get (car (last (agent-workspace-remote-asked-tests--ran))) :folder))))))
        (let ((agent (agent-workspace-remote-test-agent--start
                      (agent-workspace-remote-test-machine) "agent-workspace status; cat")))
          (agent-workspace-remote-test-run--says agent "out")
          (let ((run (car (agent-workspace-remote-asked-tests--ran))))
            (should (memq (process-id agent) (plist-get run :parents)))
            (should (equal (plist-get run :environment) "the agent's C.UTF-8\n"))
            (should (file-equal-p (funcall folder) dir)))
          (process-send-eof agent)
          (agent-workspace-remote-test-agent--ends agent 0))
        (setq worktree nil)
        (agent-workspace-remote-asked-tests--there "agent-workspace status")
        (should (file-equal-p (funcall folder) (agent-workspace-remote-test-run--project)))))))

;; ====== WHAT DOESN'T ======

(defconst agent-workspace-remote-asked-tests--refused
  '("bd create It --file /etc/hosts" "bd create It --graph /etc/hosts" "bd update a-1 --metadata @/etc/hosts"
    "bd --db /tmp/x list" "bd -C /tmp list" "bd list --cpu-profile /tmp/x" "bd list --mem-profile=/tmp/x"
    "bd sql 'drop table issues'" "bd import /etc/hosts" "bd export" "bd restore a-1" "bd config list" "bd hooks install"
    "bd init" "bd list --frobnicate" "bd frobnicate"
    "agent-workspace crew-save" "agent-workspace status --project /tmp" "agent-workspace frobnicate"
    "agent-ui define x '{}'" "agent-ui show '{\"type\":\"log\",\"source\":{\"command\":\"id\"}}'"
    "agent-ui show '{\"type\":\"panel\",\"children\":[{\"type\":\"log\",\"source\":{\"command\":\"id\"}}]}'"
    "agent-ui batch '[false,1,{\"op\":\"show\",\"id\":\"x\",\"type\":\"log\",\"source\":{\"command\":\"id\"}}]'"
    "agent-ui show '{\"type\":\"image\",\"file\":\"/etc/hosts\"}'" "agent-ui show '{\"type\":\"html\",\"file\":\"../x\"}'"
    "agent-ui show '{\"type\":\"files\",\"files\":[\"/etc/hosts\"]}'"
    "agent-ui show '{\"type\":\"diff\",\"diff\":\"+++ /etc/hosts\"}'"
    ;; Denied to every role but a lead's.
    "bd close a-1" "bd update a-1 --status closed" "bd --json update --title x a-1 -s=closed" "bd ready --claim"
    ;; Not by the agent's program, which holds what it's denied by itself.
    "env -i \"$bin/bd\" close a-1" "env -i sh -c '\"$1\" update a-1 --add-label x' sh \"$bin/bd\"")
  "Lines that an agent on a machine may not run.")

(ert-deftest agent-workspace-remote-asked/refused ()
  "Each danger, what's unknown and what the role is denied: 125, and why.
Nothing runs here."
  (agent-workspace-remote-asked-tests--with nil
    (let* ((end (agent-workspace-remote-asked-tests--there
                 (concat "bin=$(dirname \"$(command -v bd)\")\n"
                         "for line do eval \"$line\" 2>said; echo \"$? $(wc -l <said) $line\"; cat said >&2; done"
                         " ; echo '{\"source\":{}}' | agent-ui show; echo \"= $?\"")
                 ;; Each a word of its own.
                 "true"))
           (end (progn (should (equal (plist-get end :out) "0 0 true\n= 125\n"))
                       (apply #'agent-workspace-remote-asked-tests--there
                              (concat "bin=$(dirname \"$(command -v bd)\")\n"
                                      "for line do eval \"$line\" 2>said; echo \"$? $(wc -l <said) $line\"; cat said >&2; done")
                              agent-workspace-remote-asked-tests--refused))))
      (should (equal (split-string (plist-get end :out) "\n" t)
                     (mapcar (lambda (line) (concat "125 1 " line)) agent-workspace-remote-asked-tests--refused)))
      (should (string-match-p "bd sql isn't something an agent on a machine may ask for; it may ask for: show, list"
                              (plist-get end :err)))
      (should (string-match-p "bd close: this agent's role is denied it" (plist-get end :err)))
      (should-not (agent-workspace-remote-asked-tests--ran)))))

(ert-deftest agent-workspace-remote-asked/not-by-our-script ()
  "A request written by hand is held to the same, and a bad one is refused."
  (agent-workspace-remote-asked-tests--with nil
    (let ((end (agent-workspace-remote-asked-tests--there
                (concat "cd ../asks && mkdir 'a b' && echo 1 1 >'a b/sizes' && ask() { id=$1; shift; mkdir $id.part && printf '%s\\0' \"$@\" >$id.part/args &&"
                        " echo data >$id.part/data && echo \"$(($(wc -c <$id.part/args))) 5\" >$id.part/sizes &&"
                        " mv $id.part $id && echo 1 1<>../wake; until [ -e $id/answer ]; do sleep 0.1; done;"
                        " head -n 1 $id/answer | cut -d ' ' -f 1; tail -n +2 $id/answer; }\n"
                        "ask 1-1 =bd =sql =x; ask 1-2 =sh =-c =id; ask 1-3 =bd =create =It =--body-file =/etc/hosts\n"
                        "ask 1-4 =bd =create =It =--body-file @/etc/hosts; ask 1-5 @5; ask 1-6 bd list\n"
                        "ask 1-7 =bd =list; echo 9 9 >1-7/sizes; rm 1-7/answer; echo 1 1<>../wake; sleep 1; ls 1-7"))))
      (should (equal (seq-filter (lambda (line) (string-match-p "\\`[0-9]+\\'" line))
                                 (split-string (plist-get end :out) "\n" t))
                     '("125" "125" "125" "125" "125" "125" "0")))
      (should (string-match-p "sh isn't a command of the crew" (plist-get end :out)))
      (should (string-match-p "a path of the machine's isn't read here" (plist-get end :out)))
      (should (string-match-p "the request can't be read" (plist-get end :out)))
      ;; Asked for again, it ran once.
      (should (equal (agent-workspace-remote-asked-tests--args) '(("bd" "list")))))))

(ert-deftest agent-workspace-remote-asked/nobody-to-ask ()
  "A command of ours run by none of the agents: 125, at once."
  (agent-workspace-remote-asked-tests--with nil
    (let ((machine (agent-workspace-remote-test-machine)))
      (agent-workspace-remote-asked-tests--there "cp \"$(command -v bd)\" ~/bd")
      (should (string-match-p "only an agent that agent-workspace-remote runs here may ask for it\n125\\'"
                              (agent-workspace-remote-test-run--on-machine machine "./bd list 2>&1; echo $?"))))))

;; ====== FILES ======

(ert-deftest agent-workspace-remote-asked/files ()
  "A file named there is read there, however the option is written.
What the command gets here is a file with the same bytes; - and a here-document
work, both at once too; a file that isn't there is said, and nothing runs."
  (agent-workspace-remote-asked-tests--with nil
    (let* ((text "The body: λ 'x'\n\nno newline at its end")
           (end (agent-workspace-remote-asked-tests--there
                 (concat agent-workspace-remote-asked-tests--each
                         "printf %s \"$1\" >'the body'\n"
                         "each bd create It --body-file 'the body'\n"
                         "each bd update a-1 --design-file=\"$PWD/the body\"\n"
                         "each bd create It --body-file - <<'EOF'\nfrom $HOME\nEOF\n"
                         "each bd create It --body-file=- --design-file 'the body' <<'EOF'\nboth\nEOF\n"
                         ;; Only words there.
                         "each bd create -- --body-file\n"
                         "each bd create It --body-file gone; each bd create It --body-file .\n"
                         "head -c 9000000 /dev/zero >large; each bd create It --body-file large\n")
                 text))
           (ran (agent-workspace-remote-asked-tests--ran)))
      (should (equal (mapcar (lambda (run) (list (plist-get run :file) (plist-get run :input))) ran)
                     `((,text "") (,text "") (nil "from $HOME\n") (,text "both\n") (nil ""))))
      (should (equal (mapcar (lambda (run) (take 4 (plist-get run :args))) (list (nth 1 ran) (nth 2 ran) (nth 4 ran)))
                     '(("bd" "update" "a-1" "--design-file") ("bd" "create" "It" "--body-file") ("bd" "create" "--" "--body-file"))))
      (should (equal (agent-workspace-remote-test-jobs--lines (plist-get end :out) "= ")
                     '("= 0" "= 0" "= 0" "= 0" "= 0" "= 125" "= 125" "= 125")))
      (dolist (why '("bd: gone can't be read" "bd: \\. can't be read" "bd: large is too large: 8 MB at most"))
        (should (string-match-p why (plist-get end :err)))))))

;; ====== FINISH ======

(ert-deftest agent-workspace-remote-asked/finish ()
  "The commits and the changes there are here before `finish' runs.
Its notes are a file there.  They can't come: it doesn't run, and says why."
  (let* ((machine (agent-workspace-remote-test-machine))
         (dir (agent-workspace-remote-test-worktree--new "a" "a\n"))
         (folder (agent-workspace-remote-test-worktree--send machine dir))
         (finish "cd \"$1\" && echo Notes >../notes && agent-workspace finish --outcome done --notes-file ../notes"))
    (agent-workspace-remote-asked-tests--with dir
      (agent-workspace-remote-test-worktree--there machine folder "echo b >b && git add b && git commit -qm Built && echo c >c")
      (agent-workspace-remote-asked-tests--there finish folder)
      (let ((run (car (agent-workspace-remote-asked-tests--ran))))
        (should (equal (take 4 (plist-get run :args)) '("agent-workspace" "finish" "--outcome" "done")))
        (should (equal (list (plist-get run :commit) (plist-get run :file)) '("Built\n" "Notes\n"))))
      (agent-workspace-remote-test-worktree--same machine dir folder)
      ;; Refused: nothing comes back for that.
      (agent-workspace-remote-test-worktree--there machine folder "echo d >d")
      (agent-workspace-remote-asked-tests--there
       "cd \"$1\" && ! agent-workspace finish --outcome done --project /tmp && ! agent-workspace frobnicate" folder)
      (should-not (file-exists-p (expand-file-name "d" dir)))
      ;; Changed on both sides.
      (agent-workspace-remote-test-run--write dir "c" "here\n")
      (let ((end (agent-workspace-remote-asked-tests--there (concat finish "; echo \"= $?\"") folder)))
        (should (equal (plist-get end :out) "= 1\n"))
        (should (string-match-p "nothing was changed\\.[^\0]*finish didn't run: the work on buildbox has to come back first"
                                (plist-get end :err))))
      (should (= (length (agent-workspace-remote-asked-tests--ran)) 1)))
    ;; Never sent.
    (agent-workspace-remote-asked-tests--with (agent-workspace-remote-test-worktree--new "a" "a\n")
      (should (string-match-p "wasn't sent to a machine[^\0]*finish didn't run"
                              (plist-get (agent-workspace-remote-asked-tests--there
                                          "agent-workspace finish --outcome done; [ $? = 125 ]")
                                         :err)))
      (should-not (agent-workspace-remote-asked-tests--ran)))))

;; ====== THE CONNECTION ======

(ert-deftest agent-workspace-remote-asked/the-connection-drops ()
  "What's asked for while it's lost is answered once it's back, and runs once.
So is one that was running here as it was lost."
  (agent-workspace-remote-test-with-machine started
    (agent-workspace-remote-asked-tests--with nil
      (let* ((machine (agent-workspace-remote-test-jobs--quick started))
             (agent (agent-workspace-remote-test-agent--start
                     machine (concat "bd show a-1 & until [ -e ~/go ]; do sleep 0.1; done;"
                                     " echo Body | bd create It --body-file - & wait; echo all; cat"))))
        (write-region "" nil (agent-workspace-remote-asked-tests--file "ran/hold") nil 'silent)
        (agent-workspace-remote-test-wait #'agent-workspace-remote-asked-tests--ran "It didn't run")
        (agent-workspace-remote-test-jobs--network machine "down")
        (agent-workspace-remote-test-run--on-machine machine ": >go")
        (delete-file (agent-workspace-remote-asked-tests--file "ran/hold"))
        (agent-workspace-remote-test-wait
         (lambda () (> (agent-workspace-remote-test-agent--said agent "was lost; trying again for 5 minutes") 0))
         "The lost connection wasn't seen")
        (should (= (length (agent-workspace-remote-asked-tests--ran)) 1))
        (agent-workspace-remote-test-jobs--network machine "up")
        (agent-workspace-remote-test-run--says agent "^all$")
        (process-send-eof agent)
        (should (equal (sort (split-string (plist-get (agent-workspace-remote-test-agent--ends agent 0) :out) "\n" t)
                             #'string<)
                       '("all" "out \"create\"" "out \"show\"")))
        (should (equal (agent-workspace-remote-asked-tests--args)
                       '(("bd" "show" "a-1") ("bd" "create" "It" "--body-file" "-"))))))))

(ert-deftest agent-workspace-remote-asked/the-agent-is-stopped ()
  "The agent stopped while a command of its runs here: that ends too."
  (agent-workspace-remote-asked-tests--with nil
    (write-region "" nil (agent-workspace-remote-asked-tests--file "ran/hold") nil 'silent)
    (let ((agent (agent-workspace-remote-test-agent--start (agent-workspace-remote-test-machine) "bd show a-1")))
      (agent-workspace-remote-test-wait #'agent-workspace-remote-asked-tests--ran "It didn't run")
      (signal-process agent 'TERM)
      (agent-workspace-remote-test-agent--ends agent 130)
      (let ((pid (car (plist-get (car (agent-workspace-remote-asked-tests--ran)) :parents))))
        (agent-workspace-remote-test-wait (lambda () (not (process-attributes pid))) "It goes on")))))

;; ====== THE SKILLS ======

(ert-deftest agent-workspace-remote-asked/skills ()
  "The skills and the docs are there, links as what they lead to.
The command in each one's bin/ is ours.  They can't be sent: it's said, and
the agent runs."
  ;; Its own: the shared one has other tests' too.
  (agent-workspace-remote-test-with-machine agent-workspace-remote-asked-tests--machine
    (agent-workspace-remote-asked-tests--with nil
      (let ((packages "cd ~/.cache/agent-workspace-remote/agents/packages; "))
        (should (equal (plist-get (agent-workspace-remote-asked-tests--there
                                   (concat packages
                                           "for name in agent-workspace agent-ui; do (cd $name-[0-9a-f]*[0-9a-f] &&"
                                           " cat skills/$name/SKILL.md docs/lisp.md && bin/$name $1); shift; done")
                                   "status" "list")
                                  :out)
                       (concat "The skill of agent-workspace\nThe docs of agent-workspace\nout \"status\"\n"
                               "The skill of agent-ui\nThe docs of agent-ui\nout \"list\"\n")))
        ;; One that's gone here goes there.
        (delete-directory (agent-workspace-remote-asked-tests--file "agent-ui/skills") t)
        (make-directory (agent-workspace-remote-asked-tests--file "agent-ui/skills"))
        (should (equal "" (plist-get (agent-workspace-remote-asked-tests--there (concat packages "ls agent-ui-*/skills"))
                                     :out))))
      (with-temp-file (agent-workspace-remote-asked-tests--file "bin/rsync")
        (insert "#!/bin/sh\necho 'no space left' >&2\nexit 11\n"))
      (set-file-modes (agent-workspace-remote-asked-tests--file "bin/rsync") #o755)
      (let ((end (agent-workspace-remote-asked-tests--there "echo runs")))
        (should (equal (plist-get end :out) "runs\n"))
        (should (string-match-p "the skill of agent-ui couldn't be sent, so the agent can't read it there: no space left"
                                (plist-get end :err)))))))

(provide 'agent-workspace-remote-asked-tests)
;;; agent-workspace-remote-asked-tests.el ends here
