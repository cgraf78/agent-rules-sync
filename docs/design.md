# Design and ownership

## Boundary

agent-rules-sync owns behavior that is reusable across policy repositories and
configuration managers:

- strict versioned-manifest parsing and source-metadata validation;
- authoritative rule and playbook order, playbook route rendering, and the
  exactly-once index contract;
- Claude, Codex, OpenCode, Muse, Grok, Pi, installed-agent, and absolute
  custom-file target expansion;
- managed-block publication, permissions, idempotence, durable target state,
  stale cleanup, and uninstall; and
- conservative takeover of the exact historical dot publisher artifacts.

Consumers own all policy:

- the rule and playbook prose;
- which repositories, overlay links, or files are trusted;
- the ordered rule and playbook manifest records;
- target selection and activation timing; and
- the provider dependency declaration.

This is why the provider accepts a resolved manifest instead of scanning a
conventional source directory. Discovery would move trust policy into a public
utility and either weaken a configuration manager's overlay checks or couple
the sync utility to one repository layout.

## Route and source are separate

A playbook route is the stable path agents see in their generated routing
index. Its source is the absolute file already authorized by the orchestrator.
Keeping them separate supports an overlay-owned source without exposing that
overlay's path as the runtime route, and it avoids asking agent-rules-sync to infer
whether a symlink, checkout, or local filesystem source is trustworthy.

A playbook may name a parent, the rule or playbook that sends agents to it, and
so leave the index. The parent is a hint about size, never about reachability:
when it is not selected, is itself below a parent, or does not name the route,
the playbook is listed as if it had none. Failing instead would take every rule
update away from a host because of one broken link, and dropping the entry would
hide the playbook without a word. A consumer that depends on the smaller index
checks the rendered result.

The manifest order is final. The provider does not sort fragments or routes,
because ordering is policy and therefore belongs to the caller.

## Publication model

One managed block is appended after normalized unmanaged target content. The
provider strips both its current marker and the exact retired dot marker family
in memory, then atomically replaces the target. A malformed or unterminated
marker fails closed so text after it cannot be accidentally discarded.
Rule fragments containing those exact ownership delimiter lines are rejected
up front; otherwise an embedded delimiter could make the next reconciliation
interpret generated prose as a nested managed block.

Manifest parsing, source reads, identifier validation, playbook expansion, and
previous-state validation all happen before the first target mutation. Target
files are individually atomic; publishing several independent agent files is
not a filesystem-wide transaction. One target that cannot be written, such as a
file with a cut block, does not stop the others: they belong to different agents,
which would all keep old rules until somebody repairs that one file. The run
still fails and prunes nothing. Durable state drops no target and gets those
published now, so the next reconciliation retries the full target set and stale
cleanup, and a target that is deselected before the repair is not forgotten. The
broken target is not added: it may never have held a block.

Publication replaces a link at a target path by a regular file. The exception is
a link from one selected target to another: only the file is published, and the
link keeps showing it.

An atomic symbolic link carries the writer's PID in the private state
directory. A second link serializes lock creation, stale-owner reclamation, and
lock removal. Its owner can remove it after each operation. An abandoned guard
requires operator cleanup because the dead process may have left a filesystem
command running. A legacy lock directory is reclaimable when it contains only
a valid dead owner's PID. Both lock operations use standard utilities available
on macOS, Linux, and Termux.

Destination mode is `0600`, including mode-only repair when content is already
current. A newly created immediate parent is `0700`, while an existing parent
retains its owner-selected mode. Validated same-directory temporary files keep
rename atomic on the destination filesystem; temporary-file cleanup removes
files only and never recursively deletes an untrusted `mktemp` result.

Pruning the last text from a built-in target also removes its directory when
that is empty, is not a link, and has mode `0700`. No creation record exists:
these conditions select the directories the provider makes, and they also clean
up after versions that never removed one. The outer directory of Grok and of Pi
has the caller's umask, so there only emptiness counts. The remaining error is
removing an empty agent directory somebody else made, which loses nothing; a
link that pointed to it is followed again at the next publication.
Custom targets are excluded because their directories belong to the consumer.

## Read-only drift check

`check` answers whether each selected target already carries the managed
block and mode a sync would publish, so a consumer's health report need not re-render policy or know the ownership
markers, header lines, or target mode. It reuses the sync path through
collision validation and then classifies each target instead of publishing.
Only the provider block and mode are compared because publication preserves
unmanaged text; reporting owner prose or its spacing as drift would make the
check noisier than the sync it predicts. The block's manifest header is
provenance, so a different spelling of the manifest path is not drift. A distinct drift status keeps "out of date"
separate from "could not answer", and older releases reject the unknown
command as usage before mutating anything, which lets consumers detect skew.

## Preview without a second renderer

`render` prints the block instead of publishing it. Before it existed, a consumer
that wanted to see or measure a candidate had to sync it into temporary targets,
with a temporary state directory; forgetting the latter made that sync remove the
live rules as targets that are no longer named. All commands share one preparation
step, so a preview accepts the same manifests and sources as a sync and renders the
same text. It does not look at what the targets hold, at the inventory or at the
lock, so the sync itself can still fail on those. The block
keeps the path of the manifest it came from: replacing it would make the output
differ from what a sync with that manifest writes.

## Durable state rather than cache

The target inventory belongs under `XDG_STATE_HOME`, not cache, because it is
needed to safely remove a custom target after the policy that named it has been
removed. Losing cache may cost work; losing this inventory could strand a
generated rule block.

The state file stores only an allowlisted version record and absolute target
records. Target parents are resolved before publication and persistence, which
keeps the old destination addressable if a configured symlink is later
retargeted. Cleanup strips a positively identified managed block and preserves
everything else. Known built-in paths can be checked safely during uninstall
even without state; an unrecorded custom path cannot and is left alone.

## Migration

The retired implementation published `dot-managed:agent-rules` blocks and
recorded target paths in one versioned v3 dot state file. It is accepted only
when its exact historical version is recognized. Successful publication,
pruning, and new-state storage precede removal of that old inventory.

An even older publisher linked individual Markdown fragments and recorded
directories in a v1 cache. That cache is no longer migration authority. In
particular, `$HOME/.config/agent-rules` is an ordinary caller-owned source
location; sync never scans or deletes links merely because they relate to that
tree.

## Packaging

The repository ships one thin Bash launcher and provider-private sourced
modules. `install.sh` symlinks the launcher rather than copying it so a checkout
update cannot leave command and implementation versions out of sync. Bash 4.0
is the minimum supported runtime because manifest and target duplicate checks
use associative arrays.
