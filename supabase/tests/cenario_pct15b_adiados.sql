-- Cenário PCT-15b · itens adiados do PCT-15. Rodar DEPOIS do _pct04_preambulo.sql e com a migration 20261230150000 aplicada
-- (para ensaiar antes de aplicar: cat 20261230150000_*.sql _pct04_preambulo.sql este_arquivo > t.sql). Termina em exceção (rollback).
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_ini timestamptz := ((v_hoje - 60)::timestamp AT TIME ZONE 'America/Sao_Paulo');
  v_lote uuid; a1 uuid; a2 uuid; a3 uuid;
  v_j jsonb; v_k jsonb; v_cfg uuid; v_base numeric; v_cd numeric;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, finalidade) VALUES (v_t, v_f, 'ZZ15B Lote', 'ATIVO', 'Cria') RETURNING id INTO v_lote;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, sexo, peso_atual, peso_inicial, valor_compra, created_at) VALUES (v_t, v_f, 'ZZ15B-A1', v_lote, 'ATIVO', 'F', 500, 400, 3000, v_ini) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, sexo, peso_atual, peso_inicial, valor_compra, created_at) VALUES (v_t, v_f, 'ZZ15B-A2', v_lote, 'ATIVO', 'F', 500, 400, 3000, v_ini) RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, sexo, peso_atual, peso_inicial, valor_compra, created_at) VALUES (v_t, v_f, 'ZZ15B-A3', v_lote, 'ATIVO', 'F', 500, 400, 3000, v_ini) RETURNING id INTO a3;
  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, lote_id, fase, data_consumo, quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado)
    SELECT v_t, v_f, x, v_lote, 'RECRIA', v_hoje - 30, 200, 1, 200 FROM unnest(ARRAY[a1, a2, a3]) x;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem)
    SELECT v_t, v_f, x, 400, v_hoje - 60 FROM unnest(ARRAY[a1, a2, a3]) x;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem)
    SELECT v_t, v_f, x, 500, v_hoje - 1 FROM unnest(ARRAY[a1, a2, a3]) x;

  -- ── VIVO-03: animal solto vivo continua no lote de origem ──
  INSERT INTO historico_movimentacao_animal (tenant_id, fazenda_id, animal_id, lote_origem_id, lote_destino_id, data_movimentacao, motivo, requer_gta, gta_confirmada, fazenda_origem_id)
    VALUES (v_t, v_f, a3, v_lote, NULL, ((v_hoje - 1)::timestamp AT TIME ZONE 'America/Sao_Paulo'), 'ZZ15B solto', false, false, v_f);
  UPDATE animais SET lote_id = NULL WHERE id = a3;
  PERFORM zz04_log('VIVO-03: solto vivo grava o lote de origem em lote_saida_id',
     (SELECT lote_saida_id FROM animais WHERE id = a3) = v_lote, '');
  v_j := resultado_lote(v_lote);
  PERFORM zz04_log('VIVO-03: o lote soma 3 que entraram, 2 atuais e 1 solto vivo; o custo do solto continua no lote',
     (v_j->>'cabecas_entraram')::int = 3 AND (v_j->>'cabecas_atuais')::int = 2 AND (v_j->>'cabecas_soltas')::int = 1
     AND (v_j->>'custo_total_com_perdas')::numeric = 9600, v_j::text);
  v_base := (v_j->>'custo_producao_com_perdas')::numeric;
  v_cd := (v_j->>'cabeca_dias')::numeric;

  -- ── Custo fixo por cabeça-dia entra no custo e na margem ──
  SELECT id INTO v_cfg FROM fazendas WHERE tenant_id = v_t ORDER BY created_at, id LIMIT 1;
  PERFORM zz04_adm(format($q$UPDATE fazendas SET configuracoes = jsonb_set(coalesce(configuracoes, '{}'::jsonb), '{pecuaria}', coalesce(configuracoes->'pecuaria', '{}'::jsonb) || '{"custoFixoCabDia":2}'::jsonb) WHERE id = '%s'$q$, v_cfg));
  v_j := resultado_lote(v_lote);
  PERFORM zz04_log('PNL-01: custo fixo R$ 2 por cabeça-dia soma 2 × cabeça-dias ao custo de produção',
     v_cd > 0 AND (v_j->>'custo_fixo_lote')::numeric = round(2 * v_cd, 2)
     AND (v_j->>'custo_producao_com_perdas')::numeric = round(v_base + 2 * v_cd, 2),
     v_j::text || ' base=' || v_base || ' cd=' || v_cd);
  v_k := get_dashboard_custeio(v_t, v_f, 52, NULL, 0, v_lote);
  PERFORM zz04_log('PNL-01: painel (recortado no lote) = mesmo custo da @ produzida do lote, com o custo fixo',
     (v_k->>'custo_arroba_produzida')::numeric = (v_j->>'custo_arroba_produzida')::numeric
     AND (v_k->>'custo_cabeca_dia')::numeric = (v_j->>'custo_cabeca_dia')::numeric, v_k::text || ' | ' || v_j::text);

  -- ── Margem só de animal de engorda ──
  PERFORM zz04_log('PNL-01: lote de cria com fêmeas não entra na margem (0 animais de engorda)',
     (v_k->>'animais_engorda')::int = 0, v_k::text);
  UPDATE lotes SET finalidade = 'Engorda' WHERE id = v_lote;
  v_k := get_dashboard_custeio(v_t, v_f, 52, 300, 0, v_lote);
  PERFORM zz04_log('PNL-01: lote de engorda entra na margem (2 animais vivos no lote)',
     (v_k->>'animais_engorda')::int = 2 AND v_k->>'margem_cabeca' IS NOT NULL, v_k::text);

  -- ── Custo da @ produzida na janela de 90 dias ──
  v_k := get_dashboard_custo_arroba_produzida(v_t, v_f, 90);
  PERFORM zz04_log('PNL-01: janela de 90 dias lê os mesmos pares de pesagem (ganho de 300 kg = 10,4 @)',
     (v_k->>'animais_com_pesagem')::int >= 3 AND (v_k->>'ganho_kg')::numeric >= 300 AND (v_k->>'arrobas_produzidas')::numeric >= 10.4, v_k::text);
  PERFORM zz04_log('PNL-01: custo da @ produzida do período (custos + custo fixo) ÷ @ ganhas é calculado',
     (v_k->>'custo_arroba_produzida') IS NOT NULL AND (v_k->>'custos_periodo')::numeric >= 600 AND (v_k->>'custo_fixo_periodo')::numeric > 0, v_k::text);
END
$c$;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"sub":"4e46f198-1c90-4356-81cd-9a13492ff61c","role":"authenticated"}', true);
SELECT zz04_perfil('{"bovinocultura_lotes":["read","write"]}'::jsonb);
DO $g$
DECLARE v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
BEGIN
  PERFORM zz04_log('guarda: custo da @ produzida do período devolve sem_permissao sem financeiro:read',
     (get_dashboard_custo_arroba_produzida(v_t, NULL, 90))->>'sem_permissao' = 'true', '');
END
$g$;

SELECT zz04_fim();
