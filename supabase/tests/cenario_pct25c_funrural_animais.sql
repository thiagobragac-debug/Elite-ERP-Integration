-- PCT-25c (COM-18 item 5): Funrural/SENAR configurável na compra de gado de produtor rural PF.
-- Rodar depois do _pct25_preambulo.sql (e da migration 20270309100000, se ainda não aplicada). Tenant QA COMPRAS; dados ZZ25; rollback no fim.
DO $caso$
DECLARE
  t    uuid := 'ad7620c4-5f53-470f-8fc7-a9becd1f5fe9';
  f    uuid := '06bb1497-b31f-4921-a57d-1eab3f47d9e3';
  forn uuid := '5ef8cbda-cd80-464e-bebd-71c2ab260ac3';  -- PJ
  fpf  uuid := '81411a09-6b0d-4898-bc0b-a2319d92f988';  -- PF produtor rural
  v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
  v_id uuid; v_r jsonb; v_x numeric; v_txt text; v_n int := 0;
BEGIN
  EXECUTE 'RESET ROLE';  -- confere como dono (a regra testada é a da RPC, não a RLS)
  PERFORM set_config('request.jwt.claims', '', true);  -- sem usuário: a RPC pula a checagem de perfil (vale a regra de negócio)
  PERFORM zz25_adm(format($q$UPDATE parceiros SET produtor_rural = true, tipo_pessoa = 'PF', funrural_retem = NULL WHERE id = '%s'$q$, fpf));
  PERFORM zz25_adm(format($q$INSERT INTO tenant_config_fiscal (tenant_id, tipo_pessoa) VALUES ('%s','PJ') ON CONFLICT (tenant_id) DO UPDATE SET tipo_pessoa = 'PJ', funrural_animais_retem = false, funrural_animais_aliq_inss = 1.3, funrural_animais_aliq_senar = 0.2, funrural_animais_dia_venc = 20$q$, t));

  -- 1) padrão desligado: nada é retido e as parcelas saem cheias
  v_id := gen_random_uuid(); v_n := v_n + 1;
  v_r := rpc_registrar_compra_animais(t,
    jsonb_build_object('id', v_id, 'fazenda_id', f, 'fornecedor_id', fpf, 'data_compra', v_hoje, 'quantidade_cabecas', 1, 'nota_fiscal', 'ZZ25C-1', 'valor_total', 10000),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ25C-A1', 'sexo', 'M', 'peso_inicial', 300, 'peso_atual', 300, 'fazenda_id', f, 'valor_compra', 10000, 'categoria', 'Garrote')),
    NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id', f, 'fornecedor_id', fpf, 'descricao', 'ZZ25C p1', 'valor_total', 5000, 'data_vencimento', v_hoje + 30, 'parcela_num', 1, 'parcela_total', 2),
                      jsonb_build_object('fazenda_id', f, 'fornecedor_id', fpf, 'descricao', 'ZZ25C p2', 'valor_total', 5000, 'data_vencimento', v_hoje + 60, 'parcela_num', 2, 'parcela_total', 2)));
  PERFORM zz25_log('1) desligado (padrão): sem retenção, 2 títulos de R$ 5.000',
    (v_r->>'funrural_retido')::numeric = 0 AND (SELECT count(*) FROM contas_pagar WHERE compra_id = v_id) = 2 AND (SELECT sum(valor_total) FROM contas_pagar WHERE compra_id = v_id) = 10000, v_r::text);

  -- 2) ligado, comprador PJ, vendedor PF produtor: 1,5% de 10.000 = 150 (INSS/RAT 130 + SENAR 20); parcelas somam 9.850
  PERFORM zz25_adm(format($q$UPDATE tenant_config_fiscal SET funrural_animais_retem = true WHERE tenant_id = '%s'$q$, t));
  v_id := gen_random_uuid(); v_n := v_n + 1;
  v_r := rpc_registrar_compra_animais(t,
    jsonb_build_object('id', v_id, 'fazenda_id', f, 'fornecedor_id', fpf, 'data_compra', v_hoje, 'quantidade_cabecas', 1, 'nota_fiscal', 'ZZ25C-2', 'valor_total', 10000, 'frete_por_conta', 'FOB', 'valor_frete', 400),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ25C-A2', 'sexo', 'M', 'peso_inicial', 300, 'peso_atual', 300, 'fazenda_id', f, 'valor_compra', 10400, 'categoria', 'Garrote')),
    NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id', f, 'fornecedor_id', fpf, 'descricao', 'ZZ25C p1', 'valor_total', 5000, 'data_vencimento', v_hoje + 30, 'parcela_num', 1, 'parcela_total', 2),
                      jsonb_build_object('fazenda_id', f, 'fornecedor_id', fpf, 'descricao', 'ZZ25C p2', 'valor_total', 5000, 'data_vencimento', v_hoje + 60, 'parcela_num', 2, 'parcela_total', 2),
                      jsonb_build_object('fazenda_id', f, 'descricao', 'ZZ25C frete', 'valor_total', 400, 'data_vencimento', v_hoje + 3)));
  SELECT sum(valor_total) INTO v_x FROM contas_pagar WHERE compra_id = v_id AND fornecedor_id = fpf;
  PERFORM zz25_log('2a) retenção 150 devolvida pela RPC e gravada no lote', (v_r->>'funrural_retido')::numeric = 150 AND (SELECT funrural_retido FROM lotes_compra WHERE id = v_id) = 150, v_r::text);
  PERFORM zz25_log('2b) parcelas do vendedor caem para R$ 9.850 (soma exata)', v_x = 9850, v_x::text);
  PERFORM zz25_log('2c) frete (sem parcela) não é reduzido', (SELECT valor_total FROM contas_pagar WHERE compra_id = v_id AND descricao = 'ZZ25C frete') = 400);
  PERFORM zz25_log('2d) dois títulos a recolher (130 INSS/RAT e 20 SENAR) na categoria Funrural e SENAR, sem fornecedor',
    (SELECT count(*) FROM contas_pagar c JOIN categorias_sistema k ON k.id = c.categoria_id WHERE c.compra_id = v_id AND k.nome = 'Funrural e SENAR' AND c.fornecedor_id IS NULL) = 2
    AND (SELECT valor_total FROM contas_pagar WHERE compra_id = v_id AND descricao LIKE 'Funrural INSS/RAT%') = 130
    AND (SELECT valor_total FROM contas_pagar WHERE compra_id = v_id AND descricao LIKE 'SENAR%') = 20);
  PERFORM zz25_log('2e) vencimento no dia 20 do mês seguinte',
    (SELECT min(data_vencimento) FROM contas_pagar WHERE compra_id = v_id AND descricao LIKE '%retido%') = (date_trunc('month', v_hoje) + interval '1 month' + interval '19 days')::date);

  -- 3) zerar na compra: exige motivo; com motivo não retém e grava o motivo
  v_n := v_n + 1;
  v_txt := zz25_tenta(format($q$SELECT rpc_registrar_compra_animais('%s', jsonb_build_object('id', gen_random_uuid(), 'fazenda_id','%s','fornecedor_id','%s','data_compra','%s','quantidade_cabecas',1,'nota_fiscal','ZZ25C-3','valor_total',10000,'funrural_zerar',true,'funrural_motivo','x'),
      jsonb_build_array(jsonb_build_object('brinco','ZZ25C-A3','sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id','%s','valor_compra',10000,'categoria','Garrote')), NULL,
      jsonb_build_array(jsonb_build_object('fazenda_id','%s','fornecedor_id','%s','descricao','ZZ25C','valor_total',10000,'data_vencimento','%s','parcela_num',1,'parcela_total',1)))$q$, t, f, fpf, v_hoje, f, f, fpf, v_hoje + 30));
  PERFORM zz25_log('3a) zerar sem motivo é recusado', v_txt LIKE '%FUNRURAL_MOTIVO%', v_txt);
  v_id := gen_random_uuid(); v_n := v_n + 1;
  v_r := rpc_registrar_compra_animais(t,
    jsonb_build_object('id', v_id, 'fazenda_id', f, 'fornecedor_id', fpf, 'data_compra', v_hoje, 'quantidade_cabecas', 1, 'nota_fiscal', 'ZZ25C-4', 'valor_total', 10000, 'funrural_zerar', true, 'funrural_motivo', 'Contador isentou esta compra'),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ25C-A4', 'sexo', 'M', 'peso_inicial', 300, 'peso_atual', 300, 'fazenda_id', f, 'valor_compra', 10000, 'categoria', 'Garrote')),
    NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id', f, 'fornecedor_id', fpf, 'descricao', 'ZZ25C', 'valor_total', 10000, 'data_vencimento', v_hoje + 30, 'parcela_num', 1, 'parcela_total', 1)));
  PERFORM zz25_log('3b) zerar com motivo: sem retenção, parcela cheia e motivo gravado',
    (v_r->>'funrural_retido')::numeric = 0 AND (SELECT sum(valor_total) FROM contas_pagar WHERE compra_id = v_id) = 10000
    AND (SELECT funrural_motivo_zerado FROM lotes_compra WHERE id = v_id) = 'Contador isentou esta compra', v_r::text);

  -- 4) fornecedor marcado "não retém"
  PERFORM zz25_adm(format($q$UPDATE parceiros SET funrural_retem = false WHERE id = '%s'$q$, fpf));
  v_id := gen_random_uuid(); v_n := v_n + 1;
  v_r := rpc_registrar_compra_animais(t,
    jsonb_build_object('id', v_id, 'fazenda_id', f, 'fornecedor_id', fpf, 'data_compra', v_hoje, 'quantidade_cabecas', 1, 'nota_fiscal', 'ZZ25C-5', 'valor_total', 10000),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ25C-A5', 'sexo', 'M', 'peso_inicial', 300, 'peso_atual', 300, 'fazenda_id', f, 'valor_compra', 10000, 'categoria', 'Garrote')),
    NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id', f, 'fornecedor_id', fpf, 'descricao', 'ZZ25C', 'valor_total', 10000, 'data_vencimento', v_hoje + 30, 'parcela_num', 1, 'parcela_total', 1)));
  PERFORM zz25_log('4) fornecedor "não retém": sem retenção', (v_r->>'funrural_retido')::numeric = 0, v_r::text);
  PERFORM zz25_adm(format($q$UPDATE parceiros SET funrural_retem = NULL WHERE id = '%s'$q$, fpf));

  -- 5) comprador pessoa física não retém
  PERFORM zz25_adm(format($q$UPDATE tenant_config_fiscal SET tipo_pessoa = 'PF' WHERE tenant_id = '%s'$q$, t));
  v_id := gen_random_uuid(); v_n := v_n + 1;
  v_r := rpc_registrar_compra_animais(t,
    jsonb_build_object('id', v_id, 'fazenda_id', f, 'fornecedor_id', fpf, 'data_compra', v_hoje, 'quantidade_cabecas', 1, 'nota_fiscal', 'ZZ25C-6', 'valor_total', 10000),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ25C-A6', 'sexo', 'M', 'peso_inicial', 300, 'peso_atual', 300, 'fazenda_id', f, 'valor_compra', 10000, 'categoria', 'Garrote')),
    NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id', f, 'fornecedor_id', fpf, 'descricao', 'ZZ25C', 'valor_total', 10000, 'data_vencimento', v_hoje + 30, 'parcela_num', 1, 'parcela_total', 1)));
  PERFORM zz25_log('5) comprador PF: sem retenção', (v_r->>'funrural_retido')::numeric = 0, v_r::text);
  PERFORM zz25_adm(format($q$UPDATE tenant_config_fiscal SET tipo_pessoa = 'PJ' WHERE tenant_id = '%s'$q$, t));

  -- 6) vendedor pessoa jurídica não retém
  v_id := gen_random_uuid(); v_n := v_n + 1;
  v_r := rpc_registrar_compra_animais(t,
    jsonb_build_object('id', v_id, 'fazenda_id', f, 'fornecedor_id', forn, 'data_compra', v_hoje, 'quantidade_cabecas', 1, 'nota_fiscal', 'ZZ25C-7', 'valor_total', 10000),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ25C-A7', 'sexo', 'M', 'peso_inicial', 300, 'peso_atual', 300, 'fazenda_id', f, 'valor_compra', 10000, 'categoria', 'Garrote')),
    NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id', f, 'fornecedor_id', forn, 'descricao', 'ZZ25C', 'valor_total', 10000, 'data_vencimento', v_hoje + 30, 'parcela_num', 1, 'parcela_total', 1)));
  PERFORM zz25_log('6) vendedor PJ: sem retenção', (v_r->>'funrural_retido')::numeric = 0, v_r::text);

  -- 7) alíquotas e dia configuráveis: INSS 2% + SENAR 0,5% de 10.000 = 250, vencendo dia 10
  PERFORM zz25_adm(format($q$UPDATE tenant_config_fiscal SET funrural_animais_aliq_inss = 2, funrural_animais_aliq_senar = 0.5, funrural_animais_dia_venc = 10 WHERE tenant_id = '%s'$q$, t));
  v_id := gen_random_uuid(); v_n := v_n + 1;
  v_r := rpc_registrar_compra_animais(t,
    jsonb_build_object('id', v_id, 'fazenda_id', f, 'fornecedor_id', fpf, 'data_compra', v_hoje, 'quantidade_cabecas', 1, 'nota_fiscal', 'ZZ25C-8', 'valor_total', 10000),
    jsonb_build_array(jsonb_build_object('brinco', 'ZZ25C-A8', 'sexo', 'M', 'peso_inicial', 300, 'peso_atual', 300, 'fazenda_id', f, 'valor_compra', 10000, 'categoria', 'Garrote')),
    NULL,
    jsonb_build_array(jsonb_build_object('fazenda_id', f, 'fornecedor_id', fpf, 'descricao', 'ZZ25C', 'valor_total', 10000, 'data_vencimento', v_hoje + 30, 'parcela_num', 1, 'parcela_total', 1)));
  PERFORM zz25_log('7) alíquotas 2% + 0,5% e dia 10: retenção 250, vencimento dia 10 do mês seguinte, parcela 9.750',
    (v_r->>'funrural_retido')::numeric = 250
    AND (SELECT valor_total FROM contas_pagar WHERE compra_id = v_id AND fornecedor_id = fpf) = 9750
    AND (SELECT min(data_vencimento) FROM contas_pagar WHERE compra_id = v_id AND descricao LIKE '%retido%') = (date_trunc('month', v_hoje) + interval '1 month' + interval '9 days')::date, v_r::text);

  -- 8) retenção que não cabe nas parcelas do vendedor é recusada
  v_txt := zz25_tenta(format($q$SELECT rpc_registrar_compra_animais('%s', jsonb_build_object('id', gen_random_uuid(), 'fazenda_id','%s','fornecedor_id','%s','data_compra','%s','quantidade_cabecas',1,'nota_fiscal','ZZ25C-9','valor_total',10000),
      jsonb_build_array(jsonb_build_object('brinco','ZZ25C-A9','sexo','M','peso_inicial',300,'peso_atual',300,'fazenda_id','%s','valor_compra',10000,'categoria','Garrote')), NULL,
      jsonb_build_array(jsonb_build_object('fazenda_id','%s','fornecedor_id','%s','descricao','ZZ25C','valor_total',100,'data_vencimento','%s','parcela_num',1,'parcela_total',1)))$q$, t, f, fpf, v_hoje, f, f, fpf, v_hoje + 30));
  PERFORM zz25_log('8) retenção maior que as parcelas do vendedor é recusada', v_txt LIKE '%FUNRURAL_VALOR%', v_txt);

  -- 9) a configuração recusa alíquota fora de 0 a 5% e dia fora de 1 a 28
  PERFORM zz25_espera('9a) alíquota INSS 9% recusada', format($q$UPDATE tenant_config_fiscal SET funrural_animais_aliq_inss = 9 WHERE tenant_id = '%s'$q$, t), false);
  PERFORM zz25_espera('9b) dia de vencimento 31 recusado', format($q$UPDATE tenant_config_fiscal SET funrural_animais_dia_venc = 31 WHERE tenant_id = '%s'$q$, t), false);

  PERFORM zz25_fim();
END
$caso$;
