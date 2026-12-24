-- Lote 10 (FRO-05 a FRO-10 e FRO-14). NÃO roda sozinho e NÃO tem BEGIN/ROLLBACK:
-- monte BEGIN; + migrations 20270501100000, 20270501200000 e 20270502100000 a 20270502300000 (se não aplicadas) + este arquivo.
-- O RAISE do fim desfaz tudo. Tenant ZZ FAZENDA ANALISE 1223.
DO $caso$
DECLARE
  t uuid := 'f1542e32-96ab-4830-98d7-b5c83a734d5a';
  f uuid := 'a92a1042-96ce-45c4-ada1-af2ba0693710';
  u1 uuid := 'bce32e35-aa2b-4700-b265-95ec06afab4c';
  lo uuid := '51cba3dd-5754-4fad-9603-3d05bc3c4a79';
  hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  mz date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date;
  ma date := (date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo')) - interval '1 month')::date;
  tr uuid; cam uuid; nova uuid; dre uuid; velha uuid; q uuid; q2 uuid; q3 uuid; a1 uuid; a2 uuid; a3 uuid; tq uuid; cb uuid; d uuid; peca uuid; dp uuid;
  os uuid; os2 uuid; bf uuid; cat uuid; msg text; rel text; falhas int; j jsonb; n1 numeric; n2 numeric; b0 numeric; i int; pl text;
  ts0 timestamptz := (hoje - 8)::timestamp AT TIME ZONE 'America/Sao_Paulo';
BEGIN
  UPDATE tenants SET plano = NULL WHERE id = t;
  UPDATE periodos_contabeis SET status = 'ABERTO', data_bloqueio_automatico = NULL WHERE tenant_id = t;
  UPDATE categorias_sistema SET is_custeio_rateio = false WHERE tenant_id = t;
  CREATE TEMP TABLE zz(k serial, n text, obt text, esp text) ON COMMIT DROP;
  GRANT ALL ON zz TO authenticated; GRANT ALL ON SEQUENCE zz_k_seq TO authenticated;
  INSERT INTO frota_operadores (tenant_id, nome, custo_hora) VALUES (t, 'ZZ10 TRATORISTA', 25);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, combustivel, custo_hora_referencia, created_at)
    VALUES (t, f, 'ZZ10 TRATOR', 'Trator', 'TRATOR', 'Horímetro', 1000, 'Diesel', 100, now() - interval '90 days') RETURNING id INTO tr;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, quilometragem_atual, combustivel, custo_hora_referencia, created_at)
    VALUES (t, f, 'ZZ10 CAMINHAO', 'Caminhão', 'CAMINHAO', 'Odômetro', 1000, 'Diesel', 2, now() - interval '90 days') RETURNING id INTO cam;
  PERFORM set_config('request.jwt.claims', json_build_object('sub', u1, 'role', 'authenticated')::text, true);
  EXECUTE 'SET LOCAL ROLE authenticated';

  -- ── FRO-06: operador no custo do animal, uma única vez ──
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, lote_id, operador) VALUES (t, tr, hoje, 4, 'Trato do gado', lo, 'ZZ10 TRATORISTA') RETURNING id INTO a1;
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, lote_id, operador) VALUES (t, cam, hoje, 450, 'Transporte de animais', lo, 'ZZ10 TRATORISTA') RETURNING id INTO a2;
  INSERT INTO zz(n, obt, esp) SELECT 'motorista em km sem horas informadas não vira km x R$/hora', trim_scale(custo_operador)::text, '0' FROM frota_apontamentos WHERE id = a2;
  UPDATE frota_apontamentos SET horas_operador = 6 WHERE id = a2;
  INSERT INTO zz(n, obt, esp) SELECT 'com 6 horas do motorista', trim_scale(custo_operador)::text, '150' FROM frota_apontamentos WHERE id = a2;
  BEGIN UPDATE frota_apontamentos SET horas_operador = 30 WHERE id = a2; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 32); END;
  INSERT INTO zz(n, obt, esp) VALUES ('mais de 24 h num dia é recusado', msg, 'As horas do operador não passam ');
  INSERT INTO zz(n, obt, esp) SELECT 'custo do trator no animal = máquina + operador (400+100)', round(sum(custo_rateado), 2)::text, '500.00' FROM vw_frota_maquinario_animal WHERE apontamento_id = a1;
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) SELECT 'lançamentos do custo do animal batem', round(sum(valor), 2)::text, '1550.00' FROM vw_custo_animal_lancamentos WHERE origem = 'frota_apontamentos' AND origem_id IN (a1, a2);
  EXECUTE 'SET LOCAL ROLE authenticated';
  SELECT sum(custo) INTO n1 FROM vw_frota_rateio WHERE tenant_id = t AND destino_id = lo;
  SELECT sum(custo_rateado) INTO n2 FROM vw_frota_maquinario_animal WHERE tenant_id = t AND lote_id = lo;
  INSERT INTO zz(n, obt, esp) VALUES ('rateio da Frota = custo nos animais', round(n2, 2)::text, round(n1, 2)::text);
  INSERT INTO zz(n, obt, esp) SELECT 'custeio mostra o mesmo total', round((get_dashboard_custeio(t) ->> 'custo_maquinario_lotes')::numeric, 2)::text,
    (SELECT round(sum(custo), 2)::text FROM vw_frota_rateio WHERE tenant_id = t AND destino_tipo = 'LOTE');
  EXECUTE 'RESET ROLE';
  INSERT INTO categorias_sistema (tenant_id, nome, modulo, is_custeio_rateio) VALUES (t, 'ZZ10 Folha de pagamento', 'financeiro', true) RETURNING id INTO cat;
  EXECUTE 'SET LOCAL ROLE authenticated';
  INSERT INTO zz(n, obt, esp) SELECT 'folha já rateada: o operador não entra de novo', round(sum(custo_rateado), 2)::text, '400.00' FROM vw_frota_maquinario_animal WHERE apontamento_id = a1;
  SELECT sum(custo) INTO n1 FROM vw_frota_rateio WHERE tenant_id = t AND destino_id = lo;
  SELECT sum(custo_rateado) INTO n2 FROM vw_frota_maquinario_animal WHERE tenant_id = t AND lote_id = lo;
  INSERT INTO zz(n, obt, esp) VALUES ('com a folha rateada, rateio e animal continuam iguais', round(n2, 2)::text, round(n1, 2)::text);
  EXECUTE 'RESET ROLE';
  DELETE FROM categorias_sistema WHERE id = cat;

  -- frete: caminhão (2,00/km) + horas do motorista; pasto recebe a mesma conta do lote
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM frota_frete_salvar(jsonb_build_object('tipo', 'INTERNO', 'origem', 'ZZ10 X', 'destino', 'ZZ10 Y', 'data', hoje, 'lote_id', lo, 'maquina_id', cam, 'uso', 300, 'operador', 'ZZ10 TRATORISTA', 'horas_operador', 30));
  SELECT id INTO a3 FROM frota_fretes WHERE tenant_id = t AND origem = 'ZZ10 X';
  INSERT INTO zz(n, obt, esp) SELECT 'frete de dois dias: 300 km x 2 + 30 h x 25', trim_scale(custo_total) || '/' || trim_scale(horas_operador), '1350/30' FROM vw_frota_fretes WHERE id = a3;
  PERFORM frota_frete_salvar(jsonb_build_object('id', a3, 'tipo', 'INTERNO', 'origem', 'ZZ10 X', 'destino', 'ZZ10 Y', 'data', hoje, 'lote_id', lo, 'maquina_id', cam, 'uso', 310, 'operador', 'ZZ10 TRATORISTA'));
  INSERT INTO zz(n, obt, esp) SELECT 'editado por aparelho com a versão antiga, mantém as horas', trim_scale(custo_total)::text, '1370' FROM vw_frota_fretes WHERE id = a3;
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, pasto_id, operador) VALUES (t, tr, hoje, 4, 'Roçada', '14ac9b5e-ed02-4628-863a-466a0817beba', 'ZZ10 TRATORISTA') RETURNING id INTO a1;
  EXECUTE 'RESET ROLE';
  INSERT INTO zz(n, obt, esp) SELECT 'pasto: máquina + operador nos animais', round(sum(custo_rateado), 2)::text, '500.00' FROM vw_pasto_maquinario_animal WHERE apontamento_id = a1;
  INSERT INTO zz(n, obt, esp) SELECT 'soma da Frota = soma dos animais, ao centavo',
    (SELECT round(sum(valor), 2)::text FROM vw_custo_animal_lancamentos WHERE tenant_id = t AND origem = 'frota_apontamentos'),
    (SELECT round(sum(custo), 2)::text FROM vw_frota_rateio WHERE tenant_id = t AND destino_tipo IN ('LOTE', 'PASTO'));

  -- ── FRO-05: apontamento sem custo ──
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, combustivel, created_at)
    VALUES (t, f, 'ZZ10 NOVA', 'Trator', 'TRATOR', 'Horímetro', 100, 'Diesel', now() - interval '90 days') RETURNING id INTO nova;
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, lote_id) VALUES (t, nova, hoje, 5, 'Outros', lo) RETURNING id INTO a1;
  INSERT INTO frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, lote_id) VALUES (t, nova, ma + 3, 5, 'Outros', lo) RETURNING id INTO a2;
  EXECUTE 'SET LOCAL ROLE authenticated';
  j := frota_recalcular_sem_custo();
  INSERT INTO zz(n, obt, esp) SELECT 'sem custo medido nem referência, avisa e não inventa', (j ->> 'sem_base') || '/' || coalesce(custo_total::text, 'nulo'), '2/nulo' FROM frota_apontamentos WHERE id = a1;
  EXECUTE 'RESET ROLE';
  INSERT INTO periodos_contabeis (tenant_id, ano, mes, status) VALUES (t, extract(year FROM ma), extract(month FROM ma), 'FECHADO')
    ON CONFLICT DO NOTHING;
  UPDATE periodos_contabeis SET status = 'FECHADO' WHERE tenant_id = t AND ano = extract(year FROM ma) AND mes = extract(month FROM ma);
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN UPDATE maquinas SET custo_hora_referencia = 80 WHERE id = nova; msg := 'salvou'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 60); END;
  INSERT INTO zz(n, obt, esp) VALUES ('mês fechado não impede salvar a referência da máquina', msg, 'salvou');
  INSERT INTO zz(n, obt, esp) SELECT 'mês aberto recebe a referência; mês fechado não muda',
    string_agg(coalesce(trim_scale(custo_total)::text || ' ' || custo_origem, 'nulo'), '/' ORDER BY data DESC), '400 REFERENCIA/nulo' FROM frota_apontamentos WHERE id IN (a1, a2);
  EXECUTE 'RESET ROLE';
  UPDATE periodos_contabeis SET status = 'ABERTO' WHERE tenant_id = t;
  INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor)
    VALUES (t, f, nova, hoje - 60, 100, 600, 100), (t, f, nova, hoje - 30, 100, 600, 160), (t, f, nova, hoje - 1, 100, 600, 220);
  PERFORM fn_frota_recalcular_referencia();
  SELECT custo_por_unidade INTO n1 FROM vw_frota_custo_maquina WHERE maquina_id = nova;
  INSERT INTO zz(n, obt, esp) SELECT 'com custo medido, a rotina completa os dois', count(*) || '/' || bool_and(custo_unitario = n1), '2/true' FROM frota_apontamentos WHERE id IN (a1, a2) AND custo_origem = 'MEDIDO';

  -- ── FRO-07: paradas ──
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, created_at) VALUES (t, f, 'ZZ10 Q', 'Trator', 'TRATOR', 'Horímetro', 500, now() - interval '90 days') RETURNING id INTO q;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, created_at) VALUES (t, f, 'ZZ10 Q2', 'Trator', 'TRATOR', 'Horímetro', 500, now() - interval '90 days') RETURNING id INTO q2;
  EXECUTE 'SET LOCAL ROLE authenticated';
  b0 := (frota_indicadores(t, f, hoje - 9, hoje) ->> 'horas_paradas')::numeric;
  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status) VALUES (t, f, q, 'corretiva', 'lanterna', hoje - 9, 'open') RETURNING id INTO os;
  INSERT INTO zz(n, obt, esp) SELECT 'OS aberta há 9 dias com a máquina trabalhando = 0 h', ((frota_indicadores(t, f, hoje - 9, hoje) ->> 'horas_paradas')::numeric - b0)::text, '0.0';
  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, data_fim, status, parada_inicio, parada_fim, responsavel, valor_medidor)
    VALUES (t, f, q, 'preventiva', 'revisao', hoje - 8, ts0 + interval '15 hours', 'completed', ts0 + interval '8 hours', ts0 + interval '14 hours', 'M', 500);
  INSERT INTO zz(n, obt, esp) SELECT 'preventiva de 6 h conta', ((frota_indicadores(t, f, hoje - 9, hoje) ->> 'horas_paradas')::numeric - b0)::text, '6.0';
  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, data_fim, status, parada_inicio, parada_fim, responsavel)
    VALUES (t, f, q, 'corretiva', 'mangueira', hoje - 8, ts0 + interval '17 hours', 'completed', ts0 + interval '10 hours', ts0 + interval '16 hours', 'M');
  INSERT INTO zz(n, obt, esp) SELECT 'duas OS ao mesmo tempo (8-14 e 10-16) = 8 h, não 12', ((frota_indicadores(t, f, hoje - 9, hoje) ->> 'horas_paradas')::numeric - b0)::text, '8.0';
  PERFORM salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'id', os, 'status', 'in_progress'));
  INSERT INTO zz(n, obt, esp) SELECT 'entrou na oficina: a parada começa agora', (parada_inicio = now())::text || '/' || coalesce(parada_fim::text, 'aberta'), 'true/aberta' FROM manutencao_frota WHERE id = os;
  PERFORM concluir_manutencao_frota(jsonb_build_object('id', os, 'tenant_id', t, 'responsavel', 'M', 'data_fim', to_char(hoje, 'YYYY-MM-DD') || 'T00:00:00'));
  INSERT INTO zz(n, obt, esp) SELECT 'concluída: a parada termina', (parada_fim >= parada_inicio)::text, 'true' FROM manutencao_frota WHERE id = os;
  INSERT INTO frota_checklists (tenant_id, maquina_id, data, itens) VALUES (t, q2, hoje, '[{"item":"Freios","ok":false,"critico":true}]');
  SELECT id INTO os2 FROM manutencao_frota WHERE maquina_id = q2;
  INSERT INTO zz(n, obt, esp) SELECT 'bloqueada pelo checklist conta como parada', status || '/' || (parada_inicio IS NOT NULL), 'open/true' FROM manutencao_frota WHERE id = os2;
  PERFORM frota_liberar_maquina(q2, 'encarregado conferiu');
  INSERT INTO zz(n, obt, esp) SELECT 'liberada: a parada termina', (parada_fim IS NOT NULL)::text, 'true' FROM manutencao_frota WHERE id = os2;
  EXECUTE 'RESET ROLE';

  -- ── FRO-08: bomba com comboio ──
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status) VALUES (t, f, 'ZZ10 TANQUE', 'Tanque', 'ativo') RETURNING id INTO tq;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status) VALUES (t, f, 'ZZ10 COMBOIO', 'Tanque', 'ativo') RETURNING id INTO cb;
  INSERT INTO produtos (tenant_id, nome, unidade, tipo_combustivel) VALUES (t, 'ZZ10 DIESEL', 'L', 'DIESEL_S10') RETURNING id INTO d;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao, custo_unitario, responsavel)
    VALUES (t, f, d, tq, 'ENTRADA', 2000, hoje - 20, 6, 'ZZ');
  EXECUTE 'SET LOCAL ROLE authenticated';
  PERFORM registrar_movimentacao_estoque(jsonb_build_object('tenant_id', t, 'fazenda_id', f, 'produto_id', d, 'deposito_id', tq, 'deposito_destino_id', cb, 'tipo', 'TRANSFERENCIA',
     'quantidade', 500, 'data_movimentacao', hoje, 'responsavel', 'ZZ'));
  EXECUTE 'RESET ROLE';
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao, custo_unitario, responsavel, observacao)
    VALUES (t, f, d, tq, 'SAIDA', 300, hoje, 6, 'ZZ', 'abastecimento_id:' || gen_random_uuid()), (t, f, d, tq, 'SAIDA', 40, hoje, 6, 'ZZ', 'Ajuste de inventário — evaporou');
  EXECUTE 'SET LOCAL ROLE authenticated';
  INSERT INTO frota_bomba_fechamentos (tenant_id, fazenda_id, deposito_id, produto_id, data_inicio, data_fim, leitura_inicial, leitura_final) VALUES (t, f, tq, d, hoje - 1, hoje, 1000, 1800) RETURNING id INTO bf;
  INSERT INTO zz(n, obt, esp) SELECT 'bomba 800 L = 300 abastecidos + 500 do comboio (acerto de inventário fora)',
    situacao || '/' || trim_scale(litros_estoque) || '/' || trim_scale(litros_abastecimento) || '/' || trim_scale(litros_transferencia) || '/' || trim_scale(litros_requisicao), 'OK/800/300/500/0'
    FROM vw_frota_bomba_fechamento WHERE id = bf;
  EXECUTE 'RESET ROLE';

  -- ── FRO-14: OS que atravessa o mês ──
  INSERT INTO produtos (tenant_id, nome, unidade) VALUES (t, 'ZZ10 FILTRO', 'UN') RETURNING id INTO peca;
  INSERT INTO depositos (tenant_id, fazenda_id, nome, tipo, status) VALUES (t, f, 'ZZ10 ALMOX', 'Almoxarifado', 'ativo') RETURNING id INTO dp;
  INSERT INTO movimentacoes_estoque (tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao, custo_unitario, responsavel) VALUES (t, f, peca, dp, 'ENTRADA', 10, ma, 50, 'ZZ');
  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status) VALUES (t, f, q, 'corretiva', 'motor', ma + 5, 'waiting_parts') RETURNING id INTO os;
  INSERT INTO manutencao_frota (tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, data_fim, status, custo_mao_obra, responsavel)
    VALUES (t, f, q, 'corretiva', 'ja concluida', ma + 5, (ma + 6)::timestamp + interval '15 hours', 'completed', 70, 'M') RETURNING id INTO os2;
  UPDATE periodos_contabeis SET status = 'FECHADO' WHERE tenant_id = t AND ano = extract(year FROM ma) AND mes = extract(month FROM ma);
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN PERFORM salvar_manutencao_frota(jsonb_build_object('tenant_id', t, 'id', os, 'itens', jsonb_build_array(jsonb_build_object('produto_id', peca, 'deposito_id', dp, 'quantidade', 2)))); msg := 'peça';
    PERFORM concluir_manutencao_frota(jsonb_build_object('id', os, 'tenant_id', t, 'responsavel', 'M', 'custo_mao_obra', 200)); msg := msg || '+conclusão';
  EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 80); END;
  INSERT INTO zz(n, obt, esp) SELECT 'OS de mês fechado recebe peça e é concluída', msg || '/' || trim_scale(custo), 'peça+conclusão/300' FROM manutencao_frota WHERE id = os;
  INSERT INTO zz(n, obt, esp) SELECT 'o custo aparece no mês da conclusão', string_agg(to_char(c.mes, 'MM') || ':' || trim_scale(c.custo_manutencao), ' ' ORDER BY c.mes), to_char(ma, 'MM') || ':70 ' || to_char(mz, 'MM') || ':300'
    FROM vw_frota_conciliacao_mensal c WHERE c.maquina_id = q AND c.custo_manutencao > 0;
  BEGIN UPDATE manutencao_frota SET custo_mao_obra = 1 WHERE id = os2; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 13); END;
  INSERT INTO zz(n, obt, esp) VALUES ('OS concluída em mês fechado não muda de valor', msg, 'PERIOD_CLOSED');
  BEGIN UPDATE manutencao_frota SET status = 'in_progress' WHERE id = os2; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 13); END;
  INSERT INTO zz(n, obt, esp) VALUES ('nem é reaberta (o custo sairia do mês fechado)', msg, 'PERIOD_CLOSED');
  BEGIN DELETE FROM manutencao_frota WHERE id = os2; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 13); END;
  INSERT INTO zz(n, obt, esp) VALUES ('nem é excluída', msg, 'PERIOD_CLOSED');
  EXECUTE 'RESET ROLE';
  UPDATE periodos_contabeis SET status = 'ABERTO' WHERE tenant_id = t;

  -- ── FRO-09: depreciação ── compra 120.000, revenda 0%, 10.000 h, 10 anos: R$ 12/h ou R$ 1.000/mês
  UPDATE maquinas SET valor_compra = NULL WHERE tenant_id = t;
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, valor_compra, valor_residual_pct, vida_util_uso, data_aquisicao, medidor_aquisicao)
    VALUES (t, f, 'ZZ10 DRE', 'Trator', 'TRATOR', 'Horímetro', 8000, 120000, 0, 10000, '2025-01-01', 7000) RETURNING id INTO dre;
  INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_medidor, created_at) VALUES (t, f, dre, '2025-03-02', 10, 7800, '2025-03-02'), (t, f, dre, '2025-03-10', 10, 7900, '2025-03-10');
  INSERT INTO frota_medidor_ajustes (tenant_id, fazenda_id, maquina_id, data, leitura_anterior, leitura_nova, motivo, created_at) VALUES (t, f, dre, '2025-03-15', 7920, 0, 'painel', '2025-03-15');
  UPDATE maquinas SET horimetro_atual = 80, medidor_deslocamento = 7920 WHERE id = dre;
  INSERT INTO abastecimentos (tenant_id, fazenda_id, maquina_id, data, litros, valor_medidor, created_at) VALUES (t, f, dre, '2025-03-28', 10, 80, '2025-03-28');
  EXECUTE 'SET LOCAL ROLE authenticated';
  INSERT INTO zz(n, obt, esp) SELECT 'troca do medidor no mês: 200 h x R$ 12 = 2.400 (era 7.820 h)', valor::text, '2400.00' FROM financeiro_dre_economico('2025-03-01', '2025-03-31', f) WHERE grupo = 'DEPRECIACAO';
  INSERT INTO zz(n, obt, esp) SELECT 'máquina parada deprecia pelo tempo', valor::text || '/' || qtd, '1000.00/1' FROM financeiro_dre_economico('2025-06-01', '2025-06-30', f) WHERE grupo = 'DEPRECIACAO';
  INSERT INTO zz(n, obt, esp) SELECT 'metade do mês, metade do valor', valor::text, '500.00' FROM financeiro_dre_economico('2025-06-01', '2025-06-15', f) WHERE grupo = 'DEPRECIACAO';
  INSERT INTO zz(n, obt, esp) SELECT 'antes da compra não deprecia', count(*)::text, '0' FROM financeiro_dre_economico('2024-06-01', '2024-06-30', f) WHERE grupo = 'DEPRECIACAO';
  EXECUTE 'RESET ROLE';
  UPDATE maquinas SET propriedade = 'Alugado' WHERE id = dre;
  EXECUTE 'SET LOCAL ROLE authenticated';
  INSERT INTO zz(n, obt, esp) SELECT 'máquina alugada não deprecia', count(*)::text, '0' FROM financeiro_dre_economico('2025-06-01', '2025-06-30', f) WHERE grupo = 'DEPRECIACAO';
  EXECUTE 'RESET ROLE';
  UPDATE maquinas SET propriedade = 'Próprio', vida_util_anos = 1 WHERE id = dre;
  INSERT INTO zz(n, obt, esp) SELECT 'a soma nunca passa do valor de compra', round(sum(valor), 2) || '/' || round(sum(greatest(pelo_uso, pelo_tempo)) - sum(valor), 0)::text, '120000.00/' || round(sum(greatest(pelo_uso, pelo_tempo)) - 120000, 0)
    FROM fn_frota_depreciacao_mensal(t, hoje, dre);
  INSERT INTO maquinas (tenant_id, fazenda_id, nome, tipo, classe, tipo_medidor, horimetro_atual, valor_compra, valor_residual_pct, vida_util_uso)
    VALUES (t, f, 'ZZ10 VELHA', 'Trator', 'TRATOR', 'Horímetro', 12000, 300000, 20, 10000) RETURNING id INTO velha;
  EXECUTE 'SET LOCAL ROLE authenticated';
  j := frota_baixar_maquina(velha, hoje, 'SUCATA');
  INSERT INTO zz(n, obt, esp) VALUES ('baixa de máquina com a vida útil vencida: vale o valor de revenda, não o de compra', j ->> 'valor_contabil', '60000.00');
  EXECUTE 'RESET ROLE';

  -- ── FRO-10: limite do plano ──
  SELECT name INTO pl FROM saas_plans WHERE name NOT ILIKE '%porteira%' ORDER BY name LIMIT 1;
  UPDATE maquinas SET status = 'inactive' WHERE id = q2;
  SELECT count(*) INTO i FROM maquinas WHERE tenant_id = t AND status IS DISTINCT FROM 'inactive';
  UPDATE saas_plans SET maquinas_limit = i WHERE name = pl;
  UPDATE tenants SET plano = pl WHERE id = t;
  EXECUTE 'SET LOCAL ROLE authenticated';
  BEGIN UPDATE maquinas SET status = 'active' WHERE id = q2; msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := right(SQLERRM, 36); END;
  INSERT INTO zz(n, obt, esp) VALUES ('reativar além do plano é recusado', msg, 'ou mude de plano para reativar esta.');
  BEGIN PERFORM frota_desfazer_baixa(velha); msg := 'ACEITOU'; EXCEPTION WHEN OTHERS THEN msg := left(SQLERRM, 10); END;
  INSERT INTO zz(n, obt, esp) VALUES ('desfazer a baixa também', msg, 'Seu plano ');
  BEGIN UPDATE maquinas SET status = 'broken' WHERE id = q; UPDATE maquinas SET status = 'active' WHERE id = q; msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('máquina ativa muda de situação à vontade no limite', msg, 'ok');
  UPDATE maquinas SET status = 'inactive' WHERE id = q;
  BEGIN UPDATE maquinas SET status = 'active' WHERE id = q2; msg := 'ok'; EXCEPTION WHEN OTHERS THEN msg := SQLERRM; END;
  INSERT INTO zz(n, obt, esp) VALUES ('com vaga livre, reativa', msg, 'ok');
  EXECUTE 'RESET ROLE';

  SELECT count(*) FILTER (WHERE obt IS DISTINCT FROM zz.esp),
         string_agg(CASE WHEN obt IS DISTINCT FROM zz.esp THEN 'FALHA ' ELSE 'ok    ' END || n || ' [' || coalesce(obt, 'nulo') || CASE WHEN obt IS DISTINCT FROM zz.esp THEN ' | esperado ' || coalesce(zz.esp, 'nulo') ELSE '' END || ']', E'\n' ORDER BY k)
    INTO falhas, rel FROM zz;
  RAISE EXCEPTION E'RELATORIO (% falha(s) de %)\n%', falhas, (SELECT count(*) FROM zz), rel;
END $caso$;
