---
name: agent-message-stats
description: Run the standalone bundled agent message stats script to query today's and last 7 days' Codex and Claude Code message totals, token usage, per-source totals, and daily breakdowns. Use when the user asks for agent message stats, AI message counts, Codex/Claude Code token consumption, today's usage, 7-day usage, or usage details in Chinese or English.
---

# Agent Message Stats

Use this standalone skill to answer agent message-stat requests by executing the bundled shell report script. Do not reimplement the statistics logic in the skill.

## Workflow

1. Run the bundled wrapper:

   ```bash
   sh scripts/run_agent_message_stats.sh
   ```

2. Relay the script output directly unless the user asks for a summary.

3. If running from outside the skill directory, use the absolute path to `scripts/run_agent_message_stats.sh`.

4. If the bundled report script cannot be found, report the missing path and ask the user to set `AGENT_MESSAGE_STATS_SCRIPT` to the absolute path of `agent_message_stats.sh`.

## Notes

- The canonical report script is bundled at `scripts/agent_message_stats.sh`; after installation, the skill is self-contained.
- The report covers today and the recent 7-day window.
- The report includes total message counts, compact token counts, Codex and Claude Code source totals, and daily details.
- To test another home directory or date, pass through the report script's environment variables, such as `AGENT_MESSAGE_STATS_HOME` or `AGENT_MESSAGE_STATS_TODAY`.
