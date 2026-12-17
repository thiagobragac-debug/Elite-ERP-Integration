-- PCT-20e: a castração aparece na linha do tempo com o próprio título (e não como "Manejo Sanitário").
-- Rodar DEPOIS da migration 20270312110000. Tudo é desfeito no ROLLBACK final.
BEGIN;
DO $$
DECLARE T uuid:='95f3aceb-a6ea-4654-b2c4-95e219f048d3'; F uuid:='c6fa2af6-8eaf-4c91-81e7-268e189b5d8b'; a uuid; t1 text; t2 text; t3 text;
BEGIN
 INSERT INTO animais(tenant_id,fazenda_id,brinco,sexo,status,raca) VALUES (T,F,'ZZ20-V','M','ATIVO','Nelore') RETURNING id INTO a;
 INSERT INTO sanidade(tenant_id,fazenda_id,animal_id,tipo,titulo,data_manejo,status) VALUES (T,F,a,'CIRURGIA','Castração',current_date,'REALIZADO');
 INSERT INTO sanidade(tenant_id,fazenda_id,animal_id,tipo,titulo,produto,data_manejo,status) VALUES (T,F,a,'VACINA','Aftosa','Vacina X',current_date,'REALIZADO');
 INSERT INTO sanidade(tenant_id,fazenda_id,animal_id,tipo,data_manejo,status) VALUES (T,F,a,'OUTRO',current_date,'REALIZADO');
 SELECT title INTO t1 FROM animal_events_timeline WHERE animal_id=a AND title LIKE '%Castra%';
 SELECT title INTO t2 FROM animal_events_timeline WHERE animal_id=a AND title LIKE '%Vacina X%';
 SELECT title INTO t3 FROM animal_events_timeline WHERE animal_id=a AND title = 'Sanidade: Manejo Sanitário';
 IF t1 IS DISTINCT FROM 'Sanidade: Castração' THEN RAISE EXCEPTION 'FALHA castração: %', t1; END IF;
 IF t2 IS DISTINCT FROM 'Sanidade: Vacina X' THEN RAISE EXCEPTION 'FALHA produto: %', t2; END IF;
 IF t3 IS NULL THEN RAISE EXCEPTION 'FALHA sem produto nem título deve cair no texto genérico'; END IF;
 RAISE NOTICE 'OK: castração, produto e genérico';
END $$;
ROLLBACK;
