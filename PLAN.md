# Plan: n8n Agentic RAG System (Docker-based)

## Context

로컬에서 운용 가능한 agentic RAG 시스템 구축. 외부 에이전트(Claude Code, OpenCode 등)가 사용자 요청을 판단하여 프로젝트 특화 정보가 필요할 때 MCP 또는 HTTP API를 통해 n8n에 질의하고, n8n 내부 에이전트가 Qdrant 벡터 DB를 검색하여 관련 정보를 반환하는 구조.

---

## 검증 결과 (웹 검색 기반)

| # | 항목 | 결과 | 비고 |
|---|------|------|------|
| 1 | n8n 네이티브 MCP 서버 기능 | ✅ 확인 | 별도 MCP 서버 컨테이너 불필요. n8n 자체 MCP endpoint 사용 |
| 2 | GitHub Copilot API 이미지 입력 | ✅ 지원 (조건부) | `Copilot-Vision-Request` 헤더 필요, base64 blob 방식 지원. 단 OAuth 토큰 갱신 복잡 |
| 3 | Confluence 하위 페이지 일괄 조회 API | ✅ 확인 | `GET /rest/api/content/{id}/descendant?type=page` 단일 호출로 전체 계층 반환 |
| 4 | Qdrant Docker 컨테이너 + n8n HTTP Request 연동 | ✅ 확인 | 공식 AI Starter Kit 표준 패턴. `http://qdrant:6333` |
| 5 | Qdrant filter 기반 포인트 삭제 | ✅ 확인 | `POST /collections/{name}/points/delete` + filter body |
| 6 | n8n 환경변수 credential 주입 | ✅ 부분 지원 | HTTP Request 노드는 `{{ $env.KEY }}` 완전 지원. 내장 credential UI는 제한적 |
| 7 | Qdrant payload index 생성 API | ✅ 확인 | `PUT /collections/{name}/index` + `{"field_name":"status","field_schema":"keyword"}` |
| 8 | 웹 이미지 추출 best-effort | ✅ 채택 | `<img src>` 정적 추출. JS 렌더링 필요 사이트는 현재 범위 제외 |

---

## 아키텍처 변경사항 (검증 후)

### 핵심 변경: 별도 MCP 서버 컨테이너 제거

n8n v1.x에 네이티브 MCP 서버 기능이 내장되어 있음. 각 워크플로우를 MCP Tool로 노출 가능.
- 워크플로우 설정에서 "Available in MCP" 활성화, 또는 "MCP Server Trigger" 노드 사용
- SSE 방식 endpoint: `http://localhost:5678/rest/mcp/...`
- Claude Code `.claude/mcp.json` 에 `"type": "sse"` 로 등록

**→ docker-compose에서 `mcp-server` 서비스 제거**

### Vision LLM 전략 변경

GitHub Copilot API는 Vision을 지원하나, 서버 측 자동화에서 OAuth 토큰 갱신이 복잡함.
**전략**: 환경변수로 Vision LLM endpoint를 분리. 기본값은 OpenAI 호환 API(OpenAI 직접 또는 Ollama llava). GitHub Copilot은 선택 옵션.

```
LLM_BASE_URL        → 에이전트 리뷰용 (텍스트)
VISION_LLM_BASE_URL → 이미지 OCR용 (별도 설정 가능)
VISION_LLM_API_KEY
```

---

## 최종 아키텍처

