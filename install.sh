#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCAL_BIN="${HOME}/.local/bin"
CONFIG_DIR="${HOME}/.config/agent-usage"
CONFIG_FILE="${CONFIG_DIR}/accounts.json"
MARK_BEGIN="# >>> agent-usage >>>"
MARK_END="# <<< agent-usage <<<"

log() {
  printf '[agent-usage installer] %s\n' "$*"
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    log "error: required command not found: $1"
    exit 1
  fi
}

ensure_local_bin_on_path() {
  local had_local_bin=0
  if [[ ":${PATH}:" == *":${LOCAL_BIN}:"* ]]; then
    had_local_bin=1
  fi

  export PATH="${LOCAL_BIN}:${PATH}"
  [[ "$had_local_bin" -eq 1 ]] && return

  local profile_file="${HOME}/.profile"
  if [[ ! -f "$profile_file" ]]; then
    touch "$profile_file"
  fi

  if ! grep -Fq 'export PATH="$HOME/.local/bin:$PATH"' "$profile_file"; then
    {
      echo
      echo '# Added by agent-usage installer'
      echo 'export PATH="$HOME/.local/bin:$PATH"'
    } >>"$profile_file"
    log "added ~/.local/bin to PATH in ${profile_file}"
  fi
}

humanize() {
  local s="$1"
  s="${s//_/ }"
  awk '{
    for (i = 1; i <= NF; i++) {
      $i = toupper(substr($i,1,1)) tolower(substr($i,2))
    }
    print
  }' <<<"$s"
}

collect_var_names() {
  local pattern='^(CLAUDE_[A-Za-z0-9_]*TOKEN|OPENAI_[A-Za-z0-9_]*KEY)$'
  local files=(
    "${HOME}/.bashrc"
    "${HOME}/.bash_profile"
    "${HOME}/.profile"
    "${HOME}/.zshrc"
    "${HOME}/.zprofile"
  )

  {
    compgen -v | grep -E "$pattern" || true

    local file
    for file in "${files[@]}"; do
      [[ -f "$file" ]] || continue
      grep -Eo '(CLAUDE_[A-Za-z0-9_]*TOKEN|OPENAI_[A-Za-z0-9_]*KEY)' "$file" || true
    done
  } | sort -u
}

