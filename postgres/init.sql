-- n8n Agentic RAG - PostgreSQL Schema
-- n8n 메타데이터용 스키마와 RAG 소스 관리 스키마를 분리

CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- n8n이 자체 스키마를 생성하므로 RAG 데이터는 public 스키마 사용
SET search_path TO public;

-- ============================================================
-- 소스 목록 테이블
-- URL, Confluence 페이지, 업로드 파일 모두 등록
-- ============================================================
CREATE TABLE IF NOT EXISTS sources (
  id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  type                 VARCHAR(20) NOT NULL CHECK (type IN ('web', 'confluence', 'file')),
  url                  TEXT,                           -- 웹/Confluence URL 또는 파일명
  title                TEXT,
  content_hash         VARCHAR(64),                    -- SHA256(원본 콘텐츠). 변경 감지용
  status               VARCHAR(20) NOT NULL DEFAULT 'active'
                         CHECK (status IN ('active', 'disabled')),
  confluence_recursive BOOLEAN NOT NULL DEFAULT false, -- Confluence 하위 페이지 재귀 여부
  last_checked         TIMESTAMPTZ,                    -- 마지막 hash 확인 시각
  last_updated         TIMESTAMPTZ,                    -- 마지막 재인덱싱 시각
  metadata             JSONB NOT NULL DEFAULT '{}',    -- 추가 정보 (confluence space 등)
  created_at           TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================
-- 청크-Qdrant 포인트 매핑 테이블
-- source 삭제 시 연관 qdrant_point_id를 추적하는 용도
-- ============================================================
CREATE TABLE IF NOT EXISTS source_chunks (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  source_id        UUID NOT NULL REFERENCES sources(id) ON DELETE CASCADE,
  qdrant_point_id  UUID NOT NULL,
  chunk_index      INTEGER NOT NULL,
  created_at       TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================
-- 인덱스
-- ============================================================
CREATE INDEX IF NOT EXISTS idx_sources_status      ON sources(status);
CREATE INDEX IF NOT EXISTS idx_sources_type        ON sources(type);
CREATE INDEX IF NOT EXISTS idx_sources_status_type ON sources(status, type);
CREATE INDEX IF NOT EXISTS idx_source_chunks_source ON source_chunks(source_id);
CREATE INDEX IF NOT EXISTS idx_source_chunks_qdrant ON source_chunks(qdrant_point_id);
