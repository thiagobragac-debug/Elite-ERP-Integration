-- Lote 7 da análise de 22/12/2026 (B-07, B-08).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270423800000_responsavel_tecnico_e_ciclos_da_estacao.sql
-- NUNCA usar db push.

-- Quem lança reprodução ou sanidade pode cadastrar o técnico (só na própria empresa).
DROP POLICY IF EXISTS responsaveis_tecnicos_insert ON public.responsaveis_tecnicos;
CREATE POLICY responsaveis_tecnicos_insert ON public.responsaveis_tecnicos FOR INSERT TO authenticated
  WITH CHECK (tenant_id = auth_helpers.get_tenant_efetivo()
              AND (public.fn_pode_modulo('bovinocultura_reproducao', 'write')
                   OR public.fn_pode_modulo('bovinocultura_sanidade', 'write')));
GRANT INSERT ON public.responsaveis_tecnicos TO authenticated;

-- Prenhez por ciclo de 21 dias da estação e curva de parição (previsto pelo diagnóstico x nascido).
CREATE OR REPLACE FUNCTION public.reproducao_estacao_ciclos(p_estacao_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_ini date; v_fim date; v_faz uuid;
  v_ciclos jsonb; v_paricao jsonb;
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('bovinocultura_reproducao', 'read') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não pode ver a reprodução.' USING ERRCODE = '42501';
  END IF;
  SELECT e.data_inicio, e.data_fim, e.fazenda_id INTO v_ini, v_fim, v_faz
    FROM estacoes_monta e WHERE e.id = p_estacao_id AND e.tenant_id = v_tenant AND e.deleted_at IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'Estação não encontrada.'; END IF;
  IF v_faz IS NOT NULL AND NOT auth_helpers.pode_fazenda(v_faz) THEN
    RAISE EXCEPTION 'Acesso Negado: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
  END IF;

  WITH cob AS (
    SELECT e.animal_id, e.data_evento,
           lead(e.data_evento) OVER (PARTITION BY e.animal_id ORDER BY e.data_evento, e.created_at, e.id) AS prox
      FROM eventos_reprodutivos e
     WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND (e.status = 'completed' OR e.status IS NULL)
       AND e.tipo_evento IN ('IATF', 'Monta')
       AND (v_faz IS NULL OR e.fazenda_id = v_faz) AND auth_helpers.pode_fazenda(e.fazenda_id)
  ),
  dia AS (
    SELECT c.animal_id, c.data_evento, ((c.data_evento - v_ini) / 21) + 1 AS ciclo,
           (SELECT p.resultado FROM eventos_reprodutivos p
             WHERE p.animal_id = c.animal_id AND p.tenant_id = v_tenant AND p.deleted_at IS NULL
               AND (p.status = 'completed' OR p.status IS NULL) AND p.tipo_evento = 'Palpação' AND p.resultado IN ('Prenha', 'Vazia')
               AND p.data_evento >= c.data_evento AND (c.prox IS NULL OR p.data_evento < c.prox)
             ORDER BY p.data_evento, p.created_at LIMIT 1) AS diag
      FROM cob c
     WHERE c.data_evento BETWEEN v_ini AND v_fim
  ),
  g AS (
    SELECT ciclo,
           count(DISTINCT animal_id) AS expostas,
           count(DISTINCT animal_id) FILTER (WHERE diag = 'Prenha') AS prenhas,
           count(DISTINCT animal_id) FILTER (WHERE diag IS NULL) AS sem_diagnostico
      FROM dia GROUP BY ciclo
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object('ciclo', ciclo, 'inicio', v_ini + (ciclo - 1) * 21,
           'expostas', expostas, 'prenhas', prenhas, 'sem_diagnostico', sem_diagnostico) ORDER BY ciclo), '[]'::jsonb)
    INTO v_ciclos FROM g;

  -- parição das coberturas desta estação: entre 250 e 320 dias depois delas
  WITH expostas AS (
    SELECT e.animal_id, e.data_evento, e.data_parto_previsto,
           EXISTS (SELECT 1 FROM eventos_reprodutivos p
                    WHERE p.animal_id = e.animal_id AND p.tenant_id = v_tenant AND p.deleted_at IS NULL
                      AND p.tipo_evento = 'Palpação' AND p.resultado = 'Prenha' AND p.data_evento >= e.data_evento) AS prenha
      FROM eventos_reprodutivos e
     WHERE e.tenant_id = v_tenant AND e.deleted_at IS NULL AND e.tipo_evento IN ('IATF', 'Monta')
       AND e.data_evento BETWEEN v_ini AND v_fim
       AND (v_faz IS NULL OR e.fazenda_id = v_faz) AND auth_helpers.pode_fazenda(e.fazenda_id)
  ),
  ultima AS (
    SELECT DISTINCT ON (animal_id) * FROM expostas ORDER BY animal_id, data_evento DESC
  ),
  meses AS (
    SELECT to_char(COALESCE(u.data_parto_previsto, u.data_evento + 290), 'YYYY-MM') AS mes, 1 AS previsto, 0 AS nascido
      FROM ultima u WHERE u.prenha
    UNION ALL
    SELECT to_char(p.data_evento, 'YYYY-MM'), 0, 1
      FROM eventos_reprodutivos p
     WHERE p.tenant_id = v_tenant AND p.deleted_at IS NULL AND p.tipo_evento = 'Parto'
       AND COALESCE(p.resultado, '') NOT IN ('Aborto', 'Natimorto')
       AND EXISTS (SELECT 1 FROM expostas x WHERE x.animal_id = p.animal_id AND p.data_evento - x.data_evento BETWEEN 250 AND 320)
  ),
  g AS (SELECT mes, sum(previsto) AS previstos, sum(nascido) AS nascidos FROM meses GROUP BY mes)
  SELECT COALESCE(jsonb_agg(jsonb_build_object('mes', mes, 'previstos', previstos, 'nascidos', nascidos) ORDER BY mes), '[]'::jsonb)
    INTO v_paricao FROM g;

  RETURN jsonb_build_object('ciclos', v_ciclos, 'paricao', v_paricao);
END
$fn$;
REVOKE EXECUTE ON FUNCTION public.reproducao_estacao_ciclos(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reproducao_estacao_ciclos(uuid) TO authenticated, service_role;
