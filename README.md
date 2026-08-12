# Agent Model Configurator

A self-contained bash script to configure custom AI models across multiple agent harnesses with automatic provider detection, validation, and one-click reset.

## Features

- 🤖 **Multi-Agent Support**: Pi, OpenCode, Hermes, Claude Code, Codex
- 🔍 **Auto-Detection**: Automatically detects installed agents
- 📋 **Interactive Mode**: Guided setup when run without arguments
- ✅ **Validation**: Tests URL & API key before configuration
- 📦 **Model Discovery**: Fetches available models from the provider
- 🎯 **Multi-Model Selection**: Pick multiple models with ranges (e.g., `1-5,8,10`)
- 🔧 **LiteLLM Auto-Detection**: Automatically adds browser headers for Cloudflare bypass
- 🔄 **Reset Command**: Restore agents to default config with one command
- 📚 **Codex Model Catalog**: Generates `model_catalog.json` so custom models appear in the picker
- 💾 **Safe**: Automatic backups before any config changes
- 🔒 **Secure**: Sets appropriate file permissions (0600) for sensitive files

## Quick Start

```bash
# Interactive mode (recommended)
./configure-agents.sh

# Reset all agents to default configuration
./configure-agents.sh reset

# Reset specific agents (skip confirmation)
./configure-agents.sh reset --agents pi,codex -y

# CLI mode with single model
./configure-agents.sh \
  --provider my-llm \
  --base-url "https://api.my-llm.com/v1" \
  --api-key "$MY_LLM_API_KEY" \
  --model "gpt-4o"

# CLI mode with multiple models
./configure-agents.sh \
  --provider openrouter \
  --base-url "https://openrouter.ai/api/v1" \
  --api-key "$OPENROUTER_API_KEY" \
  --model "anthropic/claude-3.5-sonnet,openai/gpt-4o,google/gemini-pro" \
  --agents pi,hermes

# LiteLLM proxy (auto-detects and adds browser headers)
./configure-agents.sh \
  --provider litellm-proxy \
  --base-url "https://api.example.com/v1" \
  --api-key "sk-..." \
  --model "deepseek-v4-flash,deepseek-v4-pro" \
  --reasoning
```

## Supported Agents

| Agent | Config File | Method |
|-------|-------------|--------|
| **Pi** | `~/.pi/agent/models.json` | JSON with full model definitions + `headers` for proxies |
| **OpenCode** | `~/.config/opencode/opencode.json` | Provider sections with `@ai-sdk/openai-compatible` |
| **Hermes** | `~/.hermes/config.yaml` + `.env` | `providers:` YAML entries with `key_env` + `extra_headers` |
| **Claude Code** | `~/.claude/custom-env.sh` | Sourced environment file |
| **Codex** | `~/.codex/config.toml` + `model_catalog.json` | `model_providers` sections + generated model catalog |

## Reset to Default

Remove all custom providers/models/API keys added by this script and restore agents to their default state:

```bash
# Reset all agents (with confirmation prompt)
./configure-agents.sh reset

# Reset specific agents only
./configure-agents.sh reset --agents pi,codex

# Skip the confirmation prompt
./configure-agents.sh reset -y
```

What gets reset per agent:

| Agent | Reset Action |
|-------|-------------|
| **Pi** | Removes `providers` section from models.json (or deletes file if empty); cleans custom keys from auth.json |
| **OpenCode** | Removes `provider` and `model` from opencode.json (keeps MCP servers, schema) |
| **Hermes** | Removes `providers` and `model` from config.yaml (keeps onboarding); removes API keys from .env |
| **Claude Code** | Deletes the generated `custom-env.sh` |
| **Codex** | Strips managed keys/sections from config.toml (or deletes if empty); deletes model_catalog.json |
| **Shell profile** | Removes managed `export <KEY>_API_KEY=...` lines from ~/.bashrc/.zshrc |

This is useful for:
- Testing with fresh configurations
- Reconfiguring without accumulating custom providers
- Cleaning up after testing

> **Note**: Unrelated existing config (MCP servers, project trust, onboarding state) is preserved. Only what this script added is removed.

## CLI Options

