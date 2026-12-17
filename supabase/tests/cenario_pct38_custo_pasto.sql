-- Cenário PCT-38 / INT-27 · custo de pasto chega ao animal. Rodar DEPOIS do _pct04_preambulo.sql; termina em exceção (rollback).
-- Ensaio: bash scripts/ensaio-pct38.sh "supabase/migrations/20270401170000_*.sql" supabase/tests/cenario_pct38_custo_pasto.sql
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_p uuid; v_p2 uuid; v_maq uuid; v_ap uuid; v_a1 uuid; v_a2 uuid; v_a3 uuid;
  x1 numeric; x2 numeric; x3 numeric; v_tot numeric; v_res numeric; v_n int;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  INSERT INTO pastos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ38 Pasto A') RETURNING id INTO v_p;
  INSERT INTO pastos (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ38 Pasto B') RETURNING id INTO v_p2;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ38 Trator') RETURNING id INTO v_maq;

  -- A1: sempre no pasto A (chegou há 100 dias). A2: chegou ao pasto A há 5 dias. A3: nunca foi ao pasto A (pasto B).
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, data_entrada, pasto_id) VALUES (v_t, v_f, 'ZZ38-P1', 'ATIVO', 400, v_hoje - 100, v_p) RETURNING id INTO v_a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, data_entrada, pasto_id) VALUES (v_t, v_f, 'ZZ38-P2', 'ATIVO', 400, v_hoje - 100, v_p) RETURNING id INTO v_a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, status, peso_atual, data_entrada, pasto_id) VALUES (v_t, v_f, 'ZZ38-P3', 'ATIVO', 400, v_hoje - 100, v_p2) RETURNING id INTO v_a3;
  INSERT INTO pasto_movimentacoes (tenant_id, fazenda_id, animal_id, pasto_destino_id, data_entrada, motivo) VALUES (v_t, v_f, v_a2, v_p, v_hoje - 5, 'ZZ38');

  -- apontamento de R$ 3.650 ao pasto A, há 20 dias, SEM lote
  INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, data, uso, atividade, pasto_id, custo_unitario)
    VALUES (v_t, v_f, v_maq, v_hoje - 20, 10, 'ZZ38 adubação', v_p, 365) RETURNING id INTO v_ap;

  -- janela 365 dias desde (hoje-20): A1 tem 21 dias de presença (hoje-20..hoje); A2 só 6 (hoje-5..hoje)
  SELECT custo_rateado INTO x1 FROM vw_pasto_maquinario_animal WHERE apontamento_id = v_ap AND animal_id = v_a1;
  SELECT custo_rateado INTO x2 FROM vw_pasto_maquinario_animal WHERE apontamento_id = v_ap AND animal_id = v_a2;
  SELECT custo_rateado INTO x3 FROM vw_pasto_maquinario_animal WHERE apontamento_id = v_ap AND animal_id = v_a3;
  PERFORM zz04_log('INT-27 A1 (21 dias) recebe 21/27 do custo', round(x1, 2) = round(3650 * 21 / 27.0, 2), coalesce(x1::text, 'null'));
  PERFORM zz04_log('INT-27 A2 (6 dias) recebe 6/27 do custo', round(x2, 2) = round(3650 * 6 / 27.0, 2), coalesce(x2::text, 'null'));
  PERFORM zz04_log('INT-27 animal de outro pasto não recebe nada', x3 IS NULL, coalesce(x3::text, 'null'));
  PERFORM zz04_log('INT-27 rateio fecha o apontamento (3.650)', round(x1 + x2, 2) = 3650, (x1 + x2)::text);

  -- chega no motor: custo_animais_resumo.maquinario
  SELECT maquinario INTO v_res FROM custo_animais_resumo(v_t, ARRAY[v_a1]) LIMIT 1;
  PERFORM zz04_log('INT-27 o custo aparece em custo_animais_resumo (maquinario de A1)', round(v_res, 2) = round(x1, 2), coalesce(v_res::text, 'null'));

  -- apontamento com lote continua pela regra antiga (não duplica no pasto)
  SELECT count(*) INTO v_n FROM vw_pasto_maquinario_animal WHERE apontamento_id IN (SELECT id FROM frota_apontamentos WHERE tenant_id = v_t AND lote_id IS NOT NULL);
  PERFORM zz04_log('INT-27 apontamento de lote não entra no rateio de pasto', v_n = 0, v_n::text);

  -- janela: apontamento antigo (500 dias) fora do diferimento de 365 dias
  INSERT INTO frota_apontamentos (tenant_id, fazenda_id, maquina_id, data, uso, atividade, pasto_id, custo_unitario)
    VALUES (v_t, v_f, v_maq, v_hoje - 500, 1, 'ZZ38 antigo', v_p, 100) RETURNING id INTO v_ap;
  SELECT count(*) INTO v_n FROM vw_pasto_maquinario_animal WHERE apontamento_id = v_ap;
  PERFORM zz04_log('INT-27 custo de 500 dias atrás (janela de 365 dias sem ninguém no pasto) fica fora', v_n = 0, v_n::text);
END $c$;

SELECT public.zz04_fim();
