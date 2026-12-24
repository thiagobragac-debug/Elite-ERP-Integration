-- Lote 14 (MER-02): o ajuste diário da B3 é dinheiro que entra ou sai da conta da corretora. Cada ajuste pode virar
-- conta a receber (ganho) ou a pagar (perda), uma vez só; desfazer o ajuste desfaz a conta em aberto.
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.fn_titulo_origem(text,uuid)', '726d8ddf7318df1b8eb588f41688e7f3')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

ALTER TABLE public.hedge_ajustes ADD COLUMN IF NOT EXISTS titulo_tipo text;
ALTER TABLE public.hedge_ajustes ADD COLUMN IF NOT EXISTS titulo_id uuid;
ALTER TABLE public.contratos_hedge_ajustes ADD COLUMN IF NOT EXISTS titulo_tipo text;
ALTER TABLE public.contratos_hedge_ajustes ADD COLUMN IF NOT EXISTS titulo_id uuid;

CREATE OR REPLACE FUNCTION public.hedge_ajuste_no_financeiro(p_origem text, p_ajuste_id uuid, p_vencimento date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    a record;
    v_tipo text;
    v_cat uuid;
    v_id uuid;
    v_desc text;
    v_venc date;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL
       OR NOT (public.fn_pode_modulo('mercado', 'write') OR public.fn_pode_modulo('comercial_pedidos', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode lançar ajuste de hedge.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('financeiro', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: lançar no Financeiro exige permissão de escrita no Financeiro.' USING ERRCODE = '42501';
    END IF;
    IF p_origem = 'POSICAO' THEN
        SELECT x.id, x.data, x.valor, x.titulo_id, p.fazenda_id, p.ticker AS papel, p.corretora INTO a
          FROM public.hedge_ajustes x JOIN public.hedge_posicoes p ON p.id = x.posicao_id
         WHERE x.id = p_ajuste_id AND x.tenant_id = v_tenant FOR UPDATE OF x;
    ELSIF p_origem = 'CONTRATO' THEN
        SELECT x.id, x.data, x.valor, x.titulo_id, k.fazenda_id, 'contrato ' || k.numero_contrato AS papel, h.corretora INTO a
          FROM public.contratos_hedge_ajustes x JOIN public.contratos_hedge h ON h.id = x.hedge_id
          JOIN public.contratos k ON k.id = h.contrato_id
         WHERE x.id = p_ajuste_id AND x.tenant_id = v_tenant FOR UPDATE OF x;
    ELSE
        RAISE EXCEPTION 'Origem do ajuste inválida.' USING ERRCODE = '22023';
    END IF;
    IF a.id IS NULL THEN RAISE EXCEPTION 'Ajuste não encontrado.' USING ERRCODE = 'P0001'; END IF;
    PERFORM auth_helpers.exige_fazenda(a.fazenda_id);
    IF a.titulo_id IS NOT NULL THEN
        RAISE EXCEPTION 'Este ajuste já está no Financeiro.' USING ERRCODE = 'P0001';
    END IF;
    IF COALESCE(a.valor, 0) = 0 THEN
        RAISE EXCEPTION 'Ajuste de valor zero não gera lançamento.' USING ERRCODE = 'P0001';
    END IF;

    v_tipo := CASE WHEN a.valor > 0 THEN 'RECEBER' ELSE 'PAGAR' END;
    v_cat := public.fn_categoria_financeira(v_tenant, CASE WHEN a.valor > 0 THEN 'Ganho em hedge' ELSE 'Perda em hedge' END, '#0ea5e9');
    UPDATE public.categorias_sistema SET tipo_financeiro = CASE WHEN a.valor > 0 THEN 'RECEITA' ELSE 'DESPESA' END
     WHERE id = v_cat AND tipo_financeiro IS NULL;
    v_desc := left('Ajuste de hedge ' || a.papel || ' de ' || to_char(a.data, 'DD/MM/YYYY') || COALESCE(' - ' || nullif(btrim(a.corretora), ''), ''), 200);
    v_venc := COALESCE(p_vencimento, a.data + 1);   -- a B3 liquida o ajuste no dia útil seguinte
    IF v_tipo = 'RECEBER' THEN
        INSERT INTO public.contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao, origem_modulo)
        VALUES (v_tenant, a.fazenda_id, v_desc, a.valor, v_venc, 'PENDENTE', v_cat, a.data, 'hedge') RETURNING id INTO v_id;
    ELSE
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao, origem_modulo)
        VALUES (v_tenant, a.fazenda_id, v_desc, -a.valor, v_venc, 'PENDENTE', v_cat, a.data, 'hedge') RETURNING id INTO v_id;
    END IF;
    IF p_origem = 'POSICAO' THEN
        UPDATE public.hedge_ajustes SET titulo_tipo = v_tipo, titulo_id = v_id WHERE id = a.id;
    ELSE
        UPDATE public.contratos_hedge_ajustes SET titulo_tipo = v_tipo, titulo_id = v_id WHERE id = a.id;
    END IF;
    RETURN jsonb_build_object('titulo_id', v_id, 'tipo', v_tipo, 'valor', abs(a.valor));
END;
$function$;
REVOKE ALL ON FUNCTION public.hedge_ajuste_no_financeiro(text, uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hedge_ajuste_no_financeiro(text, uuid, date) TO authenticated, service_role;

-- Ajuste desfeito (ou refeito no encerramento): a conta em aberto sai junto; conta já paga segura o ajuste.
CREATE OR REPLACE FUNCTION public.trg_hedge_ajuste_solta_titulo()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_status text; v_pago numeric;
BEGIN
    IF OLD.titulo_id IS NULL THEN RETURN OLD; END IF;
    IF OLD.titulo_tipo = 'RECEBER' THEN
        SELECT status, COALESCE(valor_pago, 0) INTO v_status, v_pago FROM public.contas_receber WHERE id = OLD.titulo_id FOR UPDATE;
    ELSE
        SELECT status, COALESCE(valor_pago, 0) INTO v_status, v_pago FROM public.contas_pagar WHERE id = OLD.titulo_id FOR UPDATE;
    END IF;
    IF v_status IS NULL THEN RETURN OLD; END IF;
    IF v_status IN ('PAGO', 'RECEBIDO') OR v_pago > 0 THEN
        RAISE EXCEPTION 'O ajuste de % já foi liquidado no Financeiro: estorne a baixa antes de desfazer.', to_char(OLD.data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
    END IF;
    PERFORM set_config('app.origem_titulo', '1', true);
    IF OLD.titulo_tipo = 'RECEBER' THEN
        DELETE FROM public.contas_receber WHERE id = OLD.titulo_id;
    ELSE
        DELETE FROM public.contas_pagar WHERE id = OLD.titulo_id;
    END IF;
    PERFORM set_config('app.origem_titulo', '', true);
    RETURN OLD;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_hedge_ajuste_solta_titulo() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_hedge_ajuste_solta_titulo ON public.hedge_ajustes;
CREATE TRIGGER trg_hedge_ajuste_solta_titulo BEFORE DELETE ON public.hedge_ajustes FOR EACH ROW EXECUTE FUNCTION public.trg_hedge_ajuste_solta_titulo();
DROP TRIGGER IF EXISTS trg_hedge_ajuste_solta_titulo ON public.contratos_hedge_ajustes;
CREATE TRIGGER trg_hedge_ajuste_solta_titulo BEFORE DELETE ON public.contratos_hedge_ajustes FOR EACH ROW EXECUTE FUNCTION public.trg_hedge_ajuste_solta_titulo();

CREATE OR REPLACE FUNCTION public.fn_titulo_origem(p_tipo text, p_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_origem text;
BEGIN
    IF upper(coalesce(p_tipo, '')) = 'PAGAR' THEN
        SELECT CASE
                 WHEN c.financiamento_id IS NOT NULL THEN 'um financiamento'
                 WHEN c.nota_entrada_id IS NOT NULL THEN 'uma nota de entrada'
                 WHEN c.compra_id IS NOT NULL THEN 'uma compra de animais'
                 WHEN EXISTS (SELECT 1 FROM public.abastecimentos x WHERE x.conta_pagar_id = c.id) THEN 'um abastecimento (Frota)'
                 WHEN EXISTS (SELECT 1 FROM public.manutencao_frota x WHERE x.conta_pagar_id = c.id) THEN 'uma ordem de serviço (Frota)'
                 WHEN EXISTS (SELECT 1 FROM public.frota_fretes x WHERE x.conta_pagar_id = c.id) THEN 'um frete (Frota)'
                 WHEN c.nota_saida_id IS NOT NULL THEN 'uma nota de saída (comissão ou frete da venda)'
                 WHEN c.romaneio_id IS NOT NULL THEN 'um romaneio (comissão da venda)'
                 WHEN c.origem_modulo = 'sanidade' THEN 'um manejo sanitário'
                 WHEN c.origem_modulo = 'reforma_pasto' THEN 'uma etapa de reforma de pasto'
                 WHEN c.origem_modulo = 'entrada_estoque' THEN 'uma entrada de estoque sem nota'
                 WHEN c.origem_modulo = 'hedge' THEN 'um ajuste de hedge (Mercado)'
               END INTO v_origem
          FROM public.contas_pagar c WHERE c.id = p_id AND (v_tenant IS NULL OR c.tenant_id = v_tenant);
    ELSE
        SELECT CASE
                 WHEN c.romaneio_id IS NOT NULL THEN 'um romaneio'
                 WHEN c.nota_saida_id IS NOT NULL THEN 'uma nota de saída'
                 WHEN EXISTS (SELECT 1 FROM public.frota_fretes x WHERE x.conta_receber_id = c.id) THEN 'um frete (Frota)'
                 WHEN c.origem_modulo = 'venda_maquina' THEN 'a venda de uma máquina (Frota)'
                 WHEN c.origem_modulo = 'indenizacao' THEN 'a indenização de um animal'
                 WHEN c.origem_modulo = 'hedge' THEN 'um ajuste de hedge (Mercado)'
               END INTO v_origem
          FROM public.contas_receber c WHERE c.id = p_id AND (v_tenant IS NULL OR c.tenant_id = v_tenant);
    END IF;
    RETURN v_origem;
END;
$function$;
