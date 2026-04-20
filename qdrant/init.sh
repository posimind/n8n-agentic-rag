#!/bin/sh
# Qdrant 컬렉션 및 payload index 초기화 스크립트
# docker-compose의 qdrant-init 서비스(curlimages/curl)에서 1회 실행됨

QDRANT_URL="http://qdrant:6333"
COLLECTION="knowledge_base"
VECTOR_SIZE=${EMBEDDING_DIMENSION:-768}   # .env의 EMBEDDING_DIMENSION, 기본값 768 (nomic-embed-text)

echo "[qdrant-init] Qdrant 초기화 시작..."

# Qdrant가 준비될 때까지 대기 (curl 사용)
until curl -sf "$QDRANT_URL/healthz" > /dev/null 2>&1; do
  echo "[qdrant-init] Qdrant 대기 중..."
  sleep 2
done

echo "[qdrant-init] Qdrant 준비 완료."

# 컬렉션이 이미 존재하는지 확인
STATUS=$(curl -sf "$QDRANT_URL/collections/$COLLECTION" 2>/dev/null | grep -c '"status":"ok"')

if [ "$STATUS" -gt "0" ]; then
  echo "[qdrant-init] 컬렉션 '$COLLECTION' 이미 존재합니다. 초기화 건너뜀."
  exit 0
fi

# 1. 컬렉션 생성
echo "[qdrant-init] 컬렉션 '$COLLECTION' 생성 중..."
curl -sf -X PUT "$QDRANT_URL/collections/$COLLECTION" \
  -H "Content-Type: application/json" \
  -d "{
    \"vectors\": {
      \"size\": $VECTOR_SIZE,
      \"distance\": \"Cosine\"
    },
    \"optimizers_config\": {
      \"indexing_threshold\": 1000
    }
  }"

echo ""
echo "[qdrant-init] 컬렉션 생성 완료."

# 2. Payload index 생성 (필터 성능 최적화)
# status: active/disabled 필터링
# source_type: web/confluence/file 필터링
# source_id: 특정 소스 포인트 삭제/재인덱싱용
for FIELD in status source_type source_id; do
  echo "[qdrant-init] payload index 생성: $FIELD"
  curl -sf -X PUT "$QDRANT_URL/collections/$COLLECTION/index" \
    -H "Content-Type: application/json" \
    -d "{\"field_name\": \"$FIELD\", \"field_schema\": \"keyword\"}"
  echo ""
done

echo "[qdrant-init] 초기화 완료."
echo "[qdrant-init] 컬렉션: $COLLECTION | 벡터 차원: $VECTOR_SIZE | 인덱스: status, source_type, source_id"
