-- =============================================================================
-- Vendas: modelo de dados (itens, logística, vínculos) - 2026-12-11
--
-- NÃO APLICADA. Escrita junto com a revisão do módulo Vendas; o app AINDA NÃO usa
-- estas colunas/tabelas (a tela de pedidos grava só 1 produto; a nota não grava itens;
-- o contrato guarda o objeto dentro de `descricao`). Aplicar antes de mexer nas telas.
--
-- O que cria (tudo IF NOT EXISTS, pode rodar mais de uma vez):
--   pedidos_venda        : transportadora, placa, GTA, forma de pagamento, comissão (%),
--                          observações, data de entrega prevista, updated_at
--   pedidos_venda_itens  : itens do pedido (produto, quantidade, preço, desconto)
--   notas_saida          : vínculo com pedido/romaneio/contrato, CFOP, chave de acesso,
--                          protocolo e valor do Funrural retido
--   notas_saida_itens    : itens da nota (produto, depósito, NCM, quantidade, preço)
--   contas_receber       : nota_saida_id (elo por id; hoje o elo é o texto da descrição)
--   contratos            : produto, quantidade, unidade, preço, moeda, mecanismo de preço,
--                          volume entregue (hoje tudo isso viaja dentro de `descricao`)
--
-- RLS das tabelas novas: leitura por tenant; escrita exige 'write' e exclusão 'delete'
-- no módulo da tela (mesma regra da onda 3: comercial_pedidos / comercial).
--
-- Não cria índice único em pedidos_venda(tenant_id, numero_pedido): há números repetidos
-- nos dados antigos (ex.: PED-SEED-001). Limpar antes e então criar o índice.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

-- ---------- pedidos_venda ----------
ALTER TABLE public.pedidos_venda
    ADD COLUMN IF NOT EXISTS transportadora         text,
    ADD COLUMN IF NOT EXISTS placa_veiculo          text,
    ADD COLUMN IF NOT EXISTS numero_gta             text,
    ADD COLUMN IF NOT EXISTS forma_pagamento        text,
    ADD COLUMN IF NOT EXISTS comissao_percentual    numeric(5,2) CHECK (comissao_percentual IS NULL OR (comissao_percentual >= 0 AND comissao_percentual <= 100)),
    ADD COLUMN IF NOT EXISTS observacoes            text,
    ADD COLUMN IF NOT EXISTS data_entrega_prevista  date,
    ADD COLUMN IF NOT EXISTS updated_at             timestamptz DEFAULT now();

