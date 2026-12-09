-- PCT-04 / FIN-13, EST-12, COM-11: a LEITURA também depende da permissão do módulo, no servidor.
--
-- Antes: a escrita exigia a permissão do módulo, mas a leitura exigia só pertencer ao tenant. Um perfil só de
-- Bovinocultura lia títulos, saldos bancários, notas, pedidos, estoque e custos pela API (e pelas telas
-- /relatorios e /painel, que não tinham guarda).
--
-- Regras (cada política vale: SAAS_ADMIN OU tenant da sessão E a condição abaixo):
--  Financeiro ........ contas_pagar / contas_receber: financeiro_operacoes:read; os módulos de origem leem só os
--                      títulos do seu próprio documento (Compras: nota de entrada; Compra de animais: compra;
--                      Vendas: contas a receber; Romaneio: título do romaneio; Frota: centro de custo "Frota…").
--                      contas_bancarias: financeiro_bancos ou financeiro_operacoes; LCDPR: financeiro;
--                      conciliações: financeiro_bancos.
--  Comercial ......... notas de saída, pedidos, contratos e derivados: comercial_pedidos:read
--                      (contratos_hedge: também mercado).
--  Compras ........... solicitações, cotações e pedidos: compras_pedidos:read; notas de entrada: compras,
--                      financeiro ou compra de animais; parceiros: qualquer módulo que os usa (compras, comercial,
--                      financeiro, logistica, bovinocultura, frota); fila de aprovação: pelo módulo da origem.
--  Estoque ........... cadastro (produtos, depósitos, embalagens, de-para, categorias do depósito): logistica,
--                      compras, comercial, bovinocultura, frota ou financeiro; saldos, saldos por lote e razão de
--                      movimentações: logistica, compras, comercial, bovinocultura ou frota (Sanidade, Nutrição,
--                      Frota e Vendas consultam saldo/custo e gatilhos e funções de leitura do próprio fluxo as
--                      usam); contagens de inventário: logistica_armazens.
-- Fazendas permitidas (restringir a leitura por fazenda) ficam no PCT-05.
--
-- Funções SECURITY DEFINER de painel/relatório que só conferiam o tenant ganham a guarda de leitura do módulo.
-- adiantamentos_saldo passa a SECURITY INVOKER (a política de adiantamentos já pede financeiro:read).

