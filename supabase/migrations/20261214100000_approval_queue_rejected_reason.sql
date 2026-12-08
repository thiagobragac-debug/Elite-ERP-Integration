-- Motivo da rejeição na fila de aprovações (a coluna constava na migration antiga,
-- mas não existe no banco). Idempotente.
alter table public.approval_queue add column if not exists rejected_reason text;
