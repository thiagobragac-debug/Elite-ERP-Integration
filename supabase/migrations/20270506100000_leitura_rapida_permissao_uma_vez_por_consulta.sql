-- Leitura rápida: a permissão é resolvida uma vez por consulta, não uma vez por linha.
--
-- 1) 164 políticas de LEITURA comparavam a empresa com auth_helpers.get_auth_tenant() (e afins) direto na
--    condição. O Postgres chamava a função, que consulta o perfil do usuário, em CADA linha lida. Dentro de
--    (SELECT ...) ele chama uma vez e reaproveita. As condições são as mesmas; nenhuma permissão muda.
-- 2) fn_gmd_pares e fn_gmd_animais perdem só a cláusula SET search_path, que impedia o Postgres de embutir a
--    função na consulta: vw_animais_metricas_dashboard refazia as permissões de 3 tabelas para cada animal.
--    O corpo é idêntico, é SECURITY INVOKER e já usa public. em todas as tabelas.
--
-- Medido no tenant de teste (508 animais): a view caiu de 3.668 ms para 249 ms, com o mesmo resultado.
-- Trava: src/__tests__/unit/leituraRapidaPorPolitica.test.ts

-- Menor que o deadlock_timeout (1 s): se uma tabela estiver em uso, quem desiste é a migration, nunca a
-- consulta de um usuário. Nada fica pela metade: é só rodar de novo.
set local lock_timeout = '800ms';
set local search_path = public, pg_temp;

