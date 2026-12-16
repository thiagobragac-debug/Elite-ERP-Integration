-- PCT-31 / REB-28: a linha do tempo do animal não mostra mais evento excluído e passa a contar a vida
-- inteira: entrada, troca de lote, troca de pasto, baixa e a sanidade aplicada por lote.
-- Parte da definição VIVA da view animal_events_timeline (conferida em 15/12/2026, incluindo a
-- mudança de título do PCT-20e). Mantém security_invoker = true; sem leitura para anon.
CREATE OR REPLACE VIEW public.animal_events_timeline
WITH (security_invoker = true) AS
 SELECT p.id AS event_id,
    p.animal_id,
    p.tenant_id,
    p.fazenda_id,
    'PESAGEM'::text AS event_type,
    ('Pesagem: '::text || p.peso) || ' kg'::text AS title,
    p.data_pesagem AS event_date,
    p.observacao AS description,
    p.created_at
   FROM pesagens p
  WHERE p.deleted_at IS NULL
UNION ALL
 SELECT s.id AS event_id,
    s.animal_id,
    s.tenant_id,
    s.fazenda_id,
    'SANIDADE'::text AS event_type,
    'Sanidade: '::text || COALESCE(NULLIF(btrim(s.produto), ''::text), NULLIF(btrim(s.titulo), ''::text), 'Manejo Sanitário'::text) AS title,
    s.data_manejo AS event_date,
    s.observacao AS description,
    s.created_at
   FROM sanidade s
  WHERE s.animal_id IS NOT NULL AND s.deleted_at IS NULL
UNION ALL
 -- manejo aplicado ao lote: o animal entra pela tabela sanidade_animais
 SELECT sa.id AS event_id,
    sa.animal_id,
    sa.tenant_id,
    s.fazenda_id,
    'SANIDADE'::text AS event_type,
    'Sanidade: '::text || COALESCE(NULLIF(btrim(s.produto), ''::text), NULLIF(btrim(s.titulo), ''::text), 'Manejo Sanitário'::text) AS title,
    COALESCE(sa.data_aplicacao, s.data_manejo) AS event_date,
    s.observacao AS description,
    sa.created_at
   FROM sanidade_animais sa
   JOIN sanidade s ON s.id = sa.sanidade_id
  WHERE s.animal_id IS NULL AND s.deleted_at IS NULL AND s.status IS DISTINCT FROM 'CANCELADO'
UNION ALL
 SELECT r.id AS event_id,
    r.animal_id,
    r.tenant_id,
    r.fazenda_id,
    'REPRODUCAO'::text AS event_type,
    'Reprodutivo: '::text || r.tipo_evento AS title,
    r.data_evento AS event_date,
    r.observacoes AS description,
    r.data_evento::timestamp without time zone AS created_at
   FROM eventos_reprodutivos r
  WHERE r.deleted_at IS NULL
