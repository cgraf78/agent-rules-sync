# shellcheck shell=bash
# Stable XDG and agent target paths.

_agent_rules_error() {
  printf 'agent-rules-sync: %s\n' "$*" >&2
}

# Set _AGENT_RULES_TEXT_LINES to the lines of a text; there is always at least one.
# Bash can need a temporary file to pass a text on. A loop that reads straight
# from a here-string is just skipped when there is no room for that file, and the
# text then looks empty. Here it is a failure, which every caller must check.
_AGENT_RULES_TEXT_LINES=()
_agent_rules_split_lines() {
  mapfile -t _AGENT_RULES_TEXT_LINES <<<"$1"
}

_agent_rules_value_has_control() {
  case "${BASH_VERSINFO[5]:-}" in
    *linux-android*)
      # Bash and grep use different character classifiers on Android/Bionic:
      # under Termux's default locale, grep rejects C1 controls that Bash's ERE
      # engine misses. Preserve the original validator on Android rather than
      # approximating its Unicode policy. Keep LC_ALL scoped to printf exactly
      # as before; moving it across the pipeline would change grep's locale.
      case "$1" in
        *$'\n'*) return 0 ;;
      esac
      LC_ALL=C printf '%s' "$1" | grep -q '[[:cntrl:]]'
      return
      ;;
  esac

  # This check is on the manifest hot path for every source, target, and
  # provider-state destination. On the validated non-Android platforms, Bash's
  # regex engine applies grep's locale-aware POSIX class even when valid
  # Unicode controls and malformed bytes coexist. Glob matching does not
  # preserve that mixed-byte behavior. Keep the common path process-free.
  [[ "$1" =~ [[:cntrl:]] ]]
}