-- Guarda: aborta se alguma política ou função mudou desde a leitura.
do $guarda$
declare v_dif text;
begin
  select string_agg(e.t || '.' || e.p, ', ') into v_dif
    from (values
      ('abastecimentos','abastecimentos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('adiantamentos','adiantamentos_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('adiantamentos_compensacoes','adiantamentos_compensacoes_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('adiantamentos_solicitacoes','adiantamentos_solicitacoes_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('animais','animais_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('api_keys','api_keys_select','b9d49b498d3ab73260860e8b93ed4ff0'),
      ('approval_decisions','approval_decisions_select','74787f0dcdd935987894561ed291150d'),
      ('approval_queue','approval_queue_select','78135f658a42acbbeeccd0346ccad521'),
      ('approval_rules','approval_rules_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('audit_logs','audit_logs_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('auditoria_itens','auditoria_itens_select','5bb3d124646f80344d98214d2aa22c81'),
      ('auditorias_estoque','auditorias_estoque_select','5bb3d124646f80344d98214d2aa22c81'),
      ('banned_ips','banned_ips_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('calendario_sanitario','calendario_sanitario_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('cargos','cargos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('categorias_sistema','categorias_sistema_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('centros_custo','centros_custo_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('certificados_digitais','certificados_digitais_select','5cbf2637eeec12947b4d791b4fc04d15'),
      ('clientes','clientes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('compras_devolucoes','compras_devolucoes_select','d5f62b7b2c65c82b073e92f65ab470c1'),
      ('conciliacoes','conciliacoes_select','b01ab51746fd3856459b49f126c3751a'),
      ('confinamento','confinamento_select','b82d92abee35288dd6b64dd8a2704eb5'),
      ('contas_bancarias','contas_bancarias_select','23689078c872c753de62c560762c9b30'),
      ('contas_pagar','contas_pagar_select','3d935b36e28f971870cfd7c5bf580b93'),
      ('contas_receber','contas_receber_select','a1c1421a5a340417c70c3d5e214b299a'),
      ('contas_recorrentes','contas_recorrentes_select','3fb326c893f34d5797c0e35ce4e98f84'),
      ('contratos','contratos_select','54b50a7effded464a67447056b9966d4'),
      ('contratos_barter','contratos_barter_select','54b50a7effded464a67447056b9966d4'),
      ('contratos_cronograma','contratos_cronograma_select','54b50a7effded464a67447056b9966d4'),
      ('contratos_fixacoes','contratos_fixacoes_select','54b50a7effded464a67447056b9966d4'),
      ('contratos_hedge','contratos_hedge_select','47ce035efc562550c70adc46b5252686'),
      ('contratos_hedge_ajustes','hedge_ajustes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('currais','currais_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('custos_animal','custos_animal_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('deposito_categorias_permitidas','deposito_categorias_permitidas_select','fb97014e9744acec2d7a8840833e2499'),
      ('depositos','depositos_select','fb97014e9744acec2d7a8840833e2499'),
      ('depositos_temperaturas','depositos_temperaturas_select','561b3271eff37035b6946acefbe1f25f'),
      ('dietas','dietas_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('dietas_versoes','dietas_versoes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('estacao_monta_matrizes','estacao_monta_matrizes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('estacao_monta_touros','estacao_monta_touros_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('estacoes_monta','estacoes_monta_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('estoque_lotes_analise','estoque_lotes_analise_select','561b3271eff37035b6946acefbe1f25f'),
      ('estoque_ncms','estoque_ncms_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('eventos_reprodutivos','eventos_reprodutivos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('exames_andrologicos','exames_andrologicos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('extrato_linha_titulos','extrato_linha_titulos_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('extrato_linhas','extrato_linhas_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('extrato_saldos','extrato_saldos_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('fazendas','fazendas_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('financiamentos','financiamentos_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('fornecedores','fornecedores_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_apontamentos','frota_apontamentos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_bomba_fechamentos','frota_bomba_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_checklist_modelos','frota_checklist_modelos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_checklists','frota_checklists_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_comboios','frota_comboios_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_documentos','frota_documentos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_fretes','frota_fretes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_liberacoes','frota_liberacoes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_lubrificantes','frota_lubrificantes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_medidor_ajustes','frota_medidor_ajustes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_ocorrencias','frota_ocorrencias_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_operacoes_planejadas','frota_op_plan_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_operadores','frota_operadores_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_pneu_eventos','frota_pneu_eventos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_pneus','frota_pneus_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('frota_recebimentos_diesel','frota_recebimentos_diesel_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('hedge_ajustes','hedge_ajustes_select','324bca6f0699ebeab7fda582cb5a3d01'),
      ('hedge_posicoes','hedge_posicoes_select','324bca6f0699ebeab7fda582cb5a3d01'),
      ('historico_movimentacao_animal','historico_movimentacao_animal_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('importacoes_cadastro','importacoes_cadastro_select','f3caffdf68a65a2ad175ba05b2b143a8'),
      ('lcdpr_lancamentos','lcdpr_lancamentos_select','5c04b5573e00faae1f93aeb0169de2b2'),
      ('lcdpr_terceiros','lcdpr_terceiros_select','5c04b5573e00faae1f93aeb0169de2b2'),
      ('leituras_cocho','leituras_cocho_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('lotes','lotes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('lotes_compra','lotes_compra_select','0d0ffcc2306cb76a3fa1f8ffcfdb34e3'),
      ('lotes_fechamento','lotes_fechamento_select','d5e85d9bce4e042904b523c04c2feb38'),
      ('manutencao_frota','manutencao_frota_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('manutencao_frota_itens','manutencao_frota_itens_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('manutencao_planos','manutencao_planos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('mapas_cotacao','mapas_cotacao_select','cb899d105c95193179a47c2ab4e0a53d'),
      ('maquinas','maquinas_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('market_alerts','market_alerts_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('market_ofertas','market_ofertas_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('mercado_cotacoes_cliente','mercado_cotacoes_cliente_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('mercado_frete_padrao','mercado_frete_padrao_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('mercado_precos_manuais','mercado_precos_manuais_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('movimentacoes_anexos','mov_anexos_select','fb8100545026a749f7c1bbc58dd37fcf'),
      ('movimentacoes_estoque','movimentacoes_estoque_select','61b19a2b612049d4c17ce0ed4a5a0c85'),
      ('movimentos_bancarios','movimentos_bancarios_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('nota_fiscal_itens','nota_fiscal_itens_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('notas_entrada','notas_entrada_select','f3832f3aca199f6bbe4b1e5a73232c15'),
      ('notas_entrada_itens','notas_entrada_itens_select','f3832f3aca199f6bbe4b1e5a73232c15'),
      ('notas_fiscais','notas_fiscais_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('notas_saida','notas_saida_select','54b50a7effded464a67447056b9966d4'),
      ('notas_saida_devolucoes','nsd_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('notas_saida_eventos','notas_saida_eventos_select','54b50a7effded464a67447056b9966d4'),
      ('notas_saida_itens','notas_saida_itens_select','54b50a7effded464a67447056b9966d4'),
      ('nutricao_animais','nutricao_animais_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('nutricao_estornos','nutricao_estornos_select','f3caffdf68a65a2ad175ba05b2b143a8'),
      ('nutricao_parametros','nutricao_parametros_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('parceiros','parceiros_select','3e84f0dec93df513fe9107d4246127f7'),
      ('parceiros_dados_bancarios','parceiros_dados_bancarios_select','79b085eac2d6d0834a504e8185bb9e10'),
      ('pasto_manejos','pasto_manejos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('pasto_movimentacoes','pasto_movimentacoes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('pastos','pastos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('pedidos_compra','pedidos_compra_select','cb899d105c95193179a47c2ab4e0a53d'),
      ('pedidos_venda','pedidos_venda_select','54b50a7effded464a67447056b9966d4'),
      ('pedidos_venda_itens','pedidos_venda_itens_select','54b50a7effded464a67447056b9966d4'),
      ('periodos_contabeis','periodos_contabeis_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('periodos_rebanho','periodos_rebanho_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('pesagens','pesagens_select','b82d92abee35288dd6b64dd8a2704eb5'),
      ('produto_embalagens','produto_embalagens_select','fb97014e9744acec2d7a8840833e2499'),
      ('produto_fornecedor_de_para','produto_fornecedor_de_para_select','fb97014e9744acec2d7a8840833e2499'),
      ('produto_parametros_fazenda','produto_parametros_fazenda_select','0ea111fcf6e58a9665946fedf86367ff'),
      ('produtos','produtos_select','fb97014e9744acec2d7a8840833e2499'),
      ('protocolo_sanitario_etapas','protocolo_sanitario_etapas_read','8896c479c6b45befd34689950d22bf2b'),
      ('protocolo_sanitario_templates','protocolo_sanitario_templates_read','82f75a35405658787667de0743dee66c'),
      ('protocolo_template_etapas','protocolo_template_etapas_read','02c5f07d65c23e067f975a34509915b9'),
      ('protocolo_template_revisoes','protocolo_template_revisoes_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('protocolo_templates','protocolo_templates_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('protocolos','protocolos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('protocolos_reprodutivos','protocolos_reprodutivos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('recebimentos_compra','recebimentos_compra_select','4cd010c3a823fb4c94f9a00b3105317c'),
      ('recebimentos_compra_itens','recebimentos_compra_itens_select','30186f58f5f353b20dd6c85b69f63680'),
      ('receitas_veterinarias','receitas_vet_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('reforma_etapas','reforma_etapas_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('reforma_parametros','reforma_parametros_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('reformas_pasto','reformas_pasto_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('requisicoes_estoque','requisicoes_estoque_select','7017f69856d100c5206ddd2fa7ec7f75'),
      ('reservas_estoque','reservas_estoque_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('responsaveis_tecnicos','responsaveis_tecnicos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('romaneio_acerto_ajustes','romaneio_acerto_ajustes_sel','1c13d064f7ccd968609798e261cdf1d1'),
      ('romaneio_acerto_categorias','romaneio_acerto_categorias_sel','1c13d064f7ccd968609798e261cdf1d1'),
      ('romaneio_historico','romaneio_historico_select_tenant','f3caffdf68a65a2ad175ba05b2b143a8'),
      ('romaneios','romaneios_select','44389d8eccf3e770a53b7813653d40c7'),
      ('saas_arquivo_fiscal','saas_arquivo_fiscal_leitura','d88c0072791681817a2b461308b368db'),
      ('saas_audit_logs','saas_audit_logs_saas_admin','d88c0072791681817a2b461308b368db'),
      ('saas_invoices','saas_invoices_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('saas_plans','saas_plans_read_policy','ea96ce272ff511df0aadb2ff03ceaa31'),
      ('saas_tenant_addons','saas_tenant_addons_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('saas_webhook_events','saas_webhook_events_saas_admin','d88c0072791681817a2b461308b368db'),
      ('saldos_estoque','saldos_estoque_select','61b19a2b612049d4c17ce0ed4a5a0c85'),
      ('saldos_por_lote','saldos_por_lote_select','61b19a2b612049d4c17ce0ed4a5a0c85'),
      ('sanidade','sanidade_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('sanidade_animais','sanidade_animais_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('sanidade_casos','sanidade_casos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('sanidade_doencas','sanidade_doencas_select','32b5a4881856d13fded30880cc84a3f8'),
      ('solicitacoes_compra','solicitacoes_compra_select','cb899d105c95193179a47c2ab4e0a53d'),
      ('tenant_config_fiscal','tenant_config_fiscal_select','0ea111fcf6e58a9665946fedf86367ff'),
      ('tenant_membros','tenant_membros_select','e1bcbe119ed71f828fdde49b1e54616b'),
      ('tenant_security_settings','tenant_security_settings_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('tenants','tenant_view_own','968c6390318cca40da14397ee70d875e'),
      ('termos_aceites','termos_aceites_select','0b9b89dbf108ba630f479a24274cce19'),
      ('titulos_anexos','titulos_anexos_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('titulos_baixas','titulos_baixas_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('titulos_rateio_lotes','titulos_rateio_select','22f536f8df351857e3c8cf2aeb1c2a53'),
      ('transferencias_estoque','transferencias_estoque_select','247c2069bf63153ee8f7c9ec0aa3ce0c'),
      ('tratos','tratos_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('unidades','unidades_select','10ab4ffd7f2687bede9975cfe6d5ac88'),
      ('user_drafts','user_drafts_select_own','19300d155780585259ede73ac370586c'),
      ('user_views','user_views_select','61b7180ed162b9d84424a9c6a9bc77a8'),
      ('vendas_config','vendas_config_select','10ab4ffd7f2687bede9975cfe6d5ac88')
    ) e(t, p, m)
    left join pg_policies x on x.schemaname = 'public' and x.tablename = e.t and x.policyname = e.p and x.cmd = 'SELECT'
   where md5(x.qual) is distinct from e.m;
  if v_dif is not null then
    raise exception 'Política mudou desde a leitura; gere a migration de novo: %', v_dif;
  end if;
  if md5(pg_get_functiondef('public.fn_gmd_pares(uuid,uuid[],integer,integer,date)'::regprocedure)) <> '320a9743b09ff71cfd409bcac4c1b308' then
    raise exception 'public.fn_gmd_pares mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
  if md5(pg_get_functiondef('public.fn_gmd_animais(uuid,uuid[],integer,integer,date)'::regprocedure)) <> '4a8fc36cd6af520c6f29c21ca15b4572' then
    raise exception 'public.fn_gmd_animais mudou desde a leitura; releia a definição viva e refaça a migration';
  end if;
end
$guarda$;

CREATE OR REPLACE FUNCTION public.fn_gmd_pares(p_tenant uuid, p_animal_ids uuid[], p_janela_dias integer DEFAULT NULL::integer, p_min_intervalo integer DEFAULT NULL::integer, p_data_ref date DEFAULT NULL::date)
 RETURNS TABLE(animal_id uuid, ganho_kg numeric, dias integer, data_ini date, data_fim date, tipo_ini text, descartado boolean)
 LANGUAGE sql
 STABLE
AS $function$
  WITH ref AS (
    SELECT COALESCE(p_data_ref, (now() AT TIME ZONE 'America/Sao_Paulo')::date) AS hoje
  ),
  a AS (
    SELECT an.id,
           LEAST(GREATEST(COALESCE(p_janela_dias,
                  CASE WHEN f.configuracoes #>> '{pecuaria,gmdJanelaDias}' ~ '^[0-9]+$'
                       THEN (f.configuracoes #>> '{pecuaria,gmdJanelaDias}')::int END, 120), 30), 365) AS janela,
           LEAST(GREATEST(COALESCE(p_min_intervalo,
                  CASE WHEN f.configuracoes #>> '{pecuaria,gmdIntervaloMinimoDias}' ~ '^[0-9]+$'
                       THEN (f.configuracoes #>> '{pecuaria,gmdIntervaloMinimoDias}')::int END, 21), 1), 60) AS minimo
      FROM public.animais an
      LEFT JOIN public.fazendas f ON f.id = an.fazenda_id
     WHERE an.id = ANY (p_animal_ids) AND an.tenant_id = p_tenant
  ),
  p AS (
    SELECT pe.animal_id, pe.data_pesagem AS d, pe.peso, pe.created_at, pe.tipo
      FROM public.pesagens pe
     WHERE pe.tenant_id = p_tenant AND pe.animal_id = ANY (p_animal_ids)
       AND pe.deleted_at IS NULL AND pe.peso > 0
  ),
  fim AS (
    SELECT DISTINCT ON (p.animal_id) p.animal_id, p.d, p.peso, a.janela, a.minimo
      FROM p JOIN a ON a.id = p.animal_id CROSS JOIN ref
     WHERE p.d <= ref.hoje AND p.d >= ref.hoje - a.janela
     ORDER BY p.animal_id, p.d DESC, p.created_at DESC
  ),
  ini AS (
    SELECT DISTINCT ON (f.animal_id) f.animal_id, p.d, p.peso, p.tipo, f.d AS d_fim, f.peso AS peso_fim
      FROM fim f
      JOIN p ON p.animal_id = f.animal_id
            AND p.d <= f.d - f.minimo
            AND p.d >= f.d - f.janela
     ORDER BY f.animal_id, p.d DESC, p.created_at DESC
  )
  SELECT i.animal_id,
         (i.peso_fim - i.peso)::numeric,
         (i.d_fim - i.d)::integer,
         i.d,
         i.d_fim,
         i.tipo::text,
         abs((i.peso_fim - i.peso) / (i.d_fim - i.d)::numeric) > 3
    FROM ini i
   WHERE i.d_fim > i.d
$function$;

CREATE OR REPLACE FUNCTION public.fn_gmd_animais(p_tenant uuid, p_animal_ids uuid[], p_janela_dias integer DEFAULT NULL::integer, p_min_intervalo integer DEFAULT NULL::integer, p_data_ref date DEFAULT NULL::date)
 RETURNS TABLE(animal_id uuid, ganho_kg numeric, dias integer, data_ini date, data_fim date)
 LANGUAGE sql
 STABLE
AS $function$
  SELECT p.animal_id, p.ganho_kg, p.dias, p.data_ini, p.data_fim
    FROM public.fn_gmd_pares(p_tenant, p_animal_ids, p_janela_dias, p_min_intervalo, p_data_ref) p
   WHERE NOT p.descartado
$function$;

alter policy abastecimentos_select on public.abastecimentos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy adiantamentos_select on public.adiantamentos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy adiantamentos_compensacoes_select on public.adiantamentos_compensacoes
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy adiantamentos_solicitacoes_select on public.adiantamentos_solicitacoes
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy animais_select on public.animais
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy api_keys_select on public.api_keys
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('admin_config'::text, 'read'::text))));
alter policy approval_decisions_select on public.approval_decisions
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (EXISTS (select 1 FROM approval_queue q WHERE (q.id = approval_decisions.queue_id))))));
alter policy approval_queue_select on public.approval_queue
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_ver_aprovacao(approval_queue.reference_table) AS fn_pode_ver_aprovacao))));
alter policy approval_rules_select on public.approval_rules
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy audit_logs_select on public.audit_logs
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy auditoria_itens_select on public.auditoria_itens
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('logistica_armazens'::text, 'read'::text) AS fn_pode_modulo))));
alter policy auditorias_estoque_select on public.auditorias_estoque
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('logistica_armazens'::text, 'read'::text) AS fn_pode_modulo))));
alter policy banned_ips_select on public.banned_ips
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy calendario_sanitario_select on public.calendario_sanitario
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy cargos_select on public.cargos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy categorias_sistema_select on public.categorias_sistema
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy centros_custo_select on public.centros_custo
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy certificados_digitais_select on public.certificados_digitais
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('admin_config'::text, 'read'::text)))));
alter policy clientes_select on public.clientes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy compras_devolucoes_select on public.compras_devolucoes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_ler_modulo_ou_tela('compras'::text)) OR (select fn_pode_ler_modulo_ou_tela('financeiro'::text)))));
alter policy conciliacoes_select on public.conciliacoes
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro_bancos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy confinamento_select on public.confinamento
  using ((((tenant_id = (select auth_helpers.get_auth_tenant())) AND (deleted_at IS NULL)) OR (select auth_helpers.is_saas_admin())));
alter policy contas_bancarias_select on public.contas_bancarias
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_modulo('financeiro_bancos'::text, 'read'::text) AS fn_pode_modulo) OR (select fn_pode_modulo('financeiro_operacoes'::text, 'read'::text) AS fn_pode_modulo)))));
alter policy contas_pagar_select on public.contas_pagar
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_modulo('financeiro_operacoes'::text, 'read'::text) AS fn_pode_modulo) OR ((nota_entrada_id IS NOT NULL) AND (select fn_pode_ler_modulo_ou_tela('compras'::text) AS fn_pode_ler_modulo_ou_tela)) OR ((compra_id IS NOT NULL) AND (select fn_pode_modulo('bovinocultura_compras'::text, 'read'::text) AS fn_pode_modulo)) OR ((lower(COALESCE(centro_custo, ''::text)) ~~ 'frota%'::text) AND (select fn_pode_ler_modulo_ou_tela('frota'::text) AS fn_pode_ler_modulo_ou_tela))))));
alter policy contas_receber_select on public.contas_receber
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_modulo('financeiro_operacoes'::text, 'read'::text) AS fn_pode_modulo) OR (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo) OR ((romaneio_id IS NOT NULL) AND (select fn_pode_modulo('bovinocultura_romaneios'::text, 'read'::text) AS fn_pode_modulo)) OR ((lower(COALESCE(centro_custo, ''::text)) ~~ 'frota%'::text) AND (select fn_pode_ler_modulo_ou_tela('frota'::text) AS fn_pode_ler_modulo_ou_tela))))));
alter policy contas_recorrentes_select on public.contas_recorrentes
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro_operacoes'::text, 'read'::text)))));
alter policy contratos_select on public.contratos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy contratos_barter_select on public.contratos_barter
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy contratos_cronograma_select on public.contratos_cronograma
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy contratos_fixacoes_select on public.contratos_fixacoes
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy contratos_hedge_select on public.contratos_hedge
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo) OR (select fn_pode_modulo('mercado'::text, 'read'::text) AS fn_pode_modulo)))));
alter policy hedge_ajustes_select on public.contratos_hedge_ajustes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy currais_select on public.currais
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy custos_animal_select on public.custos_animal
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy deposito_categorias_permitidas_select on public.deposito_categorias_permitidas
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_ler_cadastro_estoque() AS fn_pode_ler_cadastro_estoque))));
alter policy depositos_select on public.depositos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_ler_cadastro_estoque() AS fn_pode_ler_cadastro_estoque))));
alter policy depositos_temperaturas_select on public.depositos_temperaturas
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('logistica'::text, 'read'::text))));
alter policy dietas_select on public.dietas
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy dietas_versoes_select on public.dietas_versoes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy estacao_monta_matrizes_select on public.estacao_monta_matrizes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy estacao_monta_touros_select on public.estacao_monta_touros
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy estacoes_monta_select on public.estacoes_monta
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy estoque_lotes_analise_select on public.estoque_lotes_analise
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('logistica'::text, 'read'::text))));
alter policy estoque_ncms_select on public.estoque_ncms
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy eventos_reprodutivos_select on public.eventos_reprodutivos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy exames_andrologicos_select on public.exames_andrologicos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy extrato_linha_titulos_select on public.extrato_linha_titulos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy extrato_linhas_select on public.extrato_linhas
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy extrato_saldos_select on public.extrato_saldos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy fazendas_select on public.fazendas
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy financiamentos_select on public.financiamentos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy fornecedores_select on public.fornecedores
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_apontamentos_select on public.frota_apontamentos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_bomba_select on public.frota_bomba_fechamentos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_checklist_modelos_select on public.frota_checklist_modelos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_checklists_select on public.frota_checklists
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_comboios_select on public.frota_comboios
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_documentos_select on public.frota_documentos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_fretes_select on public.frota_fretes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_liberacoes_select on public.frota_liberacoes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_lubrificantes_select on public.frota_lubrificantes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_medidor_ajustes_select on public.frota_medidor_ajustes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_ocorrencias_select on public.frota_ocorrencias
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_op_plan_select on public.frota_operacoes_planejadas
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_operadores_select on public.frota_operadores
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_pneu_eventos_select on public.frota_pneu_eventos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_pneus_select on public.frota_pneus
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy frota_recebimentos_diesel_select on public.frota_recebimentos_diesel
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy hedge_ajustes_select on public.hedge_ajustes
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_modulo('mercado'::text, 'read'::text) AS fn_pode_modulo) OR (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo)))));
alter policy hedge_posicoes_select on public.hedge_posicoes
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_modulo('mercado'::text, 'read'::text) AS fn_pode_modulo) OR (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo)))));
alter policy historico_movimentacao_animal_select on public.historico_movimentacao_animal
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy importacoes_cadastro_select on public.importacoes_cadastro
  using ((tenant_id = (select auth_helpers.get_auth_tenant())));
