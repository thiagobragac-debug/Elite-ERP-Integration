-- Anexos dos títulos (boleto, nota fiscal, comprovante). Arquivo no Storage privado, em
-- "<tenant_id>/<tipo>/<titulo_id>/<arquivo>"; o vínculo e os metadados ficam em titulos_anexos.

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('financeiro-anexos', 'financeiro-anexos', false, 10485760,
        ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp', 'text/xml', 'application/xml'])
ON CONFLICT (id) DO UPDATE SET public = false, file_size_limit = 10485760,
        allowed_mime_types = EXCLUDED.allowed_mime_types;

CREATE TABLE IF NOT EXISTS public.titulos_anexos (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   uuid NOT NULL REFERENCES public.tenants(id),
    titulo_tipo text NOT NULL CHECK (titulo_tipo IN ('PAGAR', 'RECEBER')),
    titulo_id   uuid NOT NULL,
    nome        text NOT NULL,
    caminho     text NOT NULL,
    tamanho     bigint,
    mime        text,
    created_by  uuid DEFAULT auth.uid(),
    created_at  timestamptz NOT NULL DEFAULT now(),
    UNIQUE (caminho)
);
CREATE INDEX IF NOT EXISTS idx_titulos_anexos_titulo ON public.titulos_anexos(tenant_id, titulo_tipo, titulo_id);

ALTER TABLE public.titulos_anexos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS titulos_anexos_select ON public.titulos_anexos;
DROP POLICY IF EXISTS titulos_anexos_insert ON public.titulos_anexos;
DROP POLICY IF EXISTS titulos_anexos_delete ON public.titulos_anexos;
CREATE POLICY titulos_anexos_select ON public.titulos_anexos FOR SELECT USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'read')));
CREATE POLICY titulos_anexos_insert ON public.titulos_anexos FOR INSERT WITH CHECK (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'write')
        AND caminho LIKE tenant_id::text || '/%'));
CREATE POLICY titulos_anexos_delete ON public.titulos_anexos FOR DELETE USING (
    auth_helpers.is_saas_admin()
    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro', 'write')));
REVOKE ALL ON public.titulos_anexos FROM anon;

-- Storage: cada tenant só enxerga/grava a própria pasta do bucket.
DROP POLICY IF EXISTS fin_anexos_select ON storage.objects;
DROP POLICY IF EXISTS fin_anexos_insert ON storage.objects;
DROP POLICY IF EXISTS fin_anexos_delete ON storage.objects;
CREATE POLICY fin_anexos_select ON storage.objects FOR SELECT TO authenticated USING (
    bucket_id = 'financeiro-anexos' AND (storage.foldername(name))[1] = auth_helpers.get_auth_tenant()::text
    AND public.fn_pode_modulo('financeiro', 'read'));
CREATE POLICY fin_anexos_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (
    bucket_id = 'financeiro-anexos' AND (storage.foldername(name))[1] = auth_helpers.get_auth_tenant()::text
    AND public.fn_pode_modulo('financeiro', 'write'));
CREATE POLICY fin_anexos_delete ON storage.objects FOR DELETE TO authenticated USING (
    bucket_id = 'financeiro-anexos' AND (storage.foldername(name))[1] = auth_helpers.get_auth_tenant()::text
    AND public.fn_pode_modulo('financeiro', 'write'));
