-- PCT-34c (EST-22): foto/anexo da perda e do vencimento.
-- O razão (movimentacoes_estoque) é imutável, então o anexo fica numa tabela à parte, ligada à movimentação.
-- Arquivo no Storage privado em "<tenant_id>/<movimentacao_id>/<arquivo>"; o vínculo fica em movimentacoes_anexos.
-- Mesmo desenho dos anexos dos títulos (20261213140000), com o módulo `logistica` no lugar de `financeiro`.
-- Ler = logistica read; anexar/excluir = logistica write. anon não acessa.

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('estoque-anexos', 'estoque-anexos', false, 10485760,
        ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO UPDATE SET public = false, file_size_limit = 10485760,
        allowed_mime_types = EXCLUDED.allowed_mime_types;

CREATE TABLE IF NOT EXISTS public.movimentacoes_anexos (
    id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id        uuid NOT NULL REFERENCES public.tenants(id),
    movimentacao_id  uuid NOT NULL REFERENCES public.movimentacoes_estoque(id),
    nome             text NOT NULL,
    caminho          text NOT NULL,
    tamanho          bigint,
    mime             text,
    created_by       uuid DEFAULT auth.uid(),
    created_at       timestamptz NOT NULL DEFAULT now(),
    UNIQUE (caminho)
);
CREATE INDEX IF NOT EXISTS idx_mov_anexos_mov ON public.movimentacoes_anexos(tenant_id, movimentacao_id);

ALTER TABLE public.movimentacoes_anexos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS mov_anexos_select ON public.movimentacoes_anexos;
DROP POLICY IF EXISTS mov_anexos_insert ON public.movimentacoes_anexos;
DROP POLICY IF EXISTS mov_anexos_delete ON public.movimentacoes_anexos;
CREATE POLICY mov_anexos_select ON public.movimentacoes_anexos FOR SELECT USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('logistica', 'read')));
-- o anexo só vale se a movimentação for do mesmo tenant (evita ligar arquivo a movimentação alheia)
CREATE POLICY mov_anexos_insert ON public.movimentacoes_anexos FOR INSERT WITH CHECK (
    tenant_id = auth_helpers.get_auth_tenant()
    AND public.fn_pode_modulo('logistica', 'write')
    AND caminho LIKE tenant_id::text || '/%'
    AND EXISTS (SELECT 1 FROM public.movimentacoes_estoque m
                 WHERE m.id = movimentacao_id AND m.tenant_id = movimentacoes_anexos.tenant_id));
CREATE POLICY mov_anexos_delete ON public.movimentacoes_anexos FOR DELETE USING (
    tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('logistica', 'write'));
REVOKE ALL ON public.movimentacoes_anexos FROM anon;

-- Storage: cada tenant só enxerga/grava a própria pasta do bucket.
DROP POLICY IF EXISTS est_anexos_select ON storage.objects;
DROP POLICY IF EXISTS est_anexos_insert ON storage.objects;
DROP POLICY IF EXISTS est_anexos_delete ON storage.objects;
CREATE POLICY est_anexos_select ON storage.objects FOR SELECT TO authenticated USING (
    bucket_id = 'estoque-anexos' AND (storage.foldername(name))[1] = auth_helpers.get_auth_tenant()::text
    AND public.fn_pode_modulo('logistica', 'read'));
CREATE POLICY est_anexos_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (
    bucket_id = 'estoque-anexos' AND (storage.foldername(name))[1] = auth_helpers.get_auth_tenant()::text
    AND public.fn_pode_modulo('logistica', 'write'));
CREATE POLICY est_anexos_delete ON storage.objects FOR DELETE TO authenticated USING (
    bucket_id = 'estoque-anexos' AND (storage.foldername(name))[1] = auth_helpers.get_auth_tenant()::text
    AND public.fn_pode_modulo('logistica', 'write'));
