#!/usr/bin/env bash
set -euo pipefail
cd /home/site/wwwroot
export PYTHONPATH="$PWD/vendor${PYTHONPATH:+:$PYTHONPATH}"
exec python -m gunicorn --config gunicorn.conf.py 'app:create_app()'
