-- Cenário PCT-29 · Mercado. Rodar DEPOIS do _pct04_preambulo.sql; termina em exceção (rollback de tudo).
-- Ensaio com as migrations ainda não aplicadas:
--   cat supabase/migrations/20270129100000_*.sql supabase/migrations/20270129110000_*.sql \
--       supabase/migrations/20270129120000_*.sql supabase/tests/_pct04_preambulo.sql \
--       supabase/tests/cenario_pct29_mercado.sql > t.sql
--   npx supabase db query --linked -f t.sql
-- Contra o banco já migrado: só preâmbulo + este arquivo. Os dados ZZ29 nascem e morrem na transação.
--
-- Lote ZZ29: 100 bois comprados a R$ 5.200 (R$ 520.000), 540 kg, rendimento 52% → 1.872 @ → equilíbrio R$ 277,78.

-- ── MER-01: cotação do cliente, perfil de usuário comum ──
SELECT zz04_perfil('{"mercado":["read"]}'::jsonb);
SELECT zz04_espera('MER-01: perfil só leitura não lança cotação',
  $q$INSERT INTO mercado_cotacoes_cliente (tenant_id, indicator, date, value) VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','boi_gordo_cepea',current_date - 1,300)$q$, false, 'row-level security');
SELECT zz04_espera('MER-02: perfil só leitura não muda a praça',
  $q$SELECT mercado_salvar_praca('c6fa2af6-8eaf-4c91-81e7-268e189b5d8b','MT','Cáceres',-18)$q$, false, 'Acesso Negado');
SELECT zz04_espera('MER-01: cliente não liga nem desliga a coleta', $q$SELECT mercado_fonte_salvar(false)$q$, false, 'Acesso Negado');
SELECT zz04_espera('MER-05: cliente não vê a saúde da coleta', $q$SELECT mercado_saude_coleta()$q$, false, 'Acesso Negado');
SELECT zz04_espera('MER-05: cliente não cadastra feriado', $q$INSERT INTO market_feriados VALUES ('2027-03-03','ZZ29')$q$, false, 'row-level security');
SELECT zz04_espera_n('MER-01: cliente não lê número de licença', 'SELECT count(*) FROM mercado_fonte', 0);

SELECT zz04_perfil('{"mercado":["read","write","delete"],"financeiro":["read"]}'::jsonb);
SELECT zz04_espera('MER-01: preço fora da faixa é recusado',
  $q$INSERT INTO mercado_cotacoes_cliente (tenant_id, indicator, date, value) VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','boi_gordo_cepea',current_date - 1,30000)$q$, false, 'fora do esperado');
SELECT zz04_espera('MER-01: data futura é recusada',
  $q$INSERT INTO mercado_cotacoes_cliente (tenant_id, indicator, date, value) VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','boi_gordo_cepea',current_date + 3,300)$q$, false, 'futura');
SELECT zz04_espera('MER-01: cotação para outra empresa é recusada',
  $q$INSERT INTO mercado_cotacoes_cliente (tenant_id, indicator, date, value) SELECT id,'boi_gordo_cepea',current_date - 1,300 FROM (VALUES ('ad7620c4-0000-0000-0000-000000000000'::uuid)) t(id)$q$, false, 'row-level security');

-- ── MER-02: praça, base e origem do preço ──
DO $p$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  j jsonb; v_ind numeric;
BEGIN
  -- parte de um estado conhecido, sem cotação, oferta ou base do cliente
  PERFORM zz04_adm(format($q$DELETE FROM mercado_cotacoes_cliente WHERE tenant_id = '%s'$q$, v_t));
  PERFORM zz04_adm(format($q$DELETE FROM market_ofertas WHERE tenant_id = '%s'$q$, v_t));
  PERFORM zz04_adm(format($q$UPDATE fazendas SET praca_nome = NULL, praca_uf = NULL, base_boi_gordo = NULL WHERE id = '%s'$q$, v_f));
  SELECT value INTO v_ind FROM vw_mercado_cotacoes WHERE indicator = 'boi_gordo_cepea' AND principal ORDER BY date DESC LIMIT 1;

  j := fn_preco_boi_praca(v_t, v_f);
  PERFORM zz04_log('MER-02: sem base, vale o indicador de SP e a origem diz isso',
    j->>'origem' = 'INDICADOR_SP_SEM_BASE' AND (j->>'valor')::numeric = v_ind, j::text);

  PERFORM mercado_salvar_praca(v_f, 'mt', 'Cáceres', -18);
  j := fn_preco_boi_praca(v_t, v_f);
  PERFORM zz04_log('MER-02: base −18 derruba a arroba em R$ 18',
    j->>'origem' = 'INDICADOR_COM_BASE' AND (j->>'valor')::numeric = v_ind - 18 AND j->>'praca_uf' = 'MT', j::text);

  INSERT INTO market_ofertas (tenant_id, comprador, praca, categoria, preco, prazo_dias, data_oferta, validade)
    VALUES (v_t, 'ZZ29 A', 'caceres/MT', 'BOI_GORDO', 303, 30, v_hoje, v_hoje + 3),
           (v_t, 'ZZ29 B', 'Outra praça', 'BOI_GORDO', 999, 0, v_hoje, v_hoje + 3),
           (v_t, 'ZZ29 C', 'Cáceres', 'BOI_GORDO', 500, 0, v_hoje - 40, NULL);
  j := fn_preco_boi_praca(v_t, v_f);
  PERFORM zz04_log('MER-02: oferta da praça a 30 dias vem a valor à vista (303 ÷ 1,01 = 300); outra praça e oferta velha não entram',
    j->>'origem' = 'OFERTAS' AND (j->>'valor')::numeric = 300 AND (j->>'ofertas')::int = 1, j::text);

  INSERT INTO mercado_cotacoes_cliente (tenant_id, fazenda_id, indicator, date, value)
    VALUES (v_t, NULL, 'boi_gordo_cepea', v_hoje, 310), (v_t, v_f, 'boi_gordo_cepea', v_hoje - 1, 300);
  j := fn_preco_boi_praca(v_t, v_f);
  PERFORM zz04_log('MER-02: cotação da fazenda vence a geral e as ofertas',
    j->>'origem' = 'COTACAO_CLIENTE' AND (j->>'valor')::numeric = 300, j::text);
  UPDATE mercado_cotacoes_cliente SET date = v_hoje - 6 WHERE fazenda_id = v_f AND tenant_id = v_t;
  j := fn_preco_boi_praca(v_t, v_f);
  PERFORM zz04_log('MER-02: cotação com mais de 5 dias deixa de valer', (j->>'valor')::numeric = 310, j::text);
  UPDATE mercado_cotacoes_cliente SET date = v_hoje - 1 WHERE fazenda_id = v_f AND tenant_id = v_t;

  PERFORM zz04_espera('MER-01: mesma fazenda, indicador e dia não duplica',
    format($q$INSERT INTO mercado_cotacoes_cliente (tenant_id, indicator, date, value) VALUES ('%s','boi_gordo_cepea','%s',311)$q$, v_t, v_hoje), false, 'duplicate key');
  PERFORM zz04_log('MER-01: com a coleta ligada, a cotação do cliente não entra na série principal',
    NOT EXISTS (SELECT 1 FROM vw_mercado_cotacoes WHERE origem = 'CLIENTE' AND principal)
    AND EXISTS (SELECT 1 FROM vw_mercado_cotacoes WHERE origem = 'CLIENTE'), '');
END $p$;

-- ── MER-03: ponto de equilíbrio do lote ──
RESET ROLE;
DO $l$
DECLARE
  v_t uuid := '95f3aceb-a6ea-4654-b2c4-95e219f048d3';
  v_f uuid := 'c6fa2af6-8eaf-4c91-81e7-268e189b5d8b';
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_lote uuid; v_leve uuid; v_frete uuid; j jsonb; k jsonb;
BEGIN
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ29 Lote', 'ATIVO') RETURNING id INTO v_lote;
  INSERT INTO lotes (tenant_id, fazenda_id, nome, status) VALUES (v_t, v_f, 'ZZ29 Bezerros', 'ATIVO') RETURNING id INTO v_leve;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at)
    SELECT v_t, v_f, 'ZZ29-' || g, v_lote, 'ATIVO', 540, 400, 5200, now() - interval '60 days' FROM generate_series(1, 100) g;
  INSERT INTO animais (tenant_id, fazenda_id, brinco, lote_id, status, peso_atual, peso_inicial, valor_compra, created_at)
    SELECT v_t, v_f, 'ZZ29-B' || g, v_leve, 'ATIVO', 180, 180, 2000, now() - interval '60 days' FROM generate_series(1, 5) g;
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem)
    SELECT v_t, v_f, a.id, 540, v_hoje - CASE WHEN a.brinco = 'ZZ29-1' THEN 59 ELSE 10 END
      FROM animais a WHERE a.lote_id = v_lote AND a.brinco <> 'ZZ29-2';

  j := mercado_ponto_equilibrio(v_t, v_f, v_lote, 52, 0);
  PERFORM zz04_log('MER-03: custo 520.000 e 1.872 @ → R$ 277,78',
    round((j->>'custo_total')::numeric, 2) = 520000 AND round((j->>'arrobas_carcaca')::numeric, 2) = 1872
    AND round((j->>'custo_arroba_estoque')::numeric, 2) = 277.78, j::text);
  PERFORM zz04_log('MER-03: preço da praça do lote (R$ 300) e peso médio 540 kg',
    (j->'preco'->>'valor')::numeric = 300 AND (j->>'peso_medio')::numeric = 540, j::text);
  PERFORM zz04_log('MER-03: pesagem mais antiga de 59 dias e 1 animal sem pesagem',
    (j->>'data_peso_mais_antiga')::date = v_hoje - 59 AND (j->>'animais_sem_pesagem')::int = 1, j::text);
  PERFORM zz04_log('MER-03: custo da @ produzida é o mesmo do resultado_lote (PCT-15)',
    j->'custo_arroba_produzida' IS NOT DISTINCT FROM resultado_lote(v_lote)->'custo_arroba_produzida', j->>'custo_arroba_produzida');
  INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem)
    SELECT v_t, v_f, a.id, 552, v_hoje FROM animais a WHERE a.lote_id = v_lote AND a.brinco = 'ZZ29-3';
  UPDATE animais SET peso_atual = 540 WHERE brinco = 'ZZ29-3' AND lote_id = v_lote;
  k := mercado_ponto_equilibrio(v_t, v_f, v_lote, 52, 0);
  PERFORM zz04_log('MER-03: GMD do lote = 12 kg em 10 dias', (k->>'gmd_30d')::numeric = 1.2, k->>'gmd_30d');
  -- despesa de venda: parâmetro do cliente (padrão 1,5; de 0 a 100; fora disso volta ao padrão)
  PERFORM zz04_log('MER-03: despesa de venda sem configuração é 1,5%', (j->>'despesa_venda_pct')::numeric = 1.5, j->>'despesa_venda_pct');
  PERFORM zz04_adm(format($q$UPDATE fazendas SET configuracoes = jsonb_set(coalesce(configuracoes, '{}'::jsonb), '{pecuaria}', coalesce(configuracoes->'pecuaria', '{}'::jsonb) || '{"despesaVendaPct":2.5}'::jsonb) WHERE id = (SELECT id FROM fazendas WHERE tenant_id = '%s' ORDER BY created_at, id LIMIT 1)$q$, v_t));
  k := mercado_ponto_equilibrio(v_t, v_f, v_lote, 52, 0);
  PERFORM zz04_log('MER-03: despesa de venda configurada em 2,5%', (k->>'despesa_venda_pct')::numeric = 2.5, k->>'despesa_venda_pct');
  PERFORM zz04_adm(format($q$UPDATE fazendas SET configuracoes = jsonb_set(configuracoes, '{pecuaria,despesaVendaPct}', '0'::jsonb) WHERE id = (SELECT id FROM fazendas WHERE tenant_id = '%s' ORDER BY created_at, id LIMIT 1)$q$, v_t));
  k := mercado_ponto_equilibrio(v_t, v_f, v_lote, 52, 0);
  PERFORM zz04_log('MER-03: despesa de venda zero é aceita (limite de baixo)', (k->>'despesa_venda_pct')::numeric = 0, k->>'despesa_venda_pct');
  PERFORM zz04_adm(format($q$UPDATE fazendas SET configuracoes = jsonb_set(configuracoes, '{pecuaria,despesaVendaPct}', '100'::jsonb) WHERE id = (SELECT id FROM fazendas WHERE tenant_id = '%s' ORDER BY created_at, id LIMIT 1)$q$, v_t));
  k := mercado_ponto_equilibrio(v_t, v_f, v_lote, 52, 0);
  PERFORM zz04_log('MER-03: despesa de venda 100 é aceita (limite de cima)', (k->>'despesa_venda_pct')::numeric = 100, k->>'despesa_venda_pct');
  PERFORM zz04_adm(format($q$UPDATE fazendas SET configuracoes = jsonb_set(configuracoes, '{pecuaria,despesaVendaPct}', '150'::jsonb) WHERE id = (SELECT id FROM fazendas WHERE tenant_id = '%s' ORDER BY created_at, id LIMIT 1)$q$, v_t));
  k := mercado_ponto_equilibrio(v_t, v_f, v_lote, 52, 0);
  PERFORM zz04_log('MER-03: despesa de venda fora de 0 a 100 volta ao padrão', (k->>'despesa_venda_pct')::numeric = 1.5, k->>'despesa_venda_pct');
  k := mercado_ponto_equilibrio(v_t, v_f, v_lote, 52, 2);
  PERFORM zz04_log('MER-03: custo fixo de R$ 2/cabeça/dia soma R$ 12.000 em 60 dias',
    (k->>'custo_total')::numeric - (j->>'custo_total')::numeric BETWEEN 11800 AND 12200, k->>'custo_total');
  k := mercado_ponto_equilibrio(v_t, v_f, NULL, 52, 0);
  PERFORM zz04_log('MER-03: a fazenda inteira dá outro número',
    (k->>'custo_arroba_estoque')::numeric IS DISTINCT FROM (j->>'custo_arroba_estoque')::numeric
    AND (k->>'animais_total')::int > (j->>'animais_total')::int, k->>'custo_arroba_estoque');
  PERFORM zz04_log('MER-03: lista de lotes vem do mais pesado para o mais leve, só com animal vivo',
    (SELECT array_position(array_agg(x.lote_id), v_lote) < array_position(array_agg(x.lote_id), v_leve)
       FROM mercado_lotes_equilibrio(v_t, v_f) x), '');

  PERFORM zz04_log('MER-03: sem frete de venda lançado não há sugestão inventada',
    j->>'frete_venda_arroba' IS NULL OR EXISTS (SELECT 1 FROM frota_fretes WHERE tenant_id = v_t AND tipo = 'VENDA'), j->>'frete_venda_arroba');
