# n8n Agentic RAG

로컬에서 완전히 운용 가능한 Agentic RAG 시스템. Claude Code, OpenCode 등 외부 에이전트가 MCP 또는 HTTP API를 통해 n8n에 질의하면, n8n 내부 에이전트가 Qdrant 벡터 DB를 검색하여 관련 문서를 반환합니다.

## 아키텍처

```
외부 에이전트 (Claude Code / OpenCode)
    │
    ├── MCP (SSE)  →  n8n 네이티브 MCP 엔드포인트
    └── HTTP REST  →  n8n Webhook 엔드포인트
                          │
              ┌───────────┼───────────────┐
              │           │               │
           Qdrant      PostgreSQL       Ollama
         (벡터 DB)    (소스 메타)    (임베딩 모델)
```

| 서비스 | 이미지 | 포트 | 역할 |
|--------|--------|------|------|
| n8n | n8nio/n8n:latest | 5678 | 워크플로우 + MCP 서버 |
| qdrant | qdrant/qdrant:latest | 6333, 6334 | 벡터 검색 DB |
| postgres | postgres:16 | 5432 | 소스 메타데이터 + n8n 내부 DB |
| ollama | ollama/ollama:latest | 11434 | nomic-embed-text 임베딩 |
| qdrant-init | curlimages/curl (1회) | — | 컬렉션 초기화 |

---

## 빠른 시작

### 1. 환경변수 설정

```bash
cp .env.example .env
```

`.env`에서 아래 항목을 필수로 채웁니다:

```env
LLM_API_KEY=sk-...                  # 텍스트 LLM (OpenAI 호환 API)
VISION_LLM_API_KEY=sk-...           # Vision LLM (이미지 OCR용)
N8N_ENCRYPTION_KEY=...              # openssl rand -hex 32
N8N_BASIC_AUTH_PASSWORD=...         # n8n 로그인 비밀번호
POSTGRES_PASSWORD=...
WEBHOOK_SECRET=...                  # Webhook 인증 시크릿
```

Confluence를 사용하는 경우 추가:

```env
CONFLUENCE_BASE_URL=https://your-confluence.example.com
CONFLUENCE_PAT=your-personal-access-token
```

### 2. 서비스 기동

```bash
docker compose up -d

# 로그 확인
docker compose logs -f n8n
```

### 3. 임베딩 모델 설치

```bash
docker exec ollama ollama pull nomic-embed-text
```

설치 확인 (`embedding` 배열 768개 값이 반환되어야 함):

```bash
curl http://localhost:11434/api/embeddings \
  -d '{"model":"nomic-embed-text","prompt":"test"}'
```

### 4. n8n 초기 설정

브라우저에서 `http://localhost:5678` 접속 → `.env`의 계정으로 로그인

**PostgreSQL Credential 등록** (Settings → Credentials → New → PostgreSQL):

| 항목 | 값 |
|------|-----|
| Host | `postgres` |
| Port | `5432` |
| Database | `.env`의 `POSTGRES_DB` |
| User | `.env`의 `POSTGRES_USER` |
| Password | `.env`의 `POSTGRES_PASSWORD` |

저장 이름을 반드시 **`PostgreSQL`** 로 설정합니다 (워크플로우 JSON에서 이 이름을 참조).

### 5. 워크플로우 임포트

**스크립트 (권장):**

```bash
bash n8n/import-workflows.sh
```

스크립트가 실패하는 경우 n8n UI에서 수동 임포트:
n8n UI → Workflows → Import → `n8n/workflows/*.json` 각각 선택

임포트 후 각 워크플로우를 열고 우측 상단 **Active** 토글을 켭니다.

### 6. 동작 확인

```bash
# Qdrant 컬렉션 확인
curl http://localhost:6333/collections/knowledge_base

# URL 인덱싱 테스트
curl -X POST http://localhost:5678/webhook/ingest-url \
  -H "Content-Type: application/json" \
  -H "X-Webhook-Secret: $WEBHOOK_SECRET" \
  -d '{"url": "https://example.com", "title": "Example"}'

# 검색 테스트
curl -X POST http://localhost:5678/webhook/query \
  -H "Content-Type: application/json" \
  -d '{"query": "테스트 질문", "top_k": 5}'
```

---

## Claude Code MCP 연동

n8n의 Query & Retrieval 워크플로우(01번)를 MCP Tool로 노출하여 Claude Code에서 직접 사용할 수 있습니다.

### MCP 엔드포인트 활성화