| Option | Description |
|--------|-------------|
| `--provider <name>` | Provider identifier (e.g., `my-llm`, `litellm`) |
| `--base-url <url>` | API endpoint URL |
| `--api-key <key>` | API key or `$ENV_VAR` reference |
| `--model <id>[,<id>...]` | Model ID(s), comma-separated |
| `--api-type <type>` | `openai-completions`, `anthropic-messages`, `google-generative-ai` |
| `--reasoning` | Enable reasoning/extended thinking |
| `--context-window <num>` | Context window in tokens (default: 128000) |
| `--max-tokens <num>` | Max output tokens (default: 4096) |
| `--agents <list>` | Comma-separated: `pi,opencode,hermes,claude,codex` |
| `--no-fetch` | Skip model listing from API |

## Interactive Mode

Run without arguments for guided setup:

```bash
./configure-agents.sh
```

The script will:
1. Detect installed agents
2. Let you select which to configure (supports `1,3-5,7` syntax)
3. Collect provider details
4. Validate URL & API key
5. Fetch and display available models
6. Let you select multiple models (supports `1-5,8,all`)
7. Ask for model settings (reasoning, context, max tokens)
8. Apply configuration to all selected agents

## LiteLLM Support

The script automatically detects LiteLLM proxies (by URL or provider name containing `litellm` or `api.ne1`) and adds browser-like headers to bypass Cloudflare WAF protection:

```json
{
  "headers": {
    "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36",
    "Accept": "application/json",
    "Accept-Language": "en-US,en;q=0.9"
  }
}
```

This is transparent to the user — just provide your LiteLLM URL and API key normally.

### Per-Agent Cloudflare Handling

| Agent | Mechanism | Details |
|-------|-----------|---------|
| **Pi** | `headers` in models.json | Automatic browser headers for LiteLLM |
| **Hermes** | `extra_headers` in providers config | Written in Hermes's user-config format |
| **Codex** | `http_headers` in model_providers | Now supported! Added automatically for LiteLLM |
| **OpenCode** | `headers` in provider options | Added automatically for LiteLLM |
| **Claude Code** | Env vars only | Needs ANTHROPIC-compatible endpoint |

### OpenCode Provider Format

OpenCode uses AI SDK provider sections in `~/.config/opencode/opencode.json`:

```json
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "litellm-ne1": {
      "npm": "@ai-sdk/openai-compatible",
      "name": "litellm-ne1",
      "options": {
        "baseURL": "https://api.ne1.dev/v1",
        "apiKey": "{env:LITELLM_NE1_API_KEY}",
        "headers": {
          "User-Agent": "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36",
          "Accept": "application/json",
          "Accept-Language": "en-US,en;q=0.9"
        }
      },
      "models": {
        "deepseek-v4-flash": {
          "name": "deepseek-v4-flash"
        },
        "deepseek-v4-pro": {
          "name": "deepseek-v4-pro"
        }
      }
    }
  },
  "model": "deepseek-v4-flash"
}
```

### Hermes Provider Format

Hermes discovers user providers from `~/.hermes/config.yaml` `providers:` section:

```yaml
providers:
  litellm-ne1:
    name: litellm-ne1
    base_url: https://api.ne1.dev/v1
    key_env: LITELLM_NE1_API_KEY   # env var holding the API key
    api_mode: openai_chat
    models:
    - deepseek-v4-flash
    - deepseek-v4-pro
    extra_headers:                  # added automatically for LiteLLM
      User-Agent: Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36
      Accept: application/json
model:
  default: deepseek-v4-flash
  provider: litellm-ne1
```

The API key is stored in `~/.hermes/.env` as `LITELLM_NE1_API_KEY=sk-...`.

> **Note**: Avoid dots in provider names — `hermes config set providers.ne1.dev.base_url` creates nested YAML (`ne1: dev:`) which Hermes can't resolve. The script writes YAML programmatically so quoted names work, but hyphens are safer.

### Codex Provider Format

Codex uses `model_providers` sections in `~/.codex/config.toml`:

```toml
model = "deepseek-v4-flash"
model_provider = "litellm-ne1"
model_catalog_json = "/home/steelburn/.codex/model_catalog.json"

[features]
apps = false   # disable OpenAI-hosted codex_apps MCP (HTTP 451 error fix)

[model_providers.litellm-ne1]
name = "litellm-ne1"
base_url = "https://api.ne1.dev/v1"
env_key = "LITELLM_NE1_API_KEY"
wire_api = "responses"   # required since Codex v0.147 ("chat" is deprecated)
http_headers = { "User-Agent" = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36" }  # Cloudflare bypass
```

