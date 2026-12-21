-- LIVE-13 (2026-12-21): todo cliente novo nasce com o plano de contas rural padrão (as mesmas 27 categorias
-- financeiras da RPC financeiro_plano_contas_padrao, com tipo e natureza LCDPR). Hoje só aparece se o usuário
-- clicar no botão "Carregar plano de contas rural padrão", e quem não clica lança sem categoria e perde o LCDPR.
--  * fn_semear_plano_contas_padrao(tenant): idempotente (se a categoria já existe pelo nome, só completa tipo e
--    natureza que estiverem vazios; não duplica, não renomeia, não apaga). Só service_role.
--  * gatilho AFTER INSERT em tenants (não roda para tenant modelo). Roda depois do clone do modelo.
--  * NÃO altera clientes existentes: eles continuam com o botão manual.
-- A RPC financeiro_plano_contas_padrao (botão da tela) não muda.

CREATE OR REPLACE FUNCTION public.fn_semear_plano_contas_padrao(p_tenant uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_novas int := 0;
    r       record;
BEGIN
    IF p_tenant IS NULL OR EXISTS (SELECT 1 FROM public.tenants t WHERE t.id = p_tenant AND COALESCE(t.is_template, false)) THEN
        RETURN 0;
    END IF;
    FOR r IN SELECT * FROM (VALUES
        ('Venda de Animais', 'RECEITA', '01'), ('Venda de Leite e Produtos Animais', 'RECEITA', '01'),
        ('Venda de Grãos e Produtos Vegetais', 'RECEITA', '02'), ('Arrendamento e Parceria Recebidos', 'RECEITA', '03'),
        ('Subvenções e Incentivos', 'RECEITA', '04'), ('Indenizações e Seguros Recebidos', 'RECEITA', '05'),
        ('Receita Operacional', 'RECEITA', '09'), ('Rendimentos Financeiros', 'RECEITA', '09'),
        ('Insumos Agrícolas', 'DESPESA', '11'), ('Arrendamento e Parceria Pagos', 'DESPESA', '12'),
        ('Mão de Obra', 'DESPESA', '13'), ('Benfeitorias e Instalações', 'DESPESA', '14'),
        ('Máquinas e Implementos', 'DESPESA', '15'), ('Manutenção de Frota', 'DESPESA', '15'),
        ('Compra de Animais', 'DESPESA', '16'), ('Combustível', 'DESPESA', '17'),
        ('Energia e Comunicações', 'DESPESA', '18'), ('Serviços de Terceiros', 'DESPESA', '19'),
        ('Impostos e Taxas', 'DESPESA', '20'), ('Funrural e SENAR', 'DESPESA', '20'),
        ('Seguros da Atividade Rural', 'DESPESA', '21'), ('Nutrição Animal', 'DESPESA', '22'),
        ('Sanidade Animal', 'DESPESA', '22'), ('Despesa Administrativa', 'DESPESA', '29'),
        ('Juros e Encargos Financeiros', 'DESPESA', '29'), ('Tarifas Bancárias', 'DESPESA', '29'),
        ('Financiamentos', 'DESPESA', '29')
    ) AS t(nome, tipo, nat) LOOP
        UPDATE public.categorias_sistema c
           SET tipo_financeiro = COALESCE(c.tipo_financeiro, r.tipo), natureza_lcdpr = COALESCE(c.natureza_lcdpr, r.nat)
         WHERE c.tenant_id = p_tenant AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(r.nome);
        IF NOT FOUND THEN
            INSERT INTO public.categorias_sistema (tenant_id, modulo, nome, cor, is_active, tipo_item, tipo_financeiro, natureza_lcdpr)
            VALUES (p_tenant, 'financeiro', r.nome, CASE r.tipo WHEN 'RECEITA' THEN '#10b981' ELSE '#64748b' END, true, 'ambos', r.tipo, r.nat);
            v_novas := v_novas + 1;
        END IF;
    END LOOP;
    RETURN v_novas;
END $function$;

REVOKE ALL ON FUNCTION public.fn_semear_plano_contas_padrao(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_semear_plano_contas_padrao(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.trg_tenants_plano_contas_padrao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    PERFORM public.fn_semear_plano_contas_padrao(NEW.id);
    RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_tenants_plano_contas_padrao ON public.tenants;
CREATE TRIGGER trg_tenants_plano_contas_padrao
    AFTER INSERT ON public.tenants
    FOR EACH ROW EXECUTE FUNCTION public.trg_tenants_plano_contas_padrao();
