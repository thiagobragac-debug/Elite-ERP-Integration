-- PCT-32 — receituário exigido e dose por concentração/embalagem (SAN-12, SAN-19). Rodar DENTRO de BEGIN ... ROLLBACK,
-- depois da migration 20270306190000.
CREATE TEMP TABLE _r (n serial, ok boolean, teste text, detalhe text) ON COMMIT DROP;
GRANT ALL ON _r TO PUBLIC;
GRANT USAGE ON SEQUENCE _r_n_seq TO PUBLIC;
DO $t$
DECLARE
  T uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  h date := (now() AT TIME ZONE 'America/Sao_Paulo')::date; ecg uuid; vac uuid; a uuid; q numeric;
BEGIN
  PERFORM set_config('request.jwt.claims', json_build_object('sub','4e46f198-1c90-4356-81cd-9a13492ff61c','role','authenticated')::text, true);
  INSERT INTO produtos (tenant_id, nome, unidade, concentracao, unidade_concentracao, exige_receituario, exige_veterinario) VALUES (T,'ZZ32 eCG','ml',200,'UI/ml',true,true) RETURNING id INTO ecg;
  INSERT INTO produtos (tenant_id, nome, unidade, conteudo_embalagem, unidade_conteudo) VALUES (T,'ZZ32 Vacina 50 doses','frasco',50,'dose') RETURNING id INTO vac;
  q := fn_dose_para_estoque_produto('300 UI', 'ml', NULL, 'ZZ32 eCG', ecg);
  INSERT INTO _r(ok,teste,detalhe) VALUES (q = 1.5,'D1 eCG 200 UI/ml em ml: 300 UI baixa 1,5 ml', q::text);
  q := fn_dose_para_estoque_produto('1 dose', 'frasco', NULL, 'ZZ32 Vacina 50 doses', vac) * 100;
  INSERT INTO _r(ok,teste,detalhe) VALUES (q = 2,'D2 frasco de 50 doses: 1 dose x 100 animais = 2 frascos', q::text);
  BEGIN
    PERFORM fn_dose_para_estoque_produto('300 UI', 'ml', NULL, 'ZZ32 outro', NULL);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'D3 sem os dados do produto mantém o erro antigo','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%não converte%','D3 sem os dados do produto mantém o erro antigo', left(SQLERRM,50));
  END;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, status, data_nascimento, peso_atual) VALUES (T,F,'ZZ32-RX','F','ATIVO',h - interval '12 months',300) RETURNING id INTO a;
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','medicamento','titulo','ZZ32 antibiótico','produto','ZZ32 eCG','produto_id',ecg,'dose','1','animal_id',a,'data_manejo',h,'status','REALIZADO','sem_baixa',true))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R1 produto que exige veterinário recusa manejo sem ele','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%exige o veterinário%','R1 produto que exige veterinário recusa manejo sem ele', left(SQLERRM,60));
  END;
  BEGIN
    PERFORM register_health_event(json_build_array(json_build_object('tipo','medicamento','titulo','ZZ32 antibiótico','produto','ZZ32 eCG','produto_id',ecg,'dose','1','animal_id',a,'data_manejo',h,'status','REALIZADO','sem_baixa',true,'veterinario','Dra. Teste'))::json, T, F);
    INSERT INTO _r(ok,teste,detalhe) VALUES (false,'R2 com veterinário mas sem receituário continua recusado','aceitou');
  EXCEPTION WHEN OTHERS THEN
    INSERT INTO _r(ok,teste,detalhe) VALUES (SQLERRM LIKE '%receituário%','R2 com veterinário mas sem receituário continua recusado', left(SQLERRM,60));
  END;
END $t$;
DO $r$ BEGIN RAISE EXCEPTION E'ENSAIO PCT-32 RECEITUARIO (revertido):\n%', (SELECT string_agg(CASE WHEN ok THEN 'OK   ' ELSE 'FALHA' END || ' | ' || teste || ' | ' || COALESCE(detalhe,''), E'\n' ORDER BY n) FROM _r); END $r$;
