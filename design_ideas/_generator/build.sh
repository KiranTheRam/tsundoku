#!/bin/sh
# Regenerates every file in design_ideas/ except README.md and SPEC.md.
# Writes only inside design_ideas/. Run from anywhere.
set -e
cd "$(dirname "$0")"
python3 gen_tokens.py
python3 gen_app_css.py
python3 gen_site.py
