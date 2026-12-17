-- PCT-32 — painel de Reprodução no servidor (REP-19). Rodar DENTRO de BEGIN ... ROLLBACK, depois da migration 20270306210000.
-- Compara o resultado da RPC com a regra de src/utils/reproducao.ts (analisarCiclo) calculada à mão para 5 matrizes.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  a uuid; b uuid; c uuid; d uuid; e uuid; ev_a uuid; r jsonb; al jsonb; pag jsonb; v_alertar boolean;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-RPA','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO a;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-RPB','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO b;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-RPC','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO c;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-RPD','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO d;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, raca, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-RPE','F','ATIVO','Nelore',h - interval '48 months',400) RETURNING id INTO e;
  -- A: monta há 100 d, toque Prenha há 60 d sem dias informados → concepção = monta (h-100), previsão h+190 (Nelore 290)
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,a,'Monta','Realizada',h-100,'completed');
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,a,'Palpação','Prenha',h-60,'completed') RETURNING id INTO ev_a;
  -- B: toque Prenha há 10 d com 280 dias → concepção h-290, previsão hoje → PARTO_PROXIMO com 0 dia
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, dias_gestacao, status) VALUES (T,F,b,'Palpação','Prenha',h-10,280,'completed');
  -- C: toque Prenha há 5 d com 305 dias → previsão h-20 → atrasada (PARTO_ATRASADO, 20 d)
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, dias_gestacao, status) VALUES (T,F,c,'Palpação','Prenha',h-5,305,'completed');
  -- D: monta há 50 d sem diagnóstico → DIAGNOSTICO_PENDENTE (50 d)
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,d,'Monta','Realizada',h-50,'completed');
  -- E: Vazia há 30 d, sem nova cobertura → SEM_RECOBERTURA (30 d, se a fazenda não tiver estação fora de época)
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,e,'Palpação','Vazia',h-30,'completed');

  r := reproducao_painel(F, 'ZZ32-RP', false, 20, 0, ARRAY[ev_a]);
  v_alertar := (r->>'alertar_sem_recobertura')::boolean;
  pag := r->'ativas_pagina';
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r->>'ativas_total')::int = 3,'R1 três gestações ativas entre as ZZ32 (A, B, C)', r->>'ativas_total');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r->'por_evento'->(ev_a::text)->>'dias_gestacao')::int = 100 AND (r->'por_evento'->(ev_a::text)->>'concepcao_estimada')::boolean = false
     AND (r->'por_evento'->(ev_a::text)->>'previsao_parto')::date = h + 190,'R2 A: concepção na monta (100 d de gestação, previsão h+190, não estimada)', r->'por_evento'->(ev_a::text)::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (pag->0->>'brinco' = 'ZZ32-RPC' AND (pag->0->>'atrasada')::boolean,'R3 lista ordenada pela previsão: a atrasada (C) vem primeiro', pag->0->>'brinco');
  al := r->'alertas';
  INSERT INTO _r(ok,teste,detalhe) VALUES (EXISTS (SELECT 1 FROM jsonb_array_elements(al) x WHERE x->>'brinco'='ZZ32-RPB' AND x->>'tipo'='PARTO_PROXIMO' AND (x->>'dias')::int = 0),'R4 B: parto próximo (0 dia)', al::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES (EXISTS (SELECT 1 FROM jsonb_array_elements(al) x WHERE x->>'brinco'='ZZ32-RPC' AND x->>'tipo'='PARTO_ATRASADO' AND (x->>'dias')::int = 20),'R5 C: parto atrasado 20 dias', '');
  INSERT INTO _r(ok,teste,detalhe) VALUES (EXISTS (SELECT 1 FROM jsonb_array_elements(al) x WHERE x->>'brinco'='ZZ32-RPD' AND x->>'tipo'='DIAGNOSTICO_PENDENTE' AND (x->>'dias')::int = 50),'R6 D: diagnóstico pendente 50 dias', '');
  INSERT INTO _r(ok,teste,detalhe) VALUES (EXISTS (SELECT 1 FROM jsonb_array_elements(al) x WHERE x->>'brinco'='ZZ32-RPE' AND x->>'tipo'='SEM_RECOBERTURA' AND (x->>'dias')::int = 30) = v_alertar,'R7 E: sem recobertura só quando alertar (estação em andamento ou sem estações)', 'alertar='||v_alertar);
  -- paginação: 1 por página, segunda página traz B ou A mas não repete a C
  INSERT INTO _r(ok,teste,detalhe) VALUES ((reproducao_painel(F,'ZZ32-RP',false,1,1)->'ativas_pagina'->0->>'brinco') <> 'ZZ32-RPC','R8 segunda página não repete a primeira', reproducao_painel(F,'ZZ32-RP',false,1,1)->'ativas_pagina'->0->>'brinco');
  -- A vira vazia depois: o toque Prenha deixa de estar ativo (REVERTIDA) e a matriz sai da lista
  INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, resultado, data_evento, status) VALUES (T,F,a,'Palpação','Vazia',h-1,'completed');
  r := reproducao_painel(F, 'ZZ32-RP', false, 20, 0, ARRAY[ev_a]);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((r->>'ativas_total')::int = 2 AND r->'por_evento'->(ev_a::text)->>'situacao' = 'REVERTIDA','R9 novo toque Vazia encerra a gestação (REVERTIDA)', r->>'ativas_total');
  -- sem permissão de fazenda alheia e sem login
  PERFORM set_config('request.jwt.claims', '', true);
  BEGIN PERFORM reproducao_painel(F); INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R10 sem login deve negar','passou');
  EXCEPTION WHEN insufficient_privilege THEN INSERT INTO _r(ok,teste,detalhe) VALUES (true,'R10 sem login é negado','42501'); END;
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 REPRODUCAO PAINEL (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