```
┌──────────────────────────────────────────────────────────┐
│                    External Agents                        │
│          Claude Code / OpenCode / GitHub Copilot         │
└──────────┬──────────────────────────┬────────────────────┘
           │ MCP (SSE)                 │ HTTP REST
           │ .claude/mcp.json          │ curl / skill
           │ "type": "sse"             │
           └──────────────┬───────────┘
                          │
              ┌───────────▼──────────────────────┐
              │         n8n (port 5678)           │
              │  ┌─────────────────────────────┐  │
              │  │  MCP Server (native)        │  │
              │  │  /rest/mcp/...  (SSE)       │  │
              │  └─────────────────────────────┘  │
              │  ┌─────────────────────────────┐  │
              │  │  Webhook endpoints          │  │
              │  │  /webhook/query             │  │
              │  │  /webhook/ingest-url        │  │
              │  │  /webhook/ingest-file       │  │
              │  │  /webhook/sources           │  │
              │  └─────────────────────────────┘  │
              └──────┬─────────────┬──────────────┘
                     │             │
          ┌──────────▼──┐  ┌───────▼───────┐
          │   Qdrant    │  │  PostgreSQL   │
          │  :6333      │  │  :5432        │
          │  (vectors)  │  │ (source meta) │
          └─────────────┘  └───────────────┘
                     │
          ┌──────────▼──────────┐
          │       Ollama        │
          │  :11434             │
          │  nomic-embed-text   │
          │  (embedding)        │
          └─────────────────────┘

Vision LLM: 외부 API (VISION_LLM_BASE_URL 환경변수, OpenAI 호환)
```

---

## 디렉토리 구조

```
n8n-agentic-rag/
├── docker-compose.yml
├── .env.example
├── .env                              # gitignore
├── postgres/
│   └── init.sql                      # 소스 메타데이터 스키마
├── qdrant/
│   └── init.sh                       # 컬렉션 생성 + payload index 초기화
├── n8n/
│   ├── workflows/
│   │   ├── 01-query-retrieval.json
│   │   ├── 02-url-ingestion.json
│   │   ├── 03-confluence-ingestion.json
│   │   ├── 04-file-upload.json
│   │   ├── 05-scheduled-refresh.json
│   │   └── 06-source-management.json
│   └── import-workflows.sh
└── docs/
    └── setup.md                      # 초기 설정 가이드 (n8n credential 설정 포함)
```

---

## Docker Compose 서비스 (4개 + init)

| 서비스 | 이미지 | 포트 | 역할 |
|--------|--------|------|------|
| n8n | n8nio/n8n:latest | 5678 | 워크플로우 + 웹 UI + 네이티브 MCP |
| qdrant | qdrant/qdrant:latest | 6333, 6334 | 벡터 DB |
| postgres | postgres:16 | 5432 | 소스 메타데이터 + n8n 내부 DB |
| ollama | ollama/ollama:latest | 11434 | 로컬 임베딩 |
| qdrant-init | curlimages/curl (1회) | — | 컬렉션 + payload index 초기화 |

**볼륨**: n8n_data, qdrant_data, postgres_data, ollama_data

---

## 환경변수 (.env.example)

```env
# === Agent / Text LLM (OpenAI 호환 API) ===
LLM_BASE_URL=https://api.openai.com/v1
LLM_API_KEY=sk-...
LLM_MODEL=gpt-4o

# === Vision LLM (이미지 OCR, 별도 분리) ===
# GitHub Copilot 사용시: https://api.githubcopilot.com/chat/completions
# OpenAI 사용시: https://api.openai.com/v1
VISION_LLM_BASE_URL=https://api.openai.com/v1
VISION_LLM_API_KEY=sk-...
VISION_LLM_MODEL=gpt-4o

# === Embedding (Ollama local) ===
EMBEDDING_MODEL=nomic-embed-text
EMBEDDING_DIMENSION=768
OLLAMA_HOST=http://ollama:11434      # Docker 내부 서비스명

# === Confluence (Server/DC PAT) ===
CONFLUENCE_BASE_URL=https://your-confluence.example.com
CONFLUENCE_PAT=your-personal-access-token
CONFLUENCE_MAX_DEPTH=5               # 재귀 조회 최대 깊이

# === n8n ===
N8N_BASIC_AUTH_USER=admin
N8N_BASIC_AUTH_PASSWORD=changeme
N8N_ENCRYPTION_KEY=your-32-char-random-string
N8N_HOST=localhost
WEBHOOK_SECRET=your-webhook-secret-key

# === PostgreSQL ===
POSTGRES_DB=rag_meta
POSTGRES_USER=raguser
POSTGRES_PASSWORD=ragpassword

# === Scheduled Refresh ===
REFRESH_CRON=0 2 * * *

# === Qdrant (외부 접근용, n8n 내부는 http://qdrant:6333 고정) ===
QDRANT_HOST=localhost
QDRANT_PORT=6333
```

