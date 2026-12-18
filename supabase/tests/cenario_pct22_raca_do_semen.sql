-- Cenário PCT-22 / REP-12(c): raça do sêmen na partida. Termina em RAISE: nada fica no banco.
-- Antes de aplicar a migration 20270420100000: concatenar BEGIN; + a migration + este arquivo num só .sql e rodar com
--   npx supabase db query --linked -f <arquivo>; o RAISE do final aborta a transação e desfaz também o DDL.
-- Depois de aplicada: rodar só este arquivo.
DO $cenario$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_u uuid := '4e46f198-1c90-4356-81cd-9a13492ff61c';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_d0 date := v_hoje - 300;
  v_ins jsonb; v_res text := ''; v_ok int := 0; v_falha int := 0;
  v_s_angus uuid; v_s_nelore uuid; v_s_sem uuid; v_s_here uuid; v_touro uuid;
  v_vaca uuid; v_ev uuid; x RECORD; k int;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_u, 'role', 'authenticated')::text, true);
  v_ins := jsonb_build_object('tenant_id', v_t, 'fazenda_id', v_f);
  CREATE TEMP TABLE zz(ok boolean, txt text) ON COMMIT DROP;

  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade_medida, raca_semen) VALUES (v_t, v_f, 'ZZ22 Sêmen Angus', 'dose', 'Angus') RETURNING id INTO v_s_angus;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade_medida, raca_semen) VALUES (v_t, v_f, 'ZZ22 Sêmen Nelore', 'dose', 'Nelore') RETURNING id INTO v_s_nelore;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade_medida) VALUES (v_t, v_f, 'ZZ22 Sêmen sem raça', 'dose') RETURNING id INTO v_s_sem;
  INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade_medida, raca_semen) VALUES (v_t, v_f, 'ZZ22 Sêmen Hereford', 'dose', 'Hereford') RETURNING id INTO v_s_here;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, categoria, status, peso_atual, data_nascimento)
    VALUES (v_t, v_f, 'ZZ22-TOURO', 'M', 'Angus', 'Touro', 'ATIVO', 800, v_hoje - 2000) RETURNING id INTO v_touro;

  -- 5 vacas Nelore, cada uma com uma IATF de sêmen diferente, toque Prenha e parto de uma cria.
  -- 1 Angus (cruza)  2 Nelore (mesma raça)  3 sem raça informada  4 touro cadastrado Angus + sêmen Hereford (o touro manda)
  -- 5 evento sem touro em texto, só o produto de sêmen sem raça
  FOR k IN 1..5 LOOP
    INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, categoria, status, peso_atual, data_nascimento)
      VALUES (v_t, v_f, 'ZZ22-S' || k, 'F', 'Nelore', 'Vaca', 'ATIVO', 450, v_hoje - 2000) RETURNING id INTO v_vaca;
    INSERT INTO eventos_reprodutivos (tenant_id, fazenda_id, animal_id, tipo_evento, status, data_evento, touro, semen_produto_id, resultado, metodo_cobertura)
      VALUES (v_t, v_f, v_vaca, 'IATF', 'completed', v_d0, CASE k WHEN 1 THEN 'ZZ22 Sêmen Angus' WHEN 2 THEN 'ZZ22 Sêmen Nelore' WHEN 3 THEN 'ZZ22 Sêmen sem raça' WHEN 4 THEN 'ZZ22-TOURO' ELSE NULL END,
              CASE k WHEN 1 THEN v_s_angus WHEN 2 THEN v_s_nelore WHEN 3 THEN v_s_sem WHEN 4 THEN v_s_here ELSE v_s_sem END, 'Realizada', 'IATF');
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Palpação','data_evento',v_d0 + 40,'status','completed','resultado','Prenha','dias_gestacao',40), v_vaca, 'Prenha', '[]', v_ins);
    PERFORM register_reproduction_event(jsonb_build_object('tipo_evento','Parto','data_evento',v_d0 + 285,'status','completed','resultado','Normal',
      'crias','[{"sexo":"Fêmea","peso_nascimento":"30","vivo":true}]'::jsonb), v_vaca, 'Normal', '[]', v_ins);
  END LOOP;

  SELECT a.raca, a.composicao_racial, a.raca_a_confirmar, a.pai_brinco INTO x FROM animais a WHERE a.mae_brinco = 'ZZ22-S1' AND a.deleted_at IS NULL;
  INSERT INTO zz VALUES (x.raca = 'Cruzado (corte)' AND x.composicao_racial = '½ Angus × ½ Nelore' AND NOT x.raca_a_confirmar, format('REP-12c sêmen Angus em vaca Nelore: %s, %s, a confirmar=%s', x.raca, x.composicao_racial, x.raca_a_confirmar));
  SELECT a.raca, a.composicao_racial, a.raca_a_confirmar INTO x FROM animais a WHERE a.mae_brinco = 'ZZ22-S2' AND a.deleted_at IS NULL;
  INSERT INTO zz VALUES (x.raca = 'Nelore' AND x.composicao_racial IS NULL AND NOT x.raca_a_confirmar, format('REP-12c sêmen da mesma raça: %s, a confirmar=%s', x.raca, x.raca_a_confirmar));
  SELECT a.raca, a.raca_a_confirmar INTO x FROM animais a WHERE a.mae_brinco = 'ZZ22-S3' AND a.deleted_at IS NULL;
  INSERT INTO zz VALUES (x.raca = 'Nelore' AND x.raca_a_confirmar, format('REP-12c sêmen sem raça informada segue a confirmar (%s, %s)', x.raca, x.raca_a_confirmar));
  SELECT a.raca, a.composicao_racial, a.raca_a_confirmar INTO x FROM animais a WHERE a.mae_brinco = 'ZZ22-S4' AND a.deleted_at IS NULL;
  INSERT INTO zz VALUES (x.composicao_racial = '½ Angus × ½ Nelore' AND NOT x.raca_a_confirmar, format('REP-12c touro cadastrado com raça manda sobre a do sêmen (%s)', x.composicao_racial));
  SELECT a.raca, a.raca_a_confirmar, a.pai_brinco INTO x FROM animais a WHERE a.mae_brinco = 'ZZ22-S5' AND a.deleted_at IS NULL;
  INSERT INTO zz VALUES (x.raca_a_confirmar AND x.pai_brinco = 'ZZ22 Sêmen sem raça', format('REP-12c evento só com o produto de sêmen sem raça: pai %s, a confirmar=%s', x.pai_brinco, x.raca_a_confirmar));

  -- o produto de outro tenant não vaza: troca o dono do produto de sêmen Angus e refaz a leitura da função
  UPDATE produtos SET tenant_id = (SELECT id FROM tenants WHERE id <> v_t LIMIT 1) WHERE id = v_s_angus;
  SELECT raca INTO x FROM fn_pai_da_gestacao(v_t, (SELECT id FROM animais WHERE brinco = 'ZZ22-S1' AND tenant_id = v_t), v_d0 + 285, NULL);
  INSERT INTO zz VALUES (x.raca IS NULL, 'REP-12c produto de outro cliente não empresta a raça (' || coalesce(x.raca, 'nula') || ')');

  SELECT count(*) FILTER (WHERE ok), count(*) FILTER (WHERE ok IS NOT TRUE), string_agg(CASE WHEN ok THEN 'OK    ' ELSE 'FALHA ' END || coalesce(txt, '(nulo)'), E'\n') INTO v_ok, v_falha, v_res FROM zz;
  RAISE EXCEPTION E'RESULTADO: % OK, % FALHA (rollback)\n%', v_ok, v_falha, v_res;
END
$cenario$;
