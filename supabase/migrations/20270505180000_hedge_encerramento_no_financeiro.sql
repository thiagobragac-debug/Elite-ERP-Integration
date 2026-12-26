-- Lote 15 (G7). O dinheiro do encerramento do hedge chega ao Financeiro e fica igual à soma dos ajustes:
--  1) encerrar no dia de um ajuste já lançado apagava a conta em aberto e não refazia: agora ela é refeita com o valor
--     novo e o mesmo vencimento. Conta já paga continua recusando a troca (estornar antes);
--  2) o hedge do contrato, ao encerrar, só gravava o preço: a diferença entre o último ajuste e o encerramento não virava
--     ajuste e não tinha como ir ao Financeiro. Agora vira, como na posição da B3. Hedge já encerrado não é alterado.
-- fn_hedge_cria_titulo é o miolo de hedge_ajuste_no_financeiro, para os três caminhos criarem a mesma conta.

CREATE OR REPLACE FUNCTION public.fn_hedge_cria_titulo(p_origem text, p_ajuste_id uuid, p_vencimento date)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    a record;
    v_tipo text;
    v_nome text;
    v_cat uuid;
    v_id uuid;
    v_desc text;
    v_venc date;
BEGIN
    IF p_origem = 'POSICAO' THEN
        SELECT x.id, x.tenant_id, x.data, x.valor, p.fazenda_id, p.ticker AS papel, p.corretora INTO a
          FROM public.hedge_ajustes x JOIN public.hedge_posicoes p ON p.id = x.posicao_id
         WHERE x.id = p_ajuste_id AND x.titulo_id IS NULL AND x.valor <> 0;
    ELSE
        SELECT x.id, x.tenant_id, x.data, x.valor, k.fazenda_id, 'contrato ' || k.numero_contrato AS papel, h.corretora INTO a
          FROM public.contratos_hedge_ajustes x JOIN public.contratos_hedge h ON h.id = x.hedge_id
          JOIN public.contratos k ON k.id = h.contrato_id
         WHERE x.id = p_ajuste_id AND x.titulo_id IS NULL AND x.valor <> 0;
    END IF;
    IF a.id IS NULL THEN RETURN NULL; END IF;

    v_tipo := CASE WHEN a.valor > 0 THEN 'RECEBER' ELSE 'PAGAR' END;
    v_nome := CASE WHEN a.valor > 0 THEN 'Ganho em hedge' ELSE 'Perda em hedge' END;
    -- categoria que já existe não pede permissão de cadastro (quem encerra pode ter só Mercado)
    SELECT c.id INTO v_cat FROM public.categorias_sistema c
     WHERE c.tenant_id = a.tenant_id AND c.modulo = 'financeiro' AND lower(btrim(c.nome)) = lower(v_nome) ORDER BY c.created_at LIMIT 1;
    IF v_cat IS NULL THEN
        v_cat := public.fn_categoria_financeira(a.tenant_id, v_nome, '#0ea5e9');
    END IF;
    UPDATE public.categorias_sistema SET tipo_financeiro = CASE WHEN a.valor > 0 THEN 'RECEITA' ELSE 'DESPESA' END
     WHERE id = v_cat AND tipo_financeiro IS NULL;
    v_desc := left('Ajuste de hedge ' || a.papel || ' de ' || to_char(a.data, 'DD/MM/YYYY') || COALESCE(' - ' || nullif(btrim(a.corretora), ''), ''), 200);
    v_venc := COALESCE(p_vencimento, a.data + 1);   -- a B3 liquida o ajuste no dia útil seguinte
    IF v_tipo = 'RECEBER' THEN
        INSERT INTO public.contas_receber (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao, origem_modulo)
        VALUES (a.tenant_id, a.fazenda_id, v_desc, a.valor, v_venc, 'PENDENTE', v_cat, a.data, 'hedge') RETURNING id INTO v_id;
    ELSE
        INSERT INTO public.contas_pagar (tenant_id, fazenda_id, descricao, valor_total, data_vencimento, status, categoria_id, data_emissao, origem_modulo)
        VALUES (a.tenant_id, a.fazenda_id, v_desc, -a.valor, v_venc, 'PENDENTE', v_cat, a.data, 'hedge') RETURNING id INTO v_id;
    END IF;
    IF p_origem = 'POSICAO' THEN
        UPDATE public.hedge_ajustes SET titulo_tipo = v_tipo, titulo_id = v_id WHERE id = a.id;
    ELSE
        UPDATE public.contratos_hedge_ajustes SET titulo_tipo = v_tipo, titulo_id = v_id WHERE id = a.id;
    END IF;
    RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_hedge_cria_titulo(text, uuid, date) FROM PUBLIC, anon, authenticated;
