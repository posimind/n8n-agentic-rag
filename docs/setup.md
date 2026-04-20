# n8n Agentic RAG 설정 가이드

## 사전 요구사항

- Docker Desktop 또는 Docker Engine + Docker Compose v2
- 최소 8GB RAM 권장
- Vision/Agent LLM API 키 (OpenAI, GitHub Copilot 등 OpenAI 호환 API)

---

## 1. 초기 설정

```bash
# 저장소 클론 후
cd n8n-agentic-rag

# 환경변수 파일 생성
cp .env.example .env
```

`.env` 파일을 열어 다음 항목을 채워넣습니다:

```env
LLM_API_KEY=sk-...            # Agent LLM API 키
VISION_LLM_API_KEY=sk-...     # Vision LLM API 키 (같은 키 사용 가능)
N8N_ENCRYPTION_KEY=...        # openssl rand -hex 32 로 생성
N8N_BASIC_AUTH_PASSWORD=...   # n8n 로그인 비밀번호
POSTGRES_PASSWORD=...         # PostgreSQL 비밀번호
WEBHOOK_SECRET=...            # Webhook 인증 시크릿
```

Confluence 사용 시 추가:
```env
CONFLUENCE_BASE_URL=https://your-confluence.example.com
CONFLUENCE_PAT=your-personal-access-token
```

---

## 2. 서비스 기동

```bash
# 전체 서비스 기동
docker compose up -d

# 로그 확인
docker compose logs -f n8n
```

기동 순서: `postgres` → `qdrant` → `qdrant-init` (1회 초기화) → `ollama` → `n8n`

---

## 3. Ollama 임베딩 모델 설치

```bash
# nomic-embed-text 모델 다운로드 (~270MB, CPU 구동)
docker exec ollama ollama pull nomic-embed-text

# 설치 확인
docker exec ollama ollama list
```

---

## 4. n8n Credential 설정

브라우저에서 `http://localhost:5678` 접속 후 로그인 (.env의 N8N_BASIC_AUTH_USER/PASSWORD)

### PostgreSQL Credential 등록

Settings > Credentials > New Credential > PostgreSQL:

| 항목 | 값 |
|------|-----|
| Host | `postgres` |
| Port | `5432` |
| Database | `.env의 POSTGRES_DB` |
| User | `.env의 POSTGRES_USER` |
| Password | `.env의 POSTGRES_PASSWORD` |

저장 후 이름을 **`PostgreSQL`** 로 설정합니다.

> ⚠️ 워크플로우 JSON에서 credential 이름 `PostgreSQL`을 참조합니다. 다른 이름으로 저장하면 수동으로 각 워크플로우의 Postgres 노드에서 credential을 재선택해야 합니다.

---

## 5. 워크플로우 임포트

### 방법 A: 스크립트 (권장)

```bash
bash n8n/import-workflows.sh
```

### 방법 B: n8n UI 수동 임포트

n8n UI > Workflows > Import > 각 JSON 파일 선택 (`n8n/workflows/*.json`)

### 워크플로우 활성화

임포트 후 각 워크플로우를 열고 우측 상단의 **Active** 토글을 켭니다.

---

## 6. n8n MCP Server 활성화 (Claude Code 연동)

n8n을 MCP 서버로 노출하려면 두 가지 설정이 필요합니다.

### 6-1. n8n MCP Server 전역 설정

1. n8n UI (`http://localhost:5678`) 접속
2. **Settings > n8n API** 에서 API Key 생성 (MCP 인증용)
3. **Settings > MCP Server** 에서 MCP 활성화
4. MCP endpoint URL 확인 (형태: `http://localhost:5678/mcp/SSE_TOKEN/sse`)

### 6-2. 07 - MCP Tools 워크플로우 활성화

워크플로우 임포트 후 `07 - MCP Tools`를 열고:
1. **Active** 토글 ON
2. 워크플로우 내 `MCP: search_knowledge_base` 노드의 **Available in MCP** 설정 확인

> **노드 타입 확인**: `07-mcp-tools.json`의 MCP 트리거 노드 타입은 `@n8n/n8n-nodes-langchain.mcpTrigger`입니다.
> n8n 버전에 따라 노드가 없다면 UI에서 "MCP Server Trigger" 노드를 검색하여 추가하세요.

### 6-3. Claude Code 연동

프로젝트 루트에 `.claude/mcp.json` 생성:

```json
{
  "mcpServers": {
    "project-rag": {
      "type": "sse",
      "url": "http://localhost:5678/mcp/YOUR_SSE_TOKEN/sse",
      "headers": {
        "Authorization": "Bearer YOUR_N8N_API_KEY"
      }
    }
  }
}
```

연동 확인:
```bash
claude mcp list
# project-rag 가 목록에 표시되어야 함

claude mcp status project-rag
# connected 상태 확인
```

