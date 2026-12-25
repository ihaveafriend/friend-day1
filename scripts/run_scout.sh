#!/usr/bin/env bash
set -euo pipefail
TOKEN=$(grep -E "^FRIEND_DAY1_API_TOKEN=" /opt/friend-day1/backend/.env | head -n1 | cut -d= -f2- | tr -d "\"'\r")
curl -fsS -X POST "http://127.0.0.1:3920/api/intel/scout" -H "Authorization: Bearer ${TOKEN}" -H "Content-Type: application/json" -d "{}" >/dev/null