-- Leitura por módulo OU por tela: o perfil pode ter só chaves de tela (bovinocultura_sanidade, frota_manutencao,
-- compras_pedidos...), e fn_pode_modulo('<pai>') só casa a chave exata ou o pai da chave pedida.
CREATE OR REPLACE FUNCTION public.fn_pode_ler_modulo_ou_tela(p_pai text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_perm jsonb;
    v_pai  text := lower(p_pai);
BEGIN
    IF public.fn_pode_modulo(p_pai, 'read') THEN
        RETURN true;
    END IF;
    SELECT u.permissoes INTO v_perm
      FROM public.profiles p
      JOIN public.perfis_usuario u ON u.id = p.perfil_id AND u.tenant_id = p.tenant_id
     WHERE p.id = auth.uid();
    IF v_perm IS NULL THEN
        RETURN false;
    END IF;
    IF jsonb_typeof(v_perm) = 'object' THEN
        RETURN EXISTS (
            SELECT 1 FROM jsonb_each(v_perm) kv
             WHERE left(lower(kv.key), length(v_pai) + 1) = v_pai || '_'
               AND jsonb_typeof(kv.value) = 'array'
               AND EXISTS (SELECT 1 FROM jsonb_array_elements_text(kv.value) e(s) WHERE lower(e.s) = 'read'));
    ELSIF jsonb_typeof(v_perm) = 'array' THEN
        RETURN EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_perm) e(s) WHERE left(lower(e.s), length(v_pai) + 1) = v_pai || '_');
    END IF;
    RETURN false;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_pode_ler_modulo_ou_tela(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_pode_ler_modulo_ou_tela(text) TO authenticated;

-- Quem pode consultar o estoque (saldos, razão): módulos que lançam ou consultam estoque.
CREATE OR REPLACE FUNCTION public.fn_pode_ler_estoque()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT public.fn_pode_ler_modulo_ou_tela('logistica')
      OR public.fn_pode_ler_modulo_ou_tela('compras')
      OR public.fn_pode_ler_modulo_ou_tela('comercial')
      OR public.fn_pode_ler_modulo_ou_tela('bovinocultura')
      OR public.fn_pode_ler_modulo_ou_tela('frota')
$function$;

-- Cadastros de estoque (produto, depósito...): os mesmos mais o Financeiro (nome do item nas notas).
CREATE OR REPLACE FUNCTION public.fn_pode_ler_cadastro_estoque()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT public.fn_pode_ler_estoque() OR public.fn_pode_ler_modulo_ou_tela('financeiro')
$function$;

-- Fila de aprovação: vê quem pode ler o módulo da origem (ou administra a empresa).
CREATE OR REPLACE FUNCTION public.fn_pode_ver_aprovacao(p_reference_table text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT public.fn_pode_modulo('admin_config', 'read')
      OR CASE coalesce(p_reference_table, '')
           WHEN 'contas_pagar'  THEN public.fn_pode_modulo('financeiro_operacoes', 'read')
           WHEN 'pedidos_compra' THEN public.fn_pode_modulo('compras_pedidos', 'read')
           WHEN 'contratos'     THEN public.fn_pode_modulo('comercial_pedidos', 'read')
           WHEN 'pedidos_venda' THEN public.fn_pode_modulo('comercial_pedidos', 'read')
           ELSE false
         END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_pode_ler_estoque() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.fn_pode_ler_cadastro_estoque() FROM PUBLIC, anon;
REVOKE EXECUTE ON FUNCTION public.fn_pode_ver_aprovacao(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_pode_ler_estoque() TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_pode_ler_cadastro_estoque() TO authenticated;
GRANT EXECUTE ON FUNCTION public.fn_pode_ver_aprovacao(text) TO authenticated;

-- ===== FIN-13: financeiro =====
DROP POLICY IF EXISTS contas_pagar_select ON public.contas_pagar;
CREATE POLICY contas_pagar_select ON public.contas_pagar FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('financeiro_operacoes', 'read'))
        OR (nota_entrada_id IS NOT NULL AND (SELECT public.fn_pode_ler_modulo_ou_tela('compras')))
        OR (compra_id IS NOT NULL AND (SELECT public.fn_pode_modulo('bovinocultura_compras', 'read')))
        OR (lower(coalesce(centro_custo, '')) LIKE 'frota%' AND (SELECT public.fn_pode_ler_modulo_ou_tela('frota'))))));

DROP POLICY IF EXISTS contas_receber_select ON public.contas_receber;
CREATE POLICY contas_receber_select ON public.contas_receber FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('financeiro_operacoes', 'read'))
        OR (SELECT public.fn_pode_modulo('comercial_pedidos', 'read'))
        OR (romaneio_id IS NOT NULL AND (SELECT public.fn_pode_modulo('bovinocultura_romaneios', 'read')))
        OR (lower(coalesce(centro_custo, '')) LIKE 'frota%' AND (SELECT public.fn_pode_ler_modulo_ou_tela('frota'))))));

DROP POLICY IF EXISTS contas_bancarias_select ON public.contas_bancarias;
CREATE POLICY contas_bancarias_select ON public.contas_bancarias FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('financeiro_bancos', 'read')) OR (SELECT public.fn_pode_modulo('financeiro_operacoes', 'read')))));

DROP POLICY IF EXISTS conciliacoes_select ON public.conciliacoes;
CREATE POLICY conciliacoes_select ON public.conciliacoes FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('financeiro_bancos', 'read')))));

