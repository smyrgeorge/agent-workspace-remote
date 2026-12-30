;;; agent-workspace-remote-agent-places-tests.el --- Tests for Agent workspace remote: how many agents a machine has  -*- lexical-binding: t; -*-

;;; Commentary:

;; A machine has at most max_agents agents at once, apart from its jobs: one
;; more goes to the next machine, or doesn't start and says who has the
;; places.  When a place is free again, and the lists they're in.

;;; Code:

(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-remote-test-crew)

(defun agent-workspace-remote-test-agent-places--project (&rest machines)
  "A project that lists MACHINES, as JSON has them, each trusted."
  (let ((project (agent-workspace-remote-test-project machines)))
    (cl-loop for (key) on machines by #'cddr
             do (agent-workspace-remote-test-trust project (substring (symbol-name key) 1)))
    project))

(defun agent-workspace-remote-test-agent-places--start (path project name)
  "Start an agent NAME of PROJECT, with PATH: it says NAME and goes on.
It ends once the file NAME-go is in the machine's home folder."
  (let ((process-environment (cons (concat "AGENT_WORKSPACE_AGENT=" name) process-environment)))
    (agent-workspace-remote-test-agent-places--open
     path project "agent" "--on" "heavy" "--"
     "sh" "-c" "echo \"$0\"; until [ -e ~/\"$0-go\" ]; do sleep 0.1; done" name)))

