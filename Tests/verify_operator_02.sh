#!/bin/bash
# No network requests to a provider, no signing, no deployment.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -B -m unittest discover -s Tests/Architecture
python3 -B Tests/run_business_tour_planning_tests.py
bash Tests/verify_foundation_01.sh
