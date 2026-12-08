-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — fechamento da bomba interna: medidor da bomba × baixa do estoque
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: o diesel do tanque da fazenda saía pelo abastecimento lançado, mas ninguém comparava com
-- o que a bomba realmente bombeou. Diesel que sai sem lançamento (ou lançamento a mais) só
-- aparecia no inventário, tarde e sem rastro de quando começou.
--
-- Como funciona:
--   * a cada fechamento o responsável informa o tanque (depósito), o período e a leitura do
--     medidor da bomba no início e no fim; litros da bomba = final − inicial.
--   * litros do estoque = soma das saídas de abastecimento (movimentacoes_estoque tipo SAIDA com
--     observacao 'abastecimento_id:...') daquele tanque no período, menos as que foram estornadas.
--   * diferença = bomba − estoque. Tolerância de 2% dos litros da bomba:
--       OK; SAIDA_SEM_LANCAMENTO (bomba bombeou mais do que foi lançado: diesel saiu sem registro);
--       LANCADO_A_MAIS (lançaram mais do que a bomba mediu: lançamento errado ou bomba descalibrada).
--   * períodos do mesmo tanque não se sobrepõem; leitura final não pode ser menor que a inicial;
--     o tanque precisa ser do mesmo cliente; período não termina no futuro.
-- Escrita exige 'frota' write; exclusão exige 'frota' delete. Idempotente. Não apaga dados.

CREATE TABLE IF NOT EXISTS public.frota_bomba_fechamentos (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid REFERENCES public.fazendas(id),
    deposito_id uuid NOT NULL REFERENCES public.depositos(id),
    data_inicio date NOT NULL,
    data_fim date NOT NULL,
    leitura_inicial numeric NOT NULL CHECK (leitura_inicial >= 0),
    leitura_final numeric NOT NULL CHECK (leitura_final >= 0),
    observacao text,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid(),
    CONSTRAINT ck_frota_bomba_periodo CHECK (data_fim >= data_inicio),
    CONSTRAINT ck_frota_bomba_leitura CHECK (leitura_final >= leitura_inicial)
);

CREATE INDEX IF NOT EXISTS idx_frota_bomba_tenant ON public.frota_bomba_fechamentos (tenant_id, deposito_id, data_inicio);

COMMENT ON TABLE public.frota_bomba_fechamentos IS 'Fechamento da bomba interna de combustível: leitura do medidor contra a baixa do estoque.';

ALTER TABLE public.frota_bomba_fechamentos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS frota_bomba_select ON public.frota_bomba_fechamentos;
CREATE POLICY frota_bomba_select ON public.frota_bomba_fechamentos FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP POLICY IF EXISTS frota_bomba_insert ON public.frota_bomba_fechamentos;
CREATE POLICY frota_bomba_insert ON public.frota_bomba_fechamentos FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_bomba_update ON public.frota_bomba_fechamentos;
CREATE POLICY frota_bomba_update ON public.frota_bomba_fechamentos FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_bomba_delete ON public.frota_bomba_fechamentos;
CREATE POLICY frota_bomba_delete ON public.frota_bomba_fechamentos FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'delete')));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.frota_bomba_fechamentos TO authenticated;
GRANT ALL ON public.frota_bomba_fechamentos TO service_role;

CREATE OR REPLACE FUNCTION public.fn_frota_bomba_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.depositos d WHERE d.id = NEW.deposito_id AND d.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Tanque inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF NEW.data_fim > v_hoje THEN
        RAISE EXCEPTION 'O período não pode terminar no futuro (%).', to_char(NEW.data_fim, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM public.frota_bomba_fechamentos f
                WHERE f.deposito_id = NEW.deposito_id AND f.tenant_id = NEW.tenant_id
                  AND f.id IS DISTINCT FROM NEW.id
                  AND daterange(f.data_inicio, f.data_fim, '[]') && daterange(NEW.data_inicio, NEW.data_fim, '[]')) THEN
        RAISE EXCEPTION 'Já existe fechamento deste tanque que se sobrepõe a %–%.',
            to_char(NEW.data_inicio, 'DD/MM/YYYY'), to_char(NEW.data_fim, 'DD/MM/YYYY') USING ERRCODE = '23P01';
    END IF;
    NEW.observacao := NULLIF(btrim(COALESCE(NEW.observacao, '')), '');
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_bomba_valida ON public.frota_bomba_fechamentos;
CREATE TRIGGER tg_frota_bomba_valida
    BEFORE INSERT OR UPDATE ON public.frota_bomba_fechamentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_bomba_valida();

DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_bomba_fechamentos;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_bomba_fechamentos
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

CREATE OR REPLACE VIEW public.vw_frota_bomba_fechamento
WITH (security_invoker = true) AS
WITH base AS (
    SELECT f.*,
           d.nome AS deposito_nome,
           f.leitura_final - f.leitura_inicial AS litros_bomba,
           COALESCE((
               SELECT sum(m.quantidade)
                 FROM public.movimentacoes_estoque m
                WHERE m.tenant_id = f.tenant_id
                  AND m.deposito_id = f.deposito_id
                  AND m.tipo IN ('SAIDA', 'out')
                  AND m.deleted_at IS NULL
                  AND m.observacao LIKE 'abastecimento_id:%'
                  AND m.data_movimentacao::date BETWEEN f.data_inicio AND f.data_fim
                  AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                                   WHERE e.tenant_id = m.tenant_id AND e.observacao = 'estorno_de:' || m.id::text)
           ), 0) AS litros_estoque
      FROM public.frota_bomba_fechamentos f
      JOIN public.depositos d ON d.id = f.deposito_id
)
SELECT b.*,
       round(b.litros_bomba - b.litros_estoque, 2) AS diferenca,
       CASE WHEN b.litros_bomba > 0 THEN round(100 * (b.litros_bomba - b.litros_estoque) / b.litros_bomba, 1) END AS diferenca_pct,
       CASE WHEN abs(b.litros_bomba - b.litros_estoque) <= 0.02 * greatest(b.litros_bomba, b.litros_estoque) THEN 'OK'
            WHEN b.litros_bomba > b.litros_estoque THEN 'SAIDA_SEM_LANCAMENTO'
            ELSE 'LANCADO_A_MAIS' END AS situacao
  FROM base b;

GRANT SELECT ON public.vw_frota_bomba_fechamento TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
