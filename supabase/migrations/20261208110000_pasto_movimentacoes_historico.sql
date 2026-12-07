-- =============================================================================
-- Histórico de movimentação de animais entre pastos (revisão 2026-12-08)
--
-- Problema: "Associar ao pasto" e "Remanejar" só faziam UPDATE em animais.pasto_id; não
-- ficava registrado QUANDO o animal entrou/saiu de cada pasto (a tabela existente
-- historico_movimentacao_animal é de LOTES: lote_origem_id/lote_destino_id — não tem
-- colunas de pasto, então não serve).
--
-- Nova tabela pasto_movimentacoes (uma linha por animal movimentado):
--   pasto_origem_id  -> de onde saiu (NULL = estava sem pasto)
--   pasto_destino_id -> para onde foi
--   data_saida       -> data em que deixou o pasto de origem
--   data_entrada     -> data em que entrou no pasto de destino
--   motivo, user_id, created_at
--
-- RLS no mesmo padrão das tabelas de bovinocultura (20261207140000): leitura por tenant,
-- escrita com permissão 'write' do módulo, exclusão com 'delete'. A tela grava o histórico
-- DEPOIS de mover os animais e trata falha como aviso (a movimentação não é desfeita).
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.pasto_movimentacoes (
    id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id        UUID NOT NULL REFERENCES public.tenants(id),
    fazenda_id       UUID REFERENCES public.fazendas(id),
    animal_id        UUID NOT NULL REFERENCES public.animais(id),
    pasto_origem_id  UUID REFERENCES public.pastos(id),
    pasto_destino_id UUID REFERENCES public.pastos(id),
    data_entrada     DATE,
    data_saida       DATE,
    motivo           TEXT,
    user_id          UUID,
    created_at       TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_pasto_mov_tenant_animal ON public.pasto_movimentacoes (tenant_id, animal_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_pasto_mov_destino ON public.pasto_movimentacoes (tenant_id, pasto_destino_id);
CREATE INDEX IF NOT EXISTS idx_pasto_mov_origem ON public.pasto_movimentacoes (tenant_id, pasto_origem_id);

COMMENT ON TABLE public.pasto_movimentacoes IS
    'Histórico de entrada/saída de animais nos pastos (Associar e Remanejar).';

ALTER TABLE public.pasto_movimentacoes ENABLE ROW LEVEL SECURITY;

DO $rls$
DECLARE
    pol record;
    ten  text := 'tenant_id = auth_helpers.get_auth_tenant()';
    saas text := 'auth_helpers.is_saas_admin()';
    w    text := 'public.fn_pode_modulo(''bovinocultura'',''write'')';
    d    text := 'public.fn_pode_modulo(''bovinocultura'',''delete'')';
BEGIN
    FOR pol IN SELECT policyname FROM pg_policies
                WHERE schemaname = 'public' AND tablename = 'pasto_movimentacoes' LOOP
        EXECUTE format('DROP POLICY %I ON public.pasto_movimentacoes', pol.policyname);
    END LOOP;

    EXECUTE format('CREATE POLICY %I ON public.pasto_movimentacoes FOR SELECT TO authenticated USING ((%s) OR %s)',
                   'pasto_movimentacoes_select', ten, saas);
    EXECUTE format('CREATE POLICY %I ON public.pasto_movimentacoes FOR INSERT TO authenticated WITH CHECK (%s OR ((%s) AND (%s)))',
                   'pasto_movimentacoes_insert', saas, ten, w);
    EXECUTE format('CREATE POLICY %I ON public.pasto_movimentacoes FOR UPDATE TO authenticated USING (%s OR ((%s) AND (%s))) WITH CHECK (%s OR ((%s) AND (%s)))',
                   'pasto_movimentacoes_update', saas, ten, w, saas, ten, w);
    EXECUTE format('CREATE POLICY %I ON public.pasto_movimentacoes FOR DELETE TO authenticated USING (%s OR ((%s) AND (%s)))',
                   'pasto_movimentacoes_delete', saas, ten, d);
END
$rls$;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.pasto_movimentacoes TO authenticated;

NOTIFY pgrst, 'reload schema';