alter policy lcdpr_lancamentos_select on public.lcdpr_lancamentos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text) AS fn_pode_modulo))));
alter policy lcdpr_terceiros_select on public.lcdpr_terceiros
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text) AS fn_pode_modulo))));
alter policy leituras_cocho_select on public.leituras_cocho
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy lotes_select on public.lotes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy lotes_compra_select on public.lotes_compra
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_modulo('bovinocultura_compras'::text, 'read'::text) AS fn_pode_modulo) OR (select fn_pode_ler_modulo_ou_tela('compras'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_ler_modulo_ou_tela('comercial'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_ler_modulo_ou_tela('financeiro'::text) AS fn_pode_ler_modulo_ou_tela)))));
alter policy lotes_fechamento_select on public.lotes_fechamento
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text))));
alter policy manutencao_frota_select on public.manutencao_frota
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy manutencao_frota_itens_select on public.manutencao_frota_itens
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy manutencao_planos_select on public.manutencao_planos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy mapas_cotacao_select on public.mapas_cotacao
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('compras_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy maquinas_select on public.maquinas
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy market_alerts_select on public.market_alerts
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy market_ofertas_select on public.market_ofertas
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy mercado_cotacoes_cliente_select on public.mercado_cotacoes_cliente
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy mercado_frete_padrao_select on public.mercado_frete_padrao
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy mercado_precos_manuais_select on public.mercado_precos_manuais
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy mov_anexos_select on public.movimentacoes_anexos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('logistica'::text, 'read'::text)))));
alter policy movimentacoes_estoque_select on public.movimentacoes_estoque
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_ler_estoque() AS fn_pode_ler_estoque))));
alter policy movimentos_bancarios_select on public.movimentos_bancarios
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy nota_fiscal_itens_select on public.nota_fiscal_itens
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy notas_entrada_select on public.notas_entrada
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_ler_modulo_ou_tela('compras'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_ler_modulo_ou_tela('financeiro'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_modulo('bovinocultura_compras'::text, 'read'::text) AS fn_pode_modulo)))));
alter policy notas_entrada_itens_select on public.notas_entrada_itens
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_ler_modulo_ou_tela('compras'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_ler_modulo_ou_tela('financeiro'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_modulo('bovinocultura_compras'::text, 'read'::text) AS fn_pode_modulo)))));
alter policy notas_fiscais_select on public.notas_fiscais
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy notas_saida_select on public.notas_saida
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy nsd_select on public.notas_saida_devolucoes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy notas_saida_eventos_select on public.notas_saida_eventos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy notas_saida_itens_select on public.notas_saida_itens
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy nutricao_animais_select on public.nutricao_animais
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy nutricao_estornos_select on public.nutricao_estornos
  using ((tenant_id = (select auth_helpers.get_auth_tenant())));