(defun agent-workspace-remote-test-agent-places--open (path dir &rest args)
  "Start the command in DIR with ARGS, PATH its own, its input left open."
  (let* ((default-directory dir)
         (process-environment (agent-workspace-remote-test-environment path))
         (err (make-temp-file "err"))
         (process (make-process :name "agent-workspace-remote" :buffer (generate-new-buffer " *agent*")
                                :connection-type 'pipe :noquery t :sentinel #'ignore
                                :command (append (list "sh" "-c" "exec \"$@\" 2>\"$0\"" err
                                                       agent-workspace-remote-test-command)
                                                 args))))
    (process-put process 'err err)
    process))

(defun agent-workspace-remote-test-agent-places--job (path project)
  "Start a job of PROJECT with PATH: it says \"job\" and goes on until ~/job-go."
  (agent-workspace-remote-test-command-start
   path (agent-workspace-remote-test-run--repository "job" "a" "a") "run" "--project" project "--on" "heavy" "--"
   "sh" "-c" "echo job; until [ -e ~/job-go ]; do sleep 0.1; done"))

(defun agent-workspace-remote-test-agent-places--listed (path project)
  "What `machines --jobs' says of PROJECT's machines, with PATH."
  (let ((run (agent-workspace-remote-test-command path project "machines" "--jobs")))
    (agent-workspace-remote-test-ends run 0)
    (plist-get run :out)))

;; ====== THE LIMIT ======

(ert-deftest agent-workspace-remote-agent-places/apart-from-the-jobs ()
  "One agent and one job at once, whichever came first; no second agent.
It's told who has the place, and gets it once that one ended."
  (agent-workspace-remote-test-with-machine machine
    (let* ((path (agent-workspace-remote-test-machine-path machine))
           (project (agent-workspace-remote-test-agent-places--project
                     :buildbox '(:host "buildbox" :labels ["heavy"] :max_jobs 1 :max_agents 1)))
           (name (file-name-nondirectory (directory-file-name project)))
           (ada (agent-workspace-remote-test-agent-places--start path project "ada"))
           job)
      (agent-workspace-remote-test-run--says ada "ada\n")
      (setq job (agent-workspace-remote-test-agent-places--job path project))
      (agent-workspace-remote-test-run--says job "job\n")
      (agent-workspace-remote-test-ends
       (agent-workspace-remote-test-command-end (agent-workspace-remote-test-agent-places--start path project "bob"))
       125 (format "buildbox: no place for an agent (max_agents 1): ada (from [-0-9]+ [0-9:]+) in .*/%s\n.*no machine with the label heavy has a place for the agent (buildbox is full)$" name))
      (should (string-match-p
               (format "\\`buildbox: 1 running, 0 waiting; 1 agent\n  runs   sh -c .*/job\n  agent  ada (from [-0-9]+ [0-9:]+) in .*/%s\n\\'" name)
               (agent-workspace-remote-test-agent-places--listed path project)))
      ;; As the machines' pane reads it.
      (should (string-match-p
               (format "^[A-Za-z0-9]+ agent runs\t[0-9]+\t[A-Za-z0-9]+\tada (from [-0-9]+ [0-9:]+)\t[^\t]+\t.*/%s\tada$" name)
               (plist-get (agent-workspace-remote-test-command path project "watch" "--machine" "buildbox") :out)))
      ;; By its name too.
      (agent-workspace-remote-test-ends
       (agent-workspace-remote-test-command path project "agent" "--machine" "buildbox" "--" "true")
       125 "buildbox has no place for the agent; the command didn't run$")
      (agent-workspace-remote-test-run--on-machine machine "touch ada-go job-go")
      (should (equal 0 (plist-get (agent-workspace-remote-test-command-end ada) :status)))
      (agent-workspace-remote-test-command-end job)
      (should (equal "" (agent-workspace-remote-test-run--on-machine
                         machine "ls .cache/agent-workspace-remote/agents/jobs")))
      ;; The other way round.
      (agent-workspace-remote-test-run--on-machine machine "rm job-go")
      (setq job (agent-workspace-remote-test-agent-places--job path project))
      (agent-workspace-remote-test-run--says job "job\n")
      (let ((bob (agent-workspace-remote-test-agent-places--start path project "bob")))
        (agent-workspace-remote-test-run--says bob "bob\n")
        (agent-workspace-remote-test-run--on-machine machine "touch bob-go job-go")
        (should (equal 0 (plist-get (agent-workspace-remote-test-command-end bob) :status))))
      (agent-workspace-remote-test-command-end job))))

(ert-deftest agent-workspace-remote-agent-places/no-limit-and-many-at-once ()
  "Without max_agents there's no limit; with it, no more of many at once.
A project with a limit counts the agents of one without."
  (agent-workspace-remote-test-with-machine machine
    (let* ((path (agent-workspace-remote-test-machine-path machine))
           (free (agent-workspace-remote-test-agent-places--project :buildbox '(:host "buildbox" :labels ["heavy"])))
           (three (agent-workspace-remote-test-agent-places--project
                   :buildbox '(:host "buildbox" :labels ["heavy"] :max_agents 3)))
           (first (agent-workspace-remote-test-agent-places--start path free "free"))
           (many nil))
      (agent-workspace-remote-test-run--says first "free\n")
      (setq many (mapcar (lambda (i) (agent-workspace-remote-test-agent-places--start path three (format "many%d" i)))
                         (number-sequence 1 5)))
      ;; Two get a place, three don't.
      (agent-workspace-remote-test-wait
       (lambda () (= 3 (seq-count (lambda (process) (not (process-live-p process))) many))) "Three aren't refused")
      (let ((left (seq-filter #'process-live-p many)))
        (dolist (process left) (agent-workspace-remote-test-run--says process "many"))
        (let ((other (agent-workspace-remote-test-agent-places--start path free "other")))
          (agent-workspace-remote-test-run--says other "other\n")
          (agent-workspace-remote-test-run--on-machine
           machine "touch free-go other-go many1-go many2-go many3-go many4-go many5-go")
          (dolist (process (append (list first other) left))
            (should (equal 0 (plist-get (agent-workspace-remote-test-command-end process) :status))))))
      (dolist (process (seq-filter #'process-buffer many))
        (when (buffer-live-p (process-buffer process))
          (should (equal 125 (plist-get (agent-workspace-remote-test-command-end process) :status))))))))

(ert-deftest agent-workspace-remote-agent-places/the-next-machine ()
  "The first machine full, the next with the label; both full, who has each.
One that isn't reached is said beside them."
  (let ((one (agent-workspace-remote-test-machine-start "host-one"))
        two)
    (unwind-protect
        (let* ((path (plist-get (agent-workspace-remote-test-machine-ssh
                                 one (setq two (agent-workspace-remote-test-machine-start "host-two")))
                                :path))
               (project (agent-workspace-remote-test-agent-places--project
                         :one '(:host "host-one" :labels ["heavy"] :max_agents 1)
                         :far '(:host "host-far" :labels ["heavy"])
                         :two '(:host "host-two" :labels ["heavy"] :max_agents 1)))
               (first (agent-workspace-remote-test-agent-places--start path project "first"))
               second)
          (agent-workspace-remote-test-run--says first "first\n")
          (setq second (agent-workspace-remote-test-agent-places--start path project "second"))
          (agent-workspace-remote-test-run--says second "second\n")
          (should-not (equal "" (agent-workspace-remote-test-jobs--left two "done second")))
          (let ((said (plist-get (agent-workspace-remote-test-command-end
                                  (agent-workspace-remote-test-agent-places--start path project "third"))
                                 :err)))
            (should (string-match-p "one: no place for an agent (max_agents 1): first " said))
            (should (string-match-p "two: no place for an agent (max_agents 1): second " said))
            (should (string-search "(one is full, far can't be reached, two is full)" said)))
          (agent-workspace-remote-test-run--on-machine one "touch first-go")
          (agent-workspace-remote-test-run--on-machine two "touch second-go")
          (dolist (process (list first second))
            (should (equal 0 (plist-get (agent-workspace-remote-test-command-end process) :status)))))
      (agent-workspace-remote-test-machine-remove one)
      (when two (agent-workspace-remote-test-machine-remove two)))))

(ert-deftest agent-workspace-remote-agent-places/lost-for-good ()
  "A connection lost for good, or an agent killed here: its place is free again."
  (agent-workspace-remote-test-with-machine started
    (let* ((machine (agent-workspace-remote-test-jobs--quick started))
           (path (agent-workspace-remote-test-machine-path machine))
           (project (agent-workspace-remote-test-agent-places--project
                     :buildbox '(:host "buildbox" :labels ["heavy"] :max_agents 1))))
      (cl-flet ((start (name)
                  (let* ((process-environment (cons "AGENT_WORKSPACE_REMOTE_RECONNECT=10" process-environment))
                         (agent (agent-workspace-remote-test-agent-places--start path project name)))
                    (agent-workspace-remote-test-run--says agent (concat name "\n"))
                    agent)))
        (let ((lost (start "lost")))
          (agent-workspace-remote-test-jobs--network machine "down")
          (should (equal 125 (plist-get (agent-workspace-remote-test-command-end lost) :status)))
          (agent-workspace-remote-test-jobs--none-left machine "aw-remote-job-")
          (agent-workspace-remote-test-jobs--network machine "up"))
        (let ((killed (start "killed")))
          (agent-workspace-remote-test-machine-call "/bin/kill" "-KILL" "--" (format "-%d" (process-id killed)))
          (agent-workspace-remote-test-jobs--none-left machine "aw-remote-job-")
          (delete-process killed))
        (let ((next (start "next")))
          (process-send-eof next)
          (agent-workspace-remote-test-command-end next))))))

;; ====== THE CREW'S ======

(ert-deftest agent-workspace-remote-agent-places/a-crews ()
  "One of a crew's with no place is stuck, and says who has it; no files go there.
The place is free once that one sleeps, or is killed.  Its own new session
has it still."
  (agent-workspace-remote-test-crew
    (agent-workspace-remote-test-list project '(:buildbox (:host "buildbox" :labels ["heavy"] :max_agents 1)))
    (agent-workspace-remote-test-trust project "buildbox")
    (let ((ada (agent-workspace-remote-test-crew--new "ada"))
          (bob (agent-workspace-create :role "builder" :name "bob")))
      (should (eq (agent-workspace-agent-state ada) 'desk))
      (cl-flet ((in (agent state)
                  (should (eq (agent-workspace-remote-test-crew--in agent 'desk 'stuck) state))))
        (in bob 'stuck)
        (should (string-match-p "buildbox: no place for an agent (max_agents 1): ada (from " (agent-workspace-agent-error bob)))
        (should-not (agent-workspace-live-p bob))
        (should (equal "1" (agent-workspace-remote-test-crew--there
                            "ls -d .cache/agent-workspace-remote/clones/*/worktrees/* | wc -l | tr -d ' '")))
        (agent-workspace-restart ada)
        (in ada 'desk)
        (should (eq (agent-workspace-remote-test-crew--prompt ada "sh: cat one") 'done))
        (agent-workspace-sleep ada)
        (agent-workspace-remote-test-jobs--none-left machine "aw-remote-job-")
        (agent-workspace-wake bob)
        (in bob 'desk)
        (agent-workspace-wake ada)
        (in ada 'stuck)
        (should (string-search "bob (from " (agent-workspace-agent-error ada)))
        (agent-workspace-kill bob)
        (agent-workspace-remote-test-jobs--none-left machine "aw-remote-job-")
        (agent-workspace-wake ada)
        (in ada 'desk)))))

(ert-deftest agent-workspace-remote-agent-places/kept-while-its-files-go ()
  "A place is kept from when an agent's files are sent, for that agent's folder.
It's listed as starting.  A send that fails gives it back, and so does time."
  (agent-workspace-remote-test-with-machine machine
    (let* ((path (agent-workspace-remote-test-machine-path machine))
           (project (agent-workspace-remote-test-agent-places--project
                     :buildbox '(:host "buildbox" :labels ["heavy"] :max_agents 1)))
           (other (agent-workspace-remote-test-run--repository "other" "a" "a"))
           (tickets ".cache/agent-workspace-remote/agents/jobs/"))
      (cl-flet ((send (dir)
                  (agent-workspace-remote-test-command path dir "send" "--agent" "--on" "heavy" "--project" project))
                (there (script) (agent-workspace-remote-test-run--on-machine machine script)))
        (should (equal 0 (plist-get (send project) :status)))
        (should (string-match-p "\\`buildbox: no job; 1 agent\n  agent  .*, starting\n\\'"
                                (agent-workspace-remote-test-agent-places--listed path project)))
        (agent-workspace-remote-test-ends (send other) 125 "no place for an agent (max_agents 1)")
        ;; Its own: again, then to run.
        (should (equal 0 (plist-get (send project) :status)))
        (should (equal "1" (there (concat "ls " tickets " | wc -l | tr -d ' '"))))
        (agent-workspace-remote-test-ends
         (agent-workspace-remote-test-command path project "agent" "--machine" "buildbox" "--folder" project "--" "true") 0)
        (should (equal "" (there (concat "ls " tickets))))
        ;; A send that's refused.
        (agent-workspace-remote-test-machine-call
         "sh" "-c" (concat "cd \"$1\"; git config user.name T; git config user.email t@example.com; git switch -qc x; echo x >a;"
                           " git commit -qam X; git switch -qc y HEAD~; echo y >a; git commit -qam Y; git merge x >/dev/null 2>&1; :")
         "sh" other)
        (agent-workspace-remote-test-ends (send other) 1 "a merge under way")
        (should (equal "" (there (concat "ls " tickets))))
        ;; An agent that never came for it.
        (should (equal 0 (plist-get (send project) :status)))
        (there (concat "touch -t 202001010000 " tickets "*"))
        (agent-workspace-remote-test-ends
         (agent-workspace-remote-test-command path project "agent" "--on" "heavy" "--" "true") 0)))))

(provide 'agent-workspace-remote-agent-places-tests)
;;; agent-workspace-remote-agent-places-tests.el ends here