DROP POLICY IF EXISTS lcdpr_lancamentos_select ON public.lcdpr_lancamentos;
CREATE POLICY lcdpr_lancamentos_select ON public.lcdpr_lancamentos FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('financeiro', 'read')))));

DROP POLICY IF EXISTS lcdpr_terceiros_select ON public.lcdpr_terceiros;
CREATE POLICY lcdpr_terceiros_select ON public.lcdpr_terceiros FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('financeiro', 'read')))));

-- ===== FIN-13: comercial =====
DROP POLICY IF EXISTS notas_saida_select ON public.notas_saida;
CREATE POLICY notas_saida_select ON public.notas_saida FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('comercial_pedidos', 'read')))));

DROP POLICY IF EXISTS notas_saida_itens_select ON public.notas_saida_itens;
CREATE POLICY notas_saida_itens_select ON public.notas_saida_itens FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('comercial_pedidos', 'read')))));

DROP POLICY IF EXISTS notas_saida_eventos_select ON public.notas_saida_eventos;
CREATE POLICY notas_saida_eventos_select ON public.notas_saida_eventos FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('comercial_pedidos', 'read')))));

DROP POLICY IF EXISTS pedidos_venda_select ON public.pedidos_venda;
CREATE POLICY pedidos_venda_select ON public.pedidos_venda FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('comercial_pedidos', 'read')))));

DROP POLICY IF EXISTS pedidos_venda_itens_select ON public.pedidos_venda_itens;
CREATE POLICY pedidos_venda_itens_select ON public.pedidos_venda_itens FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('comercial_pedidos', 'read')))));

DROP POLICY IF EXISTS contratos_select ON public.contratos;
CREATE POLICY contratos_select ON public.contratos FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('comercial_pedidos', 'read')))));

DROP POLICY IF EXISTS contratos_barter_select ON public.contratos_barter;
CREATE POLICY contratos_barter_select ON public.contratos_barter FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('comercial_pedidos', 'read')))));

DROP POLICY IF EXISTS contratos_cronograma_select ON public.contratos_cronograma;
CREATE POLICY contratos_cronograma_select ON public.contratos_cronograma FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('comercial_pedidos', 'read')))));

DROP POLICY IF EXISTS contratos_fixacoes_select ON public.contratos_fixacoes;
CREATE POLICY contratos_fixacoes_select ON public.contratos_fixacoes FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('comercial_pedidos', 'read')))));

DROP POLICY IF EXISTS contratos_hedge_select ON public.contratos_hedge;
CREATE POLICY contratos_hedge_select ON public.contratos_hedge FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('comercial_pedidos', 'read')) OR (SELECT public.fn_pode_modulo('mercado', 'read')))));

-- ===== COM-11: compras =====
DROP POLICY IF EXISTS solicitacoes_compra_select ON public.solicitacoes_compra;
CREATE POLICY solicitacoes_compra_select ON public.solicitacoes_compra FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('compras_pedidos', 'read')))));

DROP POLICY IF EXISTS mapas_cotacao_select ON public.mapas_cotacao;
CREATE POLICY mapas_cotacao_select ON public.mapas_cotacao FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('compras_pedidos', 'read')))));

DROP POLICY IF EXISTS pedidos_compra_select ON public.pedidos_compra;
CREATE POLICY pedidos_compra_select ON public.pedidos_compra FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('compras_pedidos', 'read')))));

DROP POLICY IF EXISTS notas_entrada_select ON public.notas_entrada;
CREATE POLICY notas_entrada_select ON public.notas_entrada FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_modulo_ou_tela('compras')) OR (SELECT public.fn_pode_ler_modulo_ou_tela('financeiro')) OR (SELECT public.fn_pode_modulo('bovinocultura_compras', 'read')))));