END $l$;
SET LOCAL ROLE authenticated;
SELECT zz04_perfil('{"mercado":["read"]}'::jsonb);
SELECT zz04_espera_n('MER-03: sem financeiro:read não devolve custo',
  $q$SELECT count(*) WHERE mercado_ponto_equilibrio('95f3aceb-a6ea-4654-b2c4-95e219f048d3') = '{"sem_permissao": true}'::jsonb$q$, 1);
SELECT zz04_espera('MER-03: lote de outra empresa não abre',
  $q$SELECT mercado_ponto_equilibrio('ad7620c4-0000-0000-0000-000000000000')$q$, false, 'Acesso Negado');

-- ── MER-05: calendário e avisos ──
SELECT zz04_log('MER-05: ' || c, mercado_dia_util_esperado(t) = e, 'veio ' || mercado_dia_util_esperado(t))
  FROM (VALUES
    ('terça 18h00 ainda cobra segunda',           '2026-12-15 18:00-03'::timestamptz, '2026-12-14'::date),
    ('terça 19h00 já cobra terça',                '2026-12-15 19:00-03', '2026-12-15'),
    ('repescagem das 02h UTC cobra o dia em Brasília', '2026-12-16 02:00+00', '2026-12-15'),
    ('sábado e segunda cedo cobram sexta',        '2026-12-14 09:00-03', '2026-12-11'),
    ('Natal: dia 25 à noite cobra 23/12',         '2026-12-25 20:00-03', '2026-12-23'),
    ('Ano-Novo: 01/01/2027 cobra 30/12',          '2027-01-01 20:00-03', '2026-12-30'),
    ('Corpus Christi 2026 (04/06) cobra 03/06',   '2026-06-04 20:00-03', '2026-06-03'),
    ('Carnaval 2026 (16 e 17/02) cobra 13/02',    '2026-02-17 20:00-03', '2026-02-13'),
    ('Sexta-feira Santa 2027 (26/03) cobra 25/03','2027-03-26 20:00-03', '2027-03-25')) v(c, t, e);