> **아키텍처**: `07-mcp-tools.json`의 MCP 트리거 → 내부적으로 `http://localhost:5678/webhook/query` 호출 → `01-query-retrieval.json` 실행 → 응답 반환.
> REST API(`/webhook/query`)와 MCP가 동일한 검색 로직을 공유합니다.

---

## 7. 기능 사용

### 웹 URL 인덱싱

**API 호출:**
```bash
curl -X POST http://localhost:5678/webhook/ingest-url \
  -H "Content-Type: application/json" \
  -H "X-Webhook-Secret: $WEBHOOK_SECRET" \
  -d '{"url": "https://example.com/docs", "title": "Example Docs"}'
```

**n8n Form UI:**
`http://localhost:5678/webhook/ingest-url/form` 접속

### Confluence 페이지 인덱싱

```bash
# 단일 페이지
curl -X POST http://localhost:5678/webhook/ingest-confluence \
  -H "Content-Type: application/json" \
  -d '{"url": "https://your-confluence.com/pages/12345/PageTitle"}'

# 하위 페이지 포함 (recursive)
curl -X POST http://localhost:5678/webhook/ingest-confluence \
  -H "Content-Type: application/json" \
  -d '{"url": "https://your-confluence.com/pages/12345/PageTitle", "recursive": true}'
```

### 파일 업로드

n8n Form UI: `http://localhost:5678/form/file-upload-form`

또는 API:
```bash
curl -X POST http://localhost:5678/webhook/ingest-file \
  -F "file=@/path/to/document.pdf" \
  -F "title=My Document"
```

### 소스 목록 조회

```bash
curl http://localhost:5678/webhook/sources
```

### 소스 비활성화 / 활성화

```bash
# 비활성화
curl -X POST http://localhost:5678/webhook/sources \
  -H "Content-Type: application/json" \
  -d '{"action": "update", "source_id": "UUID", "status": "disabled"}'

# 활성화
curl -X POST http://localhost:5678/webhook/sources \
  -H "Content-Type: application/json" \
  -d '{"action": "update", "source_id": "UUID", "status": "active"}'
```

### 소스 삭제

```bash
curl -X POST http://localhost:5678/webhook/sources \
  -H "Content-Type: application/json" \
  -d '{"action": "delete", "source_id": "UUID"}'
```

### 지식베이스 검색 (직접 API)

```bash
curl -X POST http://localhost:5678/webhook/query \
  -H "Content-Type: application/json" \
  -d '{"query": "인증 구현 방법은?", "top_k": 5}'
```

---

## 8. Claude Code에서 MCP Tool 사용 예시

Claude Code 세션에서 자동으로 사용되거나 직접 호출:

```
search_knowledge_base("사용자 인증 구현 방법")
ingest_url("https://docs.example.com/auth")
list_sources()
```

---

## 9. 서비스 관리

```bash
# 서비스 중지 (데이터 보존)
docker compose stop

# 서비스 재시작
docker compose start

# 전체 초기화 (데이터 삭제)
docker compose down -v

# 특정 서비스 로그
docker compose logs -f n8n
docker compose logs -f qdrant
```

---

## 10. 트러블슈팅

### Ollama 임베딩 실패
```bash
# Ollama 컨테이너 상태 확인
docker compose logs ollama

# 모델 재설치
docker exec ollama ollama pull nomic-embed-text
```

### n8n PostgreSQL 연결 실패
- Credentials에서 Host가 `postgres` (컨테이너명)인지 확인
- `docker compose ps postgres` 로 postgres 컨테이너 상태 확인

### Qdrant 컬렉션 미생성
```bash
# 수동 초기화
docker compose run --rm qdrant-init

# 컬렉션 확인
curl http://localhost:6333/collections
```

### n8n 워크플로우 에러
- n8n UI > Executions 에서 에러 로그 확인
- Code 노드 에러: 환경변수 값 확인 (`$env.LLM_API_KEY` 등)

---

## 아키텍처 요약

```
외부 Agent (Claude Code / OpenCode)
    ↓ MCP (SSE) 또는 HTTP REST
n8n (localhost:5678)
    ├── Query → Ollama embed → Qdrant search → LLM review → 응답
    ├── URL Ingestion → HTML parse → OCR → chunk → embed → Qdrant
    ├── Confluence → REST API → parse → OCR → chunk → embed → Qdrant
    ├── File Upload → extract → chunk → embed → Qdrant
    ├── Scheduled Refresh → hash compare → 변경시 재인덱싱
    └── Source Management → PostgreSQL CRUD + Qdrant sync

Qdrant (localhost:6333) - 벡터 저장
PostgreSQL (localhost:5432) - 소스 메타데이터
Ollama (localhost:11434) - nomic-embed-text 임베딩
```
