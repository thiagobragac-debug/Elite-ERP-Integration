-- =============================================================================
-- LCDPR: colunas de cadastro exigidas pelo leiaute 1.3 da Receita (2026-12-09)
--
-- PROPOSTA — não aplicada. Depende de 20261209100000_lcdpr_lancamentos_tabela.sql só
-- para ambientes novos (em produção a tabela já existe).
--
-- O que o arquivo oficial pede e o banco ainda não guarda:
--   0030 (declarante): código IBGE do município, e-mail e telefone da PESSOA FÍSICA,
--        data da situação especial (falecimento etc.);
--   0040 (imóvel): CAEPF, endereço, número, complemento, bairro, CEP, código IBGE,
--        TIPO_EXPLORACAO (1..6) e PARTICIPACAO (%); o CAFIR sai de fazendas.nirf;
--   0045 (terceiros): condôminos/arrendadores/parceiros/comodantes por imóvel
--        (nova tabela lcdpr_terceiros);
--   0050 (contas): código de compensação do banco (BCB/STR, 3 dígitos);
--   9999 (contador): e-mail e telefone;
--   Q100: TIPO_DOC (1..6) e TIPO_LANC (1,2,3) por lançamento, mais um índice único que
--        impede importar duas vezes o mesmo título do Financeiro.
--
-- Todas as colunas são NULLABLE (ou têm default seguro): a tela e o gerador funcionam com
-- elas ausentes e apontam o que falta na validação. Idempotente (IF NOT EXISTS).
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

-- ─── lcdpr_lancamentos: TIPO_DOC, TIPO_LANC e anti-duplicidade ────────────────────
ALTER TABLE public.lcdpr_lancamentos ADD COLUMN IF NOT EXISTS tipo_documento smallint DEFAULT 6;
ALTER TABLE public.lcdpr_lancamentos ADD COLUMN IF NOT EXISTS tipo_lanc smallint;

DO $mig$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'lcdpr_lancamentos_tipo_documento_check') THEN
        ALTER TABLE public.lcdpr_lancamentos
            ADD CONSTRAINT lcdpr_lancamentos_tipo_documento_check
            CHECK (tipo_documento IS NULL OR tipo_documento BETWEEN 1 AND 6);
    END IF;
    -- TIPO_LANC: 1 receita da atividade rural, 2 despesa de custeio/investimento,
    -- 3 receita de produtos entregues referente a adiantamento. Coerente com R/D.
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'lcdpr_lancamentos_tipo_lanc_check') THEN
        ALTER TABLE public.lcdpr_lancamentos
            ADD CONSTRAINT lcdpr_lancamentos_tipo_lanc_check
            CHECK (tipo_lanc IS NULL
                   OR (tipo = 'R' AND tipo_lanc IN (1, 3))
                   OR (tipo = 'D' AND tipo_lanc = 2));
    END IF;
END
$mig$;

-- Um título do Financeiro só entra uma vez no LCDPR (origem = CONTAS_PAGAR/CONTAS_RECEBER).
-- Lançamentos manuais (origem_id nulo) não são afetados.
CREATE UNIQUE INDEX IF NOT EXISTS ux_lcdpr_lancamentos_origem
    ON public.lcdpr_lancamentos (tenant_id, origem, origem_id)
    WHERE origem_id IS NOT NULL;

-- ─── unidades: dados do declarante (0030) e do contador (9999) ───────────────────
ALTER TABLE public.unidades ADD COLUMN IF NOT EXISTS cod_mun_ibge text;
ALTER TABLE public.unidades ADD COLUMN IF NOT EXISTS socio_email text;
ALTER TABLE public.unidades ADD COLUMN IF NOT EXISTS socio_telefone text;
ALTER TABLE public.unidades ADD COLUMN IF NOT EXISTS socio_dt_sit_esp date;
ALTER TABLE public.unidades ADD COLUMN IF NOT EXISTS contador_email text;
ALTER TABLE public.unidades ADD COLUMN IF NOT EXISTS contador_telefone text;