The API key is persisted to your shell profile (`.bashrc`/`.zshrc`) so Codex works in new terminals automatically:

```bash
export LITELLM_NE1_API_KEY="sk-..."
```

The `[features] apps = false` entry disables the OpenAI-hosted `codex_apps` MCP server. It's only useful with a ChatGPT/OpenAI account and returns `HTTP 451: no_biscuit_no_service` with custom providers.

### Switching Models in Codex

Codex auto-discovers models from your provider's `/v1/models` endpoint, but the response format must include a `models` field (LiteLLM returns `data`). The script generates a `model_catalog.json` that defines your models so they appear in the picker and `/model` command.

**To switch models:**

1. **Interactive TUI**: press `/model` and pick from the list (models come from the generated `model_catalog.json`)
2. **One-off flag**: `codex -m deepseek-v4-pro` or `codex exec -m deepseek-v4-pro "prompt"`
3. **Config override**: `codex -c 'model="gemma-4-E4B"'`
4. **Persistent**: edit `model = "..."` in `~/.codex/config.toml`

The generated catalog (in `~/.codex/model_catalog.json`) includes all your configured models with context windows and reasoning levels, so no more "Model metadata not found" warnings.

## Examples

### OpenRouter
```bash
./configure-agents.sh \
  --provider openrouter \
  --base-url "https://openrouter.ai/api/v1" \
  --api-key "$OPENROUTER_API_KEY" \
  --model "anthropic/claude-3.5-sonnet,openai/gpt-4o" \
  --agents pi,hermes
```

### Local Ollama
```bash
./configure-agents.sh \
  --provider ollama \
  --base-url "http://localhost:11434/v1" \
  --api-key "ollama" \
  --model "llama3.1:8b,qwen2.5-coder:7b" \
  --no-fetch
```

### LiteLLM Proxy
```bash
./configure-agents.sh \
  --provider litellm-ne1 \
  --base-url "https://api.ne1.dev/v1" \
  --api-key "sk-..." \
  --model "deepseek-v4-flash,deepseek-v4-pro" \
  --context-window 1000000 \
  --max-tokens 8192 \
  --reasoning
```

### Anthropic API
```bash
./configure-agents.sh \
  --provider anthropic \
  --base-url "https://api.anthropic.com" \
  --api-key "$ANTHROPIC_API_KEY" \
  --model "claude-3-5-sonnet-20241022" \
  --api-type anthropic-messages \
  --reasoning \
  --context-window 200000
```

## Requirements

- Bash 4.0+
- Python 3 (for JSON manipulation)
- curl (for API validation)
- At least one supported agent installed

## Installation of Agents

```bash
# Pi Agent
npm install -g @earendil-works/pi-coding-agent

# Claude Code
npm install -g @anthropic-ai/claude-code

# Codex
npm install -g @openai/codex

# Hermes
npm install -g hermes-agent

# OpenCode
# Go binary - install from https://github.com/opencode-ai/opencode
```

## Testing

```bash
./test-config.sh
```

## How It Works

1. **Agent Detection**: Checks for installed binaries (`pi`, `opencode`, `hermes`, `claude`, `codex`) and config directories
2. **Validation**: Makes API calls to `/v1/models` (or equivalent) to verify URL and API key
3. **Model Discovery**: Fetches available models and presents them for selection
4. **Configuration**: Writes appropriate config files for each selected agent:
   - **Pi**: JSON provider config with all models + headers
   - **OpenCode**: `provider` sections in opencode.json with all models + headers
   - **Hermes**: `providers:` YAML entries with `key_env` + `models` + `extra_headers`
   - **Claude Code**: Sourced env file with API key + default model
   - **Codex**: `model_providers` TOML + generated `model_catalog.json` + `apps` feature disabled
5. **API Key Persistence**: Writes `export <KEY>_API_KEY=...` to the shell profile for Codex/OpenCode
6. **Reset**: `./configure-agents.sh reset` removes everything the script added and restores defaults

## License

MIT
