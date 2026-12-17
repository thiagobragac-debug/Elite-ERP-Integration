-- PCT-35b / FIN-14: rateio entre lotes por critério (cabeça-dia, peso, cabeças, área) em vez de só percentual digitado.
-- Reescreve financeiro_ratear_titulo a partir da definição VIVA (md5 abaixo) com um 4º parâmetro opcional p_criterio
-- (guardado em titulos_rateio_lotes.criterio) e cria financeiro_sugerir_rateio (nova). Aplicar com supabase db query --linked -f.
-- Cenário: supabase/tests/cenario_pct35b_rateio.sql
DO $$
BEGIN
    IF md5(pg_get_functiondef('public.financeiro_ratear_titulo(text,uuid,jsonb)'::regprocedure)) <> 'c5f94bbdb03db802f68c1154b2e0f3a7' THEN
        RAISE EXCEPTION 'financeiro_ratear_titulo mudou no banco desde a leitura (md5 esperado c5f94bbd...): refazer a partir da definição viva.';
    END IF;
END $$;

ALTER TABLE public.titulos_rateio_lotes ADD COLUMN IF NOT EXISTS criterio text;
ALTER TABLE public.titulos_rateio_lotes DROP CONSTRAINT IF EXISTS titulos_rateio_lotes_criterio_valido;
ALTER TABLE public.titulos_rateio_lotes ADD CONSTRAINT titulos_rateio_lotes_criterio_valido
    CHECK (criterio IS NULL OR criterio IN ('MANUAL', 'CABECA_DIA', 'PESO', 'CABECAS', 'AREA'));