DROP POLICY IF EXISTS notas_entrada_itens_select ON public.notas_entrada_itens;
CREATE POLICY notas_entrada_itens_select ON public.notas_entrada_itens FOR SELECT TO public
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_modulo_ou_tela('compras')) OR (SELECT public.fn_pode_ler_modulo_ou_tela('financeiro')) OR (SELECT public.fn_pode_modulo('bovinocultura_compras', 'read')))));

DROP POLICY IF EXISTS parceiros_select ON public.parceiros;
CREATE POLICY parceiros_select ON public.parceiros FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_modulo_ou_tela('compras'))
        OR (SELECT public.fn_pode_ler_modulo_ou_tela('comercial'))
        OR (SELECT public.fn_pode_ler_modulo_ou_tela('financeiro'))
        OR (SELECT public.fn_pode_ler_modulo_ou_tela('logistica'))
        OR (SELECT public.fn_pode_ler_modulo_ou_tela('bovinocultura'))
        OR (SELECT public.fn_pode_ler_modulo_ou_tela('frota')))));

DROP POLICY IF EXISTS approval_queue_select ON public.approval_queue;
CREATE POLICY approval_queue_select ON public.approval_queue FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ver_aprovacao(reference_table)))));

-- ===== EST-12: estoque =====
DROP POLICY IF EXISTS produtos_select ON public.produtos;
CREATE POLICY produtos_select ON public.produtos FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_cadastro_estoque()))));

DROP POLICY IF EXISTS depositos_select ON public.depositos;
CREATE POLICY depositos_select ON public.depositos FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_cadastro_estoque()))));

DROP POLICY IF EXISTS produto_embalagens_select ON public.produto_embalagens;
CREATE POLICY produto_embalagens_select ON public.produto_embalagens FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_cadastro_estoque()))));

DROP POLICY IF EXISTS produto_fornecedor_de_para_select ON public.produto_fornecedor_de_para;
CREATE POLICY produto_fornecedor_de_para_select ON public.produto_fornecedor_de_para FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_cadastro_estoque()))));

DROP POLICY IF EXISTS deposito_categorias_permitidas_select ON public.deposito_categorias_permitidas;
CREATE POLICY deposito_categorias_permitidas_select ON public.deposito_categorias_permitidas FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_cadastro_estoque()))));

DROP POLICY IF EXISTS saldos_estoque_select ON public.saldos_estoque;
CREATE POLICY saldos_estoque_select ON public.saldos_estoque FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_estoque()))));

DROP POLICY IF EXISTS saldos_por_lote_select ON public.saldos_por_lote;
CREATE POLICY saldos_por_lote_select ON public.saldos_por_lote FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_estoque()))));

DROP POLICY IF EXISTS movimentacoes_estoque_select ON public.movimentacoes_estoque;
CREATE POLICY movimentacoes_estoque_select ON public.movimentacoes_estoque FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_ler_estoque()))));

DROP POLICY IF EXISTS auditorias_estoque_select ON public.auditorias_estoque;
CREATE POLICY auditorias_estoque_select ON public.auditorias_estoque FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('logistica_armazens', 'read')))));

DROP POLICY IF EXISTS auditoria_itens_select ON public.auditoria_itens;
CREATE POLICY auditoria_itens_select ON public.auditoria_itens FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND ((SELECT public.fn_pode_modulo('logistica_armazens', 'read')))));