COMMENT ON FUNCTION public.fn_hedge_cria_titulo(text, uuid, date) IS 'Uso interno: cria a conta do ajuste de hedge. Não confere permissão; quem chama confere.';

CREATE OR REPLACE FUNCTION public.fn_hedge_conta_aberta(p_tipo text, p_titulo uuid, OUT id uuid, OUT vencimento date)
 RETURNS record
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT c.id, c.data_vencimento FROM public.contas_receber c WHERE p_tipo = 'RECEBER' AND c.id = p_titulo AND c.status = 'PENDENTE'
    UNION ALL
    SELECT c.id, c.data_vencimento FROM public.contas_pagar c WHERE p_tipo = 'PAGAR' AND c.id = p_titulo AND c.status = 'PENDENTE'
$function$;
REVOKE ALL ON FUNCTION public.fn_hedge_conta_aberta(text, uuid) FROM PUBLIC, anon, authenticated;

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
    v_id uuid;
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

    v_id := public.fn_hedge_cria_titulo(p_origem, a.id, p_vencimento);
    v_tipo := CASE WHEN a.valor > 0 THEN 'RECEBER' ELSE 'PAGAR' END;
    RETURN jsonb_build_object('titulo_id', v_id, 'tipo', v_tipo, 'valor', abs(a.valor));
END;
$function$;