SELECT zz04_espera_n('MER-05: a tela do cliente recebe dia esperado e data de cada indicador',
  $q$SELECT count(*) FROM market_ultima_coleta() WHERE dia_util_esperado IS NOT NULL AND (datas->>'boi_gordo_cepea') IS NOT NULL$q$, 1);
SELECT zz04_espera_n('MER-05: primeira coleta às 18h45', $q$SELECT zz04_admn('SELECT count(*) FROM cron.job WHERE jobname = ''cepea-diario'' AND schedule = ''45 21 * * 1-5''')$q$, 1);

RESET ROLE;
UPDATE profiles SET role = 'SAAS_ADMIN' WHERE id = '4e46f198-1c90-4356-81cd-9a13492ff61c';
DO $s$
DECLARE j jsonb;
BEGIN
  INSERT INTO market_import_logs (job_name, status, executed_at) VALUES ('cepea-widget-scraper', 'success', clock_timestamp());
  INSERT INTO market_import_logs (job_name, status, executed_at) VALUES ('cepea-widget-scraper', 'stale', clock_timestamp());
  j := mercado_saude_coleta();
  PERFORM zz04_log('MER-05: 1 execução atrasada conta 1 falha', (j->>'falhas_seguidas')::int = 1, j::text);
  INSERT INTO market_import_logs (job_name, status, executed_at) VALUES ('cepea-widget-scraper', 'error', clock_timestamp());
  j := mercado_saude_coleta();
  PERFORM zz04_log('MER-05: 2 falhas seguidas avisam a administração', (j->>'falhas_seguidas')::int = 2 AND (j->>'avisar')::boolean, j::text);
  DELETE FROM market_import_logs WHERE job_name = 'cepea-widget-scraper';
  DELETE FROM market_quotes WHERE date >= (j->>'dia_cobrado')::date AND indicator = 'milho_cepea';
  j := mercado_saude_coleta();
  PERFORM zz04_log('MER-05: agendador parado (nenhuma execução) também avisa',
    (j->>'avisar')::boolean AND j->'faltando' = '["milho_cepea"]'::jsonb AND (j->>'falhas_seguidas')::int = 0, j::text);

  -- e-mail: o agendador das 23h20 chama a função de envio uma vez por dia (a fila do pg_net é da transação)
  DECLARE n0 int; n1 int; n2 int;
  BEGIN
    SELECT count(*) INTO n0 FROM net.http_request_queue;
    PERFORM fn_mercado_avisar_falha_coleta();
    SELECT count(*) INTO n1 FROM net.http_request_queue;
    PERFORM zz04_log('MER-05 e-mail: dia sem cotação chama a função de envio', n1 = n0 + 1, n0 || ' -> ' || n1);
    INSERT INTO market_coleta_avisos (dia, faltando, destinatarios, enviado) VALUES ((j->>'dia_cobrado')::date, ARRAY['milho_cepea'], 1, true);
    PERFORM fn_mercado_avisar_falha_coleta();
    SELECT count(*) INTO n2 FROM net.http_request_queue;
    PERFORM zz04_log('MER-05 e-mail: depois de enviado, não repete no mesmo dia', n2 = n1, n1 || ' -> ' || n2);
    UPDATE market_coleta_avisos SET enviado = false, erro = 'e-mail ainda não configurado' WHERE dia = (j->>'dia_cobrado')::date;
    PERFORM fn_mercado_avisar_falha_coleta();
    SELECT count(*) INTO n1 FROM net.http_request_queue;
    PERFORM zz04_log('MER-05 e-mail: se o envio falhou, tenta de novo', n1 = n2 + 1, n2 || ' -> ' || n1);
    j := mercado_saude_coleta();
    PERFORM zz04_log('MER-05 e-mail: a tela da administração mostra o último aviso e o motivo',
      j->'ultimo_aviso'->>'erro' = 'e-mail ainda não configurado' AND (j->'ultimo_aviso'->>'enviado')::boolean = false, j::text);
  END;
