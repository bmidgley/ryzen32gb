#!/bin/sh
# Wait until the local Qwen4 OpenAI-compatible server answers.
set -e
url="${QWEN4_MODELS_URL:-http://127.0.0.1:8000/v1/models}"
tries="${QWEN4_WAIT_TRIES:-90}"
i=1
while [ "$i" -le "$tries" ]; do
  if curl -sf --max-time 2 "$url" >/dev/null; then
    exit 0
  fi
  i=$((i + 1))
  sleep 2
done
echo "error: Qwen4 did not become ready at $url" >&2
exit 1
