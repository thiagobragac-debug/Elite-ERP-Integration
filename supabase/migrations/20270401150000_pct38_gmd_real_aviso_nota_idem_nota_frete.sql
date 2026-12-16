-- PCT-38 2a rodada, decisoes do dono: INT-28 (GMD real), INT-22 (so AVISAR) e INT-20 (idempotencia em nota de saida e frete).
--  * INT-28: financeiro_projecao_vendas usa o GMD REAL do lote (calculate_lotes_gmd, das pesagens); sem pesagem cai no GMD-alvo,
--    depois no padrao 0,8. Nova coluna gmd_fonte ('real'|'alvo'|'padrao') -> DROP + CREATE.
--  * INT-22: registrar_nota_saida_idem compara o valor da nota com a base do acerto do romaneio (bruto + bonificacoes, a mesma base do
--    Funrural; sem acerto ainda, o valor estimado) e REGISTRA a divergencia em notas_saida.divergencia_acerto (sem bloquear), devolvendo
--    aviso_divergencia {valor_nota, base_acerto, base_origem, diferenca}. Tolerancia R$ 0,05.
--  * INT-20: registrar_nota_saida_idem(chave, nota, itens, titulos) e frota_frete_salvar_idem(chave, p). Mesmo padrao de
--    registrar_adiantamento_idem (fn_idem_executar). registrar_nota_saida e frota_frete_salvar NAO sao alteradas (donos: PCT-35/PCT-36).
-- Funcoes alteradas recriadas por inteiro da definicao viva; guarda md5. Depende de 20270401120000 (fn_idem_executar).
BEGIN;

ALTER TABLE public.notas_saida ADD COLUMN IF NOT EXISTS divergencia_acerto numeric;
COMMENT ON COLUMN public.notas_saida.divergencia_acerto IS 'PCT-38/INT-22: valor da nota menos (bruto + bonificacoes) do acerto do romaneio (ou o estimado, se ainda nao ha acerto); so quando passa de R$ 0,05. Apenas aviso.';

DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.financeiro_projecao_vendas(uuid)'::regprocedure)) <> '0d51acad8e0d829aca7361614efbedee' THEN
    RAISE EXCEPTION 'PCT38: o corpo vivo de financeiro_projecao_vendas mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;
DROP FUNCTION public.financeiro_projecao_vendas(uuid);

CREATE OR REPLACE FUNCTION public.financeiro_projecao_vendas(p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(lote_id uuid, lote_nome text, fazenda_id uuid, data_prevista date, cabecas bigint, peso_atual_medio numeric, peso_projetado numeric, arrobas numeric, preco_arroba numeric, valor_previsto numeric, gmd_usado numeric, gmd_do_lote boolean, data_do_lote boolean, preco_fonte text, gmd_fonte text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN /*pct05-fazenda*/ p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);

    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o Financeiro.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    WITH base AS (
        SELECT l.id, l.nome, l.fazenda_id AS faz, l.data_fim_prevista,
               count(a.id) cab, avg(a.peso_atual) pm,
               l.gmd_alvo galvo,
               COALESCE(l.peso_alvo, NULLIF(f.configuracoes->'pecuaria'->>'pesoBoiGordo', '')::numeric, f.peso_meta_abate, 500) meta,
               public.fn_pecuaria_parametro(v_tenant, 'rendimentoCarcaca', 40, 65, COALESCE(f.rendimento_carcaca, 52), f.id) rend, f.valor_arroba_venda preco
          FROM public.lotes l
          JOIN public.fazendas f ON f.id = l.fazenda_id
          JOIN public.animais a ON a.lote_id = l.id AND a.deleted_at IS NULL AND public.fn_no_rebanho(a.status) AND COALESCE(a.peso_atual, 0) > 0
         WHERE l.tenant_id = v_tenant AND l.deleted_at IS NULL
           AND (p_fazenda_id IS NULL OR l.fazenda_id = p_fazenda_id)
           AND (COALESCE(l.finalidade, '') ILIKE '%corte%' OR COALESCE(l.finalidade, '') ILIKE '%engorda%')
         GROUP BY f.id, l.id, l.nome, l.fazenda_id, l.data_fim_prevista, l.gmd_alvo, l.peso_alvo, f.configuracoes, f.peso_meta_abate, f.rendimento_carcaca, f.valor_arroba_venda
    ), calc AS (
        SELECT b.*, COALESCE(rg.g, b.galvo, 0.8) AS gmd, (rg.g IS NOT NULL OR b.galvo IS NOT NULL) AS gmd_lote,
               CASE WHEN rg.g IS NOT NULL THEN 'real' WHEN b.galvo IS NOT NULL THEN 'alvo' ELSE 'padrao' END AS gmd_fonte,
               COALESCE(b.preco, cot.v) AS preco_final,
               CASE WHEN b.preco IS NOT NULL THEN 'fazenda' WHEN cot.v IS NOT NULL THEN 'mercado' END AS fonte,
               COALESCE(b.data_fim_prevista,
                             v_hoje + least(540, greatest(0, ceil((b.meta - b.pm) / NULLIF(COALESCE(rg.g, b.galvo, 0.8), 0))))::int) AS dt
          FROM base b
          LEFT JOIN LATERAL (SELECT g.gmd AS g FROM public.calculate_lotes_gmd(v_tenant, ARRAY[b.id]) g WHERE g.gmd IS NOT NULL AND g.gmd > 0) rg ON true
          LEFT JOIN LATERAL (SELECT q.value AS v FROM public.market_quotes q WHERE q.indicator = 'boi_gordo_cepea' ORDER BY q.date DESC LIMIT 1) cot ON true
    )
    SELECT c.id, c.nome, c.faz, greatest(c.dt, v_hoje), c.cab, round(c.pm, 1),
           round(least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))), 1),
           round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15, 1),
           c.preco_final,
           CASE WHEN c.preco_final IS NOT NULL THEN round(c.cab * least(c.meta, c.pm + c.gmd * greatest(0, (c.dt - v_hoje))) * c.rend / 100 / 15 * c.preco_final, 2) END,
           c.gmd, c.gmd_lote, (c.data_fim_prevista IS NOT NULL), c.fonte, c.gmd_fonte
      FROM calc c ORDER BY 4;