---

## PostgreSQL 스키마 (postgres/init.sql)

```sql
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

CREATE TABLE sources (
  id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  type                 VARCHAR(20) NOT NULL,         -- 'web', 'confluence', 'file'
  url                  TEXT,
  title                TEXT,
  content_hash         VARCHAR(64),                  -- SHA256 of raw content
  status               VARCHAR(20) DEFAULT 'active', -- 'active', 'disabled'
  confluence_recursive BOOLEAN DEFAULT false,
  last_checked         TIMESTAMPTZ,
  last_updated         TIMESTAMPTZ,
  metadata             JSONB DEFAULT '{}',           -- confluence space, file type 등
  created_at           TIMESTAMPTZ DEFAULT NOW()
);

CREATE TABLE source_chunks (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  source_id       UUID REFERENCES sources(id) ON DELETE CASCADE,
  qdrant_point_id UUID,
  chunk_index     INTEGER,
  created_at      TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX idx_sources_status ON sources(status);
CREATE INDEX idx_sources_type ON sources(type);
```

---

## Qdrant 초기화 (qdrant/init.sh)

`curlimages/curl` 컨테이너에서 1회 실행. 컬렉션 존재 시 건너뜀(idempotent).

```bash
#!/bin/sh
QDRANT_URL="http://qdrant:6333"
COLLECTION="knowledge_base"
VECTOR_SIZE=768   # nomic-embed-text 차원

# Qdrant 준비 대기
until curl -sf "$QDRANT_URL/healthz" > /dev/null 2>&1; do sleep 2; done

# 컬렉션 존재 시 건너뜀
STATUS=$(curl -sf "$QDRANT_URL/collections/$COLLECTION" 2>/dev/null | grep -c '"status":"ok"')
[ "$STATUS" -gt "0" ] && exit 0

# 1. 컬렉션 생성
curl -sf -X PUT "$QDRANT_URL/collections/$COLLECTION" \
  -H "Content-Type: application/json" \
  -d '{"vectors": {"size": 768, "distance": "Cosine"}, "optimizers_config": {"indexing_threshold": 1000}}'

# 2. Payload index 생성 (필터 성능 최적화)
for FIELD in status source_type source_id; do
  curl -sf -X PUT "$QDRANT_URL/collections/$COLLECTION/index" \
    -H "Content-Type: application/json" \
    -d "{\"field_name\": \"$FIELD\", \"field_schema\": \"keyword\"}"
done
```

---

## n8n 워크플로우 상세

### 공통 패턴
- **Qdrant 연동**: 모든 Qdrant 작업은 **HTTP Request 노드**로 직접 REST API 호출
  - Base URL: `http://qdrant:6333/collections/knowledge_base/...`
- **외부 LLM 호출**: HTTP Request 노드 + `{{ $env.LLM_API_KEY }}` 표현식
- **임베딩**: `POST http://ollama:11434/api/embeddings` — 768차원 벡터 반환
- **청킹**: 1000자, overlap 200자

---

### 01 - Query & Retrieval
**MCP Tool명**: `search_knowledge_base`  
**Trigger**: POST `/webhook/query`  
**Input**: `{ "query": "...", "top_k": 5 }`

```
[Webhook]
  → [Code] 쿼리 추출
  → [HTTP] Ollama embed → 768차원 벡터
  → [HTTP] Qdrant search (filter: status=active, score_threshold=0.3)
  → [HTTP] LLM review (관련 청크 선별 + 답변 구성)
  → [Respond] { answer, sources, chunks }
```

