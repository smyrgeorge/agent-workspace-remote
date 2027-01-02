;;; agent-workspace-remote-pane-tests.el --- Tests for Agent workspace remote: the machines' pane  -*- lexical-binding: t; -*-

;;; Commentary:

;; agent-workspace-remote-pane.el: its bar's line, the machines' box and the
;; jobs' at several widths, in a terminal and with images; what it says with
;; no machine; a job's keys, on a real machine.

;;; Code:

(require 'image)
(require 'agent-workspace-remote-test-helper)
(require 'agent-workspace-remote-test-machine)
(require 'agent-workspace-remote-test-emacs)
(require 'agent-workspace-remote-test-run)
(require 'agent-workspace-remote-test-jobs)
(require 'agent-workspace-app-keys)
(require 'agent-workspace-remote-pane)

;; ====== HELPERS ======

(defconst agent-workspace-remote-test-pane--project "/x/project/"
  "The project whose machines are drawn, none of them real.")

(defun agent-workspace-remote-test-pane--reading (system cores cpu memory disk &rest jobs)
  "A reading: SYSTEM, CORES, CPU, MEMORY (GB used, all) and DISK (used, free).
JOBS: (ID STATE AGE COMMAND AGENT) each, of this computer."
  (cl-flet ((kb (gb) (* gb 1048576)))
    (list :system system :cores cores :cpu cpu :load 4.12 :memory (mapcar #'kb memory) :disk (mapcar #'kb disk)
          :jobs (mapcar (pcase-lambda (`(,id ,state ,age ,command ,agent))
                          (list :id id :state state :since (- (float-time) age) :command command
                                :computer (system-name) :folder "/x/agent-workspace" :agent agent))
                        jobs))))

(defun agent-workspace-remote-test-pane--row (name reading &rest values)
  "The row of the machine NAME, READING its last (nil: none), with VALUES."
  (let ((row (agent-workspace-remote--row name (list :name name :max-jobs 3)))
        (now (float-time)))
    (apply #'agent-workspace-remote--set row :trusted t :reading reading :seen (and reading now)
           :history (and reading (mapcar (lambda (i) (list (- now (* 5 i)) (plist-get reading :cpu) 50)) (number-sequence 0 60)))
           values)
    row))

(defun agent-workspace-remote-test-pane--rows ()
  "This computer and four machines: one nearly full, one lost, one not trusted."
  (let ((own (agent-workspace-remote-test-pane--row
              "this Mac" (agent-workspace-remote-test-pane--reading "Darwin" 12 34 '(21 36) '(62 38)))))
    (plist-put own :machine nil)
    (list own
          (agent-workspace-remote-test-pane--row
           "buildbox" (agent-workspace-remote-test-pane--reading
                       "Linux" 32 91 '(48 64) '(94 6)
                       '("a1" waits 360 "make lint" "sam") '("a2" runs 252 "make test" nil)))
          (agent-workspace-remote-test-pane--row
           "heavy" (agent-workspace-remote-test-pane--reading "Linux" 8 5 '(4 16) '(10 90)
                                                              '("a1" waits 360 "make lint" "sam")))
          (agent-workspace-remote-test-pane--row
           "gone" (agent-workspace-remote-test-pane--reading "Linux" 8 5 '(4 16) '(10 90))
           :lost t :seen (- (float-time) 840))
          (agent-workspace-remote-test-pane--row "new" nil :trusted nil))))

(defmacro agent-workspace-remote-test-pane--with (rows &rest body)
  "Run BODY, the pane shown with ROWS, two commands in the background here."
  (declare (indent 1))
  `(let ((agent-workspace-remote--readings (make-hash-table :test #'equal))
         (agent-workspace-remote--counted (make-hash-table :test #'equal)))
     (puthash agent-workspace-remote-test-pane--project (list :rows ,rows :problems nil :timer nil)
              agent-workspace-remote--readings)
     (cl-letf (((symbol-function 'agent-workspace-pane-shown-p) (lambda (&rest _) t))
               ((symbol-function 'agent-workspace-background-commands) (lambda (_project) 2))
               ((symbol-function 'agent-workspace-agent) #'ignore))
       ,@body)))

(defun agent-workspace-remote-test-pane--draw (width &optional graphic)
  "The pane drawn WIDTH columns wide, in a GRAPHIC frame if non-nil."
  (let ((ctx (agent-ui-context :width width :graphic graphic :char-width 8 :line-height 18)))
    (mapconcat (lambda (component) (agent-ui-render component ctx))
               (agent-workspace-remote--pane-components agent-workspace-remote-test-pane--project ctx) "\n")))

(defun agent-workspace-remote-test-pane--has (text &rest regexps)
  "Check that TEXT has each of REGEXPS, each after the one before."
  (let ((at 0))
    (dolist (regexp regexps)
      (should (list regexp (string-match regexp text at)))
      (should (string-match regexp text at))
      (setq at (match-end 0)))))

(defun agent-workspace-remote-test-pane--face (text what)
  "The faces of WHAT where it's first in TEXT, a list."
  (ensure-list (get-text-property (string-search what text) 'face text)))

;; ====== DRAWN ======

(ert-deftest agent-workspace-remote-pane/line ()
  "Its line: those up, the jobs, those lost; at its right what's nearly full."
  (agent-workspace-remote-test-pane--with (agent-workspace-remote-test-pane--rows)
    (pcase-let ((`(,left . ,right) (agent-workspace-remote--pane-line agent-workspace-remote-test-pane--project)))
      (should (equal left "3 up · 3 jobs, 1 waiting · 1 unreachable"))
      (should (equal (substring-no-properties right) "⚠ buildbox: disk 94% full"))
      (should (equal '(agent-ui-warning) (agent-workspace-remote-test-pane--face right "⚠"))))))

(ert-deftest agent-workspace-remote-pane/line-folded ()
  "Folded, its line says how many there are; this computer's name, alone."
  (let ((agent-workspace-remote--counted (make-hash-table :test #'equal)))
    (cl-letf (((symbol-function 'agent-workspace-pane-shown-p) #'ignore))
      (should (equal '("2") (agent-workspace-remote--pane-line
                             (agent-workspace-remote-test-project '(:buildbox (:host "buildbox"))))))
      (should (equal (list (agent-workspace-remote--own-name))
                     (agent-workspace-remote--pane-line (agent-workspace-remote-test-project nil)))))))

(ert-deftest agent-workspace-remote-pane/drawn ()
  "Each machine as it is, then the jobs: one in two queues is one job."
  (agent-workspace-remote-test-pane--with (agent-workspace-remote-test-pane--rows)
    (let ((text (agent-workspace-remote-test-pane--draw 110)))
      (agent-workspace-remote-test-pane--has
       text "Machines · 5 · the last 10 minutes" "Machine .*CPU · load .*Memory .*Disk .*Jobs"
       "this Mac .*▃ 34% .*▅ 58% .*━━━━━─── 62% +2 " "macOS · 12 cores .* 4\\.1 .* 21/36G .* 38\\.0 GB free\\|38 GB free"
       "buildbox .*█\\|▇ 91% .* 75% .* 94% +1 of 3 " "Linux · 32 cores .* 48/64G .*⚠ 6\\.0 GB free +1 waiting"
       "heavy .* 0 of 3 "
       "gone .* ✖ unreachable · last seen 14m ago, "
       "new .*not trusted yet, not connected to .*\\[Trust…\\]"
       "Jobs · 1 on remote machines, 1 waiting"
       "buildbox +you +make test +agent-workspace +4m 12s +▶ running +\\[Cancel\\]"
       "buildbox.* +sam +make lint +agent-workspace +6m +⧗ waiting +\\[Cancel\\]"
       "RET a job's output · x cancel it\\'")
      (should (= 1 (cl-loop with at = 0 while (string-match "make lint" text at) count t do (setq at (match-end 0)))))
      (should (memq 'agent-ui-warning (agent-workspace-remote-test-pane--face text "94%")))
      (should-not (memq 'agent-ui-warning (agent-workspace-remote-test-pane--face text "91%")))
      (should (memq 'agent-ui-error (agent-workspace-remote-test-pane--face text "✖"))))))

(ert-deftest agent-workspace-remote-pane/agents ()
  "The agents on the machines are apart from the jobs, with nothing to cancel."
  (let* ((rows (agent-workspace-remote-test-pane--rows))
         (reading (plist-get (nth 2 rows) :reading))
         (now (float-time)))
    (plist-put reading :agents
               (list (list :id "c1" :state 'runs :since (- now 252) :command "ken" :computer (system-name)
                           :folder "/x/project" :agent "ken")
                     (list :id "c2" :state 'starts :since (- now 3) :command "small-agent --acp" :computer "laptop.example"
                           :folder "/x/site" :agent nil)))
    (agent-workspace-remote-test-pane--with rows
      (should (equal (car (agent-workspace-remote--pane-line agent-workspace-remote-test-pane--project))
                     "3 up · 3 jobs, 1 waiting · 2 agents · 1 unreachable"))
      (let ((text (agent-workspace-remote-test-pane--draw 110)))
        (agent-workspace-remote-test-pane--has
         text "Jobs · 1 on remote machines, 1 waiting" "Agents · 2 on remote machines"
         "Machine +Agent +Project +Time +State"
         "heavy +ken +project +4m 12s +▶ running" "heavy +small-agent --acp +site, on laptop +.* ⧗ starting"
         "RET a job's output")
        (with-temp-buffer
          (insert text)
          (goto-char (point-min))
          (search-forward "4m 12s" nil nil 2)
          (should-not (string-search "[Cancel]" (buffer-substring (line-beginning-position) (line-end-position))))
          (should-error (agent-workspace-remote--job-at) :type 'user-error)))
      (dolist (width '(200 86 70 50 40))
        (dolist (line (split-string (agent-workspace-remote-test-pane--draw width) "\n"))
          (should (<= (string-width line) width)))))))

(ert-deftest agent-workspace-remote-pane/another-user ()
  "Another user's job and agent: the account alone, no folder, and no key.
The places are of the lower limit, the machine's here."
  (let* ((rows (agent-workspace-remote-test-pane--rows))
         (reading (plist-get (nth 1 rows) :reading))
         (now (float-time))
         (theirs (list :account "maria" :since (- now 252) :command "maria" :computer "" :folder "" :agent nil)))
    (plist-put reading :limits '(2 4))
    (plist-put reading :jobs (append (plist-get reading :jobs) (list (append '(:id "m1" :state runs) theirs))))
    (plist-put reading :agents (list (append '(:id "m2" :state runs) theirs)))
    (agent-workspace-remote-test-pane--with rows
      (let ((text (agent-workspace-remote-test-pane--draw 110)))
        (agent-workspace-remote-test-pane--has
         text "buildbox .* 2 of 2 " "heavy .* 0 of 3 " "Jobs · 2 on remote machines, 1 waiting"
         "buildbox +maria +another user's job +4m 12s +▶ running *│?\n" "sam +make lint .*⧗ waiting: 2 of 2 run +\\[Cancel\\]"
         "Agents · 1 on remote machines" "buildbox +maria +4m 12s +▶ running" "RET a job's output")
        (with-temp-buffer
          (insert text)
          (goto-char (point-min))
          (search-forward "another user's job")
          (cl-letf (((symbol-function 'agent-workspace-project) (lambda (&rest _) agent-workspace-remote-test-pane--project)))
            (dolist (command '(agent-workspace-remote-job-output agent-workspace-remote-job-cancel))
              (should (string-match-p "another user.s job, maria.s" (cadr (should-error (call-interactively command)
                                                                                         :type 'user-error))))))))
      (dolist (width '(200 86 70 50 40))
        (dolist (line (split-string (agent-workspace-remote-test-pane--draw width) "\n"))
          (should (<= (string-width line) width)))))))

(ert-deftest agent-workspace-remote-pane/unlisted ()
  "Jobs that can't be counted are \"?\", with why, beside the machine's figures."
  (let ((rows (agent-workspace-remote-test-pane--rows)))
    (plist-put (plist-get (nth 2 rows) :reading) :jobs nil)
    (plist-put (plist-get (nth 2 rows) :reading) :unlisted "the folder can't be used")
    (agent-workspace-remote-test-pane--with rows
      (dolist (width '(110 60))
        (let* ((text (agent-workspace-remote-test-pane--draw width))
               (at (string-search "?" text)))
          (agent-workspace-remote-test-pane--has text "heavy .* 5% .* 10% .*\\?")
          (should (equal "the folder can't be used" (get-text-property at 'help-echo text)))
          (should (memq 'agent-ui-warning (agent-workspace-remote-test-pane--face text "?"))))))))

(ert-deftest agent-workspace-remote-pane/widths ()
  "Whatever the width, no line is wider, in a terminal or with images."
  (agent-workspace-remote-test-pane--with (agent-workspace-remote-test-pane--rows)
    (dolist (width '(200 110 100 90 86 85 70 67 50 40))
      (dolist (graphic '(nil t))
        (dolist (line (split-string (agent-workspace-remote-test-pane--draw width graphic) "\n"))
          (should (<= (string-width line) width)))))
    ;; No room for the bars, then for the columns.
    (should-not (string-match-p "▃" (agent-workspace-remote-test-pane--draw 80)))
    (agent-workspace-remote-test-pane--has (agent-workspace-remote-test-pane--draw 60)
                                           "buildbox · cpu 91% · memory 75% · disk 94%")))

(ert-deftest agent-workspace-remote-pane/images ()
  "In a graphical frame the bars are images, two lines of each."
  (agent-workspace-remote-test-pane--with (agent-workspace-remote-test-pane--rows)
    ;; Made without being shown: an Emacs built without SVG images, as CI's
    ;; are, makes them too.
    (let* ((text (cl-letf (((symbol-function 'image-type-available-p) (lambda (type) (eq type 'svg))))
                   (dlet ((image-types '(svg)))
                     (agent-workspace-remote-test-pane--draw 110 t))))
           (at 0) (slices nil))
      (while (setq at (next-single-property-change at 'display text))
        (pcase (get-text-property at 'display text)
          (`((slice 0 ,y ,_ 18) . ,_) (push y slices))))
      ;; Three machines' processors and memory, the lost one's processors.
      (should (= 7 (seq-count #'zerop slices)))
      (should (= 7 (seq-count (lambda (y) (= y 18)) slices))))))

(ert-deftest agent-workspace-remote-pane/no-machine ()
  "With no machine listed: this computer, and nothing under its box."
  (agent-workspace-remote-test-pane--with nil
    (agent-workspace-remote-test-pane--has
     (agent-workspace-remote-test-pane--draw 110)
     "Machines · 1 " (concat (agent-workspace-remote--own-name) " +reading…"))
    (should (= 1 (length (agent-workspace-remote--pane-components agent-workspace-remote-test-pane--project
                                                                  (agent-ui-context :width 110)))))))

(ert-deftest agent-workspace-remote-pane/warnings ()
  "Under the boxes: what's wrong in crew.json, and that no server runs."
  (agent-workspace-remote-test-pane--with nil
    (plist-put (gethash agent-workspace-remote-test-pane--project agent-workspace-remote--readings)
               :problems '("buildbox has no host"))
    (agent-workspace-remote-test-pane--has (agent-workspace-remote-test-pane--draw 110)
                                           "Machines · 1 " "buildbox has no host\\'"))
  (agent-workspace-remote-test-pane--with (agent-workspace-remote-test-pane--rows)
    (dlet ((server-process nil))
      (agent-workspace-remote-test-pane--has (agent-workspace-remote-test-pane--draw 110)
                                             "Jobs · 1 " "M-x server-start\n" "RET a job's output"))))

;; ====== IN THE APP ======

(ert-deftest agent-workspace-remote-pane/registered ()
  "Loading the package puts H in the app's keys, and its pane's own in its map."
  (should (cl-some (lambda (map) (eq 'agent-workspace-remote-machines (lookup-key (symbol-value map) "H")))
                   agent-workspace-keymaps))
  (pcase-dolist (`(,key . ,command) '(("RET" . agent-workspace-remote-job-output) ("x" . agent-workspace-remote-job-cancel)
                                      ("gr" . agent-workspace-remote-machines-read)))
    (should (eq command (lookup-key agent-workspace-remote-machines-mode-map (kbd key))))))

;; ====== A JOB'S KEYS ======

(ert-deftest agent-workspace-remote-pane/job-keys ()
  "RET shows a running job's output; x cancels it, asked first, and one waiting."
  (agent-workspace-remote-test-with-machine machine
    (let* ((project (agent-workspace-remote-test-buildbox-project))
           (agent-workspace-remote--readings (make-hash-table :test #'equal))
           (process-environment (append (agent-workspace-remote-test-environment
                                         (agent-workspace-remote-test-machine-path machine))))
           (asked nil)
           (start (lambda (name &rest command)
                    (apply #'agent-workspace-remote-test-command-start (agent-workspace-remote-test-machine-path machine)
                           (agent-workspace-remote-test-run--repository name "a" "a")
                           "run" "--project" project "--on" "heavy" "--" command)))
           (runs (funcall start "first" "sh" "-c" "printf '\\033[31mred\\033[0m\\n'; sleep 4323"))
           (waits nil))
      (agent-workspace-remote-test-run--says runs "red")
      (setq waits (funcall start "second" "sleep" "4324"))
      (cl-letf (((symbol-function 'agent-workspace-pane-shown-p) (lambda (&rest _) t))
                ((symbol-function 'agent-workspace-pane-changed) #'ignore)
                ((symbol-function 'agent-workspace-background-commands) (lambda (_) 0))
                ((symbol-function 'agent-workspace-agent) #'ignore)
                ((symbol-function 'agent-workspace-project) (lambda (&rest _) project))
                ((symbol-value 'agent-workspace-remote--every) 0.5)
                ((symbol-function 'y-or-n-p) (lambda (prompt) (push prompt asked) t)))
        (cl-flet* ((jobs () (agent-workspace-remote--jobs (agent-workspace-remote--project-rows project)))
                   (on (command call)
                     (with-temp-buffer
                       (let ((ctx (agent-ui-context :width 110)))
                         (dolist (component (agent-workspace-remote--pane-components project ctx))
                           (insert (agent-ui-render component ctx) "\n")))
                       (goto-char (point-min))
                       (search-forward command)
                       (call-interactively call))))
          (unwind-protect
              (progn
                (agent-workspace-remote--readings-start project)
                (agent-workspace-remote-test-wait (lambda () (= 2 (length (jobs)))) "Not both jobs are there")
                ;; Its output, its colours as a terminal's.
                (on "sh -c" #'agent-workspace-remote-job-output)
                (with-current-buffer "*machines: a job's output*"
                  (agent-workspace-remote-test-wait (lambda () (> (buffer-size) 0)) "No output")
                  (should (equal "red\n" (buffer-substring-no-properties (point-min) (point-max))))
                  (should (eq 'agent-workspace-remote-output-read (key-binding "gr")))
                  (should (eq 'quit-window (key-binding "q")))
                  (should (get-text-property 1 'face)))
                (on "sleep 4324" #'agent-workspace-remote-job-cancel)
                (should (= 130 (plist-get (agent-workspace-remote-test-command-end waits) :status)))
                (on "sh -c" #'agent-workspace-remote-job-cancel)
                (should (= 130 (plist-get (agent-workspace-remote-test-command-end runs) :status)))
                (should (string-match-p "\\`Cancel sh -c .*, for .* on buildbox\\? \\'" (car asked)))
                (agent-workspace-remote-test-wait (lambda () (null (jobs))) "A job is still there")
                (agent-workspace-remote-test-jobs--none-left machine "4323"))
            (agent-workspace-remote--readings-stop project)
            (when (get-buffer "*machines: a job's output*") (kill-buffer "*machines: a job's output*"))))))))

;;; A job's output

(defun agent-workspace-remote-pane-tests--output (out &optional err)
  "The text shown of a job's output OUT, and ERR on its stderr."
  (with-temp-buffer
    (agent-workspace-remote--output-insert out (or err ""))
    (buffer-substring-no-properties (point-min) (point-max))))

(ert-deftest agent-workspace-remote-pane/output-carriage-returns ()
  "Those at a line's end go; what a progress bar wrote over does too, its last state staying."
  (pcase-dolist (`(,out ,shown)
                 '(("" "")
                   ("\r" "")
                   ("one\r\ntwo\r\n" "one\ntwo\n")
                   ("one\r\r\n\r\ntwo\r\r" "one\n\ntwo")
                   ("10%\r50%\r100%\ndone\n" "100%\ndone\n")
                   ("10%\r50%\r" "50%")
                   ("10%\r\r\r50%\r\r\nnext" "50%\nnext")
                   ("\r\r\rx" "x")))
    (should (equal shown (agent-workspace-remote-pane-tests--output out))))
  (should (equal "50%\n\nstderr\n2 of 2\n"
                 (agent-workspace-remote-pane-tests--output "10%\r50%\r" "1 of 2\r2 of 2\r\n"))))

(ert-deftest agent-workspace-remote-pane/output-long-run ()
  "A long run of carriage returns inside a line takes about what an ordinary output of its size does."
  (cl-flet ((best (out)
              ;; The best of a few, against an ordinary output's: a busy machine slows both.
              (cl-loop repeat 3
                       minimize (car (benchmark-run (agent-workspace-remote-pane-tests--output out))))))
    (let ((run (concat (make-string 65535 ?\r) "x"))
          (ordinary (apply #'concat (make-list 2048 "\e[32mpassed\e[0m a test's name\n"))))
      (should (equal "x" (agent-workspace-remote-pane-tests--output run)))
      (should (< (best run) (* 10 (best ordinary)))))))

(ert-deftest agent-workspace-remote-pane/commands-on-machines ()
  "This computer's commands are those of the agents here, not on a machine."
  (let* ((agent-workspace-remote--commands (make-hash-table :test #'eq))
         (file (make-temp-file "left"))
         (here (agent-workspace--make-agent :name "ada" :state 'waiting))
         (there (agent-workspace--make-agent :name "bob" :state 'waiting :buffer (current-buffer))))
    (cl-letf (((symbol-function 'agent-workspace-agents) (lambda (_project) (list here there)))
              ((symbol-function 'agent-workspace-background-commands) (lambda (_project) 5)))
      (should-not (agent-workspace-remote--commands-left there file))
      (should (= (agent-workspace-remote--commands-here "/p/") 5))
      (write-region "3\n" nil file nil 'silent)
      (should (= (agent-workspace-remote--commands-left there file) 3))
      (should (= (agent-workspace-remote--commands-here "/p/") 2))
      (write-region "unknown\n" nil file nil 'silent)
      (should-not (agent-workspace-remote--commands-left there file))
      ;; Its next session runs here.
      (setf (agent-workspace-agent-buffer there) nil)
      (should (= (agent-workspace-remote--commands-here "/p/") 5)))))

(provide 'agent-workspace-remote-pane-tests)

;;; agent-workspace-remote-pane-tests.el ends here
