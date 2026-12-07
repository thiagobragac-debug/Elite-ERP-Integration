-- =============================================================================
-- LCDPR: versiona a tabela lcdpr_lancamentos (2026-12-09)
--
-- A tabela já existe no banco real (criada fora das migrations versionadas) e só aparecia
-- nos tipos gerados. Esta migration a descreve para que um ambiente novo (staging limpo,
-- restauração) nasça igual ao de produção. É IDEMPOTENTE: em produção não altera nada.
--
-- As colunas abaixo ESPELHAM o banco real (conferido por information_schema em 2026-12-09):
--   id, tenant_id, fazenda_id, unidade_id, ano_calendario, data_lancamento, cod_imovel,
--   cod_conta_bancaria, tipo, cod_natureza, descricao, cpf_cnpj_participante, nome_participante,
--   num_documento, valor, origem, origem_id, created_at.
-- Colunas novas (tipo_documento, tipo_lanc, índice anti-duplicidade) ficam na migration
-- 20261209110000_lcdpr_cadastro.sql.
--
-- RLS: mesmas policies de 20261207110000_financeiro_exige_permissao_no_servidor.sql
--   SELECT  -> tenant (ou SAAS_ADMIN);
--   INSERT/UPDATE -> fn_pode_modulo('financeiro','write') no próprio tenant;
--   DELETE  -> fn_pode_modulo('financeiro','delete') no próprio tenant.
-- (Em produção a tabela também tem GRANT para anon; aqui só se concede a authenticated e
--  service_role: as policies já são TO authenticated, então anon nunca enxerga linhas.)
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.lcdpr_lancamentos (
    id                      uuid          NOT NULL DEFAULT gen_random_uuid(),
    tenant_id               uuid,
    fazenda_id              uuid,
    unidade_id              uuid,
    ano_calendario          integer       NOT NULL,
    data_lancamento         date          NOT NULL,
    cod_imovel              text          NOT NULL,
    cod_conta_bancaria      text          DEFAULT '999',
    tipo                    text          NOT NULL,
    cod_natureza            text          NOT NULL,
    descricao               text,
    cpf_cnpj_participante   varchar(18),
    nome_participante       text,
    num_documento           text,
    valor                   numeric(15,2) NOT NULL DEFAULT 0,
    origem                  text          DEFAULT 'MANUAL',
    origem_id               uuid,
    created_at              timestamptz   DEFAULT now(),
    CONSTRAINT lcdpr_lancamentos_pkey PRIMARY KEY (id),
    CONSTRAINT lcdpr_lancamentos_tipo_check CHECK (tipo = ANY (ARRAY['R'::text, 'D'::text])),
    CONSTRAINT lcdpr_lancamentos_tenant_id_fkey
        FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE,
    CONSTRAINT lcdpr_lancamentos_fazenda_id_fkey
        FOREIGN KEY (fazenda_id) REFERENCES public.fazendas(id),
    CONSTRAINT lcdpr_lancamentos_unidade_id_fkey
        FOREIGN KEY (unidade_id) REFERENCES public.unidades(id)
);

CREATE INDEX IF NOT EXISTS idx_lcdpr_tenant_ano ON public.lcdpr_lancamentos (tenant_id, ano_calendario);
CREATE INDEX IF NOT EXISTS idx_lcdpr_fazenda ON public.lcdpr_lancamentos (fazenda_id);
CREATE INDEX IF NOT EXISTS idx_lcdpr_lancamentos_tenant_id ON public.lcdpr_lancamentos (tenant_id);

ALTER TABLE public.lcdpr_lancamentos ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.lcdpr_lancamentos TO authenticated;
GRANT ALL ON public.lcdpr_lancamentos TO service_role;

DROP POLICY IF EXISTS strict_global_tenant_isolation ON public.lcdpr_lancamentos;
DROP POLICY IF EXISTS lcdpr_lancamentos_tenant ON public.lcdpr_lancamentos;
DROP POLICY IF EXISTS lcdpr_lancamentos_select ON public.lcdpr_lancamentos;
DROP POLICY IF EXISTS lcdpr_lancamentos_insert ON public.lcdpr_lancamentos;
DROP POLICY IF EXISTS lcdpr_lancamentos_update ON public.lcdpr_lancamentos;
DROP POLICY IF EXISTS lcdpr_lancamentos_delete ON public.lcdpr_lancamentos;

CREATE POLICY lcdpr_lancamentos_select ON public.lcdpr_lancamentos FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

CREATE POLICY lcdpr_lancamentos_insert ON public.lcdpr_lancamentos FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','write')));

CREATE POLICY lcdpr_lancamentos_update ON public.lcdpr_lancamentos FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','write')))
    WITH CHECK (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','write')));

CREATE POLICY lcdpr_lancamentos_delete ON public.lcdpr_lancamentos FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('financeiro','delete')));

NOTIFY pgrst, 'reload schema';
