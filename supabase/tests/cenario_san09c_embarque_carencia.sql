-- Cenário SAN-09c · embarque usa o dia de Brasília (fn_hoje_tenant) para a carência. Termina em exceção (rollback de tudo).
-- Rodar a partir da raiz: cat supabase/tests/_pct04_preambulo.sql supabase/tests/cenario_san09c_embarque_carencia.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- Carência que termina HOJE (dia do tenant) ainda bloqueia; terminada ontem libera. Com CURRENT_DATE em UTC, depois das 21h
-- de Brasília o dia "hoje" seria o seguinte e o animal que termina hoje seria liberado um dia antes.

SELECT zz04_adm($q$INSERT INTO lotes (id, tenant_id, fazenda_id, nome, status) VALUES
  ('17000000-0000-0000-0000-0000000000e1','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17 Lote carencia','ATIVO')$q$);
SELECT zz04_adm($q$INSERT INTO animais (id, tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial) VALUES
  ('17000000-0000-0000-0000-000000000e01','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17-E1','17000000-0000-0000-0000-0000000000e1','ATIVO',520,400),
  ('17000000-0000-0000-0000-000000000e02','95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','ZZ17-E2','17000000-0000-0000-0000-0000000000e1','ATIVO',520,400)$q$);
SELECT zz04_perfil('{"bovinocultura_romaneios":["read","write","delete"],"bovinocultura_sanidade":["read","write"]}'::jsonb);
-- E1: manejo há 3 dias com carência de 3 → termina hoje. E2: manejo há 4 dias com carência de 3 → terminou ontem.
SELECT zz04_adm($q$INSERT INTO sanidade (tenant_id, fazenda_id, animal_id, tipo, titulo, produto, data_manejo, status, carencia_abate_dias) VALUES
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','17000000-0000-0000-0000-000000000e01','vacina','ZZ17 carencia hoje','x', public.fn_hoje_tenant() - 3, 'REALIZADO', 3),
  ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','17000000-0000-0000-0000-000000000e02','vacina','ZZ17 carencia ontem','x', public.fn_hoje_tenant() - 4, 'REALIZADO', 3)$q$);


SELECT zz04_espera('SAN-09c: carência que termina hoje (dia do tenant) bloqueia o embarque de abate',
  $q$SELECT process_romaneio_embarque(
     '{"tipo_destino":"ABATE","formData":{"comprador":"ZZ17 Frigorifico","destino":"ZZ17","gta_numero":"ZZ17001","gta_serie":"A"},
       "valorTotal":1000,"preco_por_arroba":300,
       "composicaoCarga":[{"animal_id":"17000000-0000-0000-0000-000000000e01","peso_kg":520,"brinco":"ZZ17-E1"}]}'::jsonb,
     '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b')$q$, false, 'carência');
SELECT zz04_espera('SAN-09c: carência terminada ontem libera o embarque',
  $q$SELECT process_romaneio_embarque(
     '{"tipo_destino":"ABATE","formData":{"comprador":"ZZ17 Frigorifico","destino":"ZZ17","gta_numero":"ZZ17002","gta_serie":"A"},
       "valorTotal":1000,"preco_por_arroba":300,
       "composicaoCarga":[{"animal_id":"17000000-0000-0000-0000-000000000e02","peso_kg":520,"brinco":"ZZ17-E2"}]}'::jsonb,
     '95f3aceb-a6ea-4654-b2c4-95e219f048d3','c6fa2af6-8eaf-4c91-81e7-268e189b5d8b')$q$, true);

SELECT zz04_fim();