END $s$;

-- ── MER-01: coleta desligada ──
SELECT mercado_fonte_salvar(false, 'ZZ29-LIC', current_date + 365);
SELECT zz04_log('MER-01: mudança da fonte fica na auditoria',
  EXISTS (SELECT 1 FROM saas_audit_logs WHERE action_type = 'MERCADO_FONTE' AND details->>'licenca_numero' = 'ZZ29-LIC'), '');
SELECT zz04_log('MER-01: desligada, não cobra nem avisa coleta', NOT (mercado_saude_coleta()->>'avisar')::boolean, '');
DO $d$
DECLARE n0 int; n1 int;
BEGIN
  SELECT count(*) INTO n0 FROM net.http_request_queue;
  PERFORM fn_mercado_avisar_falha_coleta();
  SELECT count(*) INTO n1 FROM net.http_request_queue;
  PERFORM zz04_log('MER-01: desligada, o agendador de e-mail não chama a função de envio', n1 = n0, n0 || ' -> ' || n1);
END $d$;
UPDATE profiles SET role = 'USER' WHERE id = '4e46f198-1c90-4356-81cd-9a13492ff61c';
SET LOCAL ROLE authenticated;
SELECT zz04_perfil('{"mercado":["read","write","delete"],"financeiro":["read"]}'::jsonb);
SELECT zz04_espera_n('MER-01: desligada, nenhuma cotação coletada é lida', 'SELECT count(*) FROM market_quotes', 0);
SELECT zz04_espera_n('MER-01: desligada, a página pública não mostra cotação', 'SELECT count(*) FROM get_cotacoes_publicas()', 0);
SELECT zz04_espera_n('MER-01: desligada, a série principal é a do cliente', 'SELECT count(*) FROM vw_mercado_cotacoes WHERE principal AND fonte = ''CLIENTE''', 2);
SELECT zz04_espera('MER-01: alerta criado sobre a cotação do cliente',
  $q$INSERT INTO market_alerts (tenant_id, indicator, target_price, direction) VALUES ('95f3aceb-a6ea-4654-b2c4-95e219f048d3','boi_gordo_cepea',312.34,'UP')$q$, true);
SELECT zz04_espera('MER-01: nova cotação do cliente entra',
  $q$UPDATE mercado_cotacoes_cliente SET value = 315 WHERE tenant_id = '95f3aceb-a6ea-4654-b2c4-95e219f048d3' AND value = 310$q$, true);
SELECT zz04_espera_n('MER-01: e dispara o alerta do cliente',
  $q$SELECT count(*) FROM market_alerts WHERE target_price = 312.34 AND NOT is_active AND triggered_value = 315$q$, 1);

SELECT zz04_fim();
