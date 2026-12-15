-- PCT-22: usuário de perfil limitado nas rotinas novas de reprodução (tenant QA COMPRAS). Termina em RAISE: nada fica.
-- Troca, só dentro da transação, as permissões do perfil "QA Compras Leitura" e testa como ele:
--   1) sem acesso à reprodução; 2) só leitura; 3) leitura e escrita, sem excluir; 4) escrita sem permissão de lotes.
--   npx supabase db query --linked -f supabase/tests/cenario_pct22_perfil_limitado.sql
DO $cenario$
DECLARE
  v_t uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';
  v_u uuid := '7ce7c9f0-3c56-4eac-8c32-e651e6c9e466';
  v_perfil uuid; v_f uuid; v_est uuid; v_m uuid; v_mae uuid; v_cria uuid; v_l1 uuid; v_l2 uuid; v_ev uuid; v_tpl uuid;
  v_perm jsonb; v_rotulo text; v_res text := ''; v_ok int := 0; v_falha int := 0; v_n int; v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  r record; v_passou boolean; v_erro text;
BEGIN
  SELECT perfil_id INTO v_perfil FROM profiles WHERE id = v_u;
  SELECT id INTO v_f FROM fazendas WHERE tenant_id = v_t ORDER BY created_at LIMIT 1;
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ22 P1') RETURNING id INTO v_l1;
  INSERT INTO lotes (tenant_id, fazenda_id, nome) VALUES (v_t, v_f, 'ZZ22 P2') RETURNING id INTO v_l2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, lote_id, data_nascimento) VALUES (v_t, v_f, 'ZZ22-PM', 'F', 'Nelore', 'ATIVO', v_l1, v_hoje - 2000) RETURNING id INTO v_mae;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, lote_id, data_nascimento, mae_brinco, peso_inicial) VALUES (v_t, v_f, 'ZZ22-PC', 'M', 'Nelore', 'ATIVO', v_l1, v_hoje - 200, 'ZZ22-PM', 32) RETURNING id INTO v_cria;
  INSERT INTO estacoes_monta (tenant_id, fazenda_id, nome, data_inicio, data_fim) VALUES (v_t, v_f, 'ZZ22 P', v_hoje - 60, v_hoje) RETURNING id INTO v_est;
  INSERT INTO estacao_monta_matrizes (tenant_id, fazenda_id, estacao_id, animal_id, data_entrada) VALUES (v_t, v_f, v_est, v_mae, v_hoje - 50) RETURNING id INTO v_m;
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, data_evento, status, resultado) VALUES (v_t, v_f, v_mae, 'Palpação', v_hoje - 10, 'completed', 'Duvidosa') RETURNING id INTO v_ev;

  FOR r IN SELECT * FROM (VALUES
      -- rótulo, permissões, ler, escrever, desmamar com troca de lote, excluir
      ('sem reprodução',     '{"compras":["read"]}'::jsonb,                                                                     false, false, false, false),
      ('só leitura',         '{"bovinocultura_reproducao":["read"],"bovinocultura_lotes":["read"]}'::jsonb,                     true,  false, false, false),
      ('escrita sem lotes',  '{"bovinocultura_reproducao":["read","write"]}'::jsonb,                                            true,  true,  false, false),
      ('escrita com lotes',  '{"bovinocultura_reproducao":["read","write"],"bovinocultura_lotes":["read","write"]}'::jsonb,     true,  true,  true,  false),
      ('tudo em reprodução', '{"bovinocultura_reproducao":["read","write","delete"],"bovinocultura_lotes":["read","write"]}'::jsonb, true, true, true, true)
    ) AS x(rotulo, perm, ler, escrever, mover, excluir) LOOP
    PERFORM set_config('request.jwt.claims', '', true);
    UPDATE perfis_usuario SET permissoes = r.perm WHERE id = v_perfil;
    PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);

    FOR v_n IN 1..9 LOOP
      v_passou := true; v_erro := '';
      BEGIN
        CASE v_n
          WHEN 1 THEN PERFORM estacao_monta_fatos(v_est);
          WHEN 2 THEN PERFORM estacao_monta_incluir_matrizes(v_est, v_l1);
          WHEN 3 THEN PERFORM estacao_monta_retirar_matriz(v_m, v_hoje, 'Outro');
          WHEN 4 THEN PERFORM estacao_monta_salvar_touro(v_est, NULL, NULL, 'ZZ22 touro', NULL, v_hoje - 50);
          WHEN 5 THEN PERFORM registrar_desmama(v_t, v_f, v_hoje, jsonb_build_array(jsonb_build_object('animal_id', v_cria, 'peso', 190)));
          WHEN 6 THEN PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',v_hoje - 5,'status','completed','resultado','Normal','crias','[{"sexo":"Macho","vivo":true}]'::jsonb), v_mae, 'Normal', '[]', jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f));
          WHEN 7 THEN PERFORM salvar_protocolo_template(NULL, 'ZZ22 P', 'IATF', NULL, '[{"nome_etapa":"D0","tipo_acao":"ia"}]');
          WHEN 8 THEN PERFORM registrar_desmama(v_t, v_f, v_hoje, jsonb_build_array(jsonb_build_object('animal_id', v_cria, 'peso', 190)), v_l2);
          WHEN 9 THEN PERFORM rpc_delete_reproduction_event(v_ev, v_t);
        END CASE;
        RAISE EXCEPTION 'desfaz' USING ERRCODE = 'ZZ022';
      EXCEPTION WHEN SQLSTATE 'ZZ022' THEN NULL;
                WHEN OTHERS THEN v_passou := false; v_erro := SQLERRM;
      END;
      IF v_passou = (CASE WHEN v_n = 1 THEN r.ler WHEN v_n <= 7 THEN r.escrever WHEN v_n = 8 THEN r.mover ELSE r.excluir END)
         AND (v_passou OR v_erro ILIKE '%acesso negado%' OR v_erro ILIKE '%não tem permissão%') THEN
        v_ok := v_ok + 1;
      ELSE
        v_falha := v_falha + 1;
        v_res := v_res || format(E'\nFALHA %s / ação %s: passou=%s %s', r.rotulo, v_n, v_passou, v_erro);
      END IF;
    END LOOP;
  END LOOP;
  RAISE EXCEPTION E'RESULTADO perfil limitado: % OK, % FALHA (rollback)%', v_ok, v_falha, v_res;
END
$cenario$;