UNION ALL
 -- troca de lote ("Lote: A → B"); a entrada em lote sem origem aparece como "Lote: entrou em B"
 SELECT h.id AS event_id,
    h.animal_id,
    h.tenant_id,
    h.fazenda_id,
    'MOVIMENTACAO'::text AS event_type,
    CASE
      WHEN h.lote_destino_id IS NULL THEN 'Lote: saiu de ' || COALESCE(lo.nome, '—')
      WHEN h.lote_origem_id IS NULL THEN 'Lote: entrou em ' || COALESCE(ld.nome, '—')
      ELSE 'Lote: ' || COALESCE(lo.nome, '—') || ' → ' || COALESCE(ld.nome, '—')
    END AS title,
    (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS event_date,
    h.motivo AS description,
    h.created_at
   FROM historico_movimentacao_animal h
   LEFT JOIN lotes lo ON lo.id = h.lote_origem_id
   LEFT JOIN lotes ld ON ld.id = h.lote_destino_id
UNION ALL
 SELECT pm.id AS event_id,
    pm.animal_id,
    pm.tenant_id,
    pm.fazenda_id,
    'MOVIMENTACAO'::text AS event_type,
    CASE
      WHEN pm.pasto_destino_id IS NULL THEN 'Pasto: saiu de ' || COALESCE(po.nome, '—')
      WHEN pm.pasto_origem_id IS NULL THEN 'Pasto: entrou em ' || COALESCE(pd.nome, '—')
      ELSE 'Pasto: ' || COALESCE(po.nome, '—') || ' → ' || COALESCE(pd.nome, '—')
    END AS title,
    COALESCE(pm.data_entrada, pm.data_saida) AS event_date,
    pm.motivo AS description,
    pm.created_at
   FROM pasto_movimentacoes pm
   LEFT JOIN pastos po ON po.id = pm.pasto_origem_id
   LEFT JOIN pastos pd ON pd.id = pm.pasto_destino_id
  WHERE pm.animal_id IS NOT NULL AND COALESCE(pm.data_entrada, pm.data_saida) IS NOT NULL
UNION ALL
 -- entrada na fazenda (data de entrada real e origem), no lugar da entrada montada pelo navegador
 SELECT a.id AS event_id,
    a.id AS animal_id,
    a.tenant_id,
    a.fazenda_id,
    'ENTRADA'::text AS event_type,
    'Entrada na fazenda' || COALESCE(' (' || NULLIF(btrim(a.origem), '') || ')', '') AS title,
    COALESCE(a.data_entrada, a.created_at::date) AS event_date,
    NULL::text AS description,
    a.created_at
   FROM animais a
  WHERE a.deleted_at IS NULL
UNION ALL
 SELECT a.id AS event_id,
    a.id AS animal_id,
    a.tenant_id,
    a.fazenda_id,
    'BAIXA'::text AS event_type,
    'Baixa: ' || COALESCE(NULLIF(btrim(a.baixa_tipo), ''), initcap(lower(a.status))) AS title,
    a.baixa_data AS event_date,
    NULLIF(concat_ws(' — ', NULLIF(btrim(a.baixa_causa), ''), NULLIF(btrim(a.baixa_motivo), '')), '') AS description,
    a.created_at
   FROM animais a
  WHERE a.deleted_at IS NULL AND a.baixa_data IS NOT NULL
UNION ALL
 -- castração registrada só no cadastro (a feita por manejo já sai em "Sanidade: Castração")
 SELECT a.id AS event_id,
    a.id AS animal_id,
    a.tenant_id,
    a.fazenda_id,
    'CASTRACAO'::text AS event_type,
    'Castração' || COALESCE(' (' || NULLIF(btrim(a.castracao_metodo), '') || ')', '') AS title,
    a.data_castracao AS event_date,
    NULL::text AS description,
    a.created_at
   FROM animais a
  WHERE a.deleted_at IS NULL AND a.data_castracao IS NOT NULL
    AND NOT EXISTS (SELECT 1 FROM sanidade s2
                     WHERE s2.animal_id = a.id AND s2.deleted_at IS NULL
                       AND s2.titulo ILIKE 'castra%' AND s2.data_manejo = a.data_castracao);

REVOKE ALL ON public.animal_events_timeline FROM PUBLIC, anon;
GRANT SELECT ON public.animal_events_timeline TO authenticated;

-- Limite do dossiê: 50 eventos cortavam animais com vida longa; o dossiê mostra até 300
CREATE OR REPLACE FUNCTION public.get_animal_timeline(p_animal_id uuid, p_limit integer DEFAULT 300)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    result JSON;
    v_auth_tenant UUID;
BEGIN /*pct12-leitura*/ IF auth.uid() IS NOT NULL AND NOT (public.fn_pode_ler_modulo_ou_tela('bovinocultura')) THEN RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver o histórico do animal.' USING ERRCODE = '42501'; END IF;

    v_auth_tenant := auth_helpers.get_tenant_efetivo();
    /*pct12-fazenda*/ PERFORM auth_helpers.exige_fazenda((SELECT a.fazenda_id FROM public.animais a WHERE a.id = p_animal_id AND a.tenant_id = v_auth_tenant));

    SELECT json_agg(t) INTO result
    FROM (
        SELECT * FROM public.animal_events_timeline
        WHERE animal_id = p_animal_id
          AND tenant_id = v_auth_tenant
        ORDER BY event_date DESC, created_at DESC
        LIMIT LEAST(GREATEST(COALESCE(p_limit, 300), 1), 500)
    ) t;

    RETURN COALESCE(result, '[]');
END;
$function$;