CREATE OR REPLACE FUNCTION public.hedge_encerrar_posicao(p_posicao_id uuid, p_data date, p_preco_saida numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    p       public.hedge_posicoes%ROWTYPE;
    v_ref   numeric;
    v_valor numeric;
    v_total numeric;
    v_dia   record;   -- ajuste já lançado no dia do encerramento
    v_conta record;   -- conta em aberto desse ajuste
    v_novo  uuid;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO p FROM public.hedge_posicoes WHERE id = p_posicao_id FOR UPDATE;
    IF NOT FOUND OR NOT auth_helpers.pode_acessar_tenant(p.tenant_id) THEN
        RAISE EXCEPTION 'Posição não encontrada.' USING ERRCODE = '42501';
    END IF;
    IF p.fazenda_id IS NOT NULL THEN
        PERFORM auth_helpers.exige_fazenda(p.fazenda_id); /*pct05-fazenda*/
    END IF;
    IF NOT (public.fn_pode_modulo('mercado', 'write') OR public.fn_pode_modulo('comercial_pedidos', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode encerrar posição de hedge.' USING ERRCODE = '42501';
    END IF;
    IF p.status <> 'ABERTA' THEN
        RAISE EXCEPTION 'A posição já está encerrada.' USING ERRCODE = 'P0001';
    END IF;
    IF p_preco_saida IS NULL OR p_preco_saida <= 0 THEN
        RAISE EXCEPTION 'Informe o preço de saída (R$/@) maior que zero.' USING ERRCODE = 'P0001';
    END IF;
    IF p_data IS NULL OR p_data < p.data_entrada OR p_data > public.fn_hoje_tenant() THEN
        RAISE EXCEPTION 'A data de saída fica entre a entrada da posição e hoje.' USING ERRCODE = 'P0001';
    END IF;
    IF EXISTS (SELECT 1 FROM public.hedge_ajustes WHERE posicao_id = p.id AND data > p_data) THEN
        RAISE EXCEPTION 'Há ajuste lançado depois da data de saída.' USING ERRCODE = 'P0001';
    END IF;
    -- Um ajuste por dia: o do encerramento toma o lugar do que já existe na data. Se o preço é o mesmo, não há o que
    -- trocar (e a conta dele, paga ou não, fica como está).
    SELECT a.id, a.preco_ajuste, a.titulo_tipo, a.titulo_id INTO v_dia
      FROM public.hedge_ajustes a WHERE a.posicao_id = p.id AND a.data = p_data;
    IF v_dia.id IS NULL OR v_dia.preco_ajuste IS DISTINCT FROM p_preco_saida THEN
        SELECT * INTO v_conta FROM public.fn_hedge_conta_aberta(v_dia.titulo_tipo, v_dia.titulo_id);
        DELETE FROM public.hedge_ajustes WHERE id = v_dia.id;   -- o gatilho apaga a conta em aberto e recusa a já paga
        SELECT a.preco_ajuste INTO v_ref FROM public.hedge_ajustes a WHERE a.posicao_id = p.id ORDER BY a.data DESC LIMIT 1;
        v_ref := COALESCE(v_ref, p.preco_entrada);
        v_valor := public.fn_hedge_valor_ajuste(p.lado, v_ref, p_preco_saida, p.contratos, p.arrobas_por_contrato);
        INSERT INTO public.hedge_ajustes (tenant_id, posicao_id, data, preco_ajuste, valor)
        VALUES (p.tenant_id, p.id, p_data, p_preco_saida, v_valor) RETURNING id INTO v_novo;
        IF v_conta.id IS NOT NULL AND v_valor <> 0 THEN
            PERFORM public.fn_hedge_cria_titulo('POSICAO', v_novo, v_conta.vencimento);
        END IF;
    END IF;
    PERFORM set_config('app.hedge_funcao', 'on', true);
    UPDATE public.hedge_posicoes SET status = 'ENCERRADA', preco_saida = p_preco_saida, data_saida = p_data WHERE id = p.id;
    PERFORM set_config('app.hedge_funcao', '', true);
    SELECT COALESCE(SUM(valor), 0) INTO v_total FROM public.hedge_ajustes WHERE posicao_id = p.id;
    RETURN jsonb_build_object('ajustes', v_total, 'custo_operacao', p.custo_operacao, 'resultado_liquido', v_total - p.custo_operacao);
END
$function$;

CREATE OR REPLACE FUNCTION public.trg_contrato_hedge_encerrado()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_data  date := COALESCE(NEW.encerrada_em, public.fn_hoje_tenant());
    v_dia   record;
    v_conta uuid;
    v_venc  date;
    v_ref   numeric;
    v_novo  uuid;
    v_valor numeric;
BEGIN
    IF NEW.preco_encerramento IS NULL THEN RETURN NULL; END IF;
    SELECT a.id, a.data, a.preco_ajuste, a.titulo_tipo, a.titulo_id INTO v_dia
      FROM public.contratos_hedge_ajustes a WHERE a.hedge_id = NEW.id ORDER BY a.data DESC LIMIT 1;
    IF v_dia.preco_ajuste = NEW.preco_encerramento THEN RETURN NULL; END IF;   -- já ajustado a esse preço
    IF v_dia.data >= v_data THEN
        -- um ajuste por dia: o do encerramento toma o lugar (o gatilho apaga a conta em aberto e recusa a já paga)
        v_data := v_dia.data;
        SELECT c.id, c.vencimento INTO v_conta, v_venc FROM public.fn_hedge_conta_aberta(v_dia.titulo_tipo, v_dia.titulo_id) c;
        DELETE FROM public.contratos_hedge_ajustes WHERE id = v_dia.id;
    END IF;
    SELECT a.preco_ajuste INTO v_ref FROM public.contratos_hedge_ajustes a WHERE a.hedge_id = NEW.id ORDER BY a.data DESC LIMIT 1;
    v_valor := round((COALESCE(v_ref, NEW.preco_travado) - NEW.preco_encerramento) * NEW.quantidade_arroba, 2);
    INSERT INTO public.contratos_hedge_ajustes (tenant_id, hedge_id, data, preco_ajuste, valor)
    VALUES (NEW.tenant_id, NEW.id, v_data, NEW.preco_encerramento, v_valor) RETURNING id INTO v_novo;
    IF v_conta IS NOT NULL AND v_valor <> 0 THEN
        PERFORM public.fn_hedge_cria_titulo('CONTRATO', v_novo, v_venc);
    END IF;
    RETURN NULL;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_contrato_hedge_encerrado() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_contrato_hedge_encerrado ON public.contratos_hedge;
CREATE TRIGGER trg_contrato_hedge_encerrado AFTER UPDATE OF status ON public.contratos_hedge
    FOR EACH ROW WHEN (OLD.status = 'ABERTA' AND NEW.status = 'ENCERRADA') EXECUTE FUNCTION public.trg_contrato_hedge_encerrado();