END $function$;
REVOKE ALL ON FUNCTION public.financeiro_projecao_vendas(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_projecao_vendas(uuid) TO authenticated, service_role;

-- guarda: as funcoes que os invólucros chamam nao podem ter mudado de forma
DO $g$ BEGIN
  IF md5(pg_get_functiondef('public.registrar_nota_saida(jsonb,jsonb,jsonb)'::regprocedure)) <> 'c3e3aa6548ca3128fd8f8741db61f4f7' THEN
    RAISE EXCEPTION 'PCT38: registrar_nota_saida mudou desde a leitura; releia a definicao viva.';
  END IF;
  IF md5(pg_get_functiondef('public.frota_frete_salvar(jsonb)'::regprocedure)) <> '8de034ae26b7a538f4c999bd352e92d6' THEN
    RAISE EXCEPTION 'PCT38: frota_frete_salvar mudou desde a leitura; releia a definicao viva.';
  END IF;
END $g$;

CREATE OR REPLACE FUNCTION public.registrar_nota_saida_idem(p_chave text, p_nota jsonb, p_itens jsonb DEFAULT '[]'::jsonb, p_titulos jsonb DEFAULT '[]'::jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_dup jsonb; v_out jsonb; v_id uuid; v_rom uuid;
    v_nota numeric; v_base numeric; v_origem text; v_dif numeric;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    v_dup := public.fn_idem_executar(p_chave, 'registrar_nota_saida', v_tenant);
    IF v_dup IS NOT NULL THEN RETURN v_dup; END IF;

    v_out := public.registrar_nota_saida(p_nota, p_itens, p_titulos);

    -- INT-22: so avisa (a nota do produtor sai pelo valor da venda; o liquido so aparece no acerto)
    v_id := (v_out->>'id')::uuid;
    v_rom := nullif(p_nota->>'romaneio_id', '')::uuid;
    IF v_rom IS NOT NULL THEN
        SELECT n.valor_total INTO v_nota FROM public.notas_saida n WHERE n.id = v_id AND n.tenant_id = v_tenant;
        SELECT CASE WHEN coalesce(r.valor_bruto, 0) > 0 THEN coalesce(r.valor_bruto, 0) + coalesce(r.valor_bonificacoes, 0) ELSE coalesce(r.valor_estimado, 0) END,
               CASE WHEN coalesce(r.valor_bruto, 0) > 0 THEN 'acerto' ELSE 'estimado' END
          INTO v_base, v_origem FROM public.romaneios r WHERE r.id = v_rom AND r.tenant_id = v_tenant;
        IF v_base IS NOT NULL AND v_base > 0 AND v_nota IS NOT NULL THEN
            v_dif := round(v_nota - v_base, 2);
            IF abs(v_dif) > 0.05 THEN
                UPDATE public.notas_saida SET divergencia_acerto = v_dif WHERE id = v_id AND tenant_id = v_tenant;
                v_out := v_out || jsonb_build_object('aviso_divergencia', jsonb_build_object(
                    'valor_nota', v_nota, 'base_acerto', round(v_base, 2), 'base_origem', v_origem, 'diferenca', v_dif));
            END IF;
        END IF;
    END IF;

    UPDATE public.operacao_idempotencia SET resultado = v_out WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_out || jsonb_build_object('duplicado', false);
END $$;
REVOKE ALL ON FUNCTION public.registrar_nota_saida_idem(text, jsonb, jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_nota_saida_idem(text, jsonb, jsonb, jsonb) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.frota_frete_salvar_idem(p_chave text, p jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo(); v_dup jsonb; v_id uuid;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    v_dup := public.fn_idem_executar(p_chave, 'frota_frete_salvar', v_tenant);
    IF v_dup IS NOT NULL THEN RETURN (v_dup->>'id')::uuid; END IF;
    v_id := public.frota_frete_salvar(p);
    UPDATE public.operacao_idempotencia SET resultado = jsonb_build_object('id', v_id) WHERE tenant_id = v_tenant AND chave = p_chave;
    RETURN v_id;
END $$;
REVOKE ALL ON FUNCTION public.frota_frete_salvar_idem(text, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.frota_frete_salvar_idem(text, jsonb) TO authenticated, service_role;

COMMIT;
