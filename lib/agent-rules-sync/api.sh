# shellcheck shell=bash
# Public provider operations.

_agent_rules_lib_dir=$(cd "${BASH_SOURCE[0]%/*}" && pwd -P) || return 1
# shellcheck source=paths.sh
. "$_agent_rules_lib_dir/paths.sh"
# shellcheck source=temp.sh
. "$_agent_rules_lib_dir/temp.sh"
# shellcheck source=manifest.sh
. "$_agent_rules_lib_dir/manifest.sh"
# shellcheck source=render.sh
. "$_agent_rules_lib_dir/render.sh"
# shellcheck source=managed.sh
. "$_agent_rules_lib_dir/managed.sh"
# shellcheck source=targets.sh
. "$_agent_rules_lib_dir/targets.sh"
# shellcheck source=lock.sh
. "$_agent_rules_lib_dir/lock.sh"
# shellcheck source=migration.sh
. "$_agent_rules_lib_dir/migration.sh"

# Targets belong to different agents, so one that cannot be written must not keep
# the others on old rules. Anything that removes rules waits for a run without a
# failure. Until then the inventory keeps all it had, so that this run makes up
# for the cleanup, and gets the targets published now, so that none is forgotten.
# A broken one is not added: it may never have held a block, and cleaning it up
# would fail for ever.
_agent_rules_sync_locked() {
  local block target failed=0
  _agent_rules_load_previous || return 1

  block=$(_agent_rules_managed_block) || return 1
  for target in "${_AGENT_RULES_TARGET_PATHS[@]+"${_AGENT_RULES_TARGET_PATHS[@]}"}"; do
    if ((${#_AGENT_RULES_RULE_FILES[@]} == 0)); then
      _agent_rules_prune_target "$target" || return 1
    else
      if _agent_rules_publish_target "$target" "$block"; then
        _agent_rules_add_previous_target "$target" || return 1
      else
        failed=1
      fi
    fi
  done
  ((failed)) || _agent_rules_prune_stale || failed=1
  if ((failed)); then
    _agent_rules_write_state "${_AGENT_RULES_PREVIOUS_TARGETS[@]+"${_AGENT_RULES_PREVIOUS_TARGETS[@]}"}" ||
      _agent_rules_error "could not write target inventory"
    return 1
  fi
  _agent_rules_write_state "${_AGENT_RULES_TARGET_PATHS[@]+"${_AGENT_RULES_TARGET_PATHS[@]}"}" \
    "${_AGENT_RULES_LINKED_TARGETS[@]+"${_AGENT_RULES_LINKED_TARGETS[@]}"}" || {
      _agent_rules_error "could not write target inventory"
      return 1
    }
  _agent_rules_consume_legacy_state || return 1
}

# Everything that comes before the first write: validate the manifest and its
# sources, render, and resolve the targets. Every command that answers what a
# sync would do runs exactly this, so none can accept or render anything else.
_agent_rules_prepare() {
  _agent_rules_validate_runtime_paths || return 1
  _agent_rules_parse_manifest "$1" || return 1
  _agent_rules_render || return 1
  _agent_rules_collect_targets || return 1
  _agent_rules_validate_target_collisions || return 1
}

agent_rules_sync() {
  local status
  _agent_rules_prepare "$1" || return 1
  _agent_rules_acquire_lock || return 1
  _agent_rules_sync_locked
  status=$?
  _agent_rules_release_lock || status=1
  return "$status"
}

# `check` exit status when every input is valid but at least one selected
# target's managed block or mode differs from what sync would publish. Status 1 stays reserved for
# invalid input and runtime failures, and 2 for CLI usage, matching sync, so a
# caller can tell "out of date" apart from "could not answer".
_AGENT_RULES_CHECK_DRIFT_STATUS=3

# Report, without mutating anything, whether each selected destination holds
# exactly the block a sync with this manifest would publish. A manifest that
# sync would reject is an error here too, never a misleading drift report.
#
# No lock is taken: check writes nothing, and a concurrent sync can only make
# this snapshot transiently stale. Previously selected targets that a sync
# would prune are not reported; the selected set is the consumer's contract.
agent_rules_check() {
  local block='' target drift=0
  _agent_rules_prepare "$1" || return 1

  if ((${#_AGENT_RULES_RULE_FILES[@]} > 0)); then
    block=$(_agent_rules_managed_block) || return 1
  fi
  for target in "${_AGENT_RULES_TARGET_PATHS[@]+"${_AGENT_RULES_TARGET_PATHS[@]}"}"; do
    _agent_rules_target_state "$target" "$block" || return 1
    printf '%s\t%s\n' "$REPLY" "$target" || return 1
    [[ "$REPLY" == current ]] || drift=1
  done
  ((drift == 0)) || return "$_AGENT_RULES_CHECK_DRIFT_STATUS"
}

# Print the block that a sync with this manifest would publish, and change
# nothing. All targets get this one block; the text around it is the owner's and
# is neither read nor printed. Without rules a sync would remove the block, so
# there is nothing to print.
#
# No lock is taken, for the same reason as in check. In particular the recorded
# targets are not read: a sync with another manifest would prune them.
agent_rules_print() {
  local block
  _agent_rules_prepare "$1" || return 1
  ((${#_AGENT_RULES_RULE_FILES[@]} > 0)) || return 0
  block=$(_agent_rules_managed_block) || return 1
  printf '%s\n' "$block" || {
    _agent_rules_error "cannot print the rules"
    return 1
  }
}

_agent_rules_uninstall_locked() {
  local target agent
  _agent_rules_load_previous || return 1

  # Known built-ins remain discoverable even if the inventory was manually
  # removed. Custom targets are intentionally touched only when recorded.
  for agent in "${_AGENT_RULES_KNOWN_AGENTS[@]}"; do
    target=$(_agent_rules_builtin_target "$agent") || return 1
    _agent_rules_add_previous_target "$target" || return 1
  done
  for target in "${_AGENT_RULES_PREVIOUS_TARGETS[@]+"${_AGENT_RULES_PREVIOUS_TARGETS[@]}"}"; do
    _agent_rules_prune_target "$target" || return 1
  done
  _agent_rules_consume_legacy_state || return 1
  _agent_rules_remove_state
}

agent_rules_uninstall() {
  local status
  _agent_rules_validate_runtime_paths || return 1
  _agent_rules_acquire_lock || return 1
  _agent_rules_uninstall_locked
  status=$?
  _agent_rules_release_lock || status=1
  return "$status"
}
