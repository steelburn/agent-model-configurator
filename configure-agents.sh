#!/bin/bash
#
# Agent Model Configurator
# Configure custom AI models across multiple agent harnesses
#

set -euo pipefail

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

# Default values
PROVIDER_NAME=""
BASE_URL=""
API_KEY=""
API_TYPE="openai-completions"
REASONING="false"
CONTEXT_WINDOW="128000"
MAX_TOKENS="4096"
TARGET_AGENTS="all"

# Multi-model support
declare -a AVAILABLE_MODEL_IDS=()
declare -a AVAILABLE_MODEL_META=()   # JSON array from API (context, reasoning hints, etc.)
declare -a SELECTED_MODEL_IDS=()
declare -a SELECTED_MODEL_NAMES=()

# Per-model settings (parallel arrays to SELECTED_MODEL_IDS)
declare -a MODEL_REASONING=()
declare -a MODEL_CONTEXT=()
declare -a MODEL_MAX_TOKENS=()

# Print usage
usage() {
    cat << 'EOF'
Agent Model Configurator
Configure custom AI models across multiple agent harnesses

Usage:
    ./configure-agents.sh                 # Interactive mode (recommended)
    ./configure-agents.sh [OPTIONS]       # Non-interactive mode
    ./configure-agents.sh reset [OPTIONS] # Reset agents to default config

Interactive Mode:
    Run without arguments for guided setup with:
    - Auto-detection of installed agents
    - URL & API key validation
    - Model listing from provider
    - Multi-model selection

Reset:
    Remove custom providers/models/API keys added by this script and restore
    agents to their default configuration. Unrelated config (MCP servers,
    projects, onboarding) is preserved.

    ./configure-agents.sh reset                  # Reset all agents
    ./configure-agents.sh reset --agents pi,codex # Reset specific agents
    ./configure-agents.sh reset -y               # Skip confirmation

Non-Interactive Options:
    --provider <name>       Provider identifier (e.g., "my-llm", "local-openai")
    --base-url <url>        API endpoint URL (e.g., "https://api.example.com/v1")
    --api-key <key>         API key or environment variable reference (e.g., "$MY_API_KEY")
    --model <id>[,<id>...]  Model ID(s), comma-separated for multiple
    --api-type <type>       API type: openai-completions, anthropic-messages, google-generative-ai
    --reasoning             Enable reasoning/extended thinking for all models
    --context-window <num>  Context window size in tokens (default: 128000)
    --max-tokens <num>      Maximum output tokens (default: 4096)
    --agents <list>         Comma-separated list: pi,opencode,hermes,claude,codex
    --no-fetch              Skip model listing from API (for non-standard endpoints)
    --help                  Show this help message

Examples:
    # Interactive (recommended)
    ./configure-agents.sh

    # CLI: single model
    ./configure-agents.sh --provider my-llm \
       --base-url "https://api.my-llm.com/v1" \
       --api-key "$MY_LLM_API_KEY" \
       --model "my-llm-large"

    # CLI: multiple models
    ./configure-agents.sh --provider openrouter \
       --base-url "https://openrouter.ai/api/v1" \
       --api-key "$OPENROUTER_API_KEY" \
       --model "anthropic/claude-3.5-sonnet,openai/gpt-4o,google/gemini-pro" \
       --agents pi,hermes

    # CLI: skip model fetching (custom endpoint)
    ./configure-agents.sh --provider ollama \
       --base-url "http://localhost:11434/v1" \
       --api-key "ollama" \
       --model "llama3.1:8b,qwen2.5-coder:7b" \
       --no-fetch

Supported Agents:
    pi        - Pi Agent (models.json)
    opencode  - OpenCode (opencode.json)
    hermes    - Hermes Agent (config.yaml + .env)
    claude    - Claude Code (environment variables)
    codex     - OpenAI Codex (config.toml)
EOF
}

# Parse command line arguments
parse_args() {
    local models_csv=""
    local no_fetch="false"

    while [[ $# -gt 0 ]]; do
        case $1 in
            --provider)       PROVIDER_NAME="$2"; shift 2 ;;
            --base-url)       BASE_URL="$2"; shift 2 ;;
            --api-key)        API_KEY="$2"; shift 2 ;;
            --model)          models_csv="$2"; shift 2 ;;
            --api-type)       API_TYPE="$2"; shift 2 ;;
            --reasoning)      REASONING="true"; shift ;;
            --context-window) CONTEXT_WINDOW="$2"; shift 2 ;;
            --max-tokens)     MAX_TOKENS="$2"; shift 2 ;;
            --agents)         TARGET_AGENTS="$2"; shift 2 ;;
            --no-fetch)       no_fetch="true"; shift ;;
            --help)           usage; exit 0 ;;
            *)
                echo -e "${RED}Error: Unknown option $1${NC}"
                usage; exit 1 ;;
        esac
    done

    # Parse comma-separated model IDs into arrays
    if [[ -n "$models_csv" ]]; then
        IFS=',' read -ra SELECTED_MODEL_IDS <<< "$models_csv"
        # Trim whitespace
        for i in "${!SELECTED_MODEL_IDS[@]}"; do
            SELECTED_MODEL_IDS[$i]=$(echo "${SELECTED_MODEL_IDS[$i]}" | xargs)
        done
        SELECTED_MODEL_NAMES=("${SELECTED_MODEL_IDS[@]}")
        # Fill per-model settings arrays
        for i in "${!SELECTED_MODEL_IDS[@]}"; do
            MODEL_REASONING+=("$REASONING")
            MODEL_CONTEXT+=("$CONTEXT_WINDOW")
            MODEL_MAX_TOKENS+=("$MAX_TOKENS")
        done
    fi

    # Store no_fetch for later use
    SKIP_FETCH="$no_fetch"
}