alter policy nutricao_parametros_select on public.nutricao_parametros
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy parceiros_select on public.parceiros
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_ler_modulo_ou_tela('compras'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_ler_modulo_ou_tela('comercial'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_ler_modulo_ou_tela('financeiro'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_ler_modulo_ou_tela('logistica'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_ler_modulo_ou_tela('bovinocultura'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_ler_modulo_ou_tela('frota'::text) AS fn_pode_ler_modulo_ou_tela)))));
alter policy parceiros_dados_bancarios_select on public.parceiros_dados_bancarios
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_modulo('financeiro'::text, 'read'::text) AS fn_pode_modulo) OR (select fn_pode_modulo('compras_fornecedores'::text, 'write'::text) AS fn_pode_modulo)))));
alter policy pasto_manejos_select on public.pasto_manejos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy pasto_movimentacoes_select on public.pasto_movimentacoes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy pastos_select on public.pastos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy pedidos_compra_select on public.pedidos_compra
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('compras_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy pedidos_venda_select on public.pedidos_venda
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy pedidos_venda_itens_select on public.pedidos_venda_itens
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('comercial_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy periodos_contabeis_select on public.periodos_contabeis
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy periodos_rebanho_select on public.periodos_rebanho
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy pesagens_select on public.pesagens
  using ((((tenant_id = (select auth_helpers.get_auth_tenant())) AND (deleted_at IS NULL)) OR (select auth_helpers.is_saas_admin())));
alter policy produto_embalagens_select on public.produto_embalagens
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_ler_cadastro_estoque() AS fn_pode_ler_cadastro_estoque))));
alter policy produto_fornecedor_de_para_select on public.produto_fornecedor_de_para
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_ler_cadastro_estoque() AS fn_pode_ler_cadastro_estoque))));
alter policy produto_parametros_fazenda_select on public.produto_parametros_fazenda
  using (((select auth_helpers.is_saas_admin()) OR (tenant_id = (select auth_helpers.get_auth_tenant()))));
