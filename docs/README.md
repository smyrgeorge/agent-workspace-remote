# Agent workspace remote documentation

Agent workspace remote gives an [Agent workspace](https://github.com/smyrgeorge/agent-workspace) crew remote machines,
over SSH, for its heavy jobs and its agents. It's being built: [what works now](../README.md#status).

## Contents

- [Getting started](getting-started.md): what it needs, and installing it.
- [A project's machines](machines.md): listing them in `crew.json`, their labels, how many jobs run at once and
  the wait for a place, one limit for all the users of a machine, trusting them, checking what one lacks
  (`agent-workspace-remote check`),
  `agent-workspace-remote machines`, the jobs and the copies on them.
- [The machines' pane](machines-pane.md): `H` in the crew's app, what each machine and your computer are doing, the jobs
  there, their output, cancelling one.
- [Running a command on another machine](run.md): `agent-workspace-remote run`, its connection and
  what happens if it drops, stopping a job, its time limit, the files it sends and brings back, the folder's copy, its
  exit status.
- [A crew's agents on another machine](crew-agents.md): `runs-on` in a role's file, setting up a machine for agents, their
  files synced around each turn, their role's other repositories, the commands they leave running, a sync that fails, a
  connection that's lost and the work it leaves there, what they can't do yet.
- [Running an agent on another machine](agent.md): `agent-workspace-remote agent`, a program there whose input and output
  are here, what happens if the connection drops, stopping it, its exit status.
- [The crew's commands on another machine](crew-commands.md): what an agent there may ask for of `agent-workspace`, `bd`
  and `agent-ui`, what's refused, the files it names, the skills it reads.
- [An agent's worktree on another machine](worktree.md): `agent-workspace-remote send`, `bring` and `give-up`, the clone
  there, what travels each way, what happens when both sides changed or a sync is cut off.
- [A crew's flows on another machine](flows.md): `runs-on` in a flow's file, what runs where, a machine that fails,
  stopping a step.
