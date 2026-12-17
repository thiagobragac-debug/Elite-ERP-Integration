-- CONF-08: "Ficha do ciclo" do curral. Função nova (não substitui nada), só leitura.
-- Devolve o cabeçalho do ciclo, o custo de alimentação apurado no período e os eventos em ordem de data:
-- tratos do lote, pesagens (média por dia), mortes, movimentações de saída/entrada do lote (embarques, trocas de lote).
DO $g$ BEGIN
  IF to_regprocedure('public.get_confinamento_ficha(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'get_confinamento_ficha já existe: conferir a definição viva antes de substituir';
  END IF;
END $g$;

CREATE FUNCTION public.get_confinamento_ficha(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $fn$
DECLARE
  c record;
  v_ini date; v_fim date;
  v_eventos jsonb; v_custo numeric; v_trat int; v_kg numeric;
BEGIN
  SELECT * INTO c FROM confinamento WHERE id = p_id AND deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Curral não encontrado.'; END IF;
  IF auth.uid() IS NOT NULL THEN
    IF NOT auth_helpers.pode_acessar_tenant(c.tenant_id) THEN
      RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN
      RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o confinamento.' USING ERRCODE = '42501';
    END IF;
  END IF;
  v_ini := c.data_inicio;
  v_fim := coalesce(c.data_fim, (now() AT TIME ZONE 'America/Sao_Paulo')::date);

  SELECT coalesce(sum(t.valor_total), 0), count(*), coalesce(sum(t.fornecido_kg), 0)
    INTO v_custo, v_trat, v_kg
    FROM tratos t
   WHERE t.tenant_id = c.tenant_id AND t.lote_id = c.lote_id AND t.data BETWEEN v_ini AND v_fim;

  SELECT coalesce(jsonb_agg(e ORDER BY e->>'data', e->>'ordem'), '[]'::jsonb) INTO v_eventos FROM (
    SELECT jsonb_build_object('data', t.data, 'ordem', '2', 'tipo', 'trato',
             'titulo', 'Trato' || coalesce(' ' || t.numero_trato || '/' || t.tratos_no_dia, ''),
             'detalhe', round(coalesce(t.fornecido_kg, 0), 1) || ' kg fornecidos',
             'valor', round(coalesce(t.valor_total, 0), 2)) AS e
      FROM tratos t WHERE t.tenant_id = c.tenant_id AND t.lote_id = c.lote_id AND t.data BETWEEN v_ini AND v_fim
    UNION ALL
    SELECT jsonb_build_object('data', p.data_pesagem, 'ordem', '3', 'tipo', 'pesagem', 'titulo', 'Pesagem',
             'detalhe', count(*) || ' animais, média ' || round(avg(p.peso), 1) || ' kg', 'valor', round(avg(p.peso), 1))
      FROM pesagens p JOIN animais a ON a.id = p.animal_id
     WHERE p.tenant_id = c.tenant_id AND p.deleted_at IS NULL AND a.lote_id = c.lote_id AND p.data_pesagem BETWEEN v_ini AND v_fim
     GROUP BY p.data_pesagem
    UNION ALL
    SELECT jsonb_build_object('data', a.baixa_data, 'ordem', '4', 'tipo', 'morte', 'titulo', 'Morte',
             'detalhe', coalesce(a.brinco, left(a.id::text, 8)) || coalesce(' — ' || a.baixa_causa, ''), 'valor', null)
      FROM animais a
     WHERE a.tenant_id = c.tenant_id AND a.lote_id = c.lote_id AND a.status = 'MORTO' AND a.baixa_data BETWEEN v_ini AND v_fim
    UNION ALL
    SELECT jsonb_build_object('data', (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date, 'ordem', '5', 'tipo', 'movimentacao',
             'titulo', CASE WHEN h.lote_destino_id = c.lote_id THEN 'Entrada no lote' ELSE 'Saída do lote' END,
             'detalhe', count(*) || ' animais — ' || coalesce(h.motivo, 'movimentação'), 'valor', null)
      FROM historico_movimentacao_animal h
     WHERE h.tenant_id = c.tenant_id AND (h.lote_origem_id = c.lote_id OR h.lote_destino_id = c.lote_id)
       AND (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date BETWEEN v_ini AND v_fim
     GROUP BY (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date, h.motivo, (h.lote_destino_id = c.lote_id)
  ) q;

  RETURN jsonb_build_object(
    'curral', c.nome_curral, 'status', c.status, 'data_inicio', c.data_inicio, 'data_fim', c.data_fim,
    'dias', greatest(0, v_fim - v_ini), 'dof_alvo', c.dof_alvo,
    'cabecas_entrada', c.cabecas_entrada, 'cabecas_saida', c.cabecas_saida, 'mortes', c.mortes,
    'peso_entrada', c.peso_entrada, 'peso_final', c.peso_final, 'gmd_realizado', c.gmd_realizado,
    'custo_alimentacao', round(v_custo, 2), 'tratos', v_trat, 'kg_fornecidos', round(v_kg, 1),
    'eventos', v_eventos);
END
$fn$;

REVOKE ALL ON FUNCTION public.get_confinamento_ficha(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_confinamento_ficha(uuid) TO authenticated;