alter policy produtos_select on public.produtos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_ler_cadastro_estoque() AS fn_pode_ler_cadastro_estoque))));
alter policy protocolo_sanitario_etapas_read on public.protocolo_sanitario_etapas
  using ((EXISTS (select 1 FROM protocolo_sanitario_templates t WHERE ((t.id = protocolo_sanitario_etapas.template_id) AND ((t.tenant_id IS NULL) OR (t.tenant_id = (select auth_helpers.get_auth_tenant())))))));
alter policy protocolo_sanitario_templates_read on public.protocolo_sanitario_templates
  using (((tenant_id IS NULL) OR (tenant_id = (select auth_helpers.get_auth_tenant()))));
alter policy protocolo_template_etapas_read on public.protocolo_template_etapas
  using ((EXISTS (select 1 FROM protocolo_templates t WHERE ((t.id = protocolo_template_etapas.template_id) AND ((t.tenant_id IS NULL) OR (t.tenant_id = (select auth_helpers.get_auth_tenant())))))));
alter policy protocolo_template_revisoes_select on public.protocolo_template_revisoes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy protocolo_templates_select on public.protocolo_templates
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy protocolos_select on public.protocolos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy protocolos_reprodutivos_select on public.protocolos_reprodutivos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy recebimentos_compra_select on public.recebimentos_compra
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_modulo('logistica'::text, 'read'::text)) OR (select fn_pode_ler_modulo_ou_tela('compras'::text)))));
alter policy recebimentos_compra_itens_select on public.recebimentos_compra_itens
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) AND (EXISTS (select 1 FROM recebimentos_compra r WHERE (r.id = recebimentos_compra_itens.recebimento_id)))));
alter policy receitas_vet_select on public.receitas_veterinarias
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy reforma_etapas_select on public.reforma_etapas
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy reforma_parametros_select on public.reforma_parametros
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy reformas_pasto_select on public.reformas_pasto
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy requisicoes_estoque_select on public.requisicoes_estoque
  using ((((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((solicitante_id = (select auth.uid())) OR (select fn_pode_ler_estoque())))) AND (((select auth_helpers.fazendas_do_usuario() AS fazendas_do_usuario) IS NULL) OR (fazenda_id = ANY ((select auth_helpers.fazendas_do_usuario() AS fazendas_do_usuario)::uuid[])))));
