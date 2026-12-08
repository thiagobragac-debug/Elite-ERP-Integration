-- =============================================================================
-- Notas de saída: campos do ciclo fiscal (preparação para emissão real) - 2026-12-11
--
-- NÃO APLICADA e AINDA SEM USO NO APP. Hoje a nota é um registro interno e nasce com
-- status 'authorized' sem nenhuma transmissão. Esta migration só reserva onde ficará o
-- resultado de um provedor de emissão (SEFAZ), para a integração não exigir outra
-- mudança de modelo depois.
--
-- Já existem (migration 20261211150000): chave_acesso, protocolo_sefaz, cfop,
-- funrural_retido, pedido_id, romaneio_id, contrato_id.
--
-- Estado fiscal (coluna nova, separada de `status` para não quebrar as telas atuais):
--   INTERNA     registro interno, sem documento fiscal (comportamento de hoje)
--   RASCUNHO    dados completos, ainda não enviada
--   PROCESSANDO enviada ao provedor/SEFAZ, aguardando retorno
--   AUTORIZADA  autorizada (tem chave, protocolo, XML e DANFE)
--   REJEITADA   recusada na validação (motivo em `fiscal_mensagem`)
--   CANCELADA   cancelada por evento (motivo e protocolo do evento)
--   DENEGADA    uso denegado pela SEFAZ
--
-- Regras que o app deverá impor (não são constraints aqui, para não travar dados antigos):
--   * só INTERNA/RASCUNHO/REJEITADA podem ser editadas ou excluídas; AUTORIZADA só
--     muda por evento (cancelamento no prazo, carta de correção);
--   * ambiente HOMOLOGACAO nunca gera título a receber nem baixa de estoque.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

ALTER TABLE public.notas_saida
    ADD COLUMN IF NOT EXISTS estado_fiscal         text NOT NULL DEFAULT 'INTERNA'
        CHECK (estado_fiscal IN ('INTERNA','RASCUNHO','PROCESSANDO','AUTORIZADA','REJEITADA','CANCELADA','DENEGADA')),
    ADD COLUMN IF NOT EXISTS ambiente_fiscal       text
        CHECK (ambiente_fiscal IS NULL OR ambiente_fiscal IN ('HOMOLOGACAO','PRODUCAO')),
    ADD COLUMN IF NOT EXISTS provedor_fiscal       text,
    ADD COLUMN IF NOT EXISTS provedor_referencia   text,
    ADD COLUMN IF NOT EXISTS data_autorizacao      timestamptz,
    ADD COLUMN IF NOT EXISTS xml_url               text,
    ADD COLUMN IF NOT EXISTS danfe_url             text,
    ADD COLUMN IF NOT EXISTS fiscal_mensagem       text,
    ADD COLUMN IF NOT EXISTS cancelada_em          timestamptz,
    ADD COLUMN IF NOT EXISTS cancelamento_motivo   text,
    ADD COLUMN IF NOT EXISTS cancelamento_protocolo text;

-- Chave de acesso tem 44 dígitos e não se repete no mesmo tenant.
CREATE UNIQUE INDEX IF NOT EXISTS uq_notas_saida_chave_acesso
    ON public.notas_saida (tenant_id, chave_acesso)
    WHERE chave_acesso IS NOT NULL;

-- Eventos fiscais (cancelamento, carta de correção, inutilização): trilha imutável.
CREATE TABLE IF NOT EXISTS public.notas_saida_eventos (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id     uuid NOT NULL,
    nota_id       uuid NOT NULL REFERENCES public.notas_saida(id) ON DELETE CASCADE,
    tipo          text NOT NULL CHECK (tipo IN ('AUTORIZACAO','CANCELAMENTO','CARTA_CORRECAO','INUTILIZACAO','REJEICAO')),
    sequencia     integer NOT NULL DEFAULT 1,
    protocolo     text,
    justificativa text,
    xml_url       text,
    criado_por    uuid,
    created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_notas_saida_eventos_nota ON public.notas_saida_eventos (nota_id);

ALTER TABLE public.notas_saida_eventos ENABLE ROW LEVEL SECURITY;
DO $mig$
DECLARE pol record;
BEGIN
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename='notas_saida_eventos' LOOP
        EXECUTE format('DROP POLICY %I ON public.notas_saida_eventos', pol.policyname);
    END LOOP;
    -- leitura por tenant; gravação só por quem pode escrever em 'comercial'; sem UPDATE/DELETE
    -- (trilha imutável).
    CREATE POLICY notas_saida_eventos_select ON public.notas_saida_eventos FOR SELECT TO authenticated
        USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
    CREATE POLICY notas_saida_eventos_insert ON public.notas_saida_eventos FOR INSERT TO authenticated
        WITH CHECK (auth_helpers.is_saas_admin()
                    OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('comercial','write')));
END
$mig$;

NOTIFY pgrst, 'reload schema';