---

### 02 - URL Ingestion
**MCP Tool명**: `ingest_url`  
**Trigger**: POST `/webhook/ingest-url`  
**Input**: `{ "url": "...", "title": "..." }`

```
[Webhook]
  → [Code] Confluence URL 감지
  → [If Confluence] → 안내 응답 (03 워크플로우 사용)
  → [If 일반 웹]
      → [HTTP] HTML 다운로드
      → [Code] 텍스트 추출 + img src URL 추출 (최대 10개)
      → [If 이미지 있음?]
          → [Code] 이미지 URL 분리 → [HTTP] 다운로드 → Vision LLM OCR
          → [Code] OCR + 텍스트 병합
      → [If 이미지 없음]
          → [Code] 텍스트만 전달
      → [Code] SHA256 hash 계산
      → [PostgreSQL] 기존 hash 조회
      → [If 변경 없음] last_checked 업데이트 → 응답
      → [If 변경 있음]
          → [Code] 청킹 (1000자/overlap 200)
          → [HTTP] Qdrant 기존 포인트 삭제 (filter by source_id)
          → [PostgreSQL] source upsert
          → [Code] 청크 분리 → [HTTP] Ollama embed → [Code] 포인트 준비
          → [Code] 배치 집계 → [HTTP] Qdrant upsert
          → [Respond] 성공
```

---

### 03 - Confluence Ingestion
**Trigger**: POST `/webhook/ingest-confluence`  
**Input**: `{ "url": "...", "recursive": true/false }`

```
[Webhook]
  → [Code] page ID 추출 (URL 파싱)
  → [HTTP] 페이지 콘텐츠 조회 (?expand=body.storage)
  → [Code] Storage Format(XHTML) → 평문 변환
  → [HTTP] 이미지 첨부파일 목록 조회
  → [Code] 첨부파일 분리 → [HTTP] 다운로드 → Vision LLM OCR
  → [Code] 페이지 텍스트 + OCR 병합
  → [Code] SHA256 hash → [PostgreSQL] 비교
  → [If 변경 있음] 청킹 → Qdrant 삭제 → embed → upsert
  → [If recursive] Confluence /descendant API (단일 호출, 전체 계층)
      → 하위 페이지 개별 webhook 재호출 (recursive: false)
  → [Respond] 완료
```

---

### 04 - File Upload
**Trigger**: n8n Form Trigger (`/form/file-upload-form`)  
**지원**: PDF, DOCX, MD, TXT, PNG, JPG, GIF, WEBP

```
[Form Trigger]
  → [Code] 파일 타입 감지
  → [Switch]
      PDF  → Extract From File 노드
      DOCX → Extract From File 노드
      TXT/MD → 직접 읽기
      이미지 → Vision LLM (base64 → OCR)
  → [Code] 텍스트 정규화
  → [Code] 청킹 + SHA256 hash
  → [PostgreSQL] source insert
  → [Code] 청크 분리 → [HTTP] Ollama embed → [Code] 포인트 준비
  → [Code] 배치 집계 → [HTTP] Qdrant upsert
```

---

### 05 - Scheduled Refresh
**Trigger**: Schedule Trigger (기본 `0 2 * * *`, 매일 새벽 2시)

```
[Schedule Trigger]
  → [PostgreSQL] active 소스 목록 (web, confluence)
  → [SplitInBatches(1)] 소스 순환
      → [If Confluence?]
          → [HTTP] Confluence API 재조회 → [Code] hash 계산
          → [HTTP] 웹 페이지 재다운로드 → [Code] hash 계산
      → [If hash 변경?]
          → 변경 없음: last_checked 업데이트 → loop back
          → 변경 있음: 재인덱싱 webhook 트리거 → loop back
```

---

### 06 - Source Management
**Trigger**: Webhook `/webhook/sources`