build_accounts_config() {
  mkdir -p "$CONFIG_DIR"

  local tmp_objects
  tmp_objects=$(mktemp)

  local count=0
  local var

  # Claude from local Claude Code credentials (automatic)
  local claude_credentials_file="${HOME}/.claude/.credentials.json"
  if [[ -f "$claude_credentials_file" ]]; then
    local token_present
    token_present=$(jq -r '.claudeAiOauth.accessToken // empty' "$claude_credentials_file" 2>/dev/null || true)
    if [[ -n "$token_present" ]]; then
      jq -cn \
        --arg name "Claude" \
        --arg type "claude" \
        --arg token_file "$claude_credentials_file" \
        --arg token_jq ".claudeAiOauth.accessToken" \
        '{name:$name,type:$type,token_file:$token_file,token_jq:$token_jq}' >>"$tmp_objects"
      count=$((count + 1))
    fi
  fi

  # Additional Claude accounts from env/shell vars
  while IFS= read -r var; do
    [[ -z "$var" ]] && continue

    if [[ "$var" =~ ^CLAUDE_.*TOKEN$ ]]; then
      local core name
      core="${var#CLAUDE_}"
      core="${core%_TOKEN}"
      name="Claude $(humanize "$core")"

      jq -cn \
        --arg name "$name" \
        --arg type "claude" \
        --arg token_env "$var" \
        '{name:$name,type:$type,token_env:$token_env}' >>"$tmp_objects"
      count=$((count + 1))
      continue
    fi

    if [[ "$var" =~ ^OPENAI_.*KEY$ ]]; then
      local core name budget_var command
      core="${var#OPENAI_}"
      core="${core%_KEY}"
      name="Codex $(humanize "$core")"
      budget_var="${var%_KEY}_BUDGET_USD"
      printf -v command 'OPENAI_API_KEY=$%s MONTHLY_BUDGET_USD=${%s:-100} %s/codex-api-usage' "$var" "$budget_var" "$LOCAL_BIN"

      jq -cn \
        --arg name "$name" \
        --arg type "codex" \
        --arg auth_mode "api_key" \
        --arg command "$command" \
        '{name:$name,type:$type,auth_mode:$auth_mode,command:$command}' >>"$tmp_objects"
      count=$((count + 1))
    fi
  done < <(collect_var_names)

  # Codex from local Codex auth.json (automatic)
  local codex_auth_file="${HOME}/.codex/auth.json"
  if [[ -f "$codex_auth_file" ]]; then
    local codex_auth_mode
    codex_auth_mode=$(jq -r '.auth_mode // "api_key"' "$codex_auth_file" 2>/dev/null || echo "api_key")

    if [[ "$codex_auth_mode" == "chatgpt" ]]; then
      # ChatGPT OAuth — uses chatgpt.com/backend-api/wham/usage endpoint
      jq -cn \
        --arg name "Codex" \
        --arg type "codex" \
        --arg auth_mode "chatgpt" \
        --arg auth_file "$codex_auth_file" \
        '{name:$name,type:$type,auth_mode:$auth_mode,auth_file:$auth_file}' >>"$tmp_objects"
      count=$((count + 1))
    else
      local codex_key
      codex_key=$(jq -r '.OPENAI_API_KEY // empty' "$codex_auth_file" 2>/dev/null || true)
      if [[ -n "$codex_key" ]]; then
        local command
        printf -v command 'MONTHLY_BUDGET_USD=${CODEX_MONTHLY_BUDGET_USD:-100} %s/codex-api-usage --auth-file %s' "$LOCAL_BIN" "$codex_auth_file"
        jq -cn \
          --arg name "Codex" \
          --arg type "codex" \
          --arg auth_mode "api_key" \
          --arg command "$command" \
          '{name:$name,type:$type,auth_mode:$auth_mode,command:$command}' >>"$tmp_objects"
        count=$((count + 1))
      fi
    fi
  fi

  if [[ "$count" -eq 0 ]]; then
    log "no accounts auto-discovered from ~/.claude, ~/.codex, environment, or shell profiles"
    cp "${REPO_ROOT}/examples/accounts.json" "$CONFIG_FILE"
    log "wrote template config to ${CONFIG_FILE}"
    rm -f "$tmp_objects"
    return
  fi

  jq -s '
    def uniq_by_name_type:
      reduce .[] as $item ([];
        if any(.[]; .name == $item.name and .type == $item.type and (.token_env // "") == ($item.token_env // "") and (.token_file // "") == ($item.token_file // "") and (.command // "") == ($item.command // ""))
        then .
        else . + [$item]
        end
      );
    {accounts: (uniq_by_name_type)}
  ' "$tmp_objects" >"$CONFIG_FILE"

  rm -f "$tmp_objects"
  log "generated ${CONFIG_FILE}"
}

detect_i3blocks_config() {
  # Find the i3blocks config path from the i3 config
  local i3_config=""
  local candidates=(
    "${HOME}/.config/i3/config"
    "${HOME}/.i3/config"
  )

  for f in "${candidates[@]}"; do
    if [[ -f "$f" ]]; then
      i3_config="$f"
      break
    fi
  done

  if [[ -z "$i3_config" ]]; then
    echo "${HOME}/.config/i3/i3blocks.conf"
    return
  fi

  # Extract i3blocks config path from: status_command i3blocks -c <path>
  local parsed
  parsed=$(grep -oP 'status_command\s+i3blocks\s+-c\s+\K\S+' "$i3_config" 2>/dev/null | head -1 || true)

  if [[ -n "$parsed" ]]; then
    # Expand ~ to $HOME
    parsed="${parsed/#\~/$HOME}"
    echo "$parsed"
  else
    echo "${HOME}/.config/i3/i3blocks.conf"
  fi
}

patch_i3blocks_config() {
  local config_file
  config_file=$(detect_i3blocks_config)

  mkdir -p "$(dirname "$config_file")"
  [[ -f "$config_file" ]] || touch "$config_file"

  local backup_file="${config_file}.bak.$(date +%Y%m%d%H%M%S)"
  cp "$config_file" "$backup_file"

  local tmp
  tmp=$(mktemp)

  # Remove any existing agent-usage block
  local skip=0
  while IFS= read -r line; do
    if [[ "$line" == "$MARK_BEGIN" ]]; then
      skip=1
      continue
    fi
    if [[ "$line" == "$MARK_END" ]]; then
      skip=0
      continue
    fi
    if [[ "$skip" -eq 0 ]]; then
      printf '%s\n' "$line" >>"$tmp"
    fi
  done <"$config_file"

  # Insert the block before the first [section] so it appears on the left of the bar
  local inserted=0
  local final
  final=$(mktemp)

  while IFS= read -r line; do
    if [[ "$inserted" -eq 0 && "$line" =~ ^\[.+\]$ && ! "$line" =~ ^#  ]]; then
      echo "$MARK_BEGIN" >>"$final"
      echo "[coding_usage]" >>"$final"
      echo "command=${LOCAL_BIN}/agent-usage-i3block" >>"$final"
      echo "interval=120" >>"$final"
      echo "$MARK_END" >>"$final"
      echo "" >>"$final"
      inserted=1
    fi
    printf '%s\n' "$line" >>"$final"
  done <"$tmp"

  # If no sections found, append
  if [[ "$inserted" -eq 0 ]]; then
    {
      echo ""
      echo "$MARK_BEGIN"
      echo "[coding_usage]"
      echo "command=${LOCAL_BIN}/agent-usage-i3block"
      echo "interval=120"
      echo "$MARK_END"
    } >>"$final"
  fi

  mv "$final" "$config_file"
  rm -f "$tmp"
  log "patched i3blocks config: ${config_file}"
  log "backup created at: ${backup_file}"

  if pgrep -x i3blocks >/dev/null 2>&1; then
    pkill -USR1 i3blocks || true
    log "signaled i3blocks to refresh"
  fi
}

install_binaries() {
  mkdir -p "$LOCAL_BIN"
  chmod +x "${REPO_ROOT}/bin/agent-usage" "${REPO_ROOT}/bin/agent-usage-i3block" "${REPO_ROOT}/bin/codex-api-usage"

  ln -sf "${REPO_ROOT}/bin/agent-usage" "${LOCAL_BIN}/agent-usage"
  ln -sf "${REPO_ROOT}/bin/agent-usage-i3block" "${LOCAL_BIN}/agent-usage-i3block"
  ln -sf "${REPO_ROOT}/bin/codex-api-usage" "${LOCAL_BIN}/codex-api-usage"

  log "installed commands to ${LOCAL_BIN}"
}

cleanup_old_i3blocks_config() {
  # Remove block from old default location if it was patched there previously
  local old_config="${HOME}/.config/i3blocks/config"
  [[ -f "$old_config" ]] || return 0

  if grep -q "$MARK_BEGIN" "$old_config" 2>/dev/null; then
    local tmp
    tmp=$(mktemp)
    local skip=0
    while IFS= read -r line; do
      if [[ "$line" == "$MARK_BEGIN" ]]; then skip=1; continue; fi
      if [[ "$line" == "$MARK_END" ]]; then skip=0; continue; fi
      [[ "$skip" -eq 0 ]] && printf '%s\n' "$line" >>"$tmp"
    done <"$old_config"
    mv "$tmp" "$old_config"
    log "cleaned up old block from ${old_config}"
  fi
}

main() {
  require_cmd jq
  require_cmd curl

  ensure_local_bin_on_path
  install_binaries
  build_accounts_config
  cleanup_old_i3blocks_config
  patch_i3blocks_config

  log "install complete"
  log "run: agent-usage"
}

main "$@"