-- ─── fazendas: registro 0040 (imóvel rural) ─────────────────────────────────────
-- CAFIR (com DV, 8 dígitos) continua em fazendas.nirf; IE em fazendas.ie_produtor.
ALTER TABLE public.fazendas ADD COLUMN IF NOT EXISTS lcdpr_caepf text;
ALTER TABLE public.fazendas ADD COLUMN IF NOT EXISTS endereco text;
ALTER TABLE public.fazendas ADD COLUMN IF NOT EXISTS numero text;
ALTER TABLE public.fazendas ADD COLUMN IF NOT EXISTS complemento text;
ALTER TABLE public.fazendas ADD COLUMN IF NOT EXISTS bairro text;
ALTER TABLE public.fazendas ADD COLUMN IF NOT EXISTS cep text;
ALTER TABLE public.fazendas ADD COLUMN IF NOT EXISTS cod_mun_ibge text;
ALTER TABLE public.fazendas ADD COLUMN IF NOT EXISTS tipo_exploracao smallint DEFAULT 1;
ALTER TABLE public.fazendas ADD COLUMN IF NOT EXISTS participacao_pct numeric(5,2) DEFAULT 100;

DO $mig$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fazendas_tipo_exploracao_check') THEN
        ALTER TABLE public.fazendas
            ADD CONSTRAINT fazendas_tipo_exploracao_check
            CHECK (tipo_exploracao IS NULL OR tipo_exploracao BETWEEN 1 AND 6);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fazendas_participacao_pct_check') THEN
        ALTER TABLE public.fazendas
            ADD CONSTRAINT fazendas_participacao_pct_check
            CHECK (participacao_pct IS NULL OR (participacao_pct > 0 AND participacao_pct <= 100));
    END IF;
END
$mig$;

-- ─── contas_bancarias: código de compensação (0050.BANCO) ───────────────────────
ALTER TABLE public.contas_bancarias ADD COLUMN IF NOT EXISTS codigo_banco text;

DO $mig$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'contas_bancarias_codigo_banco_check') THEN
        ALTER TABLE public.contas_bancarias
            ADD CONSTRAINT contas_bancarias_codigo_banco_check
            CHECK (codigo_banco IS NULL OR codigo_banco ~ '^[0-9]{3}$');
    END IF;
END
$mig$;

-- ─── lcdpr_terceiros: registro 0045 (condôminos, arrendadores, parceiros, comodantes) ──
CREATE TABLE IF NOT EXISTS public.lcdpr_terceiros (
    id                uuid          NOT NULL DEFAULT gen_random_uuid(),
    tenant_id         uuid          NOT NULL,
    fazenda_id        uuid          NOT NULL,
    -- 1 condômino, 2 arrendador, 3 parceiro, 4 comodante, 5 outro
    tipo_contraparte  smallint      NOT NULL,
    cpf_cnpj          varchar(18)   NOT NULL,
    nome              text          NOT NULL,
    percentual        numeric(5,2)  NOT NULL,
    created_at        timestamptz   DEFAULT now(),
    CONSTRAINT lcdpr_terceiros_pkey PRIMARY KEY (id),
    CONSTRAINT lcdpr_terceiros_tipo_check CHECK (tipo_contraparte BETWEEN 1 AND 5),
    CONSTRAINT lcdpr_terceiros_percentual_check CHECK (percentual > 0 AND percentual <= 100),
    CONSTRAINT lcdpr_terceiros_tenant_id_fkey
        FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE,
    CONSTRAINT lcdpr_terceiros_fazenda_id_fkey
        FOREIGN KEY (fazenda_id) REFERENCES public.fazendas(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_lcdpr_terceiros_tenant ON public.lcdpr_terceiros (tenant_id);
CREATE INDEX IF NOT EXISTS idx_lcdpr_terceiros_fazenda ON public.lcdpr_terceiros (fazenda_id);

ALTER TABLE public.lcdpr_terceiros ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.lcdpr_terceiros TO authenticated;
GRANT ALL ON public.lcdpr_terceiros TO service_role;

-- Mesmas regras das demais tabelas do Financeiro/LCDPR (ver 20261207110000).
DROP POLICY IF EXISTS lcdpr_terceiros_select ON public.lcdpr_terceiros;
DROP POLICY IF EXISTS lcdpr_terceiros_insert ON public.lcdpr_terceiros;
DROP POLICY IF EXISTS lcdpr_terceiros_update ON public.lcdpr_terceiros;
DROP POLICY IF EXISTS lcdpr_terceiros_delete ON public.lcdpr_terceiros;

CREATE POLICY lcdpr_terceiros_select ON public.lcdpr_terceiros FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

CREATE POLICY lcdpr_terceiros_insert ON public.lcdpr_terceiros FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','write')));

CREATE POLICY lcdpr_terceiros_update ON public.lcdpr_terceiros FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','write')))
    WITH CHECK (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','write')));

CREATE POLICY lcdpr_terceiros_delete ON public.lcdpr_terceiros FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','delete')));

NOTIFY pgrst, 'reload schema';
