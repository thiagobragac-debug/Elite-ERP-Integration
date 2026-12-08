-- Limpa o animal ZZOFF1 e o que o teste da fila offline (reprodução/remanejamento) deixou.
BEGIN;
DO $c$
DECLARE v uuid; n int;
BEGIN
  SELECT id INTO v FROM animais WHERE brinco = 'ZZOFF1' AND tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  IF v IS NULL THEN RAISE NOTICE 'nada a limpar'; RETURN; END IF;
  DELETE FROM eventos_reprodutivos WHERE animal_id = v;
  DELETE FROM historico_movimentacao_animal WHERE animal_id = v;
  DELETE FROM animais WHERE id = v;
  DELETE FROM operacao_idempotencia
   WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3'
     AND (chave LIKE 'repro:%' OR chave LIKE 'remanejar:%') AND created_at > now() - interval '1 day';
  SELECT count(*) INTO n FROM animais WHERE brinco = 'ZZOFF1';
  IF n <> 0 THEN RAISE EXCEPTION 'animal ainda existe'; END IF;
END $c$;
COMMIT;
select (select count(*) from animais where brinco='ZZOFF1') animais,
       (select count(*) from operacao_idempotencia) chaves;

-- ── Teste com usuário não-admin (ZZNA1 + usuário e perfil de teste) ───────────────
BEGIN;
DO $c$
DECLARE v uuid; u uuid;
BEGIN
  SELECT id INTO v FROM animais WHERE brinco = 'ZZNA1' AND tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  IF v IS NOT NULL THEN
    DELETE FROM eventos_reprodutivos WHERE animal_id = v;
    DELETE FROM historico_movimentacao_animal WHERE animal_id = v;
    DELETE FROM animais WHERE id = v;
  END IF;
  DELETE FROM operacao_idempotencia WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' AND (chave LIKE 'repro:%' OR chave LIKE 'remanejar:%' OR chave LIKE 'na-%');
  SELECT id INTO u FROM auth.users WHERE email = 'zz.naoadmin@example.com';
  IF u IS NOT NULL THEN
    DELETE FROM profiles WHERE id = u;
    DELETE FROM auth.identities WHERE user_id = u;
    DELETE FROM auth.users WHERE id = u;
  END IF;
  DELETE FROM perfis_usuario WHERE nome = 'ZZ Teste Nao Admin' AND tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
END $c$;
COMMIT;
select (select count(*) from animais where brinco in ('ZZNA1','ZZOFF1')) animais,
       (select count(*) from auth.users where email='zz.naoadmin@example.com') usuarios,
       (select count(*) from perfis_usuario where nome='ZZ Teste Nao Admin') perfis,
       (select count(*) from operacao_idempotencia) chaves;

-- ── Teste do calendário sanitário (ZZCAL1 + item de teste) ───────────────────────
BEGIN;
DELETE FROM sanidade WHERE animal_id IN (SELECT id FROM animais WHERE brinco = 'ZZCAL1' AND tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3');
DELETE FROM animais WHERE brinco = 'ZZCAL1' AND tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
DELETE FROM calendario_sanitario WHERE nome LIKE 'ZZ %' AND tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
COMMIT;
select (select count(*) from animais where brinco='ZZCAL1') animais, (select count(*) from calendario_sanitario) itens;

-- ── Teste do LGPD (parceiro ZZLGPD) ───────────────────────────────────────────────
BEGIN;
DELETE FROM lgpd_consentimentos WHERE parceiro_id IN (SELECT id FROM parceiros WHERE nome = 'ZZLGPD Fulano' AND tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3');
DELETE FROM lgpd_anonimizacoes WHERE parceiro_id IN (SELECT id FROM parceiros WHERE nome IN ('ZZLGPD Fulano', 'Titular anonimizado (LGPD)') AND tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' AND (nome = 'ZZLGPD Fulano' OR id = '27877763-f67a-42d7-bfc2-0b74b1be2a06'));
DELETE FROM parceiros WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' AND (nome = 'ZZLGPD Fulano' OR id = '27877763-f67a-42d7-bfc2-0b74b1be2a06');
COMMIT;
select (select count(*) from parceiros where nome='ZZLGPD Fulano' or id='27877763-f67a-42d7-bfc2-0b74b1be2a06') parceiros;