_agent_rules_require_absolute() {
  local description="$1" path="$2"
  if _agent_rules_value_has_control "$path"; then
    _agent_rules_error "$description contains a control character"
    return 1
  fi
  case "$path" in
    /*) return 0 ;;
    *)
      _agent_rules_error "$description must be absolute: $path"
      return 1
      ;;
  esac
}

# Resolve the filesystem identity of a path whose final components may not
# exist yet. `-ef` can compare existing files, but publication commonly creates
# a new target and a new state file in the same run. Walking to the nearest
# existing directory lets `pwd -P` resolve any parent symlink; the remaining
# lexical components are then normalized without creating anything.
#
# This is deliberately narrower than a general-purpose realpath replacement:
# callers have already required an absolute path, and only collision checks use
# the result. Keeping it here avoids adding a GNU-only `realpath -m` dependency
# on macOS and Termux.
#
# Each lookup enters a directory in a subshell. A pass that compares many paths
# at one moment can share the answers: it declares
# `local -A _agent_rules_resolved=([pass]=1)`, which ends with the pass. Other
# keys are `path:` plus a candidate and `dir:` plus an existing directory.
# The global array stays empty, so every other call asks the filesystem again.
# Failures are never kept. A link that moves during a pass may be missed, as
# before when it moved after its comparison; two existing files are always
# compared live.
unset -v _agent_rules_resolved
declare -A _agent_rules_resolved=()
_agent_rules_canonical_candidate() {
  local candidate="$1" existing segment tail='' resolved='' rest part path=''
  local share="${_agent_rules_resolved[pass]:-}"
  local -a parts=()

  if [[ -n "$share" && -n "${_agent_rules_resolved["path:$candidate"]:-}" ]]; then
    REPLY=${_agent_rules_resolved["path:$candidate"]}
    return 0
  fi
  _agent_rules_require_absolute "path" "$candidate" || return 1
  existing="$candidate"
  while [[ ! -d "$existing" ]]; do
    [[ "$existing" != / ]] || break
    segment=${existing##*/}
    existing=${existing%/*}
    [[ -n "$existing" ]] || existing=/
    [[ -n "$segment" ]] && tail="/$segment$tail"
  done
  [[ -z "$share" ]] || resolved=${_agent_rules_resolved["dir:$existing"]:-}
  if [[ -z "$resolved" ]]; then
    resolved=$(cd -P -- "$existing" 2>/dev/null && pwd -P) || return 1
    [[ -z "$share" ]] || _agent_rules_resolved["dir:$existing"]="$resolved"
  fi
  rest=${resolved#/}${tail}

  while [[ -n "$rest" ]]; do
    if [[ "$rest" == */* ]]; then
      part=${rest%%/*}
      rest=${rest#*/}
    else
      part="$rest"
      rest=''
    fi
    case "$part" in
      '' | .) ;;
      ..)
        if ((${#parts[@]} > 0)); then
          unset "parts[${#parts[@]}-1]"
        fi
        ;;
      *) parts+=("$part") ;;
    esac
  done

  for part in "${parts[@]+"${parts[@]}"}"; do
    path+="/$part"
  done
  REPLY=${path:-/}
  [[ -z "$share" ]] || _agent_rules_resolved["path:$candidate"]="$REPLY"
}

_agent_rules_home() {
  local home=${HOME:-}
  _agent_rules_require_absolute HOME "$home" || return 1
  printf '%s\n' "$home"
}

_agent_rules_xdg_home() {
  local variable="$1" fallback="$2" home value
  value=${!variable:-}
  case "$value" in
    /*)
      _agent_rules_require_absolute "$variable" "$value" || return 1
      printf '%s\n' "$value"
      ;;
    *)
      home=$(_agent_rules_home) || return 1
      printf '%s/%s\n' "$home" "$fallback"
      ;;
  esac
}

_agent_rules_config_home() {
  _agent_rules_xdg_home XDG_CONFIG_HOME .config
}

_agent_rules_state_home() {
  _agent_rules_xdg_home XDG_STATE_HOME .local/state
}

agent_rules_default_manifest() {
  local root
  root=$(_agent_rules_config_home) || return 1
  printf '%s/agent-rules-sync/manifest.tsv\n' "$root"
}

_agent_rules_state_file() {
  local root
  root=$(_agent_rules_state_home) || return 1
  printf '%s/agent-rules-sync/targets-v1\n' "$root"
}

_agent_rules_legacy_cache_v3() {
  local root
  root=$(_agent_rules_state_home) || return 1
  printf '%s/dot/agent-rules-publish-cache-v3\n' "$root"
}

_agent_rules_builtin_target() {
  local agent="$1" home config
  case "$agent" in
    claude)
      home=$(_agent_rules_home) || return 1
      printf '%s/.claude/CLAUDE.md\n' "$home"
      ;;
    codex)
      home=$(_agent_rules_home) || return 1
      printf '%s/.codex/AGENTS.md\n' "$home"
      ;;
    opencode)
      config=$(_agent_rules_config_home) || return 1
      printf '%s/opencode/AGENTS.md\n' "$config"
      ;;
    muse)
      # Muse reads this as user-global rules (canary-verified).
      config=$(_agent_rules_config_home) || return 1
      printf '%s/muse/AGENTS.md\n' "$config"
      ;;
    grok)
      # Grok loads home-level rules from ~/.grok/rules/*.md, not a single file.
      home=$(_agent_rules_home) || return 1
      printf '%s/.grok/rules/agent-rules.md\n' "$home"
      ;;
    pi)
      # Pi's default directory. One moved by PI_CODING_AGENT_DIR belongs to a
      # single run of Pi, so it needs a `target-file` record.
      home=$(_agent_rules_home) || return 1
      printf '%s/.pi/agent/AGENTS.md\n' "$home"
      ;;
    *)
      _agent_rules_error "unsupported target: $agent"
      return 1
      ;;
  esac
}

_agent_rules_validate_runtime_paths() {
  agent_rules_default_manifest >/dev/null || return 1
  _agent_rules_state_file >/dev/null || return 1
  _agent_rules_legacy_cache_v3 >/dev/null || return 1
  local agent
  for agent in "${_AGENT_RULES_KNOWN_AGENTS[@]}"; do
    _agent_rules_builtin_target "$agent" >/dev/null || return 1
  done
}