| HTTP Method | 동작 |
|-------------|------|
| GET | sources + source_chunks COUNT 조회 |
| PATCH `{"source_id": "...", "status": "disabled"}` | PostgreSQL + Qdrant payload 동기화 |
| DELETE `{"source_id": "..."}` | Qdrant filter delete + PostgreSQL 삭제 |

---

## Qdrant REST API 패턴

```
검색:   POST /collections/knowledge_base/points/search
삭제:   POST /collections/knowledge_base/points/delete  (filter body)
업서트: PUT  /collections/knowledge_base/points
상태:   POST /collections/knowledge_base/points/payload (PATCH용)
인덱스: PUT  /collections/knowledge_base/index
```

**filter delete 예시**:
```json
{
  "filter": {
    "must": [{ "key": "source_id", "match": { "value": "uuid-here" } }]
  }
}
```

---

## n8n 네이티브 MCP 설정

**노출 방법** (n8n v1.x):
1. 워크플로우 Settings → "Available in MCP" 활성화
2. MCP endpoint: `http://localhost:5678/rest/mcp/YOUR_MCP_PATH`

**Claude Code 연동** (`.claude/mcp.json`):
```json
{
  "mcpServers": {
    "project-rag": {
      "type": "sse",
      "url": "http://localhost:5678/rest/mcp/YOUR_MCP_PATH",
      "headers": {
        "Authorization": "Basic BASE64_ENCODED_CREDS"
      }
    }
  }
}
```

```bash
# BASE64_ENCODED_CREDS 생성
echo -n "admin:your-password" | base64
```

---

## n8n Credential 설정

**환경변수로 처리** (HTTP Request 노드 `{{ $env.KEY }}`):
- `LLM_API_KEY`, `VISION_LLM_API_KEY` → Authorization 헤더
- `CONFLUENCE_PAT` → Authorization 헤더
- `WEBHOOK_SECRET` → Webhook 헤더 검증

**n8n UI 수동 설정 필요**:
- PostgreSQL: host=`postgres`, port=5432, db/user/password = .env 값
  - Credential 이름을 **`PostgreSQL`** 로 저장 (워크플로우 JSON에서 참조)

---

## 구현 완료 현황

### Phase 1: 인프라 ✅
- [x] `docker-compose.yml` (n8n, qdrant, postgres, ollama, qdrant-init)
- [x] `.env.example`
- [x] `postgres/init.sql`
- [x] `qdrant/init.sh` (curl 기반, idempotent)

### Phase 2: n8n 워크플로우 ✅
- [x] `01-query-retrieval.json`
- [x] `02-url-ingestion.json`
- [x] `03-confluence-ingestion.json`
- [x] `04-file-upload.json`
- [x] `05-scheduled-refresh.json`
- [x] `06-source-management.json`
- [x] `import-workflows.sh`

### Phase 3: 문서 ✅
- [x] `docs/setup.md`

---

## 검증 방법

```bash
# 1. 서비스 기동
docker compose up -d

# 2. Ollama 모델 설치
docker exec ollama ollama pull nomic-embed-text

# 3. 임베딩 동작 확인
curl http://localhost:11434/api/embeddings \
  -d '{"model":"nomic-embed-text","prompt":"test"}'
# → embedding 배열 768개 값 반환 확인

# 4. Qdrant 컬렉션 확인
curl http://localhost:6333/collections/knowledge_base
# → status: ok, vectors_count 확인

# 5. 워크플로우 임포트
bash n8n/import-workflows.sh

# 6. URL 인덱싱 테스트
curl -X POST http://localhost:5678/webhook/ingest-url \
  -H "Content-Type: application/json" \
  -H "X-Webhook-Secret: $WEBHOOK_SECRET" \
  -d '{"url": "https://example.com", "title": "Test"}'

# 7. 검색 테스트
curl -X POST http://localhost:5678/webhook/query \
  -H "Content-Type: application/json" \
  -d '{"query": "테스트 질문", "top_k": 5}'

# 8. 소스 목록 확인
curl http://localhost:5678/webhook/sources
```
