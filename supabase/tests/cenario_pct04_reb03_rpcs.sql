-- PCT-04 / REB-03: RPCs de movimentação e de exclusão. Rodar depois do _pct04_preambulo.sql.
DO $prep$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM zz04_adm(format($q$INSERT INTO lotes (id, tenant_id, fazenda_id, nome, status) VALUES
      ('00000000-0000-4000-8000-0000000000b1', %L, %L, 'ZZ04 Lote A', 'ATIVO'),
      ('00000000-0000-4000-8000-0000000000b2', %L, %L, 'ZZ04 Lote B', 'ATIVO'),
      ('00000000-0000-4000-8000-0000000000b3', %L, %L, 'ZZ04 Lote C', 'ATIVO')$q$, v_t, v_f, v_t, v_f, v_t, v_f));
  PERFORM zz04_adm(format($q$INSERT INTO animais (id, tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, sexo) VALUES
      ('00000000-0000-4000-8000-0000000000d1', %L, %L, 'ZZ04-1', '00000000-0000-4000-8000-0000000000b1', 'ATIVO', 300, 'M'),
      ('00000000-0000-4000-8000-0000000000d2', %L, %L, 'ZZ04-2', NULL, 'ATIVO', 300, 'M'),
      ('00000000-0000-4000-8000-0000000000d3', %L, %L, 'ZZ04-3', NULL, 'ATIVO', 300, 'M'),
      ('00000000-0000-4000-8000-0000000000d4', %L, %L, 'ZZ04-4', '00000000-0000-4000-8000-0000000000b1', 'ATIVO', 300, 'M')$q$, v_t, v_f, v_t, v_f, v_t, v_f, v_t, v_f));
  PERFORM zz04_adm(format($q$INSERT INTO pastos (id, tenant_id, fazenda_id, nome) VALUES ('00000000-0000-4000-8000-0000000000e1', %L, %L, 'ZZ04 Pasto')$q$, v_t, v_f));
END $prep$;

