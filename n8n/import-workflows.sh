#!/bin/bash
# n8n 워크플로우 일괄 임포트 스크립트
# docker compose up 후 실행: bash n8n/import-workflows.sh

N8N_URL="${N8N_URL:-http://localhost:5678}"
N8N_USER="${N8N_BASIC_AUTH_USER:-admin}"
N8N_PASS="${N8N_BASIC_AUTH_PASSWORD:-changeme}"
WORKFLOW_DIR="$(dirname "$0")/workflows"

AUTH_HEADER="Authorization: Basic $(echo -n "${N8N_USER}:${N8N_PASS}" | base64)"

echo "[import] n8n 워크플로우 임포트 시작..."
echo "[import] n8n URL: $N8N_URL"

# n8n이 준비될 때까지 대기
echo "[import] n8n 준비 대기 중..."
until curl -sf -H "$AUTH_HEADER" "$N8N_URL/rest/workflows" > /dev/null 2>&1; do
  sleep 3
done
echo "[import] n8n 준비 완료."

SUCCESS=0
FAIL=0

for workflow_file in "$WORKFLOW_DIR"/*.json; do
  name=$(basename "$workflow_file")
  echo -n "[import] $name ... "

  response=$(curl -sf \
    -X POST \
    -H "Content-Type: application/json" \
    -H "$AUTH_HEADER" \
    -d "{\"importMode\": \"add\", \"data\": $(cat "$workflow_file")}" \
    "$N8N_URL/rest/workflows/import" 2>&1)

  if [ $? -eq 0 ]; then
    echo "✅ 성공"
    SUCCESS=$((SUCCESS + 1))
  else
    echo "❌ 실패 (수동 임포트 필요)"
    FAIL=$((FAIL + 1))
  fi
done

echo ""
echo "[import] 완료: 성공 $SUCCESS / 실패 $FAIL"
echo ""
echo "📌 임포트 후 n8n UI에서 필수 작업:"
echo "  1. Settings > Credentials > New:"
echo "     - PostgreSQL: host=postgres, port=5432, db/user/pass (.env 값)"
echo "  2. 각 워크플로우 활성화 (워크플로우 > Active 토글)"
echo "  3. Settings > MCP Server > Enable (query-retrieval 워크플로우)"
echo ""
echo "🔗 n8n UI: $N8N_URL"
