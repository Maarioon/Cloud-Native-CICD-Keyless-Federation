#!/usr/bin/env bash
# Fail if the repo contains anything shaped like a long-lived AWS access key.
set -euo pipefail

if git grep -nIE '(AKIA|ASIA)[0-9A-Z]{16}' -- . ':!scripts/no_static_keys.sh' ':!docs/*'; then
  echo "error: access-key-like string found" >&2
  exit 1
fi

if git grep -nIE 'AWS_SECRET_ACCESS_KEY|aws_secret_access_key' -- .github; then
  echo "error: workflows must not reference static AWS secrets" >&2
  exit 1
fi
echo "ok: no static AWS credentials referenced"