alter policy reservas_estoque_select on public.reservas_estoque
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy responsaveis_tecnicos_select on public.responsaveis_tecnicos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy romaneio_acerto_ajustes_sel on public.romaneio_acerto_ajustes
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (tenant_id = ANY ((select auth_helpers.suporte_tenants_vigentes() AS suporte_tenants_vigentes)::uuid[]))));
alter policy romaneio_acerto_categorias_sel on public.romaneio_acerto_categorias
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (tenant_id = ANY ((select auth_helpers.suporte_tenants_vigentes() AS suporte_tenants_vigentes)::uuid[]))));
alter policy romaneio_historico_select_tenant on public.romaneio_historico
  using ((tenant_id = (select auth_helpers.get_auth_tenant())));
alter policy romaneios_select on public.romaneios
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND ((select fn_pode_modulo('bovinocultura_romaneios'::text, 'read'::text) AS fn_pode_modulo) OR (select fn_pode_ler_modulo_ou_tela('comercial'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_ler_modulo_ou_tela('financeiro'::text) AS fn_pode_ler_modulo_ou_tela) OR (select fn_pode_modulo('frota_fretes'::text, 'read'::text) AS fn_pode_modulo)))));
alter policy saas_arquivo_fiscal_leitura on public.saas_arquivo_fiscal
  using ((select auth_helpers.is_saas_admin()));
