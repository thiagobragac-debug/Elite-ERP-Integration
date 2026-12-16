-- PCT-19 — cenário de ensaio (REB-02, REB-13, REB-16, REB-19). Rodar DENTRO de BEGIN ... ROLLBACK, depois das
-- migrations 20270302100000, 110000 e 120000. Cria dados próprios (prefixo ZZ19) no tenant Elite Agro e devolve uma
-- linha por verificação.
-- Ensaio antes de aplicar (tudo vira rollback pelo erro final):
--   (echo 'BEGIN;'; cat supabase/migrations/20270302100000_*.sql supabase/migrations/20270302110000_*.sql \
--     supabase/migrations/20270302120000_*.sql supabase/tests/cenario_pct19_lote_pasto.sql;
--    echo "DO \$\$ BEGIN RAISE EXCEPTION 'RESULTADO: %', (SELECT string_agg(CASE WHEN ok THEN 'OK' ELSE 'FALHA' END || ' ' || teste || ' | ' || coalesce(detalhe,''), E'\n' ORDER BY n) FROM _r); END \$\$;") > t.sql
--   npx supabase db query --linked -f t.sql
-- Depois de aplicar: (echo 'BEGIN;'; cat cenario_pct19_lote_pasto.sql; echo 'ROLLBACK;') > t.sql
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
  F2 uuid := '73e54c40-6402-45c9-ab79-6017894eaef7';
  U uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  LA uuid; LB uuid; PA uuid; PB uuid; PC uuid; PR uuid; PF2 uuid; PM uuid;
  a1 uuid; a2 uuid; a3 uuid; a4 uuid; a5 uuid; a6 uuid;
  dep uuid; prod uuid; j jsonb; n int; x numeric; y numeric; s text; d date; v record; mid uuid; cm numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', U, 'role', 'authenticated')::text, true);

  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, tipo_capim, status, dias_ocupacao_alvo, dias_descanso_alvo)
    VALUES (T, F, 'ZZ19 PA', 10, 2, 'Marandu', 'grazing', 7, 20) RETURNING id INTO PA;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, F, 'ZZ19 PB', 10, 2, 'resting') RETURNING id INTO PB;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, F, 'ZZ19 PC', 10, 2, 'grazing') RETURNING id INTO PC;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, F, 'ZZ19 PR', 10, 2, 'em_reforma') RETURNING id INTO PR;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, F2, 'ZZ19 PF2', 10, 2, 'grazing') RETURNING id INTO PF2;
  INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, status) VALUES (T, F, 'ZZ19 PM', 20, 2, 'grazing') RETURNING id INTO PM;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, pasto_id) VALUES (T, F, 'ZZ19 LA', 'ATIVO', PA) RETURNING id INTO LA;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, pasto_id) VALUES (T, F, 'ZZ19 LB', 'ATIVO', PC) RETURNING id INTO LB;

  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F, 'ZZ19-1', 'M', 'ATIVO', 450) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F, 'ZZ19-2', 'M', 'ATIVO', 450) RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F, 'ZZ19-3', 'M', 'ATIVO', 225) RETURNING id INTO a3;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F, 'ZZ19-4', 'M', 'ATIVO', 900) RETURNING id INTO a4;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status) VALUES (T, F, 'ZZ19-5', 'M', 'ATIVO') RETURNING id INTO a5;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, peso_atual) VALUES (T, F, 'ZZ19-6', 'M', 'ATIVO', 450) RETURNING id INTO a6;
  UPDATE animais SET data_entrada = h - 90 WHERE tenant_id = T AND brinco LIKE 'ZZ19-%'; -- PCT-31: movimentação não pode ser anterior à entrada

  -- estrutura das funções vivas ───────────────────────────────────────────
  SELECT count(*) INTO n FROM pg_proc WHERE pronamespace = 'public'::regnamespace AND proname IN ('assign_animals','relocate_animals','relocate_animals_idem','processar_lote_pendente');
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 4, 'RPCs de lote: uma só assinatura cada (sem sobrecarga antiga)', n::text);
  SELECT count(*) INTO n FROM pg_proc WHERE proname IN ('assign_animals','relocate_animals','processar_lote_pendente')
     AND prosrc LIKE '%fn_pode_modulo(''bovinocultura_lotes'', ''write'')%' AND prosrc LIKE '%fn_tenant_autorizado%';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 3, 'RPCs de lote mantêm tenant e permissão de lotes', n::text);
  INSERT INTO _r(ok,teste) VALUES ((SELECT prosrc LIKE '%pct13-so-romaneio%' FROM pg_proc WHERE proname = 'relocate_animals'), 'relocate_animals mantém a recusa de outra fazenda (PCT-13)');
  INSERT INTO _r(ok,teste) VALUES (NOT has_function_privilege('anon', 'public.assign_animals(uuid[], uuid, date, text, uuid, uuid, boolean)', 'EXECUTE'), 'assign_animals sem EXECUTE para anon');

  -- REB-02: associar ao lote leva o animal ao pasto do lote ─────────────────
  j := assign_animals(ARRAY[a1, a2, a3, a4, a5], LA, h - 20, 'ZZ19 entrada', T, U);
  SELECT count(*) INTO n FROM animais WHERE id IN (a1,a2,a3,a4,a5) AND pasto_id = PA AND lote_id = LA;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND n = 5 AND (j->>'pasto_movidos')::int = 5, 'REB-02 associar 5 animais ao lote: os 5 vão ao pasto do lote', j::text);
  SELECT count(*), sum(CASE WHEN pasto_origem_id IS NULL AND pasto_destino_id = PA AND data_entrada = h - 20 THEN 1 ELSE 0 END)
    INTO n, x FROM pasto_movimentacoes WHERE animal_id IN (a1,a2,a3,a4,a5);
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 5 AND x = 5, 'REB-02 histórico: 5 linhas, origem vazia, destino PA, data da entrada', n || '/' || x);
  SELECT cabecas, ua, ua_ha INTO v FROM vw_pasto_ocupacao WHERE pasto_id = PA;
  -- UA: 450/450 + 450/450 + 225/450 + 900/450 + 1 (sem peso) = 1+1+0.5+2+1 = 5.5
  INSERT INTO _r(ok,teste,detalhe) VALUES (v.cabecas = 5 AND round(v.ua, 2) = 5.5 AND round(v.ua_ha, 2) = 0.55, 'REB-02 lotação do pasto: 5 cab, 5,5 UA (peso/450; sem peso = 1 UA), 0,55 UA/ha', v.cabecas || ' cab, ' || round(v.ua,2) || ' UA, ' || round(v.ua_ha,3) || ' UA/ha');
  j := get_paddock_lotation_summary(T, F);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'ua_total')::numeric >= 5.5, 'REB-02 resumo do servidor conta a mesma UA', j->>'ua_total');
  SELECT dias_ocupado INTO n FROM vw_pasto_ocupacao WHERE pasto_id = PA;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 20, 'REB-19 ocupado há 20 dias (data real da entrada)', n::text);

  j := assign_animals(ARRAY[a6], LA, h, 'ZZ19 manter', T, U, true);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND (SELECT pasto_id IS NULL AND lote_id = LA FROM animais WHERE id = a6), 'REB-02 "manter no pasto atual": entra no lote e não muda de pasto', j::text);
  UPDATE animais SET lote_id = NULL WHERE id = a6;

  -- lote em pasto em reforma: recusa sem tocar em nada
  UPDATE lotes SET pasto_id = PR WHERE id = LB;
  j := relocate_animals(ARRAY[a1], LA, LB, h, 'ZZ19', T, U);
  SELECT pasto_id, lote_id INTO v FROM animais WHERE id = a1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND v.pasto_id = PA AND v.lote_id = LA, 'REB-02 remanejar para lote em pasto em reforma: recusado, nada muda', j->>'error');
  UPDATE lotes SET pasto_id = PC WHERE id = LB;

  PERFORM pg_temp.recusa('REB-02 trocar o pasto do lote direto (com animais): recusado',
    format('UPDATE lotes SET pasto_id = %L WHERE id = %L', PB, LA), 'Mover de pasto');
  PERFORM pg_temp.recusa('REB-02 pasto de outra fazenda no lote com animais: recusado',
    format('UPDATE lotes SET pasto_id = %L WHERE id = %L', PF2, LA), 'Mover de pasto');

  -- relocate: o animal acompanha o pasto do lote de destino
  j := relocate_animals(ARRAY[a4], LA, LB, h - 3, 'ZZ19', T, U);
  SELECT pasto_id, lote_id INTO v FROM animais WHERE id = a4;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND v.pasto_id = PC AND v.lote_id = LB, 'REB-02 remanejar de lote: animal vai para o pasto do lote de destino', j::text);
  SELECT count(*) INTO n FROM pasto_movimentacoes WHERE animal_id = a4 AND pasto_origem_id = PA AND pasto_destino_id = PC;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'REB-02 remanejar de lote grava a saída de PA e a entrada em PC', n::text);

  -- Mover o lote inteiro (LA: a1,a2,a3,a5) de PA para PB (estava em descanso)
  j := mover_lote_de_pasto(LA, PB, h - 1, 'ZZ19 troca de pasto', 18, 40, true);
  SELECT count(*) INTO n FROM animais WHERE id IN (a1,a2,a3,a5) AND pasto_id = PB;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND n = 4 AND (j->>'movidos')::int = 4 AND (j->>'pasto_origem_vazio')::boolean, 'REB-02 mover lote: 4 animais e pasto do lote vão para PB; PA fica vazio', j::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT pasto_id = PB FROM lotes WHERE id = LA), 'REB-02 lotes.pasto_id acompanha', NULL);
  SELECT count(*) INTO n FROM pasto_movimentacoes WHERE animal_id IN (a1,a2,a3,a5) AND pasto_origem_id = PA AND pasto_destino_id = PB AND data_entrada = h - 1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 4, 'REB-02 histórico do lote: 4 linhas origem PA, destino PB', n::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT status FROM pastos WHERE id = PB) = 'grazing', 'REB-13 destino em descanso volta a "Em pastejo"', (SELECT status FROM pastos WHERE id = PB));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT status FROM pastos WHERE id = PA) = 'resting', 'REB-19 origem vazia foi para descanso (pedido na chamada)', (SELECT status FROM pastos WHERE id = PA));
  SELECT dias_descanso, vazio_desde, cabecas INTO v FROM vw_pasto_ocupacao WHERE pasto_id = PA;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v.cabecas = 0 AND v.dias_descanso = 1 AND v.vazio_desde = h - 1, 'REB-19 PA: vazio desde ontem, em descanso há 1 dia', v.dias_descanso || ' dia(s) desde ' || v.vazio_desde);
  SELECT altura_cm, momento INTO v FROM pasto_manejos WHERE pasto_id = PA AND tipo = 'MEDICAO_ALTURA' ORDER BY created_at DESC LIMIT 1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v.altura_cm = 18 AND v.momento = 'SAIDA', 'REB-19 altura de saída gravada na origem', v.altura_cm || ' ' || v.momento);
  SELECT altura_cm, momento INTO v FROM pasto_manejos WHERE pasto_id = PB AND tipo = 'MEDICAO_ALTURA' ORDER BY created_at DESC LIMIT 1;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v.altura_cm = 40 AND v.momento = 'ENTRADA', 'REB-19 altura de entrada gravada no destino', v.altura_cm || ' ' || v.momento);
  SELECT ultima_altura_cm INTO x FROM vw_pasto_ocupacao WHERE pasto_id = PB;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = 40, 'REB-19 a view mostra a última altura medida', x::text);
  j := mover_lote_de_pasto(LA, PR, h, 'ZZ19', NULL, NULL, false);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND (SELECT pasto_id = PB FROM lotes WHERE id = LA), 'REB-02 mover lote para pasto em reforma: recusado, nada muda', j->>'error');
  j := mover_lote_de_pasto(LA, PF2, h, 'ZZ19', NULL, NULL, false);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND j->>'error' LIKE '%outra fazenda%', 'REB-17 mover lote para pasto de outra fazenda: recusado', j->>'error');
  j := mover_lote_de_pasto(LA, PB, h, 'ZZ19', NULL, NULL, false);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean, 'REB-02 mover lote para o pasto onde já está: recusado', j->>'error');

  -- REB-13: RPC única, idempotente ───────────────────────────────────────────
  j := mover_animais_de_pasto('zz19-chave-1', T, ARRAY[a1, a2], PB, PM, h - 2, 'ZZ19 rotação', NULL, 35, false);
  SELECT count(*) INTO n FROM animais WHERE id IN (a1, a2) AND pasto_id = PM;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND (j->>'movidos')::int = 2 AND n = 2 AND NOT (j->>'origem_vazia')::boolean, 'REB-13 remanejar 2 animais numa chamada só', j::text);
  j := mover_animais_de_pasto('zz19-chave-1', T, ARRAY[a1, a2], PB, PM, h - 2, 'ZZ19 rotação', NULL, 35, false);
  SELECT count(*) INTO n FROM pasto_movimentacoes WHERE animal_id IN (a1, a2) AND pasto_destino_id = PM;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'duplicado')::boolean AND n = 2, 'REB-13 repetir a mesma chave não move nem grava de novo', j::text);
  SELECT count(*) INTO n FROM audit_logs WHERE tenant_id = T AND action = 'TRANSFER_BATCH' AND description LIKE '%2 animal(is) para o pasto%' AND created_at > now() - interval '5 minutes';
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'REB-13 um único registro de auditoria por movimentação (não um por animal)', n::text);
  j := mover_animais_de_pasto('zz19-chave-2', T, ARRAY[a1, a2], PB, PC, h, 'ZZ19', NULL, NULL, false);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND j->>'error' LIKE '%já mudaram de pasto%', 'REB-13 animais que já não estão na origem: nada movido, mensagem clara', j->>'error');
  j := mover_animais_de_pasto('zz19-chave-3', T, ARRAY[a1], PM, PR, h, 'ZZ19', NULL, NULL, false);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND j->>'error' LIKE '%reforma%' AND (SELECT pasto_id = PM FROM animais WHERE id = a1), 'REB-13 destino em reforma: recusado, nada muda', j->>'error');
  j := mover_animais_de_pasto('zz19-chave-4', T, ARRAY[a1], PM, PF2, h, 'ZZ19', NULL, NULL, false);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND (SELECT pasto_id = PM FROM animais WHERE id = a1), 'REB-17 destino em outra fazenda: recusado (exige romaneio)', j->>'error');
  PERFORM pg_temp.recusa('REB-17 fn interna recusa pasto de outra fazenda', format('SELECT fn_mover_animais_pasto(%L, ARRAY[%L]::uuid[], %L, %L, %L)', T, a1, PF2, h, 'x'), 'Romaneio (tipo Transferência)');
  j := mover_animais_de_pasto('zz19-chave-5', T, ARRAY[a1], PM, PC, h + 1, 'ZZ19', NULL, NULL, false);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND j->>'error' LIKE '%futura%', 'REB-13 data futura: recusada', j->>'error');
  j := mover_animais_de_pasto('zz19-chave-6', T, ARRAY[a1], PM, PM, h, 'ZZ19', NULL, NULL, false);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean, 'REB-13 origem igual ao destino: recusado', j->>'error');
  j := mover_animais_de_pasto('zz19-chave-7', T, ARRAY[a1, a2], PM, PC, h - 1, 'ZZ19', 30, NULL, true);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND (j->>'origem_vazia')::boolean AND (j->>'origem_em_descanso')::boolean AND (SELECT status = 'resting' FROM pastos WHERE id = PM), 'REB-13 origem esvaziada vai para descanso quando o usuário pede', j::text);
  SELECT dias_descanso INTO n FROM vw_pasto_ocupacao WHERE pasto_id = PM;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 1, 'REB-19 PM: descanso medido desde a saída (ontem)', n::text);
  SELECT max(dias_ocupado) INTO n FROM vw_pasto_ocupacao WHERE pasto_id = PC;
  INSERT INTO _r(ok,teste,detalhe) VALUES (n = 3, 'REB-19 PC ocupado há 3 dias (animal mais antigo entrou há 3 dias)', n::text);

  -- REB-16: manejo com produto, dose, área, custo e baixa de estoque ────────
  INSERT INTO depositos (tenant_id, fazenda_id, nome, status) VALUES (T, F, 'ZZ19 Dep', 'ativo') RETURNING id INTO dep;
  INSERT INTO produtos (tenant_id, nome, unidade, unidade_medida, is_storable) VALUES (T, 'ZZ19 Ureia', 'kg', 'kg', true) RETURNING id INTO prod;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao)
    VALUES (T, F, prod, dep, 'ENTRADA', 3000, 2, h - 10);
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, custo_unitario, data_movimentacao)
    VALUES (T, F, prod, dep, 'ENTRADA', 1000, 4, h - 2);
  -- 2.000 kg em 20 ha (PM) há 5 dias: custo médio da data = 2,00 (a compra de 4,00 ainda não existia)
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PM, 'tipo', 'ADUBACAO', 'data_manejo', h - 5,
        'produto_id', prod, 'deposito_id', dep, 'quantidade', 2000, 'observacoes', 'ZZ19 adubação', 'chave', 'zz19-manejo-1'));
  SELECT custo_unitario, custo_total, dose_por_ha, area_tratada_ha, quantidade INTO v FROM pasto_manejos WHERE id = (j->>'manejo_id')::uuid;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND v.custo_unitario = 2 AND v.custo_total = 4000 AND v.dose_por_ha = 100 AND v.area_tratada_ha = 20, 'REB-16 2.000 kg em 20 ha: 100 kg/ha, custo da data R$ 2,00/kg = R$ 4.000', j::text);
  SELECT tipo, quantidade, custo_unitario, motivo, centro_custo, pasto_id, data_movimentacao INTO v FROM movimentacoes_estoque WHERE id = (j->>'movimentacao_id')::uuid;
  INSERT INTO _r(ok,teste,detalhe) VALUES (v.tipo = 'SAIDA' AND v.quantidade = 2000 AND v.custo_unitario = 2 AND v.motivo = 'CONSUMO' AND v.centro_custo = 'pasto' AND v.pasto_id = PM AND v.data_movimentacao = h - 5, 'REB-16 saída de estoque com custo médio na data (D-10), centro de custo pasto, na data do manejo', v::text);
  SELECT coalesce(sum(CASE WHEN tipo = 'ENTRADA' THEN quantidade ELSE -quantidade END), 0) INTO x FROM movimentacoes_estoque WHERE produto_id = prod AND deposito_id = dep;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = 2000, 'REB-16 saldo do depósito baixou 2.000 kg (4.000 - 2.000)', x::text);
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT data_ultima_fertilizacao = h - 5 FROM pastos WHERE id = PM), 'REB-16 pasto: última adubação atualizada', (SELECT data_ultima_fertilizacao::text FROM pastos WHERE id = PM));
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PM, 'tipo', 'ADUBACAO', 'data_manejo', h - 5,
        'produto_id', prod, 'deposito_id', dep, 'quantidade', 2000, 'chave', 'zz19-manejo-1'));
  SELECT count(*) INTO n FROM pasto_manejos WHERE pasto_id = PM AND tipo = 'ADUBACAO';
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'duplicado')::boolean AND n = 1, 'REB-16 repetir a chave não baixa estoque duas vezes', j::text);
  -- hoje, pela dose: 50 kg/ha × 20 ha = 1.000 kg, custo médio atual = (1000×2 + 1000×4)/2000 = 3,00
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PM, 'tipo', 'ADUBACAO', 'data_manejo', h,
        'produto_id', prod, 'deposito_id', dep, 'dose_por_ha', 50));
  SELECT custo_unitario, custo_total, quantidade INTO v FROM pasto_manejos WHERE id = (j->>'manejo_id')::uuid;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND v.quantidade = 1000 AND v.custo_unitario = 3 AND v.custo_total = 3000, 'REB-16 dose por hectare × área tratada = quantidade; custo médio de hoje R$ 3,00', j::text);
  SELECT sum(custo_total) INTO x FROM pasto_manejos WHERE pasto_id = PM AND data_manejo >= h - 365 AND deleted_at IS NULL;
  INSERT INTO _r(ok,teste,detalhe) VALUES (x = 7000, 'REB-16 custo de manutenção realizado do pasto (12 meses) = R$ 7.000', x::text);
  -- herbicida com carência: o pasto não aceita animais até acabar
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PM, 'tipo', 'HERBICIDA', 'data_manejo', h, 'carencia_dias', 10, 'novo_status', 'resting'));
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND (SELECT carencia_ate = h + 10 AND status = 'resting' FROM pastos WHERE id = PM), 'REB-16 herbicida sem produto: carência de 10 dias e status gravados', j::text);
  j := mover_animais_de_pasto('zz19-chave-8', T, ARRAY[a3], PB, PM, h, 'ZZ19', NULL, NULL, false);
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean AND j->>'error' LIKE '%carência%', 'REB-16 carência do manejo bloqueia a entrada de animais', j->>'error');
  -- recusas
  PERFORM pg_temp.recusa('REB-16 quantidade acima do saldo: recusado',
    format($q$SELECT registrar_manejo_pasto(jsonb_build_object('tenant_id', %L, 'pasto_id', %L, 'tipo', 'CALAGEM', 'data_manejo', %L, 'produto_id', %L, 'deposito_id', %L, 'quantidade', 99999))$q$, T, PM, h, prod, dep), 'saldo');
  PERFORM pg_temp.recusa('REB-16 produto sem quantidade nem dose: recusado',
    format($q$SELECT registrar_manejo_pasto(jsonb_build_object('tenant_id', %L, 'pasto_id', %L, 'tipo', 'CALAGEM', 'data_manejo', %L, 'produto_id', %L, 'deposito_id', %L))$q$, T, PM, h, prod, dep), 'quantidade do produto');
  PERFORM pg_temp.recusa('REB-16 produto sem depósito: recusado',
    format($q$SELECT registrar_manejo_pasto(jsonb_build_object('tenant_id', %L, 'pasto_id', %L, 'tipo', 'CALAGEM', 'data_manejo', %L, 'produto_id', %L, 'quantidade', 10))$q$, T, PM, h, prod), 'depósito');
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PM, 'tipo', 'ROCADA', 'data_manejo', h + 3));
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean, 'REB-16 manejo com data futura: recusado', j->>'error');
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PM, 'tipo', 'ROCADA', 'data_manejo', h, 'area_tratada_ha', 25));
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean, 'REB-16 área tratada maior que a do pasto: recusada', j->>'error');
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PM, 'tipo', 'MEDICAO_ALTURA', 'data_manejo', h));
  INSERT INTO _r(ok,teste,detalhe) VALUES (NOT (j->>'success')::boolean, 'REB-19 medição de altura sem altura: recusada', j->>'error');
  j := registrar_manejo_pasto(jsonb_build_object('tenant_id', T, 'pasto_id', PM, 'tipo', 'MEDICAO_ALTURA', 'data_manejo', h, 'altura_cm', 27));
  SELECT ultima_altura_cm, ultima_altura_momento INTO v FROM vw_pasto_ocupacao WHERE pasto_id = PM;
  INSERT INTO _r(ok,teste,detalhe) VALUES ((j->>'success')::boolean AND v.ultima_altura_cm = 27 AND v.ultima_altura_momento = 'ROTINA', 'REB-19 medição de altura de rotina aparece como a última', v::text);
  -- a escrita direta na tabela é recusada (só a RPC grava custo e baixa)
  PERFORM pg_temp.recusa('REB-16 gravar manejo direto na tabela: recusado',
    format($q$SET LOCAL ROLE authenticated; INSERT INTO pasto_manejos (tenant_id, pasto_id, tipo, data_manejo, custo_total) VALUES (%L, %L, 'ROCADA', %L, 99999)$q$, T, PM, h), 'row-level security');
  RESET ROLE;

  -- UA = 450 kg em todo o cálculo de lotação da view
  INSERT INTO _r(ok,teste,detalhe) VALUES ((SELECT prosrc FROM pg_proc WHERE proname = 'fn_mover_animais_pasto') IS NOT NULL AND pg_get_viewdef('public.vw_pasto_ocupacao'::regclass) LIKE '%450.0%', 'Convenção UA = 450 kg na view de lotação', NULL);
END $t$;

SELECT n, CASE WHEN ok THEN 'OK' ELSE 'FALHA' END AS r, teste, detalhe FROM _r ORDER BY n;