-- ===== funções de painel e relatório =====
-- get_finance_summary(text,uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_finance_summary(p_table_name text, p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(status text, total_value numeric, record_count bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_user_tenant_id uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o resumo financeiro.' USING ERRCODE = '42501';
    END IF;
  -- 1. Whitelist de tabelas autorizadas para evitar injeções dinâmicas
  IF p_table_name NOT IN ('contas_pagar', 'contas_receber') THEN
    RAISE EXCEPTION 'A tabela % não é permitida para agregações financeiras.', p_table_name;
  END IF;

  -- 2. Busca o tenant_id associado ao usuário autenticado (auth.uid())
  v_user_tenant_id := auth_helpers.get_auth_tenant();

  -- 3. Validação de Segurança: Bloqueia caso o tenant_id solicitado seja diferente do tenant do usuário conectado
  IF p_tenant_id <> v_user_tenant_id THEN
    RAISE EXCEPTION 'Acesso negado. Você só pode consultar resumos financeiros do seu próprio Tenant (Inquilino).';
  END IF;

  -- 4. Executa a query dinâmica com segurança (utilizando %I e %L para prevenir injeções de SQL)
  RETURN QUERY EXECUTE format(
    'SELECT status, SUM(valor_total) as total_value, COUNT(*) as record_count 
     FROM %I 
     WHERE tenant_id = %L 
     AND (%L::uuid IS NULL OR fazenda_id = %L::uuid)
     GROUP BY status',
    p_table_name, p_tenant_id, p_fazenda_id, p_fazenda_id
  );
END;
$function$;

-- get_finance_summary(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_finance_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_total_payable DECIMAL := 0;
    v_total_receivable DECIMAL := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o resumo financeiro.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(valor_total), 0) INTO v_total_payable
    FROM public.contas_pagar
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND status = 'PENDENTE';

    SELECT COALESCE(SUM(valor_total), 0) INTO v_total_receivable
    FROM public.contas_receber
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND status = 'PENDENTE';

    RETURN jsonb_build_object(
        'total_payable', v_total_payable,
        'total_receivable', v_total_receivable
    );
END;
$function$;

-- get_total_bank_balance(uuid)
CREATE OR REPLACE FUNCTION public.get_total_bank_balance(p_tenant_id uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    total numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o saldo bancário.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(saldo_atual), 0) INTO total
    FROM public.contas_bancarias
    WHERE tenant_id = p_tenant_id;
    
    RETURN total;
END;
$function$;

-- calculate_cash_flow_summary(uuid,uuid)
CREATE OR REPLACE FUNCTION public.calculate_cash_flow_summary(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_in  numeric := 0;
    v_out numeric := 0;
    v_mes date := date_trunc('month', (now() AT TIME ZONE 'America/Sao_Paulo'))::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o fluxo de caixa.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_in
      FROM public.contas_receber
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status = 'RECEBIDO'
       AND COALESCE((data_recebimento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes;
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_out
      FROM public.contas_pagar
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND status = 'PAGO'
       AND COALESCE((data_pagamento AT TIME ZONE 'America/Sao_Paulo')::date, data_vencimento) >= v_mes;
    RETURN jsonb_build_object('inMonth', v_in, 'outMonth', v_out);
END $function$;

-- calculate_ebitda(uuid,uuid)
CREATE OR REPLACE FUNCTION public.calculate_ebitda(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_rec numeric := 0;
    v_des numeric := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('financeiro', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o resultado financeiro.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_rec FROM public.contas_receber
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND status = 'RECEBIDO';
    SELECT COALESCE(SUM(COALESCE(valor_baixado, valor_total)), 0) INTO v_des FROM public.contas_pagar
     WHERE tenant_id = p_tenant_id AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id) AND status = 'PAGO';
    RETURN CASE WHEN v_rec = 0 THEN 0 ELSE ROUND(((v_rec - v_des) / v_rec) * 100, 2) END;
END $function$;

-- get_sales_performance(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_sales_performance(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_faturamento NUMERIC := 0;
    v_carteira    NUMERIC := 0;
    v_ticket      NUMERIC := 0;
    v_volume      INT := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('comercial', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o desempenho de vendas.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    SELECT COALESCE(SUM(valor_total) FILTER (WHERE status = 'delivered'), 0),
           COALESCE(SUM(valor_total), 0),
           COUNT(*)
      INTO v_faturamento, v_carteira, v_volume
      FROM public.pedidos_venda
     WHERE tenant_id = p_tenant_id
       AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
       AND lower(coalesce(status, '')) NOT IN ('canceled', 'cancelled', 'cancelado');

    IF v_volume > 0 THEN v_ticket := v_carteira / v_volume; END IF;

    RETURN json_build_object(
        'faturamento_total', v_faturamento,
        'carteira_total', v_carteira,
        'ticket_medio', v_ticket,
        'volume_pedidos', v_volume
    );
END;
$function$;

-- get_abc_curve(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_abc_curve(p_tenant_id uuid, p_warehouse_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_total_value NUMERIC;
    v_result JSONB;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a curva ABC do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    WITH base AS (
        SELECT p.id AS produto_id, p.nome, p.unidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS quantidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0) * COALESCE(p.custo_medio, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade * s.custo_medio) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS valor_total
          FROM produtos p
         WHERE p.tenant_id = p_tenant_id AND p.is_active = TRUE AND p.deleted_at IS NULL
    ),
    ranked AS (SELECT * FROM base WHERE valor_total > 0)
    SELECT SUM(valor_total) INTO v_total_value FROM ranked;

    IF COALESCE(v_total_value, 0) <= 0 THEN
        RETURN '[]'::jsonb;
    END IF;

    WITH base AS (
        SELECT p.id AS produto_id, p.nome, p.unidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS quantidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0) * COALESCE(p.custo_medio, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade * s.custo_medio) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS valor_total
          FROM produtos p
         WHERE p.tenant_id = p_tenant_id AND p.is_active = TRUE AND p.deleted_at IS NULL
    ),
    cumulative AS (
        SELECT *,
               SUM(valor_total) OVER (ORDER BY valor_total DESC, nome) AS accumulated
          FROM base WHERE valor_total > 0
    ),
    classe_a AS (
        -- Classe A = itens até cruzar 80% (inclui o item que cruza; antes ele era descartado).
        SELECT *, ((accumulated - valor_total) / v_total_value) * 100 AS antes_pct
          FROM cumulative
         WHERE ((accumulated - valor_total) / v_total_value) * 100 < 80
         ORDER BY valor_total DESC, nome
         LIMIT 5
    )
    SELECT jsonb_agg(jsonb_build_object(
               'nome', nome,
               'valor_total', valor_total,
               'quantidade', quantidade,
               'unidade', unidade,
               'percentage', (valor_total / v_total_value) * 100,
               'classification', 'A'
           ) ORDER BY valor_total DESC, nome)
      INTO v_result
      FROM classe_a;
    RETURN COALESCE(v_result, '[]'::jsonb);
END;
$function$;

-- get_inventory_dashboard_stats(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_inventory_dashboard_stats(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_capital numeric;
    v_rupturas integer;
    v_a_vencer integer;
    v_vencidos integer;
    v_saidas_90d numeric;
    v_giro numeric;
    v_acuracidade numeric;
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar os indicadores do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    -- Capital imobilizado (valor do estoque)
    -- Com fazenda: valor dos depósitos DELA (saldos_estoque x depositos.fazenda_id). Antes filtrava pela
    -- fazenda de cadastro do produto e somava o saldo da empresa inteira.
    SELECT COALESCE(SUM(s.quantidade * s.custo_medio), 0) INTO v_capital
      FROM public.saldos_estoque s
      JOIN public.produtos p ON p.id = s.produto_id AND p.deleted_at IS NULL AND p.is_storable = true
      JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL
     WHERE s.tenant_id = p_tenant_id
       AND s.quantidade > 0
       AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id);

    -- Rupturas (abaixo do mínimo)
    SELECT COUNT(*) INTO v_rupturas
      FROM public.produtos p
     WHERE p.tenant_id = p_tenant_id AND p.is_storable = true
       AND p.deleted_at IS NULL
       AND COALESCE(p.estoque_minimo, 0) > 0
       AND (SELECT COALESCE(SUM(s.quantidade), 0)
              FROM public.saldos_estoque s
              JOIN public.depositos d ON d.id = s.deposito_id AND d.deleted_at IS NULL
             WHERE s.produto_id = p.id
               AND (p_fazenda_id IS NULL OR d.fazenda_id = p_fazenda_id)) < p.estoque_minimo;

    -- Vencimentos: produtos com saldo em lote que vence em até 30 dias (ou já venceu)
    SELECT COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade <= v_hoje + 30),
           COUNT(DISTINCT l.produto_id) FILTER (WHERE l.validade < v_hoje)
      INTO v_a_vencer, v_vencidos
      FROM public.get_lotes_estoque(p_tenant_id, p_fazenda_id, NULL) l
     WHERE l.validade IS NOT NULL;

    -- Giro anualizado: valor consumido nos últimos 90 dias (sem transferências e estornos)
    -- projetado para 365 dias, dividido pelo capital atual.
    SELECT COALESCE(SUM(m.quantidade * COALESCE(m.custo_unitario, 0)), 0) INTO v_saidas_90d
      FROM public.movimentacoes_estoque m
     WHERE m.tenant_id = p_tenant_id
       AND m.tipo IN ('SAIDA', 'CONSUMO')
       AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
       AND m.deleted_at IS NULL
       AND m.data_movimentacao >= v_hoje - 90
       AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
       AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(m.origem, '') NOT IN ('INVENTARIO', 'AJUSTE')
       AND COALESCE(m.origem_destino, '') !~* '^[[:space:]]*(Perda|Quebra|Ajuste|Vencimento|Doa[cç][aã]o|Descarte)'
       AND (p_fazenda_id IS NULL OR m.fazenda_id = p_fazenda_id)
       AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                        WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT);
    v_giro := CASE WHEN v_capital > 0 THEN ROUND((v_saidas_90d * 365.0 / 90.0) / v_capital, 2) ELSE 0 END;

    -- Acuracidade: média das contagens (inventários) concluídas nos últimos 180 dias
    SELECT ROUND(AVG(a.accuracy), 1) INTO v_acuracidade
      FROM public.auditorias_estoque a
     WHERE a.tenant_id = p_tenant_id
       AND a.status = 'completed'
       AND a.accuracy IS NOT NULL
       AND a.data >= v_hoje - 180
       AND (p_fazenda_id IS NULL OR a.fazenda_id = p_fazenda_id);

    RETURN json_build_object(
        'capital_imobilizado', v_capital,
        'itens_ruptura', v_rupturas,
        'itens_maturidade', COALESCE(v_a_vencer, 0),
        'itens_vencidos', COALESCE(v_vencidos, 0),
        'giro_anual', v_giro,
        'acuracidade', v_acuracidade
    );
END;
$function$;

-- get_inventory_kpis(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_inventory_kpis(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS json
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_total_movimentos integer;
    v_entradas integer;
    v_saidas integer;
    v_transferencias integer;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar os indicadores do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COUNT(*) INTO v_total_movimentos
    FROM public.movimentacoes_estoque
    WHERE tenant_id = p_tenant_id 
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);

    SELECT COUNT(*) INTO v_entradas
    FROM public.movimentacoes_estoque
    WHERE tenant_id = p_tenant_id 
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND tipo IN ('ENTRADA', 'in');

    SELECT COUNT(*) INTO v_saidas
    FROM public.movimentacoes_estoque
    WHERE tenant_id = p_tenant_id 
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND tipo IN ('SAIDA', 'CONSUMO', 'out');

    SELECT COUNT(*) INTO v_transferencias
    FROM public.movimentacoes_estoque
    WHERE tenant_id = p_tenant_id 
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id)
      AND tipo IN ('TRANSFERENCIA', 'transfer');

    RETURN json_build_object(
        'total', v_total_movimentos,
        'entradas', v_entradas,
        'saidas', v_saidas,
        'transferencias', v_transferencias
    );
END;
$function$;

-- get_stock_coverage(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_stock_coverage(p_tenant_id uuid, p_warehouse_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_result JSONB;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar a cobertura do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF;
    WITH consumo AS (
        -- Consumo real dos últimos 30 dias: sem transferências entre depósitos,
        -- sem estornos e sem saídas que foram estornadas.
        SELECT m.produto_id, SUM(m.quantidade) AS q_saida
          FROM movimentacoes_estoque m
         WHERE m.tenant_id = p_tenant_id
           AND m.tipo IN ('SAIDA', 'CONSUMO')
           AND COALESCE(m.status, 'CONCLUIDO') = 'CONCLUIDO'
           AND m.deleted_at IS NULL
           AND m.data_movimentacao >= CURRENT_DATE - 30
           AND COALESCE(m.observacao, '') NOT LIKE 'transfer_id:%'
           AND COALESCE(m.observacao, '') NOT LIKE 'estorno_de:%'
           AND (p_warehouse_id IS NULL OR m.deposito_id = p_warehouse_id)
           AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque e
                            WHERE e.tenant_id = p_tenant_id AND e.observacao = 'estorno_de:' || m.id::TEXT)
         GROUP BY m.produto_id
    ),
    cobertura AS (
        SELECT p.nome, p.unidade,
               CASE WHEN p_warehouse_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT SUM(s.quantidade) FROM saldos_estoque s
                                    WHERE s.produto_id = p.id AND s.deposito_id = p_warehouse_id), 0) END AS estoque,
               c.q_saida / 30.0 AS consumo_diario
          FROM consumo c
          JOIN produtos p ON p.id = c.produto_id
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL AND c.q_saida > 0
    ),
    criticos AS (
        SELECT nome, unidade, estoque, consumo_diario, FLOOR(estoque / consumo_diario) AS dias
          FROM cobertura
         WHERE FLOOR(estoque / consumo_diario) <= 15
         ORDER BY FLOOR(estoque / consumo_diario) ASC, nome
         LIMIT 4
    )
    SELECT jsonb_agg(jsonb_build_object(
               'nome', nome,
               'unidade', unidade,
               'currentStock', estoque,
               'dailyConsumption', consumo_diario,
               'days', dias
           ) ORDER BY dias ASC, nome)
      INTO v_result
      FROM criticos;
    RETURN COALESCE(v_result, '[]'::jsonb);
END;
$function$;

-- get_total_inventory_value(uuid,uuid)
CREATE OR REPLACE FUNCTION public.get_total_inventory_value(p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL::uuid)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    total numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'read') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o valor do estoque.' USING ERRCODE = '42501';
    END IF; /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501'; END IF; 
    SELECT COALESCE(SUM(estoque_atual * custo_medio), 0) INTO total
    FROM public.produtos
    WHERE tenant_id = p_tenant_id
      AND (p_fazenda_id IS NULL OR fazenda_id = p_fazenda_id);
      
    RETURN total;
END;
$function$;

ALTER FUNCTION public.adiantamentos_saldo(uuid, text) SECURITY INVOKER;

REVOKE EXECUTE ON FUNCTION public.get_finance_summary(text, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_finance_summary(text, uuid, uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_finance_summary(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_finance_summary(uuid, uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_total_bank_balance(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_total_bank_balance(uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.calculate_cash_flow_summary(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.calculate_cash_flow_summary(uuid, uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.calculate_ebitda(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.calculate_ebitda(uuid, uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_sales_performance(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_sales_performance(uuid, uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_abc_curve(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_abc_curve(uuid, uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_inventory_dashboard_stats(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_inventory_dashboard_stats(uuid, uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_inventory_kpis(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_inventory_kpis(uuid, uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_stock_coverage(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_stock_coverage(uuid, uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.get_total_inventory_value(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_total_inventory_value(uuid, uuid) TO authenticated;
