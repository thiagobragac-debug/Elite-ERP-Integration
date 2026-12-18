-- Cenário PCT-33r: CPA-10. Depois da migration 20270419210000 + _pct04_preambulo.sql.
RESET ROLE;
DO $c$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; v_id uuid := gen_random_uuid();
  v_a1 uuid; v_a2 uuid; v_a3 uuid; r jsonb; m text; n int; v_an jsonb;
BEGIN
  PERFORM zz04_perfil('["all"]'::jsonb);
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  v_an := jsonb_build_array(
    jsonb_build_object('brinco','COMPRA-ZZ33R-001','sexo','M','peso_inicial',300,'peso_atual',300,'valor_compra',1000,'origem','COMPRA','status','QUARENTENA','categoria','Garrote','fazenda_id',v_f),
    jsonb_build_object('brinco','COMPRA-ZZ33R-002','sexo','M','peso_inicial',300,'peso_atual',300,'valor_compra',1000,'origem','COMPRA','status','QUARENTENA','categoria','Garrote','fazenda_id',v_f),
    jsonb_build_object('brinco','COMPRA-ZZ33R-003','sexo','M','peso_inicial',300,'peso_atual',300,'valor_compra',1000,'origem','COMPRA','status','QUARENTENA','categoria','Garrote','fazenda_id',v_f));
  PERFORM rpc_registrar_compra_animais(v_t, jsonb_build_object('id', v_id, 'fazenda_id', v_f, 'fazenda_destino_id', v_f, 'quantidade_cabecas', 3, 'valor_total', 3000,
    'data_compra', v_hoje, 'forma_pagamento', 'avista', 'integracao_financeira', 'existing'), v_an, NULL, '[]'::jsonb);
  SELECT id INTO v_a1 FROM animais WHERE lote_compra_id = v_id AND brinco = 'COMPRA-ZZ33R-001';
  SELECT id INTO v_a2 FROM animais WHERE lote_compra_id = v_id AND brinco = 'COMPRA-ZZ33R-002';
  SELECT id INTO v_a3 FROM animais WHERE lote_compra_id = v_id AND brinco = 'COMPRA-ZZ33R-003';
  -- identifica 2 de 3
  r := rpc_identificar_animais_compra(v_t, v_id, jsonb_build_array(
        jsonb_build_object('animal_id', v_a1, 'brinco', 'ZZ33R-A1', 'sexo', 'F', 'peso', 320, 'brinco_eletronico', '982000123456701'),
        jsonb_build_object('animal_id', v_a2, 'brinco', 'ZZ33R-A2', 'peso', 330),
        jsonb_build_object('animal_id', v_a3, 'brinco', '')));
  PERFORM zz04_log('identifica 2 de 3: contador e pesagens', (r->>'identificados')::int = 2 AND (r->>'provisorios')::int = 1 AND (r->>'total')::int = 3 AND (r->>'pesagens')::int = 2, r::text);
  SELECT count(*) INTO n FROM animais WHERE id = v_a1 AND brinco = 'ZZ33R-A1' AND sexo = 'F' AND peso_atual = 320 AND brinco_eletronico = '982000123456701' AND NOT brinco_provisorio;
  PERFORM zz04_log('brinco, sexo, peso e chip gravados', n = 1, n::text);
  SELECT count(*) INTO n FROM pesagens WHERE animal_id IN (v_a1, v_a2) AND data_pesagem = v_hoje AND peso IN (320, 330) AND deleted_at IS NULL;
  PERFORM zz04_log('pesagem de identificação na data de hoje', n = 2, n::text);
  -- brinco repetido na lista
  m := zz04_tenta(format('SELECT rpc_identificar_animais_compra(%L, %L, %L::jsonb)', v_t, v_id,
        jsonb_build_array(jsonb_build_object('animal_id', v_a3, 'brinco', 'X1'), jsonb_build_object('animal_id', v_a3, 'brinco', 'x1'))::text));
  PERFORM zz04_log('brinco repetido na lista recusado', m ILIKE '%repetidos%', left(m, 80));
  -- brinco que já existe no rebanho
  m := zz04_tenta(format('SELECT rpc_identificar_animais_compra(%L, %L, %L::jsonb)', v_t, v_id,
        jsonb_build_array(jsonb_build_object('animal_id', v_a3, 'brinco', 'ZZ33R-A1'))::text));
  PERFORM zz04_log('brinco já existente no rebanho recusado', m ILIKE '%já existe no rebanho%', left(m, 100));
  -- provisório de volta, já identificado, animal de fora
  m := zz04_tenta(format('SELECT rpc_identificar_animais_compra(%L, %L, %L::jsonb)', v_t, v_id,
        jsonb_build_array(jsonb_build_object('animal_id', v_a3, 'brinco', 'COMPRA-OUTRO'))::text));
  PERFORM zz04_log('brinco ainda provisório recusado', m ILIKE '%ainda é provisório%', left(m, 80));
  m := zz04_tenta(format('SELECT rpc_identificar_animais_compra(%L, %L, %L::jsonb)', v_t, v_id,
        jsonb_build_array(jsonb_build_object('animal_id', v_a1, 'brinco', 'ZZ33R-NOVO'))::text));
  PERFORM zz04_log('animal já identificado recusado', m ILIKE '%já está identificado%', left(m, 80));
  m := zz04_tenta(format('SELECT rpc_identificar_animais_compra(%L, %L, %L::jsonb)', v_t, v_id,
        jsonb_build_array(jsonb_build_object('animal_id', gen_random_uuid(), 'brinco', 'ZZ33R-Z'))::text));
  PERFORM zz04_log('animal que não é da compra recusado', m ILIKE '%não pertence%', left(m, 80));
  -- completa o último
  r := rpc_identificar_animais_compra(v_t, v_id, jsonb_build_array(jsonb_build_object('animal_id', v_a3, 'brinco', 'ZZ33R-A3')));
  PERFORM zz04_log('último identificado: nenhum provisório', (r->>'provisorios')::int = 0, r::text);
  -- sem permissão de animais nem compras
  PERFORM zz04_perfil('{"bovinocultura_romaneios":["read","write"]}'::jsonb);
  SET LOCAL ROLE authenticated;
  m := zz04_tenta(format('SELECT rpc_identificar_animais_compra(%L, %L, %L::jsonb)', v_t, v_id, jsonb_build_array(jsonb_build_object('animal_id', v_a3, 'brinco', 'ZZ33R-Q'))::text));
  RESET ROLE;
  PERFORM zz04_log('perfil sem Rebanho/Compras recusado', m ILIKE '%permissão%', left(m, 80));
END $c$;
SELECT public.zz04_fim();
