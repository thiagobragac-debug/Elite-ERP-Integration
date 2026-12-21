-- BOV-B-13: faixa de aplicação do produto (sexo, idade e vedação em fêmea prenha). O servidor aponta os animais
-- do alvo que ficam fora da faixa; o formulário de manejo mostra a lista e só grava com confirmação.
ALTER TABLE public.produtos
  ADD COLUMN IF NOT EXISTS faixa_sexo text,
  ADD COLUMN IF NOT EXISTS faixa_idade_min_meses integer,
  ADD COLUMN IF NOT EXISTS faixa_idade_max_meses integer,
  ADD COLUMN IF NOT EXISTS nao_aplicar_prenhe boolean NOT NULL DEFAULT false;
ALTER TABLE public.produtos DROP CONSTRAINT IF EXISTS produtos_faixa_aplicacao_chk;
ALTER TABLE public.produtos ADD CONSTRAINT produtos_faixa_aplicacao_chk CHECK (
  (faixa_sexo IS NULL OR faixa_sexo IN ('M', 'F'))
  AND (faixa_idade_min_meses IS NULL OR faixa_idade_min_meses >= 0)
  AND (faixa_idade_max_meses IS NULL OR faixa_idade_max_meses >= 0)
  AND (faixa_idade_min_meses IS NULL OR faixa_idade_max_meses IS NULL OR faixa_idade_min_meses <= faixa_idade_max_meses));

CREATE OR REPLACE FUNCTION public.sanidade_excecoes_faixa(p_produto_ids uuid[], p_animal_id uuid DEFAULT NULL, p_lote_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_total int; v_lista jsonb;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'read') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a sanidade.' USING ERRCODE = '42501';
  END IF;
  IF v_tenant IS NULL OR p_produto_ids IS NULL OR cardinality(p_produto_ids) = 0 THEN
    RETURN jsonb_build_object('total', 0, 'itens', '[]'::jsonb);
  END IF;
  WITH exc AS (
    SELECT p.nome AS produto, a.brinco,
           CASE
             WHEN p.faixa_sexo IS NOT NULL AND upper(coalesce(a.sexo, '')) NOT LIKE p.faixa_sexo || '%'
               THEN 'sexo fora da faixa (' || CASE p.faixa_sexo WHEN 'M' THEN 'só machos' ELSE 'só fêmeas' END || ')'
             WHEN p.faixa_idade_min_meses IS NOT NULL AND m.meses IS NOT NULL AND m.meses < p.faixa_idade_min_meses
               THEN 'abaixo da idade mínima (' || p.faixa_idade_min_meses || ' meses; tem ' || m.meses || ')'
             WHEN p.faixa_idade_max_meses IS NOT NULL AND m.meses IS NOT NULL AND m.meses > p.faixa_idade_max_meses
               THEN 'acima da idade máxima (' || p.faixa_idade_max_meses || ' meses; tem ' || m.meses || ')'
             WHEN p.nao_aplicar_prenhe AND a.situacao_reprodutiva = 'PRENHA' THEN 'fêmea prenha (produto vedado em prenhes)'
           END AS motivo
      FROM public.produtos p
      JOIN public.animais a ON a.tenant_id = v_tenant AND a.deleted_at IS NULL
      CROSS JOIN LATERAL (SELECT CASE WHEN a.data_nascimento IS NULL THEN NULL
                                 ELSE (extract(year FROM age(public.fn_hoje(), a.data_nascimento)) * 12
                                     + extract(month FROM age(public.fn_hoje(), a.data_nascimento)))::int END AS meses) m
     WHERE p.id = ANY (p_produto_ids) AND p.tenant_id = v_tenant
       AND ((p_animal_id IS NOT NULL AND a.id = p_animal_id)
            OR (p_animal_id IS NULL AND p_lote_id IS NOT NULL AND a.lote_id = p_lote_id AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA')))
  ), f AS (SELECT * FROM exc WHERE motivo IS NOT NULL)
  SELECT (SELECT count(*) FROM f),
         coalesce((SELECT jsonb_agg(jsonb_build_object('produto', produto, 'brinco', brinco, 'motivo', motivo))
                     FROM (SELECT * FROM f ORDER BY produto, brinco LIMIT 50) x), '[]'::jsonb)
    INTO v_total, v_lista;
  RETURN jsonb_build_object('total', v_total, 'itens', v_lista);
END $function$;
REVOKE ALL ON FUNCTION public.sanidade_excecoes_faixa(uuid[], uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sanidade_excecoes_faixa(uuid[], uuid, uuid) TO authenticated;