1. n8n UI에서 `01 - Query & Retrieval` 워크플로우 열기
2. 워크플로우 설정(⚙️) → **MCP** 탭 → **Available in MCP** 활성화
3. 표시된 MCP 엔드포인트 URL 복사 (`http://localhost:5678/rest/mcp/...` 형태)

### Claude Code 등록

프로젝트 루트에 `.claude/mcp.json` 생성:

```json
{
  "mcpServers": {
    "project-rag": {
      "type": "sse",
      "url": "http://localhost:5678/rest/mcp/YOUR_MCP_PATH",
      "headers": {
        "Authorization": "Basic YOUR_BASE64_CREDS"
      }
    }
  }
}
```

`YOUR_BASE64_CREDS` 생성:

```bash
echo -n "admin:your-password" | base64
```

연동 확인:

```bash
claude mcp list
# project-rag 가 표시되어야 함
```

---

## API 레퍼런스

### 검색 (Query & Retrieval)

```
POST /webhook/query
```

```bash
curl -X POST http://localhost:5678/webhook/query \
  -H "Content-Type: application/json" \
  -d '{"query": "인증 구현 방법", "top_k": 5}'
```

| 파라미터 | 타입 | 설명 |
|----------|------|------|
| `query` | string | 검색할 질문 (필수) |
| `top_k` | number | 반환할 최대 청크 수 (기본값: 5) |

응답:

```json
{
  "success": true,
  "query": "인증 구현 방법",
  "answer": "LLM이 생성한 답변...",
  "sources": ["https://example.com/docs"],
  "chunks_found": 3
}
```

---

### URL 인덱싱

```
POST /webhook/ingest-url
```

```bash
curl -X POST http://localhost:5678/webhook/ingest-url \
  -H "Content-Type: application/json" \
  -H "X-Webhook-Secret: $WEBHOOK_SECRET" \
  -d '{"url": "https://docs.example.com/guide", "title": "가이드 문서"}'
```

| 파라미터 | 타입 | 설명 |
|----------|------|------|
| `url` | string | 인덱싱할 웹 URL (필수) |
| `title` | string | 문서 제목 (선택, 기본값: URL) |

- Confluence URL이 감지되면 03번 워크플로우 사용을 안내합니다.
- 이미지(`<img src>`)를 최대 10개 추출하여 Vision LLM으로 OCR 처리합니다.
- 콘텐츠 hash가 동일하면 재인덱싱을 건너뜁니다.

---

### Confluence 인덱싱

```
POST /webhook/ingest-confluence
```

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

| 파라미터 | 타입 | 설명 |
|----------|------|------|
| `url` | string | Confluence 페이지 URL (필수) |
| `recursive` | boolean | 하위 페이지 전체 인덱싱 여부 (기본값: true) |

- Confluence Data Center / Server의 PAT 인증을 사용합니다.
- `recursive: true`이면 `/descendant` API 단일 호출로 전체 계층을 가져온 뒤 각 페이지를 개별 인덱싱합니다.
- 첨부 이미지는 Vision LLM으로 OCR 처리합니다.

---

### 파일 업로드

n8n Form UI: `http://localhost:5678/form/file-upload-form`

지원 형식: PDF, DOCX, MD, TXT, PNG, JPG, GIF, WEBP

```bash
# API 직접 호출 (multipart)
curl -X POST http://localhost:5678/webhook/ingest-file \
  -F "file=@/path/to/document.pdf" \
  -F "title=문서 제목"
```

---

### 소스 목록 조회

```
GET /webhook/sources
```

```bash
curl http://localhost:5678/webhook/sources
```

응답:

```json
{
  "success": true,
  "count": 3,
  "sources": [
    {
      "id": "uuid",
      "type": "web",
      "url": "https://example.com",
      "title": "Example",
      "status": "active",
      "chunk_count": 12,
      "last_checked": "2025-04-21T02:00:00Z",
      "last_updated": "2025-04-21T01:30:00Z",
      "created_at": "2025-04-20T10:00:00Z"
    }
  ]
}
```

---

### 소스 상태 변경

```
POST /webhook/sources
```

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

`status: disabled`로 설정하면 Qdrant 검색에서도 해당 소스의 청크가 제외됩니다 (payload 동기화).

---

### 소스 삭제

```
POST /webhook/sources
```

```bash
curl -X POST http://localhost:5678/webhook/sources \
  -H "Content-Type: application/json" \
  -d '{"action": "delete", "source_id": "UUID"}'
```

Qdrant 벡터 포인트와 PostgreSQL 레코드를 모두 삭제합니다.

---

## 워크플로우 목록

