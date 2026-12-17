-- Cenário PCT-14 · custo de serviço sanitário sem contagem em dobro. Termina em exceção (rollback).
-- Ensaio com a migration ainda não aplicada (em C:\Saas):
--   cat supabase/migrations/20270416100000_pct14_servico_sanitario_sem_dobro.sql supabase/tests/_pct04_preambulo.sql \
--       supabase/tests/cenario_pct14_servico_sem_dobro.sql > t.sql && npx supabase db query --linked -f t.sql
-- Contra o banco já migrado: só preâmbulo + este arquivo. Usa nomes ZZ14 Lote S / ZZ14-S*, que desaparecem no rollback.
RESET ROLE;

DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_lote uuid; s1 uuid; s2 uuid; v_ids uuid[]; v_x numeric; v_n int;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ14 Lote S') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra)
    SELECT v_t, v_f, 'ZZ14-S' || g, v_lote, 'ATIVO', 400, 300, 1000 FROM generate_series(1, 2) g;
  SELECT array_agg(id ORDER BY brinco) INTO v_ids FROM animais WHERE tenant_id = v_t AND brinco IN ('ZZ14-S1', 'ZZ14-S2');

  -- 1) serviço pela tela (PCT-32): custo_servico R$ 40 no lote de 2 animais = R$ 20 por animal, não 40
  PERFORM register_health_event(json_build_array(json_build_object('tipo','exame','titulo','ZZ14 S servico','data_manejo', v_hoje,
    'dose','1','lote_id', v_lote,'status','REALIZADO','custo_servico', 40)), v_t, v_f);
  SELECT id INTO s1 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ14 S servico';
  SELECT COALESCE(sum(valor), 0) INTO v_x FROM vw_custo_animal_lancamentos WHERE animal_id = v_ids[1] AND componente LIKE 'SANIDADE%';
  PERFORM zz04_log('serviço de R$ 40 no lote de 2 animais: R$ 20 por animal (antes saía 40)', v_x = 20, v_x::text);
  SELECT count(*) INTO v_n FROM vw_custo_animal_lancamentos WHERE origem_id = s1 AND componente = 'SANIDADE_SERVICO';
  PERFORM zz04_log('serviço novo não gera linha SANIDADE_SERVICO', v_n = 0, v_n::text);

  -- 2) manejo antigo: só sanidade.custo, sem valor nos animais (vale o ramo SANIDADE_SERVICO)
  PERFORM register_health_event(json_build_array(json_build_object('tipo','exame','titulo','ZZ14 S antigo','data_manejo', v_hoje,
    'dose','1','lote_id', v_lote,'status','REALIZADO','custo', 30)), v_t, v_f);
  SELECT id INTO s2 FROM sanidade WHERE tenant_id = v_t AND titulo = 'ZZ14 S antigo';
  SELECT COALESCE(sum(valor), 0) INTO v_x FROM vw_custo_animal_lancamentos WHERE animal_id = v_ids[1] AND origem_id = s2 AND componente LIKE 'SANIDADE%';
  PERFORM zz04_log('manejo só com custo (R$ 30 ÷ 2): R$ 15 por animal, ainda conta uma vez', v_x = 15, v_x::text);

  -- 3) total do animal pelo motor = aquisição 1000 + 20 + 15; o resumo concorda com a visão
  SELECT total INTO v_x FROM custo_animais_resumo(v_t, ARRAY[v_ids[1]]);
  PERFORM zz04_log('custo_animais_resumo do animal = 1.035,00', v_x = 1035, v_x::text);
  SELECT sum(valor) INTO v_x FROM custo_animal_itens(v_t, v_ids[1]);
  PERFORM zz04_log('custo_animal_itens soma o mesmo valor', v_x = 1035, v_x::text);
END
$c$;

SELECT zz04_fim();
