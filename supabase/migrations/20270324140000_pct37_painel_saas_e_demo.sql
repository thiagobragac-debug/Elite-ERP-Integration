-- PCT-37 / SAAS-18, SAAS-19, SAAS-20, SAAS-21: recibo, chaves de gateway, números reais do painel do dono do SaaS e tenant de demonstração.
-- Só cria objetos novos (funções novas, colunas novas): nenhuma função viva é recriada aqui.

-- ── SAAS-18: recibo com prestador e tomador ────────────────────────────────────────────────────────────────
ALTER TABLE public.system_settings
    ADD COLUMN IF NOT EXISTS empresa_razao_social text,
    ADD COLUMN IF NOT EXISTS empresa_cnpj text,
    ADD COLUMN IF NOT EXISTS empresa_endereco text;
ALTER TABLE public.saas_invoices
    ADD COLUMN IF NOT EXISTS nfse_numero text,
    ADD COLUMN IF NOT EXISTS nfse_url text;

-- ── SAAS-19: as chaves digitadas na tela nunca foram usadas e ficavam em texto puro ────────────────────────
-- (as chaves reais ficam nos segredos das Edge Functions). Zera o que já foi gravado.
UPDATE public.saas_gateway_settings SET api_key = NULL, secret_key = NULL, encryption_key = NULL
 WHERE api_key IS NOT NULL OR secret_key IS NOT NULL OR encryption_key IS NOT NULL;

-- ── SAAS-20: números do painel com consulta rastreável (só SAAS_ADMIN) ────────────────────────────────────
CREATE OR REPLACE FUNCTION public.saas_exige_admin() RETURNS void
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
    IF auth.uid() IS NULL OR NOT COALESCE(auth_helpers.is_saas_admin(), false) THEN
        RAISE EXCEPTION 'Acesso Negado: operação restrita à administração da plataforma.' USING ERRCODE = '42501';
    END IF;
END;
$function$;
REVOKE ALL ON FUNCTION public.saas_exige_admin() FROM PUBLIC, anon, authenticated;

-- usuários e animais por organização (as colunas "usuários" e "storage" ficavam sempre em 0)
CREATE OR REPLACE FUNCTION public.saas_tenants_uso()
 RETURNS TABLE (tenant_id uuid, usuarios integer, animais integer)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM public.saas_exige_admin();
    RETURN QUERY
    SELECT t.id,
           (SELECT count(*)::int FROM tenant_membros m WHERE m.tenant_id = t.id AND m.ativo),
           COALESCE(public.fn_animais_no_rebanho(t.id), 0)::int
      FROM tenants t;
END;
$function$;

-- MRR = última fatura paga de cada organização com vigência em dia (anual ÷ 12); churn do mês = cancelados no mês ÷ pagantes no início do mês
CREATE OR REPLACE FUNCTION public.saas_indicadores_receita()
 RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_mrr numeric; v_pagantes int; v_cancel int; v_inicio int; v_mes date := date_trunc('month', now())::date;
BEGIN
    PERFORM public.saas_exige_admin();
    SELECT COALESCE(sum(u.mensal), 0), count(*) INTO v_mrr, v_pagantes FROM (
        SELECT DISTINCT ON (i.tenant_id)
               CASE WHEN lower(COALESCE(p.billing_cycle, '')) LIKE ANY (ARRAY['anual%', 'year%']) THEN i.amount / 12 ELSE i.amount END AS mensal
          FROM saas_invoices i
          JOIN tenants t ON t.id = i.tenant_id AND NOT COALESCE(t.is_demo, false) AND t.status = 'ativo'
                        AND (t.valid_until IS NULL OR t.valid_until >= now())
          LEFT JOIN saas_plans p ON p.name = i.plan_name
         WHERE i.status = 'pago' AND COALESCE(i.kind, 'assinatura') IN ('assinatura', 'manual')
         ORDER BY i.tenant_id, i.paid_at DESC NULLS LAST
    ) u;
    SELECT count(*) INTO v_cancel FROM tenants t
     WHERE t.status = 'cancelado' AND COALESCE(t.updated_at, t.created_at) >= v_mes AND NOT COALESCE(t.is_demo, false);
    SELECT count(DISTINCT i.tenant_id) INTO v_inicio FROM saas_invoices i WHERE i.status = 'pago' AND i.paid_at < v_mes;
    RETURN jsonb_build_object('mrr', round(v_mrr, 2), 'pagantes', v_pagantes, 'cancelados_no_mes', v_cancel,
                              'pagantes_no_inicio_do_mes', v_inicio,
                              'churn_pct', CASE WHEN v_inicio > 0 THEN round(v_cancel * 100.0 / v_inicio, 1) ELSE 0 END);
END;
$function$;

-- estado da plataforma: o que existe de fato (cobrança diária, webhooks, faturas)
CREATE OR REPLACE FUNCTION public.saas_estado_plataforma()
 RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'cron'