DO $caso$
DECLARE
  v_a text := $q$SELECT CASE WHEN (assign_animals(ARRAY['00000000-0000-4000-8000-0000000000d2']::uuid[], '00000000-0000-4000-8000-0000000000b2', current_date, 'ZZ04', '95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)->>'success')::boolean THEN 1 ELSE 0 END$q$;
  v_r text := $q$SELECT CASE WHEN (relocate_animals(ARRAY['00000000-0000-4000-8000-0000000000d1']::uuid[], '00000000-0000-4000-8000-0000000000b1', '00000000-0000-4000-8000-0000000000b3', current_date, 'ZZ04', '95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL, false)->>'success')::boolean THEN 1 ELSE 0 END$q$;
  v_del_animal text := $q$SELECT rpc_soft_delete_animal('00000000-0000-4000-8000-0000000000d4', '95f3aceb-a6ea-4654-b2c4-95e219f048d3')$q$;
  v_del_pasto text := $q$SELECT rpc_soft_delete_pasto('00000000-0000-4000-8000-0000000000e1', '95f3aceb-a6ea-4654-b2c4-95e219f048d3')$q$;
BEGIN
  ---------------------------------------------- só leitura
  PERFORM zz04_perfil('{"bovinocultura":["read"]}');
  PERFORM zz04_espera_n('REB-03 só-leitura: assign_animals devolve success=false', v_a, 0);
  PERFORM zz04_espera_n('REB-03 só-leitura: a mensagem diz que falta permissão',
     $q$SELECT count(*) FROM (SELECT (assign_animals(ARRAY['00000000-0000-4000-8000-0000000000d3']::uuid[], '00000000-0000-4000-8000-0000000000b2', current_date, 'ZZ04', '95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL)->>'error') AS m) x WHERE m LIKE '%permissão para movimentar%'$q$, 1);
  PERFORM zz04_espera_n('REB-03 só-leitura: relocate_animals devolve success=false', v_r, 0);
  PERFORM zz04_espera_n('REB-03 só-leitura: o animal não mudou de lote',
     $q$SELECT count(*) FROM animais WHERE id = '00000000-0000-4000-8000-0000000000d1' AND lote_id = '00000000-0000-4000-8000-0000000000b1'$q$, 1);
  PERFORM zz04_espera_n('REB-03 só-leitura: relocate_animals_idem também recusa',
     $q$SELECT CASE WHEN (relocate_animals_idem('zz04-chave-1', ARRAY['00000000-0000-4000-8000-0000000000d1']::uuid[], '00000000-0000-4000-8000-0000000000b1', '00000000-0000-4000-8000-0000000000b3', current_date, 'ZZ04', '95f3aceb-a6ea-4654-b2c4-95e219f048d3', NULL, false)->>'success')::boolean THEN 1 ELSE 0 END$q$, 0);
  PERFORM zz04_espera_n('REB-03 só-leitura: processar_lote_pendente recusa',
     $q$SELECT CASE WHEN (processar_lote_pendente('95f3aceb-a6ea-4654-b2c4-95e219f048d3', ARRAY['00000000-0000-4000-8000-0000000000d3']::uuid[], 300, current_date, 'ZZ04', '00000000-0000-4000-8000-0000000000b2', NULL)->>'success')::boolean THEN 1 ELSE 0 END$q$, 0);
  PERFORM zz04_espera_n('REB-03 só-leitura: processar_lote_pendente não moveu animal',
     $q$SELECT count(*) FROM animais WHERE id = '00000000-0000-4000-8000-0000000000d3' AND lote_id IS NULL$q$, 1);
  PERFORM zz04_espera('REB-03 só-leitura: excluir animal pela RPC recusado', v_del_animal, false, 'excluir animais');
  PERFORM zz04_espera('REB-03 só-leitura: excluir pasto pela RPC recusado', v_del_pasto, false, 'excluir pastos');
  PERFORM zz04_espera_n('REB-03: rpc_bulk_animal_management e rpc_apply_bulk_management foram removidas',
     $q$SELECT count(*) FROM pg_proc WHERE proname IN ('rpc_bulk_animal_management','rpc_apply_bulk_management')$q$, 0);
  PERFORM zz04_espera_n('REB-03: anon sem EXECUTE nas RPCs de movimentação e exclusão',
     $q$SELECT count(*) FROM pg_proc WHERE proname IN ('assign_animals','relocate_animals','processar_lote_pendente','rpc_soft_delete_pasto','rpc_delete_reproduction_event','rpc_soft_delete_animal') AND has_function_privilege('anon', oid, 'EXECUTE')$q$, 0);

  ---------------------------------------------- escreve, sem excluir
  PERFORM zz04_perfil('{"bovinocultura":["read","write"]}');
  PERFORM zz04_espera_n('REB-03 com write: assign_animals funciona', v_a, 1);
  PERFORM zz04_espera_n('REB-03 com write: o animal entrou no lote B',
     $q$SELECT count(*) FROM animais WHERE id = '00000000-0000-4000-8000-0000000000d2' AND lote_id = '00000000-0000-4000-8000-0000000000b2'$q$, 1);
  PERFORM zz04_espera_n('REB-03 com write: relocate_animals funciona', v_r, 1);
  PERFORM zz04_espera_n('REB-03 com write: o histórico de movimentação foi gravado',
     $q$SELECT count(*) FROM historico_movimentacao_animal WHERE animal_id IN ('00000000-0000-4000-8000-0000000000d1','00000000-0000-4000-8000-0000000000d2') AND motivo = 'ZZ04'$q$, 2);
  PERFORM zz04_espera('REB-03 com write (sem delete): excluir animal recusado', v_del_animal, false, 'excluir animais');
  PERFORM zz04_espera('REB-03 com write (sem delete): excluir pasto recusado', v_del_pasto, false, 'excluir pastos');

  ---------------------------------------------- escreve e exclui
  PERFORM zz04_perfil('{"bovinocultura":["read","write","delete"]}');
  PERFORM zz04_espera('REB-03 com delete: excluir animal funciona', v_del_animal, true);
  PERFORM zz04_espera('REB-03 com delete: excluir pasto funciona', v_del_pasto, true);

  PERFORM zz04_fim();
END $caso$;
