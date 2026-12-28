# shellcheck shell=bash
# Render rule fragments and the playbook routing index in manifest order.
#
# Every byte of the result is read by an agent in every session. So the
# identifiers, which only callers and validation use, stay in the sources.

_AGENT_RULES_RENDERED_BODY=''

_agent_rules_playbook_index() {
  local index='' i line
  for i in "${!_AGENT_RULES_PLAYBOOK_ROUTES[@]}"; do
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
  while IFS= read -r line || [[ -n "$line" ]]; do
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
  done <<<"$content"
  REPLY="$output"
}

_agent_rules_render() {
  local body fragment content first=1
  body='# Edit the source fragments selected by the manifest and rerun the orchestrator.'
  for content in "${_AGENT_RULES_RULE_CONTENTS[@]+"${_AGENT_RULES_RULE_CONTENTS[@]}"}"; do
    _agent_rules_expand_rule "$content" || return 1
    fragment="$REPLY"
    [[ -n "$fragment" ]] || continue
    if ((first)); then
      body+=$'\n\n'"$fragment"
      first=0
    else
      body+=$'\n\n'"$fragment"
    fi
  done
  body=$(printf '%s\n' "$body" |
    sed '/^#[[:space:]]*vim:/d; /^#[[:space:]]*-\*-/d')
  _AGENT_RULES_RENDERED_BODY="$body"
}