| 번호 | 이름 | 트리거 | 설명 |
|------|------|--------|------|
| 01 | Query & Retrieval | `POST /webhook/query` | 질문 → 임베딩 → Qdrant 검색 → LLM 답변 |
| 02 | URL Ingestion | `POST /webhook/ingest-url` | 웹 URL 크롤링 + 이미지 OCR + 벡터 저장 |
| 03 | Confluence Ingestion | `POST /webhook/ingest-confluence` | Confluence PAT 인증 + 하위 페이지 recursive 인덱싱 |
| 04 | File Upload | Form `/form/file-upload-form` | PDF/DOCX/MD/이미지 업로드 + 벡터 저장 |
| 05 | Scheduled Refresh | Schedule (매일 02:00) | 변경된 소스 자동 재인덱싱 |
| 06 | Source Management | `GET/POST /webhook/sources` | 소스 목록 조회, 상태 변경, 삭제 |

---

## 서비스 관리

```bash
# 상태 확인
docker compose ps

# 전체 로그
docker compose logs -f

# 특정 서비스 로그
docker compose logs -f n8n
docker compose logs -f qdrant

# 서비스 중지 (데이터 보존)
docker compose stop

# 서비스 재시작
docker compose start

# 전체 초기화 (볼륨 포함 삭제 — 데이터 손실 주의)
docker compose down -v
```

---

## 트러블슈팅

### Qdrant 컬렉션이 없는 경우

```bash
# qdrant-init 수동 재실행
docker compose run --rm qdrant-init

# 컬렉션 상태 확인
curl http://localhost:6333/collections/knowledge_base
```

### Ollama 임베딩 실패

```bash
docker compose logs ollama

# 모델 재설치
docker exec ollama ollama pull nomic-embed-text
```

### n8n PostgreSQL 연결 오류

- Credentials에서 Host가 `postgres` (IP가 아닌 컨테이너명)인지 확인
- `docker compose ps postgres`로 postgres 컨테이너 상태 확인

### 워크플로우 에러 확인

n8n UI → **Executions** 메뉴에서 실행 이력과 에러 로그를 확인합니다.

### 스케줄 새로고침 간격 변경

`.env`의 `REFRESH_CRON` 값을 수정한 뒤, n8n UI에서 `05 - Scheduled Refresh` 워크플로우를 열어 Schedule Trigger 노드의 cron 표현식을 직접 업데이트합니다.

> n8n Schedule Trigger는 환경변수 표현식을 지원하지 않아 UI에서 직접 수정이 필요합니다.

---

## 환경변수 전체 목록

| 변수 | 기본값 | 설명 |
|------|--------|------|
| `LLM_BASE_URL` | `https://api.openai.com/v1` | 텍스트 LLM API 베이스 URL |
| `LLM_API_KEY` | — | 텍스트 LLM API 키 |
| `LLM_MODEL` | `gpt-4o` | 텍스트 LLM 모델명 |
| `VISION_LLM_BASE_URL` | `https://api.openai.com/v1` | Vision LLM API 베이스 URL |
| `VISION_LLM_API_KEY` | — | Vision LLM API 키 |
| `VISION_LLM_MODEL` | `gpt-4o` | Vision LLM 모델명 |
| `EMBEDDING_MODEL` | `nomic-embed-text` | Ollama 임베딩 모델 |
| `OLLAMA_HOST` | `http://ollama:11434` | Ollama 내부 주소 (변경 불필요) |
| `CONFLUENCE_BASE_URL` | — | Confluence 서버 URL |
| `CONFLUENCE_PAT` | — | Confluence Personal Access Token |
| `CONFLUENCE_MAX_DEPTH` | `5` | Confluence 하위 페이지 최대 깊이 |
| `N8N_BASIC_AUTH_USER` | `admin` | n8n 로그인 ID |
| `N8N_BASIC_AUTH_PASSWORD` | — | n8n 로그인 비밀번호 |
| `N8N_ENCRYPTION_KEY` | — | n8n 암호화 키 (32자 랜덤) |
| `N8N_HOST` | `localhost` | n8n 외부 호스트명 |
| `WEBHOOK_SECRET` | — | Webhook 인증 시크릿 |
| `POSTGRES_DB` | `rag_meta` | PostgreSQL 데이터베이스명 |
| `POSTGRES_USER` | `raguser` | PostgreSQL 사용자명 |
| `POSTGRES_PASSWORD` | — | PostgreSQL 비밀번호 |
| `QDRANT_PORT` | `6333` | Qdrant 외부 포트 |
| `REFRESH_CRON` | `0 2 * * *` | 자동 갱신 스케줄 (cron) |