-- Sugestão: lote, base e percentual (3 casas; a diferença de arredondamento vai para o maior lote).
CREATE OR REPLACE FUNCTION public.financeiro_sugerir_rateio(p_fazenda uuid, p_inicio date, p_fim date, p_criterio text)
 RETURNS TABLE(lote_id uuid, lote_nome text, base numeric, percentual numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_t uuid := auth_helpers.get_tenant_efetivo();
    v_c text := upper(COALESCE(p_criterio, ''));
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF v_c NOT IN ('CABECA_DIA', 'PESO', 'CABECAS', 'AREA') THEN
        RAISE EXCEPTION 'Critério inválido: use cabeça-dia, peso, cabeças ou área.' USING ERRCODE = '22023';
    END IF;
    IF v_c = 'CABECA_DIA' AND (p_inicio IS NULL OR p_fim IS NULL OR p_fim < p_inicio OR p_fim - p_inicio > 400) THEN
        RAISE EXCEPTION 'Informe o período (até 400 dias) para ratear por cabeça-dia.' USING ERRCODE = '22023';
    END IF;
    p_fazenda := auth_helpers.fazenda_efetiva(p_fazenda);

    RETURN QUERY
    WITH b AS (
        SELECT l.id AS lid, l.nome AS lnome,
               CASE v_c
                   WHEN 'CABECA_DIA' THEN COALESCE((
                        SELECT sum(GREATEST(0, LEAST(e.fim, p_fim) - GREATEST(e.ini, p_inicio) + 1))
                          FROM public.vw_frota_estadias_lote e
                         WHERE e.tenant_id = v_t AND e.lote_id = l.id AND e.ini <= p_fim AND e.fim >= p_inicio), 0)
                   WHEN 'PESO' THEN COALESCE((
                        SELECT sum(a.peso_atual) FROM public.animais a
                         WHERE a.tenant_id = v_t AND a.lote_id = l.id AND a.deleted_at IS NULL AND a.baixa_data IS NULL AND a.status IN ('ATIVO', 'QUARENTENA')), 0)
                   WHEN 'CABECAS' THEN COALESCE((
                        SELECT count(*) FROM public.animais a
                         WHERE a.tenant_id = v_t AND a.lote_id = l.id AND a.deleted_at IS NULL AND a.baixa_data IS NULL AND a.status IN ('ATIVO', 'QUARENTENA')), 0)
                   ELSE COALESCE((SELECT ps.area FROM public.pastos ps WHERE ps.id = l.pasto_id), 0)
               END::numeric AS base
          FROM public.lotes l
         WHERE l.tenant_id = v_t AND l.deleted_at IS NULL AND (p_fazenda IS NULL OR l.fazenda_id = p_fazenda)
    ), pos AS (
        SELECT * FROM b WHERE b.base > 0
    ), tot AS (
        SELECT sum(pos.base) AS t FROM pos
    ), pct AS (
        SELECT p.lid, p.lnome, p.base, round(p.base / NULLIF(t.t, 0) * 100, 3) AS pc,
               row_number() OVER (ORDER BY p.base DESC, p.lid) AS rk
          FROM pos p CROSS JOIN tot t
    )
    SELECT x.lid, x.lnome, x.base,
           x.pc + CASE WHEN x.rk = 1 THEN 100 - (SELECT sum(pc) FROM pct) ELSE 0 END
      FROM pct x ORDER BY x.base DESC, x.lnome;
END
$function$;
REVOKE ALL ON FUNCTION public.financeiro_sugerir_rateio(uuid, date, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_sugerir_rateio(uuid, date, date, text) TO authenticated, service_role;

-- Ratear: mesma regra de antes + critério usado (opcional).
DROP FUNCTION IF EXISTS public.financeiro_ratear_titulo(text, uuid, jsonb);
CREATE OR REPLACE FUNCTION public.financeiro_ratear_titulo(p_tipo text, p_id uuid, p_rateio jsonb, p_criterio text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_tipo   text := upper(COALESCE(p_tipo, ''));
    v_crit   text := NULLIF(upper(btrim(COALESCE(p_criterio, ''))), '');
    v_soma   numeric;
    v_n      int;
    v_ok     boolean;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ratear lançamentos.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('PAGAR', 'RECEBER') THEN RAISE EXCEPTION 'Tipo inválido.' USING ERRCODE = '22023'; END IF;
    IF v_crit IS NOT NULL AND v_crit NOT IN ('MANUAL', 'CABECA_DIA', 'PESO', 'CABECAS', 'AREA') THEN
        RAISE EXCEPTION 'Critério de rateio inválido.' USING ERRCODE = '22023';
    END IF;
    IF v_tipo = 'PAGAR' THEN
        SELECT EXISTS (SELECT 1 FROM public.contas_pagar WHERE id = p_id AND tenant_id = v_tenant AND status <> 'CANCELADO') INTO v_ok;
    ELSE
        SELECT EXISTS (SELECT 1 FROM public.contas_receber WHERE id = p_id AND tenant_id = v_tenant AND status <> 'CANCELADO') INTO v_ok;
    END IF;
    IF NOT v_ok THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '23503'; END IF;
    IF p_rateio IS NULL OR jsonb_typeof(p_rateio) <> 'array' THEN
        RAISE EXCEPTION 'Informe o rateio.' USING ERRCODE = '22023';
    END IF;
    v_n := jsonb_array_length(p_rateio);
    -- PCT-16 (INT-14): título que já vira custo por outro caminho não pode ser rateado (contaria duas vezes)
    IF v_tipo = 'PAGAR' AND v_n > 0 AND NOT public.fn_titulo_rateavel(p_id) THEN
        RAISE EXCEPTION 'TITULO_JA_E_CUSTO: este título já entra no custo do lote por outro caminho (compra de animais, consumo de estoque, máquina ou frete) e não pode ser rateado.'
            USING ERRCODE = '22023';
    END IF;
    IF v_n > 30 THEN RAISE EXCEPTION 'Rateie entre no máximo 30 lotes.' USING ERRCODE = '22023'; END IF;

    DELETE FROM public.titulos_rateio_lotes WHERE tenant_id = v_tenant AND titulo_tipo = v_tipo AND titulo_id = p_id;
    IF v_n = 0 THEN
        RETURN jsonb_build_object('rateio', 0);
    END IF;
    SELECT COALESCE(sum((x->>'percentual')::numeric), 0) INTO v_soma FROM jsonb_array_elements(p_rateio) x;
    IF abs(v_soma - 100) > 0.001 THEN
        RAISE EXCEPTION 'Os percentuais somam % e devem somar 100.', round(v_soma, 3) USING ERRCODE = '22023';
    END IF;
    IF EXISTS (SELECT 1 FROM jsonb_array_elements(p_rateio) x
                WHERE NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = (x->>'lote_id')::uuid AND l.tenant_id = v_tenant)) THEN
        RAISE EXCEPTION 'Algum lote do rateio é inválido.' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.titulos_rateio_lotes (tenant_id, titulo_tipo, titulo_id, lote_id, percentual, criterio)
    SELECT v_tenant, v_tipo, p_id, (x->>'lote_id')::uuid, (x->>'percentual')::numeric, COALESCE(v_crit, 'MANUAL') FROM jsonb_array_elements(p_rateio) x;
    -- com rateio, o lote único do título deixa de valer (senão o custo contaria duas vezes)
    IF v_tipo = 'PAGAR' THEN UPDATE public.contas_pagar SET lote_id = NULL WHERE id = p_id AND tenant_id = v_tenant;
    ELSE UPDATE public.contas_receber SET lote_id = NULL WHERE id = p_id AND tenant_id = v_tenant; END IF;
    RETURN jsonb_build_object('rateio', v_n, 'criterio', COALESCE(v_crit, 'MANUAL'));
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_ratear_titulo(text, uuid, jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_ratear_titulo(text, uuid, jsonb, text) TO authenticated, service_role;