alter policy saas_audit_logs_saas_admin on public.saas_audit_logs
  using ((select auth_helpers.is_saas_admin()));
alter policy saas_invoices_select on public.saas_invoices
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy saas_plans_read_policy on public.saas_plans
  using ((is_public OR (select auth_helpers.is_saas_admin()) OR (name = (select t.plano FROM tenants t WHERE (t.id = (select auth_helpers.get_auth_tenant()))))));
alter policy saas_tenant_addons_select on public.saas_tenant_addons
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy saas_webhook_events_saas_admin on public.saas_webhook_events
  using ((select auth_helpers.is_saas_admin()));
alter policy saldos_estoque_select on public.saldos_estoque
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_ler_estoque() AS fn_pode_ler_estoque))));
alter policy saldos_por_lote_select on public.saldos_por_lote
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_ler_estoque() AS fn_pode_ler_estoque))));
alter policy sanidade_select on public.sanidade
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy sanidade_animais_select on public.sanidade_animais
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy sanidade_casos_select on public.sanidade_casos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy sanidade_doencas_select on public.sanidade_doencas
  using (((tenant_id IS NULL) OR (tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy solicitacoes_compra_select on public.solicitacoes_compra
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('compras_pedidos'::text, 'read'::text) AS fn_pode_modulo))));
alter policy tenant_config_fiscal_select on public.tenant_config_fiscal
  using (((select auth_helpers.is_saas_admin()) OR (tenant_id = (select auth_helpers.get_auth_tenant()))));