AS $function$
DECLARE v_job jsonb; v_hooks jsonb; v_fat jsonb;
BEGIN
    PERFORM public.saas_exige_admin();
    SELECT to_jsonb(x) INTO v_job FROM (
        SELECT d.status, d.start_time, d.end_time, left(d.return_message, 200) AS mensagem
          FROM cron.job j JOIN cron.job_run_details d ON d.jobid = j.jobid
         WHERE j.jobname = 'process_billing_status' ORDER BY d.start_time DESC LIMIT 1) x;
    SELECT COALESCE(jsonb_agg(to_jsonb(h)), '[]'::jsonb) INTO v_hooks FROM (
        SELECT gateway, tipo, resultado, received_at FROM saas_webhook_events ORDER BY received_at DESC LIMIT 10) h;
    SELECT COALESCE(jsonb_object_agg(status, n), '{}'::jsonb) INTO v_fat FROM (
        SELECT status, count(*) AS n FROM saas_invoices GROUP BY status) f;
    RETURN jsonb_build_object('cobranca_diaria', v_job, 'ultimos_webhooks', v_hooks, 'faturas_por_status', v_fat);
END;
$function$;

-- ── SAAS-21: dados de exemplo para a demonstração ──────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.seed_demo_tenant(p_tenant uuid)
 RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_f uuid[] := ARRAY[]::uuid[]; v_fz uuid; v_pasto uuid[]; v_lote uuid[]; v_i int; v_j int;
    v_animal uuid; v_lote_id uuid;
BEGIN
    PERFORM public.saas_exige_admin();
    IF NOT EXISTS (SELECT 1 FROM tenants WHERE id = p_tenant AND COALESCE(is_demo, false)) THEN
        RAISE EXCEPTION 'Só organizações de demonstração recebem dados de exemplo.' USING ERRCODE = '42501';
    END IF;
    IF EXISTS (SELECT 1 FROM animais WHERE tenant_id = p_tenant AND brinco LIKE 'DEMO-%') THEN
        RETURN jsonb_build_object('ok', true, 'ja_tinha', true);
    END IF;

    FOR v_i IN 1..2 LOOP
        INSERT INTO fazendas (tenant_id, nome, area_total, municipio, uf)
        VALUES (p_tenant, 'Fazenda Demo ' || v_i, 1200 * v_i, CASE v_i WHEN 1 THEN 'Campo Grande' ELSE 'Uberaba' END,
                CASE v_i WHEN 1 THEN 'MS' ELSE 'MG' END) RETURNING id INTO v_fz;
        v_f := v_f || v_fz;
        FOR v_j IN 1..6 LOOP
            INSERT INTO pastos (tenant_id, fazenda_id, nome, area, capacidade_ua)
            VALUES (p_tenant, v_fz, 'Pasto ' || v_i || '.' || v_j, 40 + v_j * 5, 60 + v_j * 8);
        END LOOP;
        FOR v_j IN 1..3 LOOP
            INSERT INTO lotes (tenant_id, fazenda_id, nome, finalidade)
            VALUES (p_tenant, v_fz, 'Lote Demo ' || v_i || '.' || v_j, 'engorda') RETURNING id INTO v_lote_id;
            v_lote := v_lote || v_lote_id;
        END LOOP;
    END LOOP;

    FOR v_i IN 1..300 LOOP
        v_lote_id := v_lote[1 + ((v_i - 1) % 6)];
        INSERT INTO animais (tenant_id, fazenda_id, brinco, sexo, raca, lote_id, peso_inicial, peso_atual, data_nascimento, data_entrada, status, categoria)
        SELECT p_tenant, l.fazenda_id, 'DEMO-' || lpad(v_i::text, 4, '0'),
               CASE WHEN v_i % 4 = 0 THEN 'F' ELSE 'M' END, 'Nelore', l.id,
               300 + (v_i % 40), 420 + (v_i % 60), current_date - (600 + v_i % 200), current_date - 150, 'ativo', 'boi'
          FROM lotes l WHERE l.id = v_lote_id
        RETURNING id INTO v_animal;
        FOR v_j IN 0..2 LOOP
            INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, lote_id, peso, data_pesagem)
            SELECT p_tenant, a.fazenda_id, a.id, a.lote_id, 330 + (v_i % 40) + v_j * 45, current_date - (95 - v_j * 45)
              FROM animais a WHERE a.id = v_animal;
        END LOOP;
    END LOOP;

    FOR v_i IN 1..10 LOOP
        INSERT INTO contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status)
        VALUES (p_tenant, v_f[1 + (v_i % 2)], 'Insumos demonstração ' || v_i, 1500 * v_i, current_date + (v_i * 5 - 20),
                CASE WHEN v_i <= 3 THEN 'pendente' ELSE 'pendente' END);
        INSERT INTO contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status)
        VALUES (p_tenant, v_f[1 + (v_i % 2)], 'Venda demonstração ' || v_i, 4000 * v_i, current_date + (v_i * 7 - 15), 'pendente');
    END LOOP;

    FOR v_i IN 1..15 LOOP
        INSERT INTO produtos (tenant_id, fazenda_id, nome, unidade_medida, preco_custo, estoque_atual, estoque_minimo)
        VALUES (p_tenant, v_f[1], 'Insumo demonstração ' || lpad(v_i::text, 2, '0'), 'UN', 10 + v_i * 3, 50 + v_i * 10, 10);
    END LOOP;

    RETURN jsonb_build_object('ok', true, 'fazendas', 2, 'pastos', 12, 'lotes', 6, 'animais', 300, 'pesagens', 900,
                              'contas', 20, 'insumos', 15);
END;
$function$;

REVOKE ALL ON FUNCTION public.saas_tenants_uso(), public.saas_indicadores_receita(), public.saas_estado_plataforma(),
    public.seed_demo_tenant(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.saas_tenants_uso(), public.saas_indicadores_receita(), public.saas_estado_plataforma(),
    public.seed_demo_tenant(uuid) TO authenticated;