CREATE TABLE IF NOT EXISTS public.pedidos_venda_itens (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id       uuid NOT NULL,
    pedido_id       uuid NOT NULL REFERENCES public.pedidos_venda(id) ON DELETE CASCADE,
    produto_id      uuid REFERENCES public.produtos(id) ON DELETE SET NULL,
    descricao       text,
    quantidade      numeric(14,3) NOT NULL CHECK (quantidade > 0),
    unidade         text,
    preco_unitario  numeric(14,4) NOT NULL DEFAULT 0 CHECK (preco_unitario >= 0),
    desconto        numeric(14,2) NOT NULL DEFAULT 0 CHECK (desconto >= 0),
    total           numeric(14,2) NOT NULL DEFAULT 0,
    created_at      timestamptz DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_pedidos_venda_itens_pedido ON public.pedidos_venda_itens (pedido_id);
CREATE INDEX IF NOT EXISTS idx_pedidos_venda_itens_tenant ON public.pedidos_venda_itens (tenant_id);

-- ---------- notas_saida ----------
ALTER TABLE public.notas_saida
    ADD COLUMN IF NOT EXISTS pedido_id        uuid REFERENCES public.pedidos_venda(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS romaneio_id      uuid REFERENCES public.romaneios(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS contrato_id      uuid REFERENCES public.contratos(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS cfop             text,
    ADD COLUMN IF NOT EXISTS chave_acesso     text,
    ADD COLUMN IF NOT EXISTS protocolo_sefaz  text,
    ADD COLUMN IF NOT EXISTS funrural_retido  numeric(14,2) NOT NULL DEFAULT 0;

CREATE TABLE IF NOT EXISTS public.notas_saida_itens (
    id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id       uuid NOT NULL,
    nota_id         uuid NOT NULL REFERENCES public.notas_saida(id) ON DELETE CASCADE,
    produto_id      uuid REFERENCES public.produtos(id) ON DELETE SET NULL,
    deposito_id     uuid REFERENCES public.depositos(id) ON DELETE SET NULL,
    descricao       text,
    ncm             text,
    quantidade      numeric(14,3) NOT NULL CHECK (quantidade > 0),
    unidade         text,
    preco_unitario  numeric(14,4) NOT NULL DEFAULT 0 CHECK (preco_unitario >= 0),
    desconto        numeric(14,2) NOT NULL DEFAULT 0 CHECK (desconto >= 0),
    despesa_adicional numeric(14,2) NOT NULL DEFAULT 0 CHECK (despesa_adicional >= 0),
    total           numeric(14,2) NOT NULL DEFAULT 0,
    created_at      timestamptz DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_notas_saida_itens_nota ON public.notas_saida_itens (nota_id);
CREATE INDEX IF NOT EXISTS idx_notas_saida_itens_tenant ON public.notas_saida_itens (tenant_id);

-- ---------- contas_receber: elo por id com a nota ----------
ALTER TABLE public.contas_receber
    ADD COLUMN IF NOT EXISTS nota_saida_id uuid REFERENCES public.notas_saida(id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_contas_receber_nota_saida ON public.contas_receber (nota_saida_id);

-- ---------- contratos: objeto em colunas ----------
ALTER TABLE public.contratos
    ADD COLUMN IF NOT EXISTS produto_nome     text,
    ADD COLUMN IF NOT EXISTS quantidade       numeric(14,3) CHECK (quantidade IS NULL OR quantidade >= 0),
    ADD COLUMN IF NOT EXISTS unidade          text,
    ADD COLUMN IF NOT EXISTS preco_unitario   numeric(14,4) CHECK (preco_unitario IS NULL OR preco_unitario >= 0),
    ADD COLUMN IF NOT EXISTS moeda            text NOT NULL DEFAULT 'BRL' CHECK (moeda IN ('BRL','USD')),
    ADD COLUMN IF NOT EXISTS mecanismo_preco  text CHECK (mecanismo_preco IS NULL OR mecanismo_preco IN ('fixed','to_fix','exchange')),
    ADD COLUMN IF NOT EXISTS volume_entregue  numeric(14,3) NOT NULL DEFAULT 0 CHECK (volume_entregue >= 0);

-- ---------- RLS das tabelas de itens ----------
CREATE OR REPLACE FUNCTION pg_temp.rls_itens(t text, modulo text) RETURNS void LANGUAGE plpgsql AS $f$
DECLARE
    pol record;
    ten  text := 'tenant_id = auth_helpers.get_auth_tenant()';
    saas text := 'auth_helpers.is_saas_admin()';
    w    text := format('public.fn_pode_modulo(%L,''write'')', modulo);
    d    text := format('public.fn_pode_modulo(%L,''delete'')', modulo);
BEGIN
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    FOR pol IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP
        EXECUTE format('DROP POLICY %I ON public.%I', pol.policyname, t);
    END LOOP;
    EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING ((%s) OR %s)', t||'_select', t, ten, saas);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (%s OR ((%s) AND %s))', t||'_insert', t, saas, ten, w);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated USING (%s OR ((%s) AND %s)) WITH CHECK (%s OR ((%s) AND %s))', t||'_update', t, saas, ten, w, saas, ten, w);
    EXECUTE format('CREATE POLICY %I ON public.%I FOR DELETE TO authenticated USING (%s OR ((%s) AND %s))', t||'_delete', t, saas, ten, d);
END
$f$;

DO $mig$
BEGIN
    PERFORM pg_temp.rls_itens('pedidos_venda_itens', 'comercial_pedidos');
    PERFORM pg_temp.rls_itens('notas_saida_itens',   'comercial');
END
$mig$;

NOTIFY pgrst, 'reload schema';
