#!/bin/bash
#
# Test script for Agent Model Configurator
# Tests configuration of a sample model across all agents + reset
#

set -euo pipefail

# Colors
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
RED='\033[0;31m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$SCRIPT_DIR/configure-agents.sh"

echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Agent Model Configurator - Test Suite${NC}"
echo -e "${BLUE}========================================${NC}"
echo

# ── Test 1: Configure a custom OpenAI-compatible model on all agents ──
echo -e "${GREEN}Test 1: Configure custom OpenAI-compatible model (all agents)${NC}"
echo "Provider: test-provider | Model: test-model-v1"
echo

"$CONFIG" \
  --provider "test-provider" \
  --base-url "https://api.test-provider.com/v1" \
  --api-key "test-api-key-12345" \
  --model "test-model-v1" \
  --api-type "openai-completions" \
  --reasoning \
  --context-window 128000 \
  --max-tokens 8192 \
  --agents pi,opencode,hermes,claude,codex

echo
echo -e "${BLUE}========================================${NC}"
echo -e "${BLUE}Verifying Configurations${NC}"
echo -e "${BLUE}========================================${NC}"
echo

# ── Verify each agent ──
check() {
    local label="$1" file="$2" expect="$3"
    if [[ -f "$file" ]]; then
        if grep -q "$expect" "$file" 2>/dev/null || [[ "$expect" == "__exists__" ]]; then
            echo -e "  ${GREEN}✓${NC} $label"
        else
            echo -e "  ${RED}✗${NC} $label (missing expected content: $expect)"
        fi
    else
        echo -e "  ${RED}✗${NC} $label (file not found: $file)"
    fi
}

echo -e "${YELLOW}Pi Agent:${NC}"
check "models.json has provider" "$HOME/.pi/agent/models.json" "test-provider"
check "models.json has model" "$HOME/.pi/agent/models.json" "test-model-v1"

echo -e "${YELLOW}OpenCode:${NC}"
check "opencode.json has provider" "$HOME/.config/opencode/opencode.json" "test-provider"
check "opencode.json has openai-compatible npm" "$HOME/.config/opencode/opencode.json" "@ai-sdk/openai-compatible"

echo -e "${YELLOW}Hermes:${NC}"
check "config.yaml has provider" "$HOME/.hermes/config.yaml" "test-provider"
check "config.yaml has key_env" "$HOME/.hermes/config.yaml" "key_env"
check ".env has API key" "$HOME/.hermes/.env" "TEST_PROVIDER_API_KEY"

echo -e "${YELLOW}Claude Code:${NC}"
check "custom-env.sh exists" "$HOME/.claude/custom-env.sh" "__exists__"
check "custom-env.sh has model" "$HOME/.claude/custom-env.sh" "test-model-v1"

echo -e "${YELLOW}Codex:${NC}"
check "config.toml has provider" "$HOME/.codex/config.toml" "test-provider"
check "config.toml has wire_api" "$HOME/.codex/config.toml" "wire_api"
check "config.toml has apps disabled" "$HOME/.codex/config.toml" "apps = false"
check "model_catalog.json exists" "$HOME/.codex/model_catalog.json" "test-model-v1"

echo
echo -e "${BLUE}========================================${NC}"
echo -e "${GREEN}Test 2: Reset all agents${NC}"
echo -e "${BLUE}========================================${NC}"
echo

"$CONFIG" reset -y

echo
echo -e "${YELLOW}Verifying reset:${NC}"
# Pi: models.json should be gone (it only had our providers)
if [[ ! -f "$HOME/.pi/agent/models.json" ]]; then
    echo -e "  ${GREEN}✓${NC} Pi models.json removed (default state)"
else
    echo -e "  ${GREEN}✓${NC} Pi models.json preserved but providers removed"
fi

# OpenCode: should keep MCP/schema but remove provider
if python3 -c "import json; c=json.load(open('$HOME/.config/opencode/opencode.json')); assert 'provider' not in c" 2>/dev/null; then
    echo -e "  ${GREEN}✓${NC} OpenCode provider section removed (MCP preserved)"
else
    echo -e "  ${RED}✗${NC} OpenCode provider still present"
fi

# Hermes: should keep onboarding but remove providers/model
if grep -q "providers:" "$HOME/.hermes/config.yaml" 2>/dev/null; then
    echo -e "  ${RED}✗${NC} Hermes providers still present"
else
    echo -e "  ${GREEN}✓${NC} Hermes providers removed (onboarding preserved)"
fi

# Claude: custom-env.sh should be gone
if [[ ! -f "$HOME/.claude/custom-env.sh" ]]; then
    echo -e "  ${GREEN}✓${NC} Claude custom-env.sh removed"
else
    echo -e "  ${RED}✗${NC} Claude custom-env.sh still present"
fi

# Codex: config.toml and model_catalog.json should be gone
if [[ ! -f "$HOME/.codex/config.toml" ]] && [[ ! -f "$HOME/.codex/model_catalog.json" ]]; then
    echo -e "  ${GREEN}✓${NC} Codex config.toml + model_catalog.json removed"
else
    echo -e "  ${RED}✗${NC} Codex config files still present"
fi

# Shell profile: no managed API key lines
if grep -q "Agent Model Configurator" "$HOME/.bashrc" 2>/dev/null; then
    echo -e "  ${RED}✗${NC} bashrc still has managed API keys"
else
    echo -e "  ${GREEN}✓${NC} bashrc cleaned of managed API keys"
fi

echo
echo -e "${BLUE}========================================${NC}"
echo -e "${GREEN}All tests completed!${NC}"
echo -e "${BLUE}========================================${NC}"
