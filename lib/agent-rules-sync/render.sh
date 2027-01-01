# shellcheck shell=bash
# Render rule fragments and the playbook routing index in manifest order.
#
# Every byte of the result is read by an agent in every session. So the
# identifiers, which only callers and validation use, stay in the sources.

_AGENT_RULES_RENDERED_BODY=''

_agent_rules_playbook_index() {
  local index='' i line
  for i in "${!_AGENT_RULES_PLAYBOOK_ROUTES[@]}"; do
    ((_AGENT_RULES_PLAYBOOK_LISTED[i])) || continue
    line="- ${_AGENT_RULES_PLAYBOOK_TRIGGERS[$i]}: \`${_AGENT_RULES_PLAYBOOK_ROUTES[$i]}\`"
    if [[ -n "$index" ]]; then
      index+=$'\n'"$line"
    else
      index="$line"
    fi
  done
  REPLY="$index"
}

_agent_rules_expand_rule() {
  local content="$1" line output='' first=1 previous='' after_id=0
  _agent_rules_playbook_index
  local index="$REPLY"
  _agent_rules_split_lines "$content" || return 1
  for line in "${_AGENT_RULES_TEXT_LINES[@]}"; do
    # An identifier usually stands between two blank lines. One of them goes
    # with it; other blank lines stay as the author set them.
    if [[ "$line" == '<!-- agent-rule-id: '*' -->' ]]; then
      after_id=1
      continue
    fi
    if ((after_id)); then
      after_id=0
      [[ -n "$line" || -n "$previous" ]] || continue
    fi
    previous="$line"
    case "$line" in
      '<!-- agent-rules-sync-playbook-index -->' | '<!-- dot-playbook-index -->')
        line="$index"
        ;;
    esac
    if ((first)); then
      output="$line"
      first=0
    else
      output+=$'\n'"$line"
    fi
  done
  REPLY="$output"
}

# A failure anywhere in here must stop the run: a body that lost its rules looks
# like any other, and publishing it takes the rules from every agent.
_agent_rules_render() {
  local body fragment content first=1
  body='# Edit the source fragments selected by the manifest and rerun the orchestrator.'
  for content in "${_AGENT_RULES_RULE_CONTENTS[@]+"${_AGENT_RULES_RULE_CONTENTS[@]}"}"; do
    _agent_rules_expand_rule "$content" || {
      _agent_rules_error "cannot render the rules"
      return 1
    }
    fragment="$REPLY"
    [[ -n "$fragment" ]] || continue
    if ((first)); then
      body+=$'\n\n'"$fragment"
      first=0
    else
      body+=$'\n\n'"$fragment"
    fi
  done
  # In the C locale a byte that is no valid character is only a byte. BSD sed
  # would otherwise stop there and drop the rest.
  body=$(
    set -o pipefail
    printf '%s\n' "$body" |
      LC_ALL=C sed '/^#[[:space:]]*vim:/d; /^#[[:space:]]*-\*-/d'
  ) || {
    _agent_rules_error "cannot render the rules"
    return 1
  }
  _AGENT_RULES_RENDERED_BODY="$body"
}
