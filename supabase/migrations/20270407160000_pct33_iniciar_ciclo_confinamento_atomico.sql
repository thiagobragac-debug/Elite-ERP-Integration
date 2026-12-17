-- CONF-06: entrada no confinamento atômica. Função NOVA: grava o ciclo, a saída do pasto (pasto_movimentacoes)
-- e zera o pasto dos animais do lote na MESMA transação. Valida nome e lote duplicados no servidor.
DO $g$ BEGIN
  IF to_regprocedure('public.iniciar_ciclo_confinamento(uuid,jsonb,boolean)') IS NOT NULL THEN
    RAISE EXCEPTION 'iniciar_ciclo_confinamento já existe: conferir a definição viva antes de substituir';
  END IF;
END $g$;

CREATE FUNCTION public.iniciar_ciclo_confinamento(p_tenant_id uuid, p_dados jsonb, p_remover_do_pasto boolean DEFAULT false)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE
  v_fazenda uuid := nullif(p_dados->>'fazenda_id', '')::uuid;
  v_lote uuid := nullif(p_dados->>'lote_id', '')::uuid;
  v_nome text := btrim(coalesce(p_dados->>'nome_curral', ''));
  v_inicio date := coalesce(nullif(p_dados->>'data_inicio', '')::date, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
  v_id uuid; v_movidos int := 0; v_outro text;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_confinamento', 'write') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar entrada no confinamento.' USING ERRCODE = '42501';
  END IF;
  IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
    RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
  END IF;
  IF v_fazenda IS NULL OR NOT EXISTS (SELECT 1 FROM fazendas f WHERE f.id = v_fazenda AND f.tenant_id = p_tenant_id) THEN
    RAISE EXCEPTION 'Fazenda inválida para este cliente.';
  END IF;
  IF v_nome = '' THEN RAISE EXCEPTION 'Informe o nome do curral.'; END IF;
  IF v_lote IS NOT NULL AND NOT EXISTS (SELECT 1 FROM lotes l WHERE l.id = v_lote AND l.tenant_id = p_tenant_id) THEN
    RAISE EXCEPTION 'Lote inválido para este cliente.';
  END IF;

  IF EXISTS (SELECT 1 FROM confinamento c WHERE c.tenant_id = p_tenant_id AND c.fazenda_id = v_fazenda
              AND lower(c.nome_curral) = lower(v_nome) AND c.status <> 'archived' AND c.deleted_at IS NULL) THEN
    RAISE EXCEPTION 'Já existe um curral ativo com este nome nesta fazenda.';
  END IF;
  IF v_lote IS NOT NULL THEN
    SELECT c.nome_curral INTO v_outro FROM confinamento c
     WHERE c.tenant_id = p_tenant_id AND c.lote_id = v_lote AND c.status <> 'archived' AND c.deleted_at IS NULL LIMIT 1;
    IF v_outro IS NOT NULL THEN
      RAISE EXCEPTION 'Este lote já está confinado no curral "%".', v_outro;
    END IF;
  END IF;

  INSERT INTO confinamento (tenant_id, fazenda_id, nome_curral, capacidade_animais, peso_entrada, dof_alvo, data_inicio,
                            lote_id, categoria, gmd_projetado, observacoes, especie_id, aptidao_id)
  VALUES (p_tenant_id, v_fazenda, v_nome,
          nullif(p_dados->>'capacidade_animais', '')::int, nullif(p_dados->>'peso_entrada', '')::numeric,
          nullif(p_dados->>'dof_alvo', '')::int, v_inicio, v_lote, nullif(p_dados->>'categoria', ''),
          nullif(p_dados->>'gmd_projetado', '')::numeric, nullif(btrim(coalesce(p_dados->>'observacoes', '')), ''),
          'bovino', 'corte')
  RETURNING id INTO v_id;

  IF v_lote IS NOT NULL AND p_remover_do_pasto THEN
    INSERT INTO pasto_movimentacoes (tenant_id, fazenda_id, animal_id, pasto_origem_id, pasto_destino_id, data_saida, motivo, user_id)
    SELECT p_tenant_id, a.fazenda_id, a.id, a.pasto_id, NULL, v_inicio, 'Entrada em confinamento', auth.uid()
      FROM animais a
     WHERE a.tenant_id = p_tenant_id AND a.lote_id = v_lote AND a.deleted_at IS NULL
       AND a.status IN ('ATIVO', 'QUARENTENA') AND a.pasto_id IS NOT NULL;
    UPDATE animais a SET pasto_id = NULL
     WHERE a.tenant_id = p_tenant_id AND a.lote_id = v_lote AND a.deleted_at IS NULL
       AND a.status IN ('ATIVO', 'QUARENTENA') AND a.pasto_id IS NOT NULL;
    GET DIAGNOSTICS v_movidos = ROW_COUNT;
  END IF;

  RETURN jsonb_build_object('id', v_id, 'animais_removidos_do_pasto', v_movidos);
END
$fn$;

REVOKE ALL ON FUNCTION public.iniciar_ciclo_confinamento(uuid, jsonb, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.iniciar_ciclo_confinamento(uuid, jsonb, boolean) TO authenticated;