alter policy tenant_membros_select on public.tenant_membros
  using (((user_id = (select auth.uid() AS uid)) OR (tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy tenant_security_settings_select on public.tenant_security_settings
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy tenant_view_own on public.tenants
  using ((id = (select auth_helpers.get_auth_tenant())));
alter policy termos_aceites_select on public.termos_aceites
  using (((user_id = (select auth.uid())) OR (select auth_helpers.is_saas_admin())));
alter policy titulos_anexos_select on public.titulos_anexos
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy titulos_baixas_select on public.titulos_baixas
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy titulos_rateio_select on public.titulos_rateio_lotes
  using (((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_modulo('financeiro'::text, 'read'::text)))));
alter policy transferencias_estoque_select on public.transferencias_estoque
  using ((((select auth_helpers.is_saas_admin()) OR ((tenant_id = (select auth_helpers.get_auth_tenant())) AND (select fn_pode_ler_estoque()))) AND (((select auth_helpers.fazendas_do_usuario() AS fazendas_do_usuario) IS NULL) OR (origem_fazenda_id = ANY ((select auth_helpers.fazendas_do_usuario() AS fazendas_do_usuario)::uuid[])) OR (destino_fazenda_id = ANY ((select auth_helpers.fazendas_do_usuario() AS fazendas_do_usuario)::uuid[])))));
alter policy tratos_select on public.tratos
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy unidades_select on public.unidades
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
alter policy user_drafts_select_own on public.user_drafts
  using (((select auth.uid()) = user_id));
alter policy user_views_select on public.user_views
  using (((user_id = (select auth.uid())) AND (tenant_id = (select auth_helpers.get_auth_tenant()))));
alter policy vendas_config_select on public.vendas_config
  using (((tenant_id = (select auth_helpers.get_auth_tenant())) OR (select auth_helpers.is_saas_admin())));
