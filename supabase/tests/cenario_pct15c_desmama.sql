-- Cenário PCT-15c · custo do bezerro usa animais.data_desmama. Rodar DEPOIS do _pct04_preambulo.sql.
-- Para ensaiar antes de aplicar: cat 20261230170000_*.sql _pct04_preambulo.sql este_arquivo > t.sql. Termina em exceção (rollback).
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_lote uuid; a1 uuid; a2 uuid; a3 uuid; v_x numeric; v_n int; v_zz uuid; v_m numeric;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);

  INSERT INTO lotes (tenant_id, fazenda_id, nome, status, finalidade) VALUES (v_t, v_f, 'ZZ15C Lote', 'ATIVO', 'Cria') RETURNING id INTO v_lote;
  -- a1: nasceu há 100 dias, desmamou há 60 (data real); a2: nasceu há 100 dias, sem data de desmama; a3: nasceu há 300 dias, sem data
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, sexo, origem, data_nascimento, data_desmama) VALUES (v_t, v_f, 'ZZ15C-A1', v_lote, 'ATIVO', 'M', 'nascido', v_hoje - 100, v_hoje - 60) RETURNING id INTO a1;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, sexo, origem, data_nascimento) VALUES (v_t, v_f, 'ZZ15C-A2', v_lote, 'ATIVO', 'M', 'nascido', v_hoje - 100) RETURNING id INTO a2;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, sexo, origem, data_nascimento) VALUES (v_t, v_f, 'ZZ15C-A3', v_lote, 'ATIVO', 'M', 'nascido', v_hoje - 300) RETURNING id INTO a3;
  INSERT INTO custos_animal (tenant_id, fazenda_id, animal_id, lote_id, fase, data_consumo, quantidade_consumida, valor_unitario_aplicado, valor_total_aplicado)
    SELECT v_t, v_f, x, v_lote, 'CRIA', d, 100, 1, 100 FROM unnest(ARRAY[a1, a2, a3]) x, unnest(ARRAY[v_hoje - 80, v_hoje - 30]) d;

  SELECT total INTO v_x FROM custo_animais_resumo(v_t, ARRAY[a1]);
  PERFORM zz04_log('D-06: com data_desmama (há 60 dias) só entra o custo depois dela (R$ 100 dos 2 lançamentos)', v_x = 100, v_x::text);
  SELECT total INTO v_x FROM custo_animais_resumo(v_t, ARRAY[a2]);
  PERFORM zz04_log('D-06: sem data_desmama, nasceu há 100 dias: vale nascimento + 205, custo zero', v_x = 0, v_x::text);
  SELECT total INTO v_x FROM custo_animais_resumo(v_t, ARRAY[a3]);
  PERFORM zz04_log('D-06: sem data_desmama, nasceu há 300 dias: passou do prazo padrão, custo todo (R$ 200)', v_x = 200, v_x::text);
  SELECT count(*), sum(valor) INTO v_n, v_x FROM custo_animal_itens(v_t, a1);
  PERFORM zz04_log('D-06: custo_animal_itens do a1 lista só o lançamento depois da desmama', v_n = 1 AND v_x = 100, v_n || '/' || v_x);
  SELECT count(*) INTO v_n FROM custo_animal_itens(v_t, a2);
  PERFORM zz04_log('D-06: custo_animal_itens do a2 (sem data) segue vazio', v_n = 0, v_n::text);
  v_x := (resultado_lote(v_lote)->>'custo_total_com_perdas')::numeric;
  PERFORM zz04_log('INT-07: resultado do lote = soma do motor (100 + 0 + 200)', v_x = 300, v_x::text);

  -- ZZA8 não muda
  SELECT id INTO v_zz FROM lotes WHERE tenant_id = v_t AND nome ILIKE 'ZZA8%' AND deleted_at IS NULL ORDER BY created_at LIMIT 1;
  IF v_zz IS NOT NULL THEN
    v_m := (resultado_lote(v_zz)->>'margem')::numeric;
    PERFORM zz04_log('ZZA8: margem segue R$ 3.035,83 (±0,01)', abs(v_m - 3035.83) <= 0.011, v_m::text);
  END IF;
END
$c$;

SELECT zz04_fim();
