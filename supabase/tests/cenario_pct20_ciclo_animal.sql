-- PCT-20 — cenário de ensaio (rodar DENTRO de BEGIN ... ROLLBACK, depois das migrations 20270303100000 a 20270303150000).
-- Cria dados próprios (prefixo ZZ20) no tenant Elite Agro e devolve uma linha por verificação.
-- REB-04 histórico de lote, REB-05 data de entrada, REB-10 castração, REB-12 baixa/estorno/descarte,
-- REB-14 GMD, REB-15 evolução e fechamento.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;

CREATE FUNCTION pg_temp.recusa(p_teste text, p_sql text, p_msg text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
    RAISE EXCEPTION 'ACEITOU';
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok, teste, detalhe) VALUES (SQLERRM ILIKE '%' || p_msg || '%', p_teste, left(SQLERRM, 170));
  END;
END $$;

DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  L1 uuid; L2 uuid; P1 uuid;
  a uuid; b uuid; c uuid; d uuid; e uuid; m1 uuid; m2 uuid; f1 uuid;
  j jsonb; n int; s text; x numeric; v date;
  ev0 jsonb; ev1 jsonb; l jsonb; v_ano int; v_mes int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);
  SET CONSTRAINTS ALL IMMEDIATE;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ20 L1', 'ATIVO') RETURNING id INTO L1;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ20 L2', 'ATIVO') RETURNING id INTO L2;
  INSERT INTO pastos (tenant_id, fazenda_id, nome) VALUES (T, F, 'ZZ20 Pasto') RETURNING id INTO P1;

  -- REB-05 ─ data de entrada ──────────────────────────────────────────────────
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, status, peso_inicial, peso_atual, data_nascimento, data_entrada, lote_id)
    VALUES (T, F, 'ZZ20-A', 'M', 'Nelore', 'ATIVO', 200, 200, h - 700, h - 300, L1) RETURNING id INTO a;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, F, a, 205, h - 290);
  INSERT INTO _r(ok,teste) VALUES (true, 'REB-05 pesagem retroativa depois da entrada informada: aceita');
  PERFORM pg_temp.recusa('REB-05 pesagem anterior à data de entrada: recusada e cita a entrada',
    format($q$INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (%L,%L,%L,190,%L)$q$, T, F, a, h - 310),
    to_char(h - 300, 'DD/MM/YYYY'));
  PERFORM pg_temp.recusa('REB-05 data de entrada no futuro: recusada',
    format($q$INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_entrada) VALUES (%L,%L,'ZZ20-FUT','M','ATIVO',%L)$q$, T, F, h + 3),
    'no futuro');
  PERFORM pg_temp.recusa('REB-05 entrada antes do nascimento: recusada pelo CHECK',
    format($q$INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, data_entrada) VALUES (%L,%L,'ZZ20-NASC','M','ATIVO',%L,%L)$q$, T, F, h - 50, h - 60),
    'animais_data_entrada_apos_nascimento');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, origem, data_nascimento)
    VALUES (T, F, 'ZZ20-NASCIDO', 'F', 'ATIVO', 'Nascimento na fazenda', h - 30) RETURNING id INTO b;
  SELECT data_entrada INTO v FROM animais WHERE id = b;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v = h - 30, 'REB-05 nascido na fazenda entra no dia do nascimento (padrão do gatilho)', v::text);
  -- parto grava o nascimento real depois do cadastro: a entrada do nascido na fazenda acompanha
  UPDATE animais SET data_nascimento = h - 10 WHERE id = b;
  SELECT data_entrada INTO v FROM animais WHERE id = b;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v = h - 10, 'REB-05 nascido na fazenda: corrigir o nascimento leva a entrada junto', v::text);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status) VALUES (T, F, 'ZZ20-SEM', 'M', 'ATIVO') RETURNING id INTO c;
  SELECT data_entrada INTO v FROM animais WHERE id = c;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v = h, 'REB-05 sem informar, a entrada é o dia do cadastro', v::text);
  -- animal antigo (coluna vazia): a leitura cai no created_at
  UPDATE animais SET data_entrada = NULL, created_at = now() - interval '40 days' WHERE id = c;
  v := fn_data_entrada_animal(c);
  INSERT INTO _r(ok,teste,detalhe) VALUES (v = h - 40, 'REB-05 animal anterior ao PCT-20 (coluna vazia) lê o created_at', v::text);
  SELECT computed_days_on_farm::int INTO n FROM vw_animais_metricas_dashboard WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 300, 'REB-05 "dias na fazenda" da view conta da data de entrada', n::text);

  -- importação: data_entrada, castrado e created_at sem falsificação
  j := rpc_importar_animais(T, F, jsonb_build_array(
        jsonb_build_object('linha',1,'brinco','ZZ20-IMP1','sexo','M','raca','Nelore','data_nascimento',(h-500)::text,
                           'data_entrada',(h-200)::text,'peso_atual',250,'data_pesagem',(h-150)::text,'castrado','S'),
        jsonb_build_object('linha',2,'brinco','ZZ20-IMP2','sexo','F','raca','Nelore','data_nascimento',(h-500)::text,
                           'peso_atual',230,'data_pesagem',(h-100)::text)));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'ok')::boolean, 'REB-05 importação com data de entrada e pesagem antigas é aceita', left(j::text, 150));
  SELECT data_entrada INTO v FROM animais WHERE tenant_id = T AND brinco = 'ZZ20-IMP1';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v = h - 200, 'REB-05 importação grava data_entrada da linha', v::text);
  INSERT INTO _r(ok,teste) VALUES (true, 'REB-05 importação: pesagem de h-150 aceita pelo gatilho com entrada h-200');
  SELECT (created_at AT TIME ZONE 'America/Sao_Paulo')::date INTO v FROM animais WHERE tenant_id = T AND brinco = 'ZZ20-IMP1';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v = h, 'REB-05 importação não falsifica mais o created_at', v::text);
  SELECT data_entrada INTO v FROM animais WHERE tenant_id = T AND brinco = 'ZZ20-IMP2';
  INSERT INTO _r(ok,teste,detalhe) VALUES (v = h - 100, 'REB-05 importação sem entrada usa a data da pesagem', v::text);
  SELECT castrado::text INTO s FROM animais WHERE tenant_id = T AND brinco = 'ZZ20-IMP1';
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'true', 'REB-10 importação lê a coluna castrado (S)', s);
  j := rpc_importar_animais(T, F, jsonb_build_array(
        jsonb_build_object('linha',1,'brinco','ZZ20-IMP3','sexo','M','raca','Nelore','data_entrada',(h-10)::text,'peso_atual',250,'data_pesagem',(h-20)::text)));
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'ok')::boolean AND j::text LIKE '%anterior à data de entrada%', 'REB-05 importação recusa pesagem antes da entrada', left(j::text, 150));

  -- REB-04 ─ lote sempre com histórico ───────────────────────────────────────
  SELECT count(*) INTO n FROM historico_movimentacao_animal WHERE animal_id = a;
  -- PCT-20g: a edição direta de lote_id (como a tela fazia) agora é recusada pelo gatilho; o histórico nasce da RPC.
  BEGIN
    UPDATE animais SET lote_id = L2 WHERE id = a;
    x := 0;
  EXCEPTION WHEN OTHERS THEN
    x := CASE WHEN SQLERRM LIKE '%Movimentar animais%' THEN 1 ELSE 0 END;
  END;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = 1, 'REB-04 UPDATE direto de lote_id é recusado (PCT-20g)', x::text);
  j := relocate_animals(ARRAY[a], L1, L2, h, 'Alteração direta de lote', T, U, true);
  SELECT count(*) INTO x FROM historico_movimentacao_animal WHERE animal_id = a AND lote_origem_id = L1 AND lote_destino_id = L2 AND motivo = 'Alteração direta de lote';
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = 1, 'REB-04 mudança de lote pela RPC grava o histórico', x::text);
  j := relocate_animals(ARRAY[a], L2, L1, h, 'ZZ20', T, U, true);
  SELECT count(*) INTO x FROM historico_movimentacao_animal WHERE animal_id = a AND lote_destino_id = L1 AND created_at = now();
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = 1, 'REB-04 remanejamento pela RPC não duplica o histórico', x::text || ' ' || left(j::text, 80));

  -- REB-10 ─ castração ─────────────────────────────────────────────────────────
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual, finalidade)
    VALUES (T, F, 'ZZ20-M1', 'M', 'ATIVO', h - 400, 180, 'Corte') RETURNING id INTO m1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual, finalidade)
    VALUES (T, F, 'ZZ20-M2', 'M', 'ATIVO', h - 400, 190, 'Corte') RETURNING id INTO m2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual)
    VALUES (T, F, 'ZZ20-F1', 'F', 'ATIVO', h - 400, 170) RETURNING id INTO f1;
  j := rpc_registrar_castracao(T, ARRAY[m1, m2, f1, a], h - 2, 'BURDIZZO', 'ZZ20 teste');
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'castrados')::int = 3 AND (j->>'ignorados')::int = 1, 'REB-10 3 machos castrados, 1 fêmea ignorada', j::text);
  SELECT count(*) INTO n FROM animais WHERE id IN (m1, m2, a) AND castrado AND data_castracao = h - 2 AND castracao_metodo = 'BURDIZZO';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 3, 'REB-10 grava castrado, data e método', n::text);
  SELECT count(*) INTO n FROM sanidade WHERE animal_id IN (m1, m2, a) AND tipo = 'CIRURGIA' AND titulo = 'Castração' AND status = 'REALIZADO' AND data_manejo = h - 2;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 3, 'REB-10 cada castração aparece na linha do tempo (sanidade CIRURGIA)', n::text);
  j := rpc_registrar_castracao(T, ARRAY[m1, m2], h - 1, 'CIRURGICA', NULL);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'castrados')::int = 0 AND (j->>'ignorados')::int = 2, 'REB-10 já castrado é ignorado', j::text);
  PERFORM pg_temp.recusa('REB-10 data futura recusada',
    format($q$SELECT rpc_registrar_castracao(%L, ARRAY[%L]::uuid[], %L, 'CIRURGICA', NULL)$q$, T, m1, h + 1), 'hoje ou anterior');
  PERFORM pg_temp.recusa('REB-10 método inválido recusado',
    format($q$SELECT rpc_registrar_castracao(%L, ARRAY[%L]::uuid[], %L, 'FACA', NULL)$q$, T, f1, h), 'Método inválido');

  -- REB-12 ─ baixa ─────────────────────────────────────────────────────────────
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, lote_id, pasto_id, data_entrada)
    VALUES (T, F, 'ZZ20-B1', 'M', 'ATIVO', 300, L1, P1, h - 120) RETURNING id INTO d;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, F, d, 300, h - 10);
  PERFORM pg_temp.recusa('REB-12 DESCARTE deixou de ser tipo de baixa',
    format($q$SELECT rpc_baixar_animal(%L, ARRAY[%L]::uuid[], 'DESCARTE', %L)$q$, T, d, h), 'Descarte é uma marca');
  PERFORM pg_temp.recusa('REB-12 abate interno sem peso recusado',
    format($q$SELECT rpc_baixar_animal(%L, ARRAY[%L]::uuid[], 'ABATE_INTERNO', %L)$q$, T, d, h), 'peso do animal abatido');
  PERFORM pg_temp.recusa('REB-12 data anterior à última pesagem recusada',
    format($q$SELECT rpc_baixar_animal(%L, ARRAY[%L]::uuid[], 'MORTE', %L, NULL, 'timpanismo')$q$, T, d, h - 20), 'anterior ao último registro');
  PERFORM pg_temp.recusa('REB-12 peso fora da faixa recusado',
    format($q$SELECT rpc_baixar_animal(%L, ARRAY[%L]::uuid[], 'ABATE_INTERNO', %L, NULL, NULL, 5000, 100)$q$, T, d, h), 'fora da faixa');
  j := rpc_baixar_animal(T, ARRAY[d], 'MORTE', h - 5, 'ZZ20 erro de brinco', 'timpanismo');
  SELECT status || '|' || coalesce(lote_id::text, 'sem') || '|' || coalesce(pasto_id::text, 'sem') || '|' || coalesce(baixa_pasto_id::text, 'sem') INTO s FROM animais WHERE id = d;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'MORTO|sem|sem|' || P1, 'REB-12 baixa por morte guarda o pasto de antes', s);
  PERFORM pg_temp.recusa('REB-12 estorno sem motivo recusado',
    format($q$SELECT rpc_estornar_baixa(%L, ARRAY[%L]::uuid[], 'x')$q$, T, d), 'motivo do estorno');
  j := rpc_estornar_baixa(T, ARRAY[d], 'ZZ20 brinco trocado');
  SELECT status || '|' || coalesce(lote_id::text, 'sem') || '|' || coalesce(pasto_id::text, 'sem') || '|' || coalesce(baixa_data::text, 'sem') INTO s FROM animais WHERE id = d;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'ATIVO|' || L1 || '|' || P1 || '|sem', 'REB-12 estorno volta ATIVO no mesmo lote e pasto e limpa a baixa', s || ' ' || j::text);
  SELECT count(*) INTO n FROM historico_movimentacao_animal WHERE animal_id = d AND (motivo LIKE 'BAIXA MORTE%' OR motivo LIKE 'ESTORNO DE BAIXA%');
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 2, 'REB-12 duas linhas de histórico (baixa e estorno)', n::text);
  j := rpc_baixar_animal(T, ARRAY[d], 'ABATE_INTERNO', h - 1, 'rancho', NULL, 310, 1500, 'GTA 99');
  SELECT baixa_peso_kg::text || '|' || baixa_valor::text || '|' || baixa_documento INTO s FROM animais WHERE id = d;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = '310|1500|GTA 99', 'REB-12 abate interno grava peso, valor e documento', s);
  j := rpc_estornar_baixa(T, ARRAY[d], 'ZZ20 abate lançado errado');
  SELECT count(*) INTO n FROM animais WHERE id = d AND status = 'ATIVO' AND baixa_peso_kg IS NULL AND baixa_valor IS NULL AND baixa_documento IS NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'REB-12 estorno limpa peso, valor e documento', n::text);
  j := rpc_baixar_animal(T, ARRAY[d], 'DOACAO', h, 'ZZ20 doação');
  SELECT status || '|' || baixa_valor::text INTO s FROM animais WHERE id = d;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'VENDIDO|0', 'REB-12 doação: status VENDIDO e valor zero', s);
  j := rpc_estornar_baixa(T, ARRAY[d], 'ZZ20 doação desfeita');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, baixa_data, baixa_tipo) VALUES (T, F, 'ZZ20-VND', 'M', 'VENDIDO', h - 3, 'VENDA') RETURNING id INTO e;
  PERFORM pg_temp.recusa('REB-12 venda de romaneio não se estorna por aqui',
    format($q$SELECT rpc_estornar_baixa(%L, ARRAY[%L]::uuid[], 'tentativa de estorno')$q$, T, e), 'não têm baixa manual');
  -- lote de antes encerrado: volta sem lote
  j := rpc_baixar_animal(T, ARRAY[d], 'MORTE', h, NULL, 'raio');
  UPDATE lotes SET status = 'FINALIZADO' WHERE id = L1;
  j := rpc_estornar_baixa(T, ARRAY[d], 'ZZ20 lote já encerrado');
  SELECT count(*) INTO n FROM animais WHERE id = d AND status = 'ATIVO' AND lote_id IS NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1 AND (j->>'sem_lote')::int = 1, 'REB-12 lote finalizado: o animal volta sem lote', j::text);
  UPDATE lotes SET status = 'ATIVO' WHERE id = L1;
  -- descarte como marca
  j := rpc_marcar_descarte(T, ARRAY[d], true, 'vaca vazia');
  SELECT finalidade || '|' || status INTO s FROM animais WHERE id = d;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = 'Descarte|ATIVO', 'REB-12 descarte é marca: o animal segue ATIVO', s);
  j := rpc_marcar_descarte(T, ARRAY[d], false, NULL);
  SELECT coalesce(finalidade, 'nula') INTO s FROM animais WHERE id = d;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s <> 'Descarte', 'REB-12 desmarcar descarte devolve a finalidade', s);

  -- REB-14 ─ GMD ───────────────────────────────────────────────────────────────
  -- A: 200 kg (h-100), 230 (h-60), 260 (h-5), 262 (h-3) -> fim h-3 (262), início = pesagem mais recente até h-24 = h-60 (230): 32 kg / 57 d
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, lote_id, data_entrada)
    VALUES (T, F, 'ZZ20-GA', 'M', 'ATIVO', 262, L2, h - 200) RETURNING id INTO a;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, F, a, 200, h - 100), (T, F, a, 230, h - 60), (T, F, a, 260, h - 5), (T, F, a, 262, h - 3);
  -- B: 300 (h-80), 330 (h-20): 30 kg / 60 d
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, lote_id, data_entrada)
    VALUES (T, F, 'ZZ20-GB', 'M', 'ATIVO', 330, L2, h - 200) RETURNING id INTO b;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, F, b, 300, h - 80), (T, F, b, 330, h - 20);
  -- C: duas pesagens 3 dias seguidas: sem GMD; D: pesagens antigas fora da janela de 120 dias
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, lote_id, data_entrada)
    VALUES (T, F, 'ZZ20-GC', 'M', 'ATIVO', 340, L2, h - 200) RETURNING id INTO c;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, F, c, 330, h - 8), (T, F, c, 335, h - 5);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual, lote_id, data_entrada)
    VALUES (T, F, 'ZZ20-GD', 'M', 'ATIVO', 400, L2, h - 300) RETURNING id INTO e;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem) VALUES (T, F, e, 350, h - 200), (T, F, e, 400, h - 150);
  SELECT count(*) INTO n FROM fn_gmd_animais(T, ARRAY[a, b, c, e]);
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 2, 'REB-14 só A e B têm GMD: 3 dias de intervalo e pesagens fora da janela não geram', n::text);
  SELECT round(ganho_kg / dias, 4) INTO x FROM fn_gmd_animais(T, ARRAY[a]);
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = round(32.0 / 57, 4), 'REB-14 animal A: 32 kg em 57 dias (pesagem mais recente a 21+ dias do fim)', x::text);
  SELECT gmd INTO x FROM calculate_lotes_gmd(T, ARRAY[L2]);
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = round(62.0 / 117, 3), 'REB-14 lote: soma dos ganhos ÷ soma dos dias (ponderado, não média simples)', x::text);
  SELECT (get_lot_weight_performance(T, L2, NULL)->>'avgGmd')::numeric INTO x;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = round(62.0 / 117, 3), 'REB-14 aba Performance do lote dá o mesmo GMD do lote', x::text);
  SELECT (get_gmd_resumo(T, F, ARRAY[L2])->>'gmd')::numeric INTO x;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = round(62.0 / 117, 3), 'REB-14 get_gmd_resumo (cartões) dá o mesmo GMD', x::text);
  SELECT (get_gmd_resumo(T, F, ARRAY[L2])->>'data_ini')::date INTO v;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v = h - 80, 'REB-14 o resumo informa o período usado (data inicial)', v::text);
  SELECT round(computed_gmd, 4) INTO x FROM vw_animais_metricas_dashboard WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = round(32.0 / 57, 4), 'REB-14 a view (Animais e dossiê) dá o mesmo GMD do animal', x::text);
  SELECT gmd_dias INTO n FROM vw_animais_metricas_dashboard WHERE id = a;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 57, 'REB-14 a view expõe o período (gmd_dias)', n::text);
  -- configuração da fazenda: intervalo mínimo 1 dia faz C ter GMD
  UPDATE fazendas SET configuracoes = jsonb_set(coalesce(configuracoes, '{}'::jsonb), '{pecuaria}', coalesce(configuracoes->'pecuaria', '{}'::jsonb) || '{"gmdIntervaloMinimoDias":3}'::jsonb) WHERE id = F;
  SELECT count(*) INTO n FROM fn_gmd_animais(T, ARRAY[c]);
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'REB-14 intervalo mínimo vem de fazendas.configuracoes.pecuaria', n::text);

  -- REB-15 ─ evolução do rebanho ───────────────────────────────────────────────
  ev0 := rebanho_evolucao(F, h - 30, h);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, origem, data_nascimento, data_entrada) VALUES
    (T, F, 'ZZ20-EN1', 'M', 'ATIVO', 'Nascimento na fazenda', h - 10, h - 10),
    (T, F, 'ZZ20-EN2', 'F', 'ATIVO', 'Nascimento na fazenda', h - 10, h - 10),
    (T, F, 'ZZ20-EO1', 'M', 'ATIVO', 'Adoção', h - 400, h - 20),
    (T, F, 'ZZ20-EK1', 'M', 'ATIVO', 'Adoção', h - 400, h - 100);
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, origem, data_nascimento, data_entrada, baixa_data, baixa_tipo, baixa_causa)
    VALUES (T, F, 'ZZ20-EM1', 'M', 'MORTO', 'Adoção', h - 400, h - 100, h - 5, 'MORTE', 'raio');
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, origem, data_nascimento, data_entrada, baixa_data, baixa_tipo)
    VALUES (T, F, 'ZZ20-EV1', 'M', 'VENDIDO', 'Adoção', h - 600, h - 200, h - 3, 'VENDA');
  ev1 := rebanho_evolucao(F, h - 30, h);
  l := jsonb_build_object(
    'ini', (ev1->'totais'->>'saldo_inicial')::int - (ev0->'totais'->>'saldo_inicial')::int,
    'nasc', (ev1->'totais'->>'nascimentos')::int - (ev0->'totais'->>'nascimentos')::int,
    'outras', (ev1->'totais'->>'outras_entradas')::int - (ev0->'totais'->>'outras_entradas')::int,
    'mortes', (ev1->'totais'->>'mortes')::int - (ev0->'totais'->>'mortes')::int,
    'vendas', (ev1->'totais'->>'vendas')::int - (ev0->'totais'->>'vendas')::int,
    'fim', (ev1->'totais'->>'saldo_final')::int - (ev0->'totais'->>'saldo_final')::int);
  INSERT INTO _r(ok,teste,detalhe) VALUES (l = '{"ini":3,"nasc":2,"outras":1,"mortes":1,"vendas":1,"fim":4}'::jsonb,
    'REB-15 saldo inicial 3 + 2 nascimentos + 1 entrada − 1 morte − 1 venda = saldo final 4', l::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((ev1->'totais'->>'diferenca')::int = 0
      AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(ev1->'linhas') li WHERE (li->>'diferenca')::int <> 0),
    'REB-15 a diferença é zero no total e em cada linha (sexo × era)', ev1->'totais'->>'diferenca');
  INSERT INTO _r(ok,teste,detalhe) VALUES (EXISTS (SELECT 1 FROM jsonb_array_elements(ev1->'linhas') li WHERE li->>'era' = '0-12' AND (li->>'nascimentos')::int >= 2),
    'REB-15 os nascidos aparecem na era 0-12', NULL);

  -- fechamento: animal fora do rebanho sem data de saída trava o mês
  v_ano := extract(year FROM h - 70)::int; v_mes := extract(month FROM h - 70)::int;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_entrada) VALUES (T, F, 'ZZ20-SD', 'M', 'MORTO', h - 300) RETURNING id INTO d;
  PERFORM pg_temp.recusa('REB-15 fechar o mês com animal morto sem data de saída: recusado',
    format($q$SELECT rebanho_fechar_periodo(NULL, %s, %s)$q$, v_ano, v_mes), 'sem data de saída');
  UPDATE animais SET deleted_at = now() WHERE id = d;
  PERFORM rebanho_fechar_periodo(NULL, v_ano, v_mes);
  SELECT (resumo->'evolucao'->'totais'->>'diferenca') INTO s FROM periodos_rebanho WHERE tenant_id = T AND fazenda_id IS NULL AND ano = v_ano AND mes = v_mes;
  INSERT INTO _r(ok,teste,detalhe) VALUES (s = '0', 'REB-15 fechamento grava a evolução do mês no resumo (diferença 0)', s);
  PERFORM pg_temp.recusa('REB-15 mês fechado trava a entrada retroativa de animal',
    format($q$INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_entrada) VALUES (%L,%L,'ZZ20-RETRO','M','ATIVO',%L)$q$, T, F, make_date(v_ano, v_mes, 10)),
    'REBANHO_PERIODO_FECHADO');
  PERFORM pg_temp.recusa('REB-15 mês fechado trava movimentação de lote com data dentro do mês',
    format($q$INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_destino_id, data_movimentacao, motivo) VALUES (%L,%L,%L,%L,%L,'ZZ20')$q$, T, F, a, L1, make_date(v_ano, v_mes, 10)),
    'REBANHO_PERIODO_FECHADO');
  PERFORM pg_temp.recusa('REB-15 mês fechado trava movimentação de pasto com data dentro do mês',
    format($q$INSERT INTO pasto_movimentacoes (tenant_id, fazenda_id, animal_id, pasto_destino_id, data_entrada, motivo) VALUES (%L,%L,%L,%L,%L,'ZZ20')$q$, T, F, a, P1, make_date(v_ano, v_mes, 10)),
    'REBANHO_PERIODO_FECHADO');
END $t$;

SELECT n, CASE WHEN ok THEN 'OK' ELSE 'FALHA' END AS r, teste, detalhe FROM _r ORDER BY n;
