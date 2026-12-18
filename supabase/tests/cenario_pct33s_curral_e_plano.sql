-- Cenário PCT-33s: CONF-04/05. Depois da migration 20270419220000 + _pct04_preambulo.sql.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; v_f2 uuid := '73e54c40-6402-45c9-ab79-6017894eaef7';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; v_d uuid; r jsonb; v_cur uuid; m text; n int; v_c1 uuid; v_c2 uuid;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  SELECT id INTO v_d FROM dietas WHERE tenant_id = v_t LIMIT 1;
  IF v_d IS NULL THEN INSERT INTO dietas (tenant_id, nome) VALUES (v_t, 'ZZ33S dieta') RETURNING id INTO v_d; END IF;
  -- 1) nome livre cria o curral e liga o ciclo
  r := iniciar_ciclo_confinamento(v_t, jsonb_build_object('fazenda_id', v_f, 'nome_curral', 'ZZ33S Curral 1', 'capacidade_animais', 40, 'peso_entrada', 380, 'dof_alvo', 90, 'data_inicio', v_hoje));
  v_c1 := (r->>'id')::uuid;
  IF v_c1 IS NULL THEN v_c1 := (SELECT id FROM confinamento WHERE nome_curral = 'ZZ33S Curral 1' AND tenant_id = v_t); END IF;
  SELECT curral_id INTO v_cur FROM confinamento WHERE id = v_c1;
  SELECT count(*) INTO n FROM currais WHERE id = v_cur AND nome = 'ZZ33S Curral 1' AND capacidade = 40 AND fazenda_id = v_f;
  PERFORM zz04_log('nome livre cadastra o curral e liga o ciclo', n = 1, coalesce(v_cur::text, 'sem curral'));
  -- 2) encerra e reabre escolhendo o curral cadastrado: aparece e é reaproveitado
  UPDATE confinamento SET status = 'archived' WHERE id = v_c1;
  r := iniciar_ciclo_confinamento(v_t, jsonb_build_object('fazenda_id', v_f, 'curral_id', v_cur, 'capacidade_animais', 40, 'peso_entrada', 400, 'dof_alvo', 90, 'data_inicio', v_hoje,
        'plano_dietas', jsonb_build_array(jsonb_build_object('dieta_id', v_d, 'do_dia', 1, 'ate_dia', 14), jsonb_build_object('dieta_id', v_d, 'do_dia', 15))));
  SELECT id INTO v_c2 FROM confinamento WHERE curral_id = v_cur AND status <> 'archived' AND deleted_at IS NULL;
  SELECT count(*) INTO n FROM confinamento WHERE id = v_c2 AND nome_curral = 'ZZ33S Curral 1' AND jsonb_array_length(plano_dietas) = 2;
  PERFORM zz04_log('2º ciclo reaproveita o curral (mesmo id, nome do cadastro) e grava o plano', n = 1 AND (SELECT count(*) FROM currais WHERE nome = 'ZZ33S Curral 1') = 1, n::text);
  -- 3) curral de outra fazenda, curral inexistente e plano inválido recusados
  UPDATE confinamento SET status = 'archived' WHERE id = v_c2;
  m := zz04_tenta(format('SELECT iniciar_ciclo_confinamento(%L, %L::jsonb)', v_t, jsonb_build_object('fazenda_id', v_f2, 'curral_id', v_cur, 'data_inicio', v_hoje)::text));
  PERFORM zz04_log('curral de outra fazenda recusado', m ILIKE '%Curral inválido%', left(m, 80));
  m := zz04_tenta(format('SELECT iniciar_ciclo_confinamento(%L, %L::jsonb)', v_t, jsonb_build_object('fazenda_id', v_f, 'curral_id', v_cur, 'data_inicio', v_hoje,
        'plano_dietas', jsonb_build_array(jsonb_build_object('dieta_id', gen_random_uuid(), 'do_dia', 1)))::text));
  PERFORM zz04_log('plano com dieta inexistente recusado', m ILIKE '%Plano de dietas inválido%', left(m, 80));
  m := zz04_tenta(format('SELECT iniciar_ciclo_confinamento(%L, %L::jsonb)', v_t, jsonb_build_object('fazenda_id', v_f, 'curral_id', v_cur, 'data_inicio', v_hoje,
        'plano_dietas', jsonb_build_array(jsonb_build_object('dieta_id', v_d, 'do_dia', 10, 'ate_dia', 5)))::text));
  PERFORM zz04_log('plano com dia final menor que o inicial recusado', m ILIKE '%Plano de dietas inválido%', left(m, 80));
  m := zz04_tenta(format('SELECT iniciar_ciclo_confinamento(%L, %L::jsonb)', v_t, jsonb_build_object('fazenda_id', v_f, 'data_inicio', v_hoje)::text));
  PERFORM zz04_log('sem curral nem nome recusado', m ILIKE '%Informe o nome do curral%', left(m, 80));
  -- 4) RLS: quem só lê não cadastra curral direto
  PERFORM zz04_perfil('{"bovinocultura_confinamento":["read"]}'::jsonb);
  SET LOCAL ROLE authenticated;
  m := zz04_tenta(format('INSERT INTO currais (tenant_id, fazenda_id, nome) VALUES (%L, %L, ''ZZ33S X'')', v_t, v_f));
  RESET ROLE;
  PERFORM zz04_log('perfil só de leitura não cadastra curral', m <> 'OK', left(m, 80));
  PERFORM zz04_perfil('["all"]'::jsonb);
  SELECT count(*) INTO n FROM confinamento WHERE curral_id IS NULL AND deleted_at IS NULL AND fazenda_id IS NOT NULL AND btrim(coalesce(nome_curral,'')) <> '';
  PERFORM zz04_log('backfill: nenhum ciclo ativo ficou sem curral', n = 0, n::text);
END $c$;
SELECT public.zz04_fim();
