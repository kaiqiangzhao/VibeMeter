#!/bin/sh

set -eu

script_dir=$(CDPATH= cd "$(dirname "$0")" && pwd)
script_path=${AGENT_MESSAGE_STATS_SCRIPT:-$script_dir/agent_message_stats.sh}

if [ ! -f "$script_path" ]; then
    echo "Agent message stats script not found: $script_path" >&2
    echo "Set AGENT_MESSAGE_STATS_SCRIPT to the absolute path of agent_message_stats.sh." >&2
    exit 1
fi

if [ -x "$script_path" ]; then
    exec "$script_path"
fi

exec sh "$script_path"