# Validate required parameters (non-interactive)
validate_params() {
    if [[ -z "$PROVIDER_NAME" ]]; then
        echo -e "${RED}Error: --provider is required${NC}"; exit 1
    fi
    if [[ -z "$BASE_URL" ]]; then
        echo -e "${RED}Error: --base-url is required${NC}"; exit 1
    fi
    if [[ -z "$API_KEY" ]]; then
        echo -e "${RED}Error: --api-key is required${NC}"; exit 1
    fi
    if [[ ${#SELECTED_MODEL_IDS[@]} -eq 0 ]]; then
        echo -e "${RED}Error: --model is required${NC}"; exit 1
    fi
}

# ──────────────────────────────────────────────
# Agent Detection
# ──────────────────────────────────────────────

detect_installed_agents() {
    local detected=()
    [[ -n "$(command -v pi 2>/dev/null)" ]] || [[ -d "$HOME/.pi/agent" ]] && detected+=("pi")
    [[ -n "$(command -v opencode 2>/dev/null)" ]] || [[ -d "$HOME/.config/opencode" ]] && detected+=("opencode")
    [[ -n "$(command -v hermes 2>/dev/null)" ]] || [[ -d "$HOME/.hermes" ]] && detected+=("hermes")
    [[ -n "$(command -v claude 2>/dev/null)" ]] || [[ -d "$HOME/.claude" ]] && detected+=("claude")
    [[ -n "$(command -v codex 2>/dev/null)" ]] || [[ -d "$HOME/.codex" ]] && detected+=("codex")
    echo "${detected[@]}"
}

select_agents_interactive() {
    local installed_agents=($(detect_installed_agents))

    if [[ ${#installed_agents[@]} -eq 0 ]]; then
        echo -e "${RED}Error: No agent harnesses detected on this system${NC}"
        echo "Please install at least one of: pi, opencode, hermes, claude, codex"
        exit 1
    fi

    echo -e "${BLUE}╔══════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║     Agent Model Configurator             ║${NC}"
    echo -e "${BLUE}╚══════════════════════════════════════════╝${NC}"
    echo
    echo -e "${BOLD}Detected agents:${NC}"
    echo

    local selected=()
    for i in "${!installed_agents[@]}"; do
        local agent="${installed_agents[$i]}"
        local num=$((i + 1))
        local desc=""
        case "$agent" in
            pi)       desc="Pi Agent" ;;
            opencode) desc="OpenCode" ;;
            hermes)   desc="Hermes Agent" ;;
            claude)   desc="Claude Code" ;;
            codex)    desc="OpenAI Codex" ;;
        esac
        printf "  ${CYAN}%d${NC}) %-12s ${GREEN}%s${NC}\n" "$num" "$agent" "$desc"
    done
    echo
    echo -ne "  Select agents to configure ${YELLOW}(comma-separated, ranges, or 'all')${NC}: ${YELLOW}"
    read -r selection
    echo -e "${NC}"

    if [[ "$selection" == "all" || -z "$selection" ]]; then
        TARGET_AGENTS="all"
    else
        # Parse comma-separated numbers and ranges (e.g., "1,3-5,7")
        IFS=',' read -ra parts <<< "$selection"
        for part in "${parts[@]}"; do
            part=$(echo "$part" | tr -d ' ')
            if [[ "$part" =~ ^([0-9]+)-([0-9]+)$ ]]; then
                local start=$(( ${BASH_REMATCH[1]} ))
                local end=$(( ${BASH_REMATCH[2]} ))
                for ((n=start; n<=end; n++)); do
                    local idx=$((n - 1))
                    if [[ $idx -ge 0 && $idx -lt ${#installed_agents[@]} ]]; then
                        selected+=("${installed_agents[$idx]}")
                    fi
                done
            elif [[ "$part" =~ ^[0-9]+$ ]]; then
                local idx=$((part - 1))
                if [[ $idx -ge 0 && $idx -lt ${#installed_agents[@]} ]]; then
                    selected+=("${installed_agents[$idx]}")
                fi
            fi
        done

        # Deduplicate
        local unique=()
        for s in "${selected[@]}"; do
            if [[ ! " ${unique[*]} " =~ " $s " ]]; then
                unique+=("$s")
            fi
        done
        selected=("${unique[@]}")

        if [[ ${#selected[@]} -eq 0 ]]; then
            echo -e "${RED}Error: No valid agents selected${NC}"
            exit 1
        fi
        TARGET_AGENTS=$(IFS=,; echo "${selected[*]}")
    fi

    echo -e "  ${GREEN}✓ Selected: $TARGET_AGENTS${NC}"
    echo
}

# ──────────────────────────────────────────────
# Model Fetching & Validation
# ──────────────────────────────────────────────

# Resolve API key: if it starts with $, resolve from env
resolve_api_key() {
    local key="$1"
    if [[ "$key" == \$* ]]; then
        local var_name="${key:1}"
        local resolved="${!var_name:-}"
        if [[ -n "$resolved" ]]; then
            echo "$resolved"
        else
            echo ""
        fi
    else
        echo "$key"
    fi
}

# Normalize base URL: ensure it has scheme and strip trailing slash
normalize_base_url() {
    local url="$1"
    # Add https:// if no scheme
    if [[ ! "$url" =~ ^https?:// ]]; then
        url="https://$url"
    fi
    # Remove trailing slash
    url="${url%/}"
    echo "$url"
}

fetch_models_openai() {
    local base_url="$1"
    local api_key="$2"

    # Resolve the key if it's an env var reference
    local resolved_key
    resolved_key=$(resolve_api_key "$api_key")

    # Try {base_url}/models
    local response
    local http_code
    response=$(curl -s -w "\n%{http_code}" --max-time 15 \
        -H "Authorization: Bearer $resolved_key" \
        -H "Content-Type: application/json" \
        "${base_url}/models" 2>/dev/null) || {
        echo "FETCH_ERROR:Connection failed"
        return 1
    }

    http_code=$(echo "$response" | tail -1)
    local body
    body=$(echo "$response" | sed '$d')

    if [[ "$http_code" =~ ^[23] ]]; then
        # Parse with Python
        python3 -c "
import json, sys
try:
    data = json.loads('''$body''')
except:
    data = json.load(sys.stdin)

models = data.get('data', []) if isinstance(data, dict) else data
if not isinstance(models, list):
    sys.exit(1)
for m in models:
    mid = m.get('id', '') if isinstance(m, dict) else str(m)
    if mid:
        print(mid)
" <<< "$body" 2>/dev/null
    else
        echo "FETCH_ERROR:HTTP $http_code"
        return 1
    fi
}

fetch_models_anthropic() {
    local base_url="$1"
    local api_key="$2"

    local resolved_key
    resolved_key=$(resolve_api_key "$api_key")

    # Anthropic doesn't have a standard model listing, but some proxies do
    # Try a lightweight request to validate the connection
    local response
    local http_code
    response=$(curl -s -w "\n%{http_code}" --max-time 15 \
        -H "x-api-key: $resolved_key" \
        -H "anthropic-version: 2023-06-01" \
        -H "Content-Type: application/json" \
        "${base_url}/v1/models" 2>/dev/null) || {
        echo "FETCH_ERROR:Connection failed"
        return 1
    }

    http_code=$(echo "$response" | tail -1)
    local body
    body=$(echo "$response" | sed '$d')

    if [[ "$http_code" =~ ^[23] ]]; then
        python3 -c "
import json, sys
try:
    data = json.loads('''$body''')
except:
    data = json.load(sys.stdin)
models = data.get('data', []) if isinstance(data, dict) else data
if not isinstance(models, list):
    sys.exit(1)
for m in models:
    mid = m.get('id', '') if isinstance(m, dict) else str(m)
    if mid:
        print(mid)
" <<< "$body" 2>/dev/null
    else
        echo "FETCH_ERROR:HTTP $http_code"
        return 1
    fi
}

fetch_models_google() {
    local base_url="$1"
    local api_key="$2"

    local resolved_key
    resolved_key=$(resolve_api_key "$api_key")

    local response
    local http_code
    response=$(curl -s -w "\n%{http_code}" --max-time 15 \
        "${base_url}/v1beta/models?key=$resolved_key" 2>/dev/null) || {
        echo "FETCH_ERROR:Connection failed"
        return 1
    }

    http_code=$(echo "$response" | tail -1)
    local body
    body=$(echo "$response" | sed '$d')

    if [[ "$http_code" =~ ^[23] ]]; then
        python3 -c "
import json, sys
try:
    data = json.loads('''$body''')
except:
    data = json.load(sys.stdin)
models = data.get('models', []) if isinstance(data, dict) else []
for m in models:
    mid = m.get('name', '') if isinstance(m, dict) else str(m)
    mid = mid.replace('models/', '')
    if mid:
        print(mid)
" <<< "$body" 2>/dev/null
    else
        echo "FETCH_ERROR:HTTP $http_code"
        return 1
    fi
}

# Main fetch dispatcher
fetch_models() {
    local base_url="$1"
    local api_key="$2"
    local api_type="$3"

    case "$api_type" in
        "openai-completions")     fetch_models_openai "$base_url" "$api_key" ;;
        "anthropic-messages")     fetch_models_anthropic "$base_url" "$api_key" ;;
        "google-generative-ai")   fetch_models_google "$base_url" "$api_key" ;;
        *)                        echo "FETCH_ERROR:Unknown API type"; return 1 ;;
    esac
}

# ──────────────────────────────────────────────
# Model Selection UI
# ──────────────────────────────────────────────

# Parse user selection string like "1,3-5,7" into array of 0-based indices
parse_selection() {
    local selection="$1"
    local max_idx="$2"
    local result=()

    IFS=',' read -ra parts <<< "$selection"
    for part in "${parts[@]}"; do
        part=$(echo "$part" | tr -d ' ')
        if [[ "$part" == "all" ]]; then
            for ((i=0; i<max_idx; i++)); do
                result+=("$i")
            done
            break
        elif [[ "$part" =~ ^([0-9]+)-([0-9]+)$ ]]; then
            local start=$(( ${BASH_REMATCH[1]} ))
            local end=$(( ${BASH_REMATCH[2]} ))
            for ((n=start; n<=end; n++)); do
                local idx=$((n - 1))
                if [[ $idx -ge 0 && $idx -lt $max_idx ]]; then
                    result+=("$idx")
                fi
            done
        elif [[ "$part" =~ ^[0-9]+$ ]]; then
            local idx=$((part - 1))
            if [[ $idx -ge 0 && $idx -lt $max_idx ]]; then
                result+=("$idx")
            fi
        fi
    done

    # Deduplicate and preserve order
    local unique=()
    for r in "${result[@]}"; do
        if [[ ! " ${unique[*]} " =~ " $r " ]]; then
            unique+=("$r")
        fi
    done
    echo "${unique[@]}"
}

select_models_interactive() {
    local num_models=${#AVAILABLE_MODEL_IDS[@]}

    if [[ $num_models -eq 0 ]]; then
        echo -e "  ${YELLOW}No models returned from API${NC}"
        echo -e "  You can enter model IDs manually."
        echo
        echo -ne "  Enter model IDs (comma-separated): ${YELLOW}"
        read -r manual_models
        echo -e "${NC}"

        if [[ -n "$manual_models" ]]; then
            IFS=',' read -ra SELECTED_MODEL_IDS <<< "$manual_models"
            for i in "${!SELECTED_MODEL_IDS[@]}"; do
                SELECTED_MODEL_IDS[$i]=$(echo "${SELECTED_MODEL_IDS[$i]}" | xargs)
                SELECTED_MODEL_NAMES+=("${SELECTED_MODEL_IDS[$i]}")
            done
        fi
        return
    fi

    echo
    echo -e "  ${BOLD}Available models (${num_models}):${NC}"
    echo -e "  ${CYAN}────────────────────────────────────────────────${NC}"

    # Show models in columns if there are many
    local col_width=0
    for mid in "${AVAILABLE_MODEL_IDS[@]}"; do
        if [[ ${#mid} -gt $col_width ]]; then
            col_width=${#mid}
        fi
    done
    # Cap column width
    [[ $col_width -gt 40 ]] && col_width=40
    [[ $col_width -lt 20 ]] && col_width=20

    local term_width=80
    local cols=$(( (term_width - 6) / (col_width + 6) ))
    [[ $cols -lt 1 ]] && cols=1

    local row=0
    for i in "${!AVAILABLE_MODEL_IDS[@]}"; do
        local num=$((i + 1))
        local mid="${AVAILABLE_MODEL_IDS[$i]}"
        # Truncate long names
        if [[ ${#mid} -gt $col_width ]]; then
            mid="${mid:0:$((col_width-3))}..."
        fi

        if [[ $row -eq 0 ]]; then
            printf "  "
        fi
        printf "${CYAN}%3d${NC}) %-${col_width}s " "$num" "$mid"
        row=$(( (row + 1) % cols ))
        if [[ $row -eq 0 ]]; then
            echo
        fi
    done
    if [[ $row -ne 0 ]]; then
        echo
    fi

    echo -e "  ${CYAN}────────────────────────────────────────────────${NC}"
    echo -ne "  Select models ${YELLOW}(e.g. 1,3-5,12 or 'all')${NC}: ${YELLOW}"
    read -r model_selection
    echo -e "${NC}"

    if [[ -z "$model_selection" || "$model_selection" == "all" ]]; then
        model_selection="all"
    fi

    local indices=($(parse_selection "$model_selection" "$num_models"))

    if [[ ${#indices[@]} -eq 0 ]]; then
        echo -e "  ${RED}No valid models selected${NC}"
        exit 1
    fi

    SELECTED_MODEL_IDS=()
    SELECTED_MODEL_NAMES=()
    for idx in "${indices[@]}"; do
        SELECTED_MODEL_IDS+=("${AVAILABLE_MODEL_IDS[$idx]}")
        SELECTED_MODEL_NAMES+=("${AVAILABLE_MODEL_IDS[$idx]}")
    done

    echo -e "  ${GREEN}✓ Selected ${#SELECTED_MODEL_IDS[@]} model(s):${NC}"
    for mid in "${SELECTED_MODEL_IDS[@]}"; do
        echo -e "    ${GREEN}•${NC} $mid"
    done
    echo
}

# ──────────────────────────────────────────────
# Interactive Parameter Collection
# ──────────────────────────────────────────────

prompt_for_params() {
    echo -e "${BLUE}Enter provider configuration:${NC}"
    echo

    # Provider name
    echo -ne "  Provider name ${YELLOW}(e.g., my-llm, local-openai)${NC}: ${YELLOW}"
    read -r PROVIDER_NAME
    echo -e "${NC}"

    # API type (moved earlier - needed for validation)
    echo -e "  API type:"
    echo -e "    ${CYAN}1${NC}) ${GREEN}openai-completions${NC}     (OpenAI-compatible: OpenRouter, Ollama, vLLM, ...)"
    echo -e "    ${CYAN}2${NC}) ${GREEN}anthropic-messages${NC}     (Anthropic-compatible proxies)"
    echo -e "    ${CYAN}3${NC}) ${GREEN}google-generative-ai${NC}   (Google AI / Gemini)"
    echo -ne "  Select ${YELLOW}[1-3]${NC} (default: 1): ${YELLOW}"
    read -r api_choice
    echo -e "${NC}"

    case "$api_choice" in
        2) API_TYPE="anthropic-messages" ;;
        3) API_TYPE="google-generative-ai" ;;
        *) API_TYPE="openai-completions" ;;
    esac

    # Base URL
    echo -ne "  Base URL ${YELLOW}(e.g., https://api.example.com/v1)${NC}: ${YELLOW}"
    read -r BASE_URL
    echo -e "${NC}"
    BASE_URL=$(normalize_base_url "$BASE_URL")

    # API Key
    echo -ne "  API key ${YELLOW}(paste directly, or \$ENV_VAR)${NC}: ${YELLOW}"
    read -r API_KEY
    echo -e "${NC}"

    # ── Validate & Fetch Models ──
    echo
    echo -e "  ${BLUE}Validating connection to ${BASE_URL}...${NC}"

    local fetch_result
    local fetch_error=""

    fetch_result=$(fetch_models "$BASE_URL" "$API_KEY" "$API_TYPE" 2>&1) || true

    if [[ "$fetch_result" == FETCH_ERROR:* ]]; then
        fetch_error="${fetch_result#FETCH_ERROR:}"
        echo -e "  ${RED}✗ Validation failed: ${fetch_error}${NC}"
        echo
        echo -ne "  Continue anyway and enter model IDs manually? ${YELLOW}[Y/n]${NC}: ${YELLOW}"
        read -r continue_anyway
        echo -e "${NC}"
        if [[ "$continue_anyway" =~ ^[Nn] ]]; then
            echo -e "  ${RED}Aborted.${NC}"
            exit 1
        fi
        AVAILABLE_MODEL_IDS=()
    else
        # Parse model list
        AVAILABLE_MODEL_IDS=()
        while IFS= read -r line; do
            line=$(echo "$line" | xargs)
            [[ -n "$line" ]] && AVAILABLE_MODEL_IDS+=("$line")
        done <<< "$fetch_result"

        if [[ ${#AVAILABLE_MODEL_IDS[@]} -gt 0 ]]; then
            echo -e "  ${GREEN}✓ Connected! Found ${#AVAILABLE_MODEL_IDS[@]} model(s)${NC}"
        else
            echo -e "  ${YELLOW}⚠ Connected but no models returned${NC}"
        fi
    fi

    # ── Select Models ──
    select_models_interactive

    # ── Default Model Settings ──
    echo -e "${BLUE}Default model settings ${YELLOW}(applied to all selected models)${NC}:${NC}"
    echo

    echo -ne "  Reasoning/extended thinking support? ${YELLOW}[y/N]${NC}: ${YELLOW}"
    read -r reasoning_choice
    echo -e "${NC}"
    if [[ "$reasoning_choice" =~ ^[Yy] ]]; then
        REASONING="true"
    else
        REASONING="false"
    fi

    echo -ne "  Context window size ${YELLOW}(default: 128000)${NC}: ${YELLOW}"
    read -r context_input
    echo -e "${NC}"
    [[ -n "$context_input" ]] && CONTEXT_WINDOW="$context_input"

    echo -ne "  Max output tokens ${YELLOW}(default: 4096)${NC}: ${YELLOW}"
    read -r max_tokens_input
    echo -e "${NC}"
    [[ -n "$max_tokens_input" ]] && MAX_TOKENS="$max_tokens_input"

    # Fill per-model settings arrays
    MODEL_REASONING=()
    MODEL_CONTEXT=()
    MODEL_MAX_TOKENS=()
    for i in "${!SELECTED_MODEL_IDS[@]}"; do
        MODEL_REASONING+=("$REASONING")
        MODEL_CONTEXT+=("$CONTEXT_WINDOW")
        MODEL_MAX_TOKENS+=("$MAX_TOKENS")
    done

    echo
}

# ──────────────────────────────────────────────
# Backup Helper
# ──────────────────────────────────────────────

backup_file() {
    local file="$1"
    if [[ -f "$file" ]]; then
        local backup="${file}.backup.$(date +%Y%m%d_%H%M%S)"
        cp "$file" "$backup"
        echo -e "  ${BLUE}Backed up $(basename "$file")${NC}"
    fi
}

# ──────────────────────────────────────────────
# Agent Configuration Functions
# ──────────────────────────────────────────────

# Build models JSON array for Pi Agent (multiple models)
build_pi_models_json() {
    python3 << 'PYEOF'
import json, os

models = []
ids = os.environ.get('_IDS', '').split('\n')
names = os.environ.get('_NAMES', '').split('\n')
reasoning = os.environ.get('_REASONING', '').split('\n')
contexts = os.environ.get('_CONTEXTS', '').split('\n')
max_tokens = os.environ.get('_MAXTOKENS', '').split('\n')

for i in range(len(ids)):
    if not ids[i]:
        continue
    models.append({
        "id": ids[i],
        "name": names[i] if i < len(names) and names[i] else ids[i],
        "reasoning": reasoning[i] == "true" if i < len(reasoning) else False,
        "input": ["text"],
        "contextWindow": int(contexts[i]) if i < len(contexts) and contexts[i] else 128000,
        "maxTokens": int(max_tokens[i]) if i < len(max_tokens) and max_tokens[i] else 4096,
        "cost": {"input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0}
    })

print(json.dumps(models))
PYEOF
}

configure_pi() {
    echo -e "${GREEN}Configuring Pi Agent...${NC}"

    local config_dir="$HOME/.pi/agent"
    local models_file="$config_dir/models.json"
    mkdir -p "$config_dir"
    backup_file "$models_file"

    # Detect if this is a LiteLLM or custom proxy that might need browser headers
    local needs_browser_headers="false"
    if [[ "$BASE_URL" =~ litellm ]] || [[ "$PROVIDER_NAME" =~ litellm ]] || [[ "$BASE_URL" =~ "api.ne1" ]]; then
        needs_browser_headers="true"
        echo -e "  ${CYAN}Detected LiteLLM proxy, adding browser headers...${NC}"
    fi

    # Export model data for Python (API key passed via env var to avoid escaping issues)
    local ids_str names_str reasoning_str contexts_str maxtokens_str
    ids_str=$(printf '%s\n' "${SELECTED_MODEL_IDS[@]}")
    names_str=$(printf '%s\n' "${SELECTED_MODEL_NAMES[@]}")
    reasoning_str=$(printf '%s\n' "${MODEL_REASONING[@]}")
    contexts_str=$(printf '%s\n' "${MODEL_CONTEXT[@]}")
    maxtokens_str=$(printf '%s\n' "${MODEL_MAX_TOKENS[@]}")

    _IDS="$ids_str" _NAMES="$names_str" _REASONING="$reasoning_str" \
    _CONTEXTS="$contexts_str" _MAXTOKENS="$maxtokens_str" \
    _API_KEY="$API_KEY" _PROVIDER_NAME="$PROVIDER_NAME" \
    _BASE_URL="$BASE_URL" _API_TYPE="$API_TYPE" \
    _NEEDS_HEADERS="$needs_browser_headers" \
    python3 -c "
import json, os

models_file = '$models_file'

# Build models array
models = []
ids = os.environ['_IDS'].strip().split('\n')
names = os.environ['_NAMES'].strip().split('\n')
reasoning = os.environ['_REASONING'].strip().split('\n')
contexts = os.environ['_CONTEXTS'].strip().split('\n')
max_tokens = os.environ['_MAXTOKENS'].strip().split('\n')

for i in range(len(ids)):
    if not ids[i]: continue
    models.append({
        'id': ids[i],
        'name': names[i] if i < len(names) and names[i] else ids[i],
        'reasoning': reasoning[i] == 'true' if i < len(reasoning) else False,
        'input': ['text'],
        'contextWindow': int(contexts[i]) if i < len(contexts) and contexts[i] else 128000,
        'maxTokens': int(max_tokens[i]) if i < len(max_tokens) and max_tokens[i] else 4096,
        'cost': {'input': 0, 'output': 0, 'cacheRead': 0, 'cacheWrite': 0}
    })

# Load existing config or create new
config = {}
if os.path.isfile(models_file):
    try:
        with open(models_file, 'r') as f:
            config = json.load(f)
    except: pass

if 'providers' not in config:
    config['providers'] = {}

provider_name = os.environ['_PROVIDER_NAME']

# Remove existing models with same IDs to avoid duplicates
existing_models = config['providers'].get(provider_name, {}).get('models', [])
existing_ids = {m.get('id') for m in models}
existing_models = [m for m in existing_models if m.get('id') not in existing_ids]

provider_config = {
    'baseUrl': os.environ['_BASE_URL'],
    'api': os.environ['_API_TYPE'],
    'apiKey': os.environ['_API_KEY'],
    'models': existing_models + models
}

# Add browser-like headers for LiteLLM/custom proxies to bypass Cloudflare
if os.environ.get('_NEEDS_HEADERS') == 'true':
    provider_config['headers'] = {
        'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36',
        'Accept': 'application/json',
        'Accept-Language': 'en-US,en;q=0.9'
    }

config['providers'][provider_name] = provider_config

with open(models_file, 'w') as f:
    json.dump(config, f, indent=2)
"

    chmod 600 "$models_file"
    echo -e "  ${GREEN}✓ Added ${#SELECTED_MODEL_IDS[@]} model(s) to Pi Agent${NC}"
}

configure_opencode() {
    echo -e "${GREEN}Configuring OpenCode...${NC}"

    local config_dir="$HOME/.config/opencode"
    local config_file="$config_dir/opencode.json"
    mkdir -p "$config_dir"
    backup_file "$config_file"

    # Use first model as default
    local default_model="${SELECTED_MODEL_IDS[0]}"

    # Detect if this is a LiteLLM or custom proxy that might need browser headers
    local needs_browser_headers="false"
    if [[ "$BASE_URL" =~ litellm ]] || [[ "$PROVIDER_NAME" =~ litellm ]] || [[ "$BASE_URL" =~ "api.ne1" ]]; then
        needs_browser_headers="true"
        echo -e "  ${CYAN}Detected LiteLLM proxy, adding browser headers...${NC}"
    fi

    # Build the model catalog entries for opencode.json
    local ids_str
    ids_str=$(printf '%s\n' "${SELECTED_MODEL_IDS[@]}")

    # Sanitize provider name for env var reference
    local env_key_name
    env_key_name=$(echo "$PROVIDER_NAME" | sed 's/[^a-zA-Z0-9]/_/g' | tr '[:lower:]' '[:upper:]')
    local env_key="${env_key_name}_API_KEY"

    # Read existing config and merge provider section via python
    _PROVIDER_NAME="$PROVIDER_NAME" _BASE_URL="$BASE_URL" \
    _ENV_KEY="$env_key" _DEFAULT_MODEL="$default_model" \
    _NEEDS_HEADERS="$needs_browser_headers" _MODEL_IDS="$ids_str" \
    python3 << 'PYEOF'
import json, os

config_file = os.path.expanduser("~/.config/opencode/opencode.json")
provider = os.environ["_PROVIDER_NAME"]

# Load existing config or start fresh
config = {}
if os.path.isfile(config_file):
    try:
        with open(config_file, "r") as f:
            config = json.load(f)
    except Exception:
        config = {}

if "provider" not in config or not isinstance(config["provider"], dict):
    config["provider"] = {}
if "$schema" not in config:
    config["$schema"] = "https://opencode.ai/config.json"

# Build provider entry (OpenAI-compatible)
entry = {
    "npm": "@ai-sdk/openai-compatible",
    "name": provider,
    "options": {
        "baseURL": os.environ["_BASE_URL"],
        "apiKey": "{env:" + os.environ["_ENV_KEY"] + "}",
    },
    "models": {},
}
if os.environ.get("_NEEDS_HEADERS") == "true":
    entry["options"]["headers"] = {
        "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36",
        "Accept": "application/json",
        "Accept-Language": "en-US,en;q=0.9",
    }

# Add models
for mid in os.environ.get("_MODEL_IDS", "").split("\n"):
    mid = mid.strip()
    if mid:
        entry["models"][mid] = {"name": mid}

config["provider"][provider] = entry

# Set default model
config["model"] = os.environ.get("_DEFAULT_MODEL", "")

with open(config_file, "w") as f:
    json.dump(config, f, indent=2)
PYEOF

    echo -e "  ${YELLOW}Default model: ${default_model}${NC}"
    if [[ ${#SELECTED_MODEL_IDS[@]} -gt 1 ]]; then
        echo -e "  ${CYAN}All models: ${SELECTED_MODEL_IDS[*]}${NC}"
    fi
    echo -e "  ${GREEN}✓ OpenCode configured (${#SELECTED_MODEL_IDS[@]} model(s))${NC}"
}

configure_hermes() {
    echo -e "${GREEN}Configuring Hermes Agent...${NC}"

    local config_dir="$HOME/.hermes"
    local config_file="$config_dir/config.yaml"
    local env_file="$config_dir/.env"
    mkdir -p "$config_dir"
    backup_file "$config_file"
    backup_file "$env_file"

    local default_model="${SELECTED_MODEL_IDS[0]}"

    # Detect if this is a LiteLLM or custom proxy that might need browser headers
    local needs_browser_headers="false"
    if [[ "$BASE_URL" =~ litellm ]] || [[ "$PROVIDER_NAME" =~ litellm ]] || [[ "$BASE_URL" =~ "api.ne1" ]]; then
        needs_browser_headers="true"
        echo -e "  ${CYAN}Detected LiteLLM proxy, adding browser headers...${NC}"
    fi

    # Sanitize provider name for env var key
    local env_key_name
    env_key_name=$(echo "$PROVIDER_NAME" | sed 's/[^a-zA-Z0-9]/_/g' | tr '[:lower:]' '[:upper:]')

    # Find a python that can write YAML (prefer the hermes venv, which has pyyaml)
    local hermes_py=""
    local py_candidate
    if command -v hermes &> /dev/null; then
        # Try common hermes runtime python locations
        for py_candidate in \
            "$HOME/.nvm/versions/node/v25.9.0/lib/node_modules/hermes-agent/runtime/hermes-agent/venv/bin/python" \
            "$HOME/.nvm/versions/node/v25.9.0/lib/node_modules/hermes-agent/runtime/hermes-agent/.venv/bin/python" \
            "$HOME/.local/share/hermes/venv/bin/python" \
            "$HOME/.hermes/venv/bin/python"; do
            if [[ -x "$py_candidate" ]] && "$py_candidate" -c "import yaml" 2>/dev/null; then
                hermes_py="$py_candidate"
                break
            fi
        done
    fi

    # Export data for python
    local ids_str names_str
    ids_str=$(printf '%s\n' "${SELECTED_MODEL_IDS[@]}")
    names_str=$(printf '%s\n' "${SELECTED_MODEL_NAMES[@]}")

    if [[ -n "$hermes_py" ]]; then
        # Use hermes venv python with pyyaml - full config preservation
        _IDS="$ids_str" _NAMES="$names_str" \
        _PROVIDER_NAME="$PROVIDER_NAME" _BASE_URL="$BASE_URL" \
        _KEY_ENV="${env_key_name}_API_KEY" _DEFAULT_MODEL="$default_model" \
        _NEEDS_HEADERS="$needs_browser_headers" \
        "$hermes_py" << 'PYEOF'
import json, os, sys
try:
    import yaml
except ImportError:
    sys.exit(2)

config_file = os.path.expanduser("~/.hermes/config.yaml")

# Load existing config (yaml.safe_load returns None for empty file)
config = {}
if os.path.isfile(config_file):
    try:
        with open(config_file, "r") as f:
            config = yaml.safe_load(f) or {}
    except Exception:
        config = {}

if "providers" not in config or not isinstance(config["providers"], dict):
    config["providers"] = {}

ids = [i for i in os.environ["_IDS"].strip().split("\n") if i]
names = [n for n in os.environ["_NAMES"].strip().split("\n") if n]
provider = os.environ["_PROVIDER_NAME"]

# Build the provider entry in Hermes's user-config format
entry = {
    "name": provider,
    "base_url": os.environ["_BASE_URL"],
    "key_env": os.environ["_KEY_ENV"],
    "api_mode": "openai_chat",
    "models": ids,
}
if os.environ.get("_NEEDS_HEADERS") == "true":
    entry["extra_headers"] = {
        "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36",
        "Accept": "application/json",
        "Accept-Language": "en-US,en;q=0.9",
    }

config["providers"][provider] = entry

# Set the default model + provider so `hermes` uses it out of the box
model_cfg = config.get("model")
if not isinstance(model_cfg, dict):
    model_cfg = {}
model_cfg["default"] = os.environ["_DEFAULT_MODEL"]
model_cfg["provider"] = provider
model_cfg["name"] = os.environ["_DEFAULT_MODEL"]
config["model"] = model_cfg

with open(config_file, "w") as f:
    yaml.safe_dump(config, f, default_flow_style=False, sort_keys=False, allow_unicode=True)
print("OK")
PYEOF
        local rc=$?
        if [[ $rc -eq 2 ]]; then
            hermes_py=""  # fall through to minimal writer
        fi
    fi

    if [[ -z "$hermes_py" ]]; then
        # Fallback: minimal YAML writer using system python3 (no pyyaml needed)
        echo -e "  ${YELLOW}pyyaml not found, writing config directly...${NC}"
        _IDS="$ids_str" _NAMES="$names_str" \
        _PROVIDER_NAME="$PROVIDER_NAME" _BASE_URL="$BASE_URL" \
        _KEY_ENV="${env_key_name}_API_KEY" _DEFAULT_MODEL="$default_model" \
        _NEEDS_HEADERS="$needs_browser_headers" \
        python3 << 'PYEOF'
import os

config_file = os.path.expanduser("~/.hermes/config.yaml")
provider = os.environ["_PROVIDER_NAME"]
ids = [i for i in os.environ["_IDS"].strip().split("\n") if i]

# Read existing config lines (simple: preserve non-providers/model lines)
lines = []
if os.path.isfile(config_file):
    with open(config_file, "r") as f:
        content = f.read()
    # Strip existing providers:/model: sections naively (keep the rest)
    keep = []
    skip = 0
    for line in content.splitlines():
        if skip:
            if line and not line[0].isspace():
                skip = 0
            else:
                continue
        if line.strip() in ("providers:",) or line.startswith("providers:") or \
           line.strip() == "model:" or line.startswith("model:") or \
           line.strip().startswith("providers."):
            skip = 1
            continue
        keep.append(line)
    lines = keep

# Build provider block
out = list(lines)
out.append("")
out.append("providers:")
out.append(f'  "{provider}":')
out.append(f'    name: "{provider}"')
out.append(f'    base_url: "{os.environ["_BASE_URL"]}"')
out.append(f'    key_env: "{os.environ["_KEY_ENV"]}"')
out.append('    api_mode: "openai_chat"')
out.append("    models:")
for m in ids:
    out.append(f'      - "{m}"')
if os.environ.get("_NEEDS_HEADERS") == "true":
    out.append("    extra_headers:")
    out.append('      User-Agent: "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36"')
    out.append('      Accept: "application/json"')
    out.append('      Accept-Language: "en-US,en;q=0.9"')

out.append("")
out.append("model:")
out.append(f'  default: "{os.environ["_DEFAULT_MODEL"]}"')
out.append(f'  provider: "{provider}"')
out.append(f'  name: "{os.environ["_DEFAULT_MODEL"]}"')
out.append("")

with open(config_file, "w") as f:
    f.write("\n".join(out))
print("OK")
PYEOF
    fi

    # Update .env file with API key (sanitize provider name -> valid env var)
    if [[ -f "$env_file" ]]; then
        grep -v "^${env_key_name}_API_KEY=" "$env_file" > "$env_file.tmp" 2>/dev/null || true
        grep -v "^_API_KEY=" "$env_file.tmp" > "$env_file.tmp2" 2>/dev/null || true
        mv "$env_file.tmp2" "$env_file"
    else
        touch "$env_file"
    fi

    echo "${env_key_name}_API_KEY=$API_KEY" >> "$env_file"
    chmod 600 "$env_file"

    echo -e "  ${YELLOW}Default model: ${default_model}${NC}"
    if [[ ${#SELECTED_MODEL_IDS[@]} -gt 1 ]]; then
        echo -e "  ${CYAN}All models: ${SELECTED_MODEL_IDS[*]}${NC}"
    fi
    echo -e "  ${GREEN}✓ Hermes configured (${#SELECTED_MODEL_IDS[@]} model(s))${NC}"
}

configure_claude() {
    echo -e "${GREEN}Configuring Claude Code...${NC}"

    local default_model="${SELECTED_MODEL_IDS[0]}"
    local env_file="$HOME/.claude/custom-env.sh"
    mkdir -p "$HOME/.claude"
    backup_file "$env_file"

    cat > "$env_file" << EOF
#!/bin/bash
# Claude Code custom configuration for $PROVIDER_NAME
# Configured models: ${SELECTED_MODEL_IDS[*]}
EOF

    case $API_TYPE in
        "anthropic-messages")
            cat >> "$env_file" << EOF
export ANTHROPIC_API_KEY="$API_KEY"
export ANTHROPIC_BASE_URL="$BASE_URL"
export CLAUDE_MODEL="$default_model"
EOF
            ;;
        "openai-completions")
            cat >> "$env_file" << EOF
# Note: Claude Code does not natively support OpenAI-compatible APIs
# You may need to use a proxy or adapter
export OPENAI_API_KEY="$API_KEY"
export OPENAI_API_BASE="$BASE_URL"
export CLAUDE_MODEL="$default_model"
EOF
            ;;
        "google-generative-ai")
            cat >> "$env_file" << EOF
export GEMINI_API_KEY="$API_KEY"
export CLAUDE_MODEL="$default_model"
EOF
            ;;
    esac

    chmod +x "$env_file"

    echo -e "  ${YELLOW}Default model: ${default_model}${NC}"
    if [[ ${#SELECTED_MODEL_IDS[@]} -gt 1 ]]; then
        echo -e "  ${CYAN}All models: ${SELECTED_MODEL_IDS[*]}${NC}"
        echo -e "  ${YELLOW}Switch models with: export CLAUDE_MODEL=<model-id>${NC}"
    fi
    echo -e "  ${GREEN}✓ Claude Code configured (source $env_file)${NC}"
}

configure_codex() {
    echo -e "${GREEN}Configuring OpenAI Codex...${NC}"

    local config_dir="$HOME/.codex"
    local config_file="$config_dir/config.toml"
    mkdir -p "$config_dir"
    backup_file "$config_file"

    local default_model="${SELECTED_MODEL_IDS[0]}"
    # Sanitize provider name for env var key (Codex uses env_key -> env var)
    local env_key_name
    env_key_name=$(echo "$PROVIDER_NAME" | sed 's/[^a-zA-Z0-9]/_/g' | tr '[:lower:]' '[:upper:]')
    local env_key="${env_key_name}_API_KEY"
    local catalog_file="$config_dir/model_catalog.json"

    # Detect if this is a LiteLLM or custom proxy that might need browser headers
    local needs_browser_headers="false"
    if [[ "$BASE_URL" =~ litellm ]] || [[ "$PROVIDER_NAME" =~ litellm ]] || [[ "$BASE_URL" =~ "api.ne1" ]]; then
        needs_browser_headers="true"
        echo -e "  ${CYAN}Detected LiteLLM proxy, adding browser headers...${NC}"
    fi

    # Write a fresh config (simpler and safer than in-place edits)
    # Disable the `apps` feature (codex_apps MCP server) which is OpenAI-hosted
    # and unavailable for custom providers (causes HTTP 451 "no_biscuit_no_service")
    if [[ "$needs_browser_headers" == "true" ]]; then
        cat > "$config_file" << EOF
# Codex Configuration (managed by agent-model-configurator)
model = "$default_model"
model_provider = "$PROVIDER_NAME"
model_catalog_json = "$catalog_file"

[features]
apps = false

# Available models: ${SELECTED_MODEL_IDS[*]}
[model_providers."$PROVIDER_NAME"]
name = "$PROVIDER_NAME"
base_url = "$BASE_URL"
env_key = "$env_key"
wire_api = "responses"
http_headers = { "User-Agent" = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36", "Accept" = "application/json", "Accept-Language" = "en-US,en;q=0.9" }
EOF
    else
        cat > "$config_file" << EOF
# Codex Configuration (managed by agent-model-configurator)
model = "$default_model"
model_provider = "$PROVIDER_NAME"
model_catalog_json = "$catalog_file"

[features]
apps = false

# Available models: ${SELECTED_MODEL_IDS[*]}
[model_providers."$PROVIDER_NAME"]
name = "$PROVIDER_NAME"
base_url = "$BASE_URL"
env_key = "$env_key"
wire_api = "responses"
EOF
    fi

    # Generate the model catalog JSON so models appear in codex /model picker
    _IDS="$(printf '%s\n' "${SELECTED_MODEL_IDS[@]}")" \
    _NAMES="$(printf '%s\n' "${SELECTED_MODEL_NAMES[@]}")" \
    _CONTEXTS="$(printf '%s\n' "${MODEL_CONTEXT[@]}")" \
    _REASONING="$(printf '%s\n' "${MODEL_REASONING[@]}")" \
    python3 << 'PYEOF'
import json, os

ids = [i for i in os.environ["_IDS"].strip().split("\n") if i]
names = [n for n in os.environ["_NAMES"].strip().split("\n") if n]
contexts = [c for c in os.environ["_CONTEXTS"].strip().split("\n") if c]
reasoning = [r for r in os.environ["_REASONING"].strip().split("\n") if r]

catalog = {"models": []}
for i, mid in enumerate(ids):
    name = names[i] if i < len(names) and names[i] else mid
    ctx = int(contexts[i]) if i < len(contexts) and contexts[i] else 128000
    reas = reasoning[i] == "true" if i < len(reasoning) else False
    catalog["models"].append({
        "slug": mid,
        "display_name": f"{name} (LiteLLM)",
        "description": f"{name} via LiteLLM proxy",
        "default_reasoning_level": "medium" if reas else "low",
        "supported_reasoning_levels": [
            {"effort": "low", "description": "Fast responses with lighter reasoning"},
            {"effort": "medium", "description": "Balances speed and reasoning depth"},
            {"effort": "high", "description": "Greater reasoning depth"},
            {"effort": "xhigh", "description": "Extra high reasoning depth"},
            {"effort": "max", "description": "Maximum reasoning depth"}
        ],
        "shell_type": "shell_command",
        "visibility": "list",
        "supported_in_api": True,
        "priority": 10,
        "additional_speed_tiers": ["fast"],
        "service_tiers": [],
        "availability_nux": None,
        "upgrade": None,
        "model_messages": {
            "instructions_template": "You are Codex, an agentic coding assistant. Collaborate with the user to complete their task in their workspace."
        },
        "include_skills_usage_instructions": False,
        "include_plugin_usage_instructions": True,
        "include_apps_usage_instructions": True,
        "default_reasoning_summary": "none",
        "support_verbosity": True,
        "default_verbosity": "low",
        "apply_patch_tool_type": "freeform",
        "web_search_tool_type": "text_and_image",
        "truncation_policy": {"mode": "tokens", "limit": 10000},
        "supports_parallel_tool_calls": True,
        "supports_image_detail_original": False,
        "context_window": ctx,
        "max_context_window": ctx,
        "comp_hash": "3000",
        "effective_context_window_percent": 95,
        "experimental_supported_tools": [],
        "input_modalities": ["text"],
        "supports_search_tool": False,
        "use_responses_lite": False,
        "tool_mode": "code_mode_only",
        "multi_agent_version": "v2",
        "base_instructions": "You are Codex, an agentic coding assistant."
    })

with open(os.path.expanduser("~/.codex/model_catalog.json"), "w") as f:
    json.dump(catalog, f, indent=2)
print("catalog OK")
PYEOF

    # Ensure the API key env var is persisted so codex works in new terminals
    local shell_rc=""
    if [[ -f "$HOME/.zshrc" ]]; then
        shell_rc="$HOME/.zshrc"
    elif [[ -f "$HOME/.bashrc" ]]; then
        shell_rc="$HOME/.bashrc"
    elif [[ -f "$HOME/.bash_profile" ]]; then
        shell_rc="$HOME/.bash_profile"
    elif [[ -f "$HOME/.profile" ]]; then
        shell_rc="$HOME/.profile"
    fi

    if [[ -n "$shell_rc" ]] && ! grep -q "^export ${env_key}=" "$shell_rc"; then
        cat >> "$shell_rc" << EOF

# Agent Model Configurator - ${PROVIDER_NAME} API key
export ${env_key}="$API_KEY"
EOF
        echo -e "  ${GREEN}✓ Persisted $env_key to $shell_rc (new terminals pick it up automatically)${NC}"
    fi

    chmod 600 "$config_file"

    echo -e "  ${YELLOW}Default model: ${default_model}${NC}"
    echo -e "  ${YELLOW}API key env: $env_key (export it before running codex)${NC}"
    if [[ ${#SELECTED_MODEL_IDS[@]} -gt 1 ]]; then
        echo -e "  ${CYAN}All models: ${SELECTED_MODEL_IDS[*]}${NC}"
        echo -e "  ${YELLOW}Switch: codex -c model=\"<model-id>\" or /model in the TUI${NC}"
    fi
    echo -e "  ${GREEN}✓ Codex configured (${#SELECTED_MODEL_IDS[@]} model(s))${NC}"
}

# ──────────────────────────────────────────────
# Reset (restore agents to default config)
# ──────────────────────────────────────────────

# Remove API-key export lines the script added to the user's shell profile
reset_shell_profile_keys() {
    local shell_rc=""
    if [[ -f "$HOME/.zshrc" ]]; then
        shell_rc="$HOME/.zshrc"
    elif [[ -f "$HOME/.bashrc" ]]; then
        shell_rc="$HOME/.bashrc"
    elif [[ -f "$HOME/.bash_profile" ]]; then
        shell_rc="$HOME/.bash_profile"
    elif [[ -f "$HOME/.profile" ]]; then
        shell_rc="$HOME/.profile"
    fi
    [[ -z "$shell_rc" ]] && return

    # Remove the managed export blocks (marker comment + export line)
    if grep -q "# Agent Model Configurator - .* API key" "$shell_rc"; then
        grep -v "^# Agent Model Configurator - .* API key$" "$shell_rc" > "$shell_rc.tmp"
        grep -v "^export [A-Z0-9_]*_API_KEY=\".*\"$" "$shell_rc.tmp" > "$shell_rc.tmp2"
        mv "$shell_rc.tmp2" "$shell_rc"
        echo -e "  ${GREEN}✓ Removed managed API-key exports from $shell_rc${NC}"
    fi
}

reset_pi() {
    echo -e "${GREEN}Resetting Pi Agent...${NC}"
    local models_file="$HOME/.pi/agent/models.json"
    if [[ -f "$models_file" ]]; then
        backup_file "$models_file"
        python3 << 'PYEOF'
import json, os
f = os.path.expanduser("~/.pi/agent/models.json")
try:
    with open(f) as fh:
        cfg = json.load(fh)
    cfg.pop("providers", None)
    if not cfg:
        os.remove(f)
        print("removed empty models.json")
    else:
        with open(f, "w") as fh:
            json.dump(cfg, fh, indent=2)
        print("removed providers section")
except Exception as e:
    print(f"warning: {e}")

# Also drop any custom-provider API keys we may have added via auth.json
af = os.path.expanduser("~/.pi/agent/auth.json")
if os.path.isfile(af):
    try:
        with open(af) as fh:
            auth = json.load(fh)
        # Only remove keys we manage (custom provider names with _API_KEY)
        for k in list(auth.keys()):
            if k != "opencode-go" and k != "anthropic":
                auth.pop(k, None)
        with open(af, "w") as fh:
            json.dump(auth, fh, indent=2)
    except Exception:
        pass
PYEOF
    fi
    echo -e "  ${GREEN}✓ Pi Agent reset${NC}"
}

reset_opencode() {
    echo -e "${GREEN}Resetting OpenCode...${NC}"
    local config_file="$HOME/.config/opencode/opencode.json"
    if [[ -f "$config_file" ]]; then
        backup_file "$config_file"
        python3 << 'PYEOF'
import json, os
f = os.path.expanduser("~/.config/opencode/opencode.json")
try:
    with open(f) as fh:
        cfg = json.load(fh)
    cfg.pop("provider", None)   # custom provider sections
    cfg.pop("model", None)      # default model we set
    with open(f, "w") as fh:
        json.dump(cfg, fh, indent=2)
    print("removed provider/model from opencode.json")
except Exception:
    pass
PYEOF
    fi
    # Remove the .env we may have created earlier
    rm -f "$HOME/.config/opencode/.env" 2>/dev/null || true
    echo -e "  ${GREEN}✓ OpenCode reset${NC}"
}

reset_hermes() {
    echo -e "${GREEN}Resetting Hermes Agent...${NC}"
    local config_file="$HOME/.hermes/config.yaml"
    local env_file="$HOME/.hermes/.env"
    if [[ -f "$config_file" ]]; then
        backup_file "$config_file"
        # Use hermes venv python (has yaml) if available, else strip with python
        local hermes_py=""
        local py_candidate
        for py_candidate in \
            "$HOME/.nvm/versions/node/v25.9.0/lib/node_modules/hermes-agent/runtime/hermes-agent/venv/bin/python" \
            "$HOME/.nvm/versions/node/v25.9.0/lib/node_modules/hermes-agent/runtime/hermes-agent/.venv/bin/python"; do
            if [[ -x "$py_candidate" ]] && "$py_candidate" -c "import yaml" 2>/dev/null; then
                hermes_py="$py_candidate"
                break
            fi
        done
        if [[ -n "$hermes_py" ]]; then
            "$hermes_py" << 'PYEOF'
import os, yaml
f = os.path.expanduser("~/.hermes/config.yaml")
try:
    with open(f) as fh:
        cfg = yaml.safe_load(fh) or {}
    cfg.pop("providers", None)
    cfg.pop("model", None)
    with open(f, "w") as fh:
        yaml.safe_dump(cfg, fh, default_flow_style=False, sort_keys=False, allow_unicode=True)
    print("removed providers/model from hermes config.yaml")
except Exception:
    pass
PYEOF
        else
            # Minimal fallback: drop providers:/model: top-level sections
            python3 << 'PYEOF'
import os
f = os.path.expanduser("~/.hermes/config.yaml")
keep, skip = [], 0
with open(f) as fh:
    for line in fh:
        if skip:
            if line and not line[0].isspace():
                skip = 0
            else:
                continue
        stripped = line.strip()
        if stripped in ("providers:", "model:") or stripped.startswith(("providers:", "model:")):
            skip = 1
            continue
        keep.append(line)
with open(f, "w") as fh:
    fh.writelines(keep)
print("stripped providers/model from hermes config.yaml")
PYEOF
        fi
    fi
    # Remove managed API keys from .env
    if [[ -f "$env_file" ]]; then
        backup_file "$env_file"
        grep -Ev "^[A-Z0-9_]+_API_KEY=" "$env_file" > "$env_file.tmp" 2>/dev/null || true
        mv "$env_file.tmp" "$env_file"
        echo -e "  ${GREEN}✓ Removed managed API keys from $env_file${NC}"
    fi
    echo -e "  ${GREEN}✓ Hermes reset${NC}"
}

reset_claude() {
    echo -e "${GREEN}Resetting Claude Code...${NC}"
    local env_file="$HOME/.claude/custom-env.sh"
    if [[ -f "$env_file" ]]; then
        backup_file "$env_file"
        rm -f "$env_file"
        echo -e "  ${GREEN}✓ Removed $env_file${NC}"
    fi
    echo -e "  ${GREEN}✓ Claude Code reset${NC}"
}

reset_codex() {
    echo -e "${GREEN}Resetting OpenAI Codex...${NC}"
    local config_file="$HOME/.codex/config.toml"
    local catalog_file="$HOME/.codex/model_catalog.json"
    if [[ -f "$config_file" ]]; then
        backup_file "$config_file"
        # Strip our managed keys, keep unrelated user config (projects, mcp, sandbox...)
        python3 << 'PYEOF'
import os
f = os.path.expanduser("~/.codex/config.toml")
lines = open(f).read().splitlines()
managed = ("model", "model_provider", "model_catalog_json", "model_reasoning_effort")
out = []
i = 0
while i < len(lines):
    line = lines[i]
    stripped = line.strip()
    # Drop top-level managed keys
    if any(stripped == k or stripped.startswith(k + " =") for k in managed):
        i += 1
        continue
    # Drop [features] section and [model_providers.*] sections entirely:
    # consume the header plus every following line until the next [section]
    # header (TOML values under a table may be indented or not).
    if stripped.startswith("[features]") or stripped.startswith("[model_providers."):
        i += 1
        while i < len(lines):
            nxt = lines[i].strip()
            if nxt.startswith("[") and nxt.endswith("]"):
                break
            i += 1
        continue
    out.append(line)
    i += 1
# Drop our "managed by" header comment
out = [l for l in out if "managed by agent-model-configurator" not in l]
# Clean trailing blank lines
while out and out[-1].strip() == "":
    out.pop()
with open(f, "w") as fh:
    fh.write("\n".join(out))
    if out:
        fh.write("\n")
# If nothing remains, remove the file entirely (true default state)
if not "\n".join(out).strip():
    os.remove(f)
    print("removed empty codex config.toml")
else:
    print("stripped managed keys from codex config.toml")
PYEOF
    fi
    rm -f "$catalog_file" 2>/dev/null || true
    echo -e "  ${GREEN}✓ Codex reset${NC}"
}

reset_agents() {
    echo -e "${BLUE}╔══════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║        Resetting Agent Configurations     ║${NC}"
    echo -e "${BLUE}╚══════════════════════════════════════════╝${NC}"
    echo

    # Confirmation unless --yes passed
    if [[ "${CONFIRM_RESET:-}" != "yes" ]]; then
        echo -e "  ${YELLOW}This will remove custom providers/models/API keys added by this script.${NC}"
        echo -e "  Existing unrelated config (MCP servers, projects, onboarding) is preserved.${NC}"
        echo -ne "  Proceed? ${YELLOW}[y/N]${NC}: "
        read -r confirm
        echo
        if [[ ! "$confirm" =~ ^[Yy] ]]; then
            echo -e "  ${YELLOW}Reset cancelled.${NC}"
            exit 0
        fi
    fi

    local agents="${TARGET_AGENTS:-all}"
    if [[ "$agents" == "all" ]] || [[ "$agents" == *"pi"* ]]; then
        reset_pi; echo
    fi
    if [[ "$agents" == "all" ]] || [[ "$agents" == *"opencode"* ]]; then
        reset_opencode; echo
    fi
    if [[ "$agents" == "all" ]] || [[ "$agents" == *"hermes"* ]]; then
        reset_hermes; echo
    fi
    if [[ "$agents" == "all" ]] || [[ "$agents" == *"claude"* ]]; then
        reset_claude; echo
    fi
    if [[ "$agents" == "all" ]] || [[ "$agents" == *"codex"* ]]; then
        reset_codex; echo
    fi

    reset_shell_profile_keys
    echo
    echo -e "${BLUE}╔══════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║        ${GREEN}✓ Agents reset to default!${BLUE}          ║${NC}"
    echo -e "${BLUE}╚══════════════════════════════════════════╝${NC}"
}

# ──────────────────────────────────────────────
# Main
# ──────────────────────────────────────────────

main() {
    SKIP_FETCH="false"
    CONFIRM_RESET=""

    # ── Reset command: ./configure-agents.sh reset [--agents ...] [--yes] ──
    if [[ "${1:-}" == "reset" ]]; then
        shift
        TARGET_AGENTS="all"
        while [[ $# -gt 0 ]]; do
            case $1 in
                --agents) TARGET_AGENTS="$2"; shift 2 ;;
                --yes|-y) CONFIRM_RESET="yes"; shift ;;
                --help) usage; exit 0 ;;
                *) echo -e "${RED}Error: Unknown reset option $1${NC}"; usage; exit 1 ;;
            esac
        done
        reset_agents
        exit 0
    fi

    if [[ $# -eq 0 ]]; then
        # Interactive mode
        select_agents_interactive
        prompt_for_params
    else
        parse_args "$@"
        validate_params

        # For CLI mode, optionally fetch models to validate
        if [[ "$SKIP_FETCH" == "false" ]] && [[ ${#SELECTED_MODEL_IDS[@]} -gt 0 ]]; then
            echo -e "  ${BLUE}Validating connection to ${BASE_URL}...${NC}"
            local fetch_result
            fetch_result=$(fetch_models "$BASE_URL" "$API_KEY" "$API_TYPE" 2>&1) || true

            if [[ "$fetch_result" == FETCH_ERROR:* ]]; then
                local err="${fetch_result#FETCH_ERROR:}"
                echo -e "  ${YELLOW}⚠ Validation warning: ${err}${NC}"
                echo -e "  ${YELLOW}Continuing with provided model IDs...${NC}"
            else
                local -a fetched_ids=()
                while IFS= read -r line; do
                    line=$(echo "$line" | xargs)
                    [[ -n "$line" ]] && fetched_ids+=("$line")
                done <<< "$fetch_result"

                if [[ ${#fetched_ids[@]} -gt 0 ]]; then
                    echo -e "  ${GREEN}✓ Connected! Found ${#fetched_ids[@]} model(s) on provider${NC}"
                    # Verify selected models exist on the provider
                    for mid in "${SELECTED_MODEL_IDS[@]}"; do
                        if [[ ! " ${fetched_ids[*]} " =~ " ${mid} " ]]; then
                            echo -e "  ${YELLOW}⚠ Model '$mid' not found in provider catalog${NC}"
                        fi
                    done
                else
                    echo -e "  ${YELLOW}⚠ Connected but no models listed${NC}"
                fi
            fi
            echo
        fi
    fi

    # ── Summary ──
    echo -e "${BLUE}╔══════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║          Configuration Summary           ║${NC}"
    echo -e "${BLUE}╚══════════════════════════════════════════╝${NC}"
    echo
    echo -e "  Provider:  ${GREEN}$PROVIDER_NAME${NC}"
    echo -e "  Base URL:  ${GREEN}$BASE_URL${NC}"
    echo -e "  API Type:  ${GREEN}$API_TYPE${NC}"
    echo -e "  Agents:    ${GREEN}$TARGET_AGENTS${NC}"
    echo -e "  Models:    ${GREEN}${#SELECTED_MODEL_IDS[@]}${NC}"
    for i in "${!SELECTED_MODEL_IDS[@]}"; do
        local r="${MODEL_REASONING[$i]:-$REASONING}"
        local c="${MODEL_CONTEXT[$i]:-$CONTEXT_WINDOW}"
        local t="${MODEL_MAX_TOKENS[$i]:-$MAX_TOKENS}"
        echo -e "    ${CYAN}•${NC} ${SELECTED_MODEL_IDS[$i]} ${YELLOW}(ctx:${c}, max:${t}, reasoning:${r})${NC}"
    done
    echo

    # ── Apply Configuration ──
    if [[ "$TARGET_AGENTS" == "all" ]] || [[ "$TARGET_AGENTS" == *"pi"* ]]; then
        configure_pi; echo
    fi
    if [[ "$TARGET_AGENTS" == "all" ]] || [[ "$TARGET_AGENTS" == *"opencode"* ]]; then
        configure_opencode; echo
    fi
    if [[ "$TARGET_AGENTS" == "all" ]] || [[ "$TARGET_AGENTS" == *"hermes"* ]]; then
        configure_hermes; echo
    fi
    if [[ "$TARGET_AGENTS" == "all" ]] || [[ "$TARGET_AGENTS" == *"claude"* ]]; then
        configure_claude; echo
    fi
    if [[ "$TARGET_AGENTS" == "all" ]] || [[ "$TARGET_AGENTS" == *"codex"* ]]; then
        configure_codex; echo
    fi

    echo -e "${BLUE}╔══════════════════════════════════════════╗${NC}"
    echo -e "${BLUE}║        ${GREEN}✓ Configuration complete!${BLUE}            ║${NC}"
    echo -e "${BLUE}╚══════════════════════════════════════════╝${NC}"
}

main "$@"
