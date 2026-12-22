-- EST-06: recebimento físico opcional. O almoxarife confere a descarga; a nota que referencia o
-- recebimento dá entrada no estoque pelo que foi contado e a diferença fica como divergência.
-- Sem recebimento, o "recebimento direto" pela nota continua igual.
-- Depende de 20270421610200 (compras_devolucoes, fn_compras_abater).

CREATE TABLE IF NOT EXISTS public.recebimentos_compra (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id uuid REFERENCES public.fazendas(id),
    pedido_id uuid NOT NULL REFERENCES public.pedidos_compra(id) ON DELETE RESTRICT,
    nota_id uuid REFERENCES public.notas_entrada(id) ON DELETE SET NULL,
    status text NOT NULL DEFAULT 'PENDENTE' CHECK (status IN ('PENDENTE', 'CONFERIDO', 'DIVERGENTE', 'RESOLVIDO', 'CANCELADO')),
    data_recebimento date NOT NULL,
    conferente_id uuid NOT NULL DEFAULT auth.uid(),
    observacao text,
    divergencias jsonb,
    resolucao text,
    resolucao_motivo text,
    resolvido_por uuid,
    resolvido_em timestamptz,
    created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS recebimentos_compra_pedido_idx ON public.recebimentos_compra (tenant_id, pedido_id);

CREATE TABLE IF NOT EXISTS public.recebimentos_compra_itens (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    recebimento_id uuid NOT NULL REFERENCES public.recebimentos_compra(id) ON DELETE CASCADE,
    produto_id uuid NOT NULL REFERENCES public.produtos(id),
    deposito_id uuid REFERENCES public.depositos(id),
    quantidade numeric NOT NULL CHECK (quantidade >= 0),
    avaria numeric NOT NULL DEFAULT 0 CHECK (avaria >= 0),
    lote text,
    data_validade date
);
CREATE INDEX IF NOT EXISTS recebimentos_compra_itens_rec_idx ON public.recebimentos_compra_itens (recebimento_id);

ALTER TABLE public.recebimentos_compra ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recebimentos_compra_itens ENABLE ROW LEVEL SECURITY;
CREATE POLICY recebimentos_compra_select ON public.recebimentos_compra FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant()
        AND (public.fn_pode_modulo('logistica', 'read') OR public.fn_pode_ler_modulo_ou_tela('compras')));
CREATE POLICY restricao_fazenda ON public.recebimentos_compra AS RESTRICTIVE FOR ALL TO authenticated
    USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
        OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
CREATE POLICY recebimentos_compra_itens_select ON public.recebimentos_compra_itens FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant()
        AND EXISTS (SELECT 1 FROM public.recebimentos_compra r WHERE r.id = recebimento_id));
REVOKE ALL ON public.recebimentos_compra, public.recebimentos_compra_itens FROM anon, authenticated;
GRANT SELECT ON public.recebimentos_compra, public.recebimentos_compra_itens TO authenticated;

-- Nota excluída: o recebimento volta a ficar pendente (o estorno do estoque é o da própria exclusão).
CREATE OR REPLACE FUNCTION public.fn_nota_excluida_libera_recebimento()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
    UPDATE recebimentos_compra
       SET nota_id = NULL, status = 'PENDENTE', divergencias = NULL, resolucao = NULL,
           resolucao_motivo = NULL, resolvido_por = NULL, resolvido_em = NULL
     WHERE nota_id = OLD.id AND tenant_id = OLD.tenant_id;
    RETURN OLD;
END $function$;
DROP TRIGGER IF EXISTS trg_nota_libera_recebimento ON public.notas_entrada;
CREATE TRIGGER trg_nota_libera_recebimento BEFORE DELETE ON public.notas_entrada
    FOR EACH ROW EXECUTE FUNCTION public.fn_nota_excluida_libera_recebimento();

-- Pedidos abertos para o conferente (sem preços: quem recebe não precisa ver valores).
CREATE OR REPLACE FUNCTION public.rpc_pedidos_a_receber(p_fazenda_id uuid DEFAULT NULL)
 RETURNS TABLE(id uuid, numero_pedido text, fornecedor text, previsao_entrega date, fazenda_id uuid, itens jsonb)
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NULL OR v_tenant IS NULL
       OR NOT (public.fn_pode_modulo('logistica', 'write') OR public.fn_pode_modulo('compras', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conferir recebimentos.' USING ERRCODE = '42501';
    END IF;
    RETURN QUERY
    SELECT p.id, p.numero_pedido, f.nome, p.previsao_entrega, p.fazenda_id,
           (SELECT coalesce(jsonb_agg(jsonb_build_object(
                     'produto_id', pr.id, 'nome', pr.nome, 'unidade', pr.unidade,
                     'quantidade', coalesce(nullif(e ->> 'quantidade', '')::numeric, 0),
                     'embalagem_fator', coalesce(nullif(e ->> 'embalagem_fator', '')::numeric, 1),
                     'embalagem_nome', e ->> 'embalagem_nome',
                     'controla_lote', coalesce(pr.controla_lote, false),
                     'deposito_id', e ->> 'deposito_id')), '[]'::jsonb)
              FROM jsonb_array_elements(p.itens) e
              JOIN produtos pr ON pr.id::text = e ->> 'produto_id' AND pr.tenant_id = v_tenant
             WHERE coalesce(pr.is_storable, true))
      FROM pedidos_compra p
      LEFT JOIN parceiros f ON f.id = p.fornecedor_id
     WHERE p.tenant_id = v_tenant AND p.status IN ('ordered', 'partial')
       AND (p_fazenda_id IS NULL OR p.fazenda_id = p_fazenda_id)
     ORDER BY p.previsao_entrega NULLS LAST, p.numero_pedido
     LIMIT 200;
END $function$;

-- p_itens: [{produto_id, deposito_id, quantidade, avaria, lote, data_validade}] em unidade base;
-- quantidade = o que entra em bom estado (a avaria fica fora).
CREATE OR REPLACE FUNCTION public.rpc_registrar_recebimento(p_pedido uuid, p_data date, p_itens jsonb, p_observacao text DEFAULT NULL)
 RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_ped record;
    v_e jsonb;
    v_prod record;
    v_q numeric;
    v_av numeric;
    v_dep uuid;
    v_dep_faz uuid;
    v_lote text;
    v_val date;
    v_data date := coalesce(p_data, public.fn_hoje());
    v_id uuid := gen_random_uuid();
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL
       OR NOT (public.fn_pode_modulo('logistica', 'write') OR public.fn_pode_modulo('compras', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode conferir recebimentos.' USING ERRCODE = '42501';
    END IF;
    SELECT id, status, fazenda_id, itens INTO v_ped FROM pedidos_compra WHERE id = p_pedido AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND OR v_ped.status NOT IN ('ordered', 'partial') THEN
        RAISE EXCEPTION 'Só pedido liberado, com recebimento em aberto, pode ser conferido.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_ped.fazenda_id);
    IF v_data > public.fn_hoje() THEN
        RAISE EXCEPTION 'A data do recebimento não pode ser futura.';
    END IF;
    IF jsonb_typeof(p_itens) IS DISTINCT FROM 'array' OR jsonb_array_length(p_itens) = 0 THEN
        RAISE EXCEPTION 'Informe ao menos um item conferido.';
    END IF;

    INSERT INTO recebimentos_compra (id, tenant_id, fazenda_id, pedido_id, data_recebimento, observacao)
    VALUES (v_id, v_tenant, v_ped.fazenda_id, p_pedido, v_data, nullif(btrim(coalesce(p_observacao, '')), ''));

    FOR v_e IN SELECT * FROM jsonb_array_elements(p_itens) LOOP
        v_q := coalesce(nullif(v_e ->> 'quantidade', '')::numeric, 0);
        v_av := coalesce(nullif(v_e ->> 'avaria', '')::numeric, 0);
        v_dep := nullif(v_e ->> 'deposito_id', '')::uuid;
        v_lote := nullif(btrim(coalesce(v_e ->> 'lote', '')), '');
        v_val := nullif(v_e ->> 'data_validade', '')::date;
        SELECT pr.id, pr.nome, coalesce(pr.controla_lote, false) AS controla_lote INTO v_prod
          FROM produtos pr WHERE pr.id = (v_e ->> 'produto_id')::uuid AND pr.tenant_id = v_tenant AND pr.deleted_at IS NULL;
        IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_ped.itens) x WHERE x ->> 'produto_id' = v_prod.id::text) THEN
            RAISE EXCEPTION 'Há produto que não está no pedido.';
        END IF;
        IF v_q < 0 OR v_av < 0 THEN
            RAISE EXCEPTION 'Quantidades não podem ser negativas.';
        END IF;
        IF v_q > 0 THEN
            SELECT d.fazenda_id INTO v_dep_faz FROM depositos d WHERE d.id = v_dep AND d.tenant_id = v_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o depósito de "%".', v_prod.nome;
            END IF;
            IF v_ped.fazenda_id IS NOT NULL AND v_dep_faz IS DISTINCT FROM v_ped.fazenda_id THEN
                RAISE EXCEPTION 'DEPOSITO_OUTRA_FAZENDA: o depósito de "%" é de outra fazenda.', v_prod.nome;
            END IF;
            IF v_prod.controla_lote AND (v_lote IS NULL OR v_val IS NULL) THEN
                RAISE EXCEPTION 'LOTE_OBRIGATORIO: informe o lote e a validade de "%".', v_prod.nome;
            END IF;
            IF v_val IS NOT NULL AND v_val < v_data THEN
                RAISE EXCEPTION 'Validade de "%" é anterior à data do recebimento: registre como avaria.', v_prod.nome;
            END IF;
        END IF;
        INSERT INTO recebimentos_compra_itens (tenant_id, recebimento_id, produto_id, deposito_id, quantidade, avaria, lote, data_validade)
        VALUES (v_tenant, v_id, v_prod.id, v_dep, v_q, v_av, v_lote, v_val);
    END LOOP;
    RETURN v_id;
END $function$;

CREATE OR REPLACE FUNCTION public.rpc_cancelar_recebimento(p_recebimento uuid)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_r record;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL
       OR NOT (public.fn_pode_modulo('logistica', 'write') OR public.fn_pode_modulo('compras', 'write')) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cancelar recebimentos.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_r FROM recebimentos_compra WHERE id = p_recebimento AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND OR v_r.status <> 'PENDENTE' THEN
        RAISE EXCEPTION 'Só recebimento ainda sem nota pode ser cancelado.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_r.fazenda_id);
    UPDATE recebimentos_compra SET status = 'CANCELADO' WHERE id = p_recebimento;
END $function$;

-- Diferença nota x contado, por produto de estoque (falta > 0 = nota cobra mais do que chegou).
CREATE OR REPLACE FUNCTION public.fn_recebimento_divergencias(p_tenant uuid, p_recebimento uuid, p_nota uuid)
 RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'public'
AS $function$
    WITH nf AS (
        SELECT produto_id, max(descricao) AS nome, sum(quantidade_estoque) AS qtd,
               sum(valor_total) / sum(quantidade_estoque) AS preco,
               sum(custo_unitario_estoque * quantidade_estoque) / sum(quantidade_estoque) AS custo
          FROM notas_entrada_itens WHERE tenant_id = p_tenant AND nota_id = p_nota AND is_storable
         GROUP BY produto_id
    ), rec AS (
        SELECT produto_id, sum(quantidade) AS qtd, sum(avaria) AS avaria
          FROM recebimentos_compra_itens WHERE tenant_id = p_tenant AND recebimento_id = p_recebimento
         GROUP BY produto_id
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object(
             'produto_id', nf.produto_id, 'nome', nf.nome, 'nota', nf.qtd, 'recebido', coalesce(rec.qtd, 0),
             'avaria', coalesce(rec.avaria, 0), 'falta', nf.qtd - coalesce(rec.qtd, 0),
             'valor', round((nf.qtd - coalesce(rec.qtd, 0)) * nf.preco * public.fn_nota_fator_desconto(p_tenant, p_nota), 2), 'custo', round(nf.custo, 6))), '[]'::jsonb)
      FROM nf LEFT JOIN rec ON rec.produto_id = nf.produto_id
     WHERE abs(nf.qtd - coalesce(rec.qtd, 0)) > 0.0001 OR coalesce(rec.avaria, 0) > 0;
$function$;

-- A nota roda com os direitos de quem lança (função INVOKER): travar e concluir o recebimento ficam aqui.
CREATE OR REPLACE FUNCTION public.fn_recebimento_reservar(p_tenant uuid, p_recebimento uuid, p_pedido uuid)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_r record;
BEGIN
    IF NOT (auth_helpers.suporte_sessao_vigente(p_tenant)
            OR (p_tenant = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('compras', 'write'))) THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não pode lançar notas fiscais de entrada.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_r FROM recebimentos_compra WHERE id = p_recebimento AND tenant_id = p_tenant FOR UPDATE;
    IF NOT FOUND OR v_r.status <> 'PENDENTE' OR v_r.nota_id IS NOT NULL THEN
        RAISE EXCEPTION 'RECEBIMENTO_INVALIDO: o recebimento não existe ou já foi usado em outra nota.';
    END IF;
    IF p_pedido IS DISTINCT FROM v_r.pedido_id THEN
        RAISE EXCEPTION 'RECEBIMENTO_INVALIDO: o recebimento é de outro pedido.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_r.fazenda_id);
END $function$;

CREATE OR REPLACE FUNCTION public.fn_recebimento_concluir(p_tenant uuid, p_recebimento uuid, p_nota uuid)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_falta jsonb;
BEGIN
    IF NOT (auth_helpers.suporte_sessao_vigente(p_tenant)
            OR (p_tenant = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('compras', 'write'))) THEN
        RAISE EXCEPTION 'Acesso negado.' USING ERRCODE = '42501';
    END IF;
    -- só a nota gravada nesta mesma transação pode consumir o recebimento
    IF NOT EXISTS (SELECT 1 FROM notas_entrada n JOIN recebimentos_compra r ON r.pedido_id = n.pedido_id
                    WHERE n.id = p_nota AND n.tenant_id = p_tenant AND r.id = p_recebimento
                      AND r.status = 'PENDENTE' AND n.created_at = now()) THEN
        RAISE EXCEPTION 'RECEBIMENTO_INVALIDO: não foi possível vincular o recebimento à nota.';
    END IF;
    v_falta := public.fn_recebimento_divergencias(p_tenant, p_recebimento, p_nota);
    UPDATE recebimentos_compra
       SET nota_id = p_nota, divergencias = v_falta,
           status = CASE WHEN jsonb_array_length(v_falta) > 0 THEN 'DIVERGENTE' ELSE 'CONFERIDO' END
     WHERE id = p_recebimento AND tenant_id = p_tenant;
    RETURN v_falta;
END $function$;

-- Resolução da divergência: 'credito' (abate/crédito com o fornecedor), 'entregue' (o que faltava
-- chegou depois: entra no estoque) ou 'aceitar' (encerra sem ajuste).
CREATE OR REPLACE FUNCTION public.rpc_resolver_recebimento(
    p_recebimento uuid, p_acao text, p_motivo text,
    p_deposito uuid DEFAULT NULL, p_lote text DEFAULT NULL, p_validade date DEFAULT NULL)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_r record;
    v_nota record;
    v_d jsonb;
    v_rl record;
    v_achou boolean;
    v_dep uuid;
    v_valor numeric := 0;
    v_fin jsonb := '{}'::jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL
       OR NOT public.fn_pode_modulo(CASE WHEN p_acao = 'entregue' THEN 'logistica' ELSE 'compras' END,
                                    CASE WHEN p_acao = 'entregue' THEN 'write' ELSE 'approve' END) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode resolver esta divergência.' USING ERRCODE = '42501';
    END IF;
    IF p_acao NOT IN ('credito', 'entregue', 'aceitar') OR length(btrim(coalesce(p_motivo, ''))) < 10 THEN
        RAISE EXCEPTION 'Informe a ação e o motivo (mínimo de 10 caracteres).';
    END IF;
    SELECT * INTO v_r FROM recebimentos_compra WHERE id = p_recebimento AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND OR v_r.status <> 'DIVERGENTE' THEN
        RAISE EXCEPTION 'Não há divergência em aberto neste recebimento.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_r.fazenda_id);
    SELECT id, fazenda_id, numero_nota INTO v_nota FROM notas_entrada WHERE id = v_r.nota_id AND tenant_id = v_tenant;

    FOR v_d IN SELECT * FROM jsonb_array_elements(v_r.divergencias) x WHERE (x ->> 'falta')::numeric > 0 LOOP
        v_valor := v_valor + (v_d ->> 'valor')::numeric;
        IF p_acao = 'entregue' THEN
            SELECT deposito_id, lote, data_validade INTO v_rl FROM recebimentos_compra_itens
             WHERE recebimento_id = p_recebimento AND produto_id = (v_d ->> 'produto_id')::uuid AND deposito_id IS NOT NULL
             ORDER BY id LIMIT 1;
            v_achou := FOUND;
            v_dep := coalesce(p_deposito, CASE WHEN v_achou THEN v_rl.deposito_id END);
            IF v_dep IS NULL THEN
                RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o depósito para "%".', v_d ->> 'nome';
            END IF;
            PERFORM auth_helpers.exige_deposito(v_dep);
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, tipo, quantidade, data_movimentacao, origem_destino,
                responsavel, deposito_id, custo_unitario, origem, lote, data_validade, usuario_id
            ) VALUES (
                v_tenant, v_nota.fazenda_id, (v_d ->> 'produto_id')::uuid, 'ENTRADA', (v_d ->> 'falta')::numeric, public.fn_hoje(),
                'Nota Fiscal ' || v_nota.numero_nota || ' #' || left(v_nota.id::text, 8),
                'Sistema', v_dep, (v_d ->> 'custo')::numeric, 'COMPRA',
                coalesce(p_lote, CASE WHEN v_achou THEN v_rl.lote END),
                coalesce(p_validade, CASE WHEN v_achou THEN v_rl.data_validade END), auth.uid()
            );
        END IF;
    END LOOP;

    IF p_acao = 'credito' THEN
        IF v_valor <= 0 THEN
            RAISE EXCEPTION 'Não há falta a creditar neste recebimento.';
        END IF;
        v_fin := public.fn_compras_abater(v_tenant, v_r.nota_id, v_valor, 'falta no recebimento');
        INSERT INTO compras_devolucoes (tenant_id, fazenda_id, nota_id, tipo, motivo, valor, valor_abatido, valor_credito, adiantamento_id)
        VALUES (v_tenant, v_r.fazenda_id, v_r.nota_id, 'CREDITO', btrim(p_motivo), round(v_valor, 2),
                (v_fin ->> 'abatido')::numeric, (v_fin ->> 'credito')::numeric, (v_fin ->> 'adiantamento_id')::uuid);
    END IF;

    UPDATE recebimentos_compra SET status = 'RESOLVIDO', resolucao = p_acao, resolucao_motivo = btrim(p_motivo),
           resolvido_por = auth.uid(), resolvido_em = now()
     WHERE id = p_recebimento;
    RETURN v_fin;
END $function$;

-- Devolução de nota com recebimento: não devolve o que nunca chegou.
CREATE OR REPLACE FUNCTION public.fn_compra_devolvivel(p_tenant uuid, p_item uuid)
 RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $function$
    WITH i AS (
        SELECT * FROM notas_entrada_itens WHERE id = p_item AND tenant_id = p_tenant
    ), dev AS (
        SELECT x ->> 'item_id' AS item_id, x ->> 'produto_id' AS produto_id, (x ->> 'quantidade')::numeric AS qtd
          FROM compras_devolucoes d, jsonb_array_elements(d.itens) x, i
         WHERE d.tenant_id = p_tenant AND d.nota_id = i.nota_id AND d.tipo = 'DEVOLUCAO'
    ), rec AS (
        SELECT sum(ri.quantidade)
               + CASE WHEN max(r.resolucao) = 'entregue' THEN greatest(
                     (SELECT sum(n.quantidade_estoque) FROM notas_entrada_itens n, i WHERE n.nota_id = i.nota_id AND n.produto_id = i.produto_id)
                     - sum(ri.quantidade), 0) ELSE 0 END AS qtd
          FROM recebimentos_compra r
          JOIN i ON i.nota_id = r.nota_id
          LEFT JOIN recebimentos_compra_itens ri ON ri.recebimento_id = r.id AND ri.produto_id = i.produto_id
         WHERE r.tenant_id = p_tenant AND i.is_storable
         GROUP BY r.id
    )
    SELECT greatest(least(
             i.quantidade_estoque - coalesce((SELECT sum(qtd) FROM dev WHERE dev.item_id = i.id::text), 0),
             coalesce((SELECT coalesce(rec.qtd, 0) - coalesce((SELECT sum(qtd) FROM dev WHERE dev.produto_id = i.produto_id::text), 0) FROM rec),
                      i.quantidade_estoque)), 0)
      FROM i;
$function$;

REVOKE ALL ON FUNCTION public.fn_nota_excluida_libera_recebimento(), public.fn_recebimento_divergencias(uuid, uuid, uuid),
    public.fn_compra_devolvivel(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_recebimento_reservar(uuid, uuid, uuid), public.fn_recebimento_concluir(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_recebimento_divergencias(uuid, uuid, uuid), public.fn_recebimento_reservar(uuid, uuid, uuid),
    public.fn_recebimento_concluir(uuid, uuid, uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.rpc_pedidos_a_receber(uuid), public.rpc_registrar_recebimento(uuid, date, jsonb, text),
    public.rpc_cancelar_recebimento(uuid), public.rpc_resolver_recebimento(uuid, text, text, uuid, text, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_pedidos_a_receber(uuid), public.rpc_registrar_recebimento(uuid, date, jsonb, text),
    public.rpc_cancelar_recebimento(uuid), public.rpc_resolver_recebimento(uuid, text, text, uuid, text, date) TO authenticated;

CREATE OR REPLACE FUNCTION public.rpc_registrar_nota_entrada(p_tenant_id uuid, p_nota jsonb, p_itens jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_nota_id uuid := nullif(p_nota->>'id', '')::uuid;
  v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
  v_numero text := btrim(coalesce(p_nota->>'numero_nota', ''));
  v_serie text := coalesce(p_nota->>'serie', '');
  v_modelo text := coalesce(nullif(p_nota->>'modelo_fiscal', ''), '55');
  v_forn uuid := nullif(p_nota->>'fornecedor_id', '')::uuid;
  v_emissao date := nullif(p_nota->>'data_emissao', '')::date;
  v_entrada date;
  v_total numeric := coalesce(nullif(p_nota->>'valor_total', '')::numeric, 0);
  v_frete numeric := greatest(coalesce(nullif(p_nota->>'frete', '')::numeric, 0), 0);
  v_outras numeric := greatest(coalesce(nullif(p_nota->>'outras_despesas', '')::numeric, 0), 0);
  v_desc_nota numeric := greatest(coalesce(nullif(p_nota->>'desconto', '')::numeric, 0), 0);
  v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
  v_item jsonb;
  v_conta jsonb;
  v_prod record;
  v_q numeric;
  v_fator numeric;
  v_preco numeric;
  v_desp numeric;
  v_desc numeric;
  v_vt numeric;
  v_qe numeric;
  v_base numeric := 0;
  v_extras numeric;
  v_rateio numeric;
  v_custo numeric;
  v_lote text;
  v_validade date;
  v_dep uuid;
  v_n int := 0;
  v_origem text;
  v_pedido uuid := nullif(p_nota->>'pedido_id', '')::uuid;
  v_ped record;
  v_status_pedido text;
  v_aliq numeric := greatest(coalesce(nullif(p_nota->>'funrural_aliquota', '')::numeric, 0), 0);
  v_funrural numeric := 0;
  v_f_inss numeric := 0;
  v_f_rat numeric := 0;
  v_f_senar numeric := 0;
  v_soma_contas numeric := 0;
  v_pf record;
  v_limite numeric;
  v_dep_faz uuid;
  v_tipo_comprador text;
  v_div jsonb := '[]'::jsonb;
  v_aceita boolean := coalesce(p_nota->>'aceitar_divergencias', '') = 'true';
  v_chave text := nullif(btrim(coalesce(p_nota->>'chave_xml', '')), '');
  v_ret record;
  v_venc_ret date;
  v_soma_parc numeric := 0;
  v_esperado numeric;
  v_aviso_parc jsonb;
  v_receb uuid := nullif(p_nota->>'recebimento_id', '')::uuid;
  v_rl record;
  v_falta jsonb := '[]'::jsonb;
begin
  -- entrada vinda de documento de compra: não é digitação avulsa (EST-15)
  perform set_config('tauze.entrada_de_documento', '1', true);
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode lançar notas fiscais de entrada.';
  end if;

  if v_nota_id is null then
    v_nota_id := gen_random_uuid();
  end if;
  v_entrada := coalesce(nullif(p_nota->>'data_entrada', '')::date, v_emissao, v_hoje);

  if v_numero = '' then
    raise exception 'Informe o número da nota fiscal.';
  end if;
  if v_forn is null then
    raise exception 'Selecione o fornecedor emissor da nota.';
  end if;
  if v_emissao is null then
    raise exception 'Informe a data de emissão.';
  end if;
  if v_emissao > v_hoje then
    raise exception 'A data de emissão não pode ser futura.';
  end if;
  if not exists (select 1 from parceiros where id = v_forn and tenant_id = p_tenant_id) then
    raise exception 'Fornecedor não encontrado nesta empresa.';
  end if;
  if v_pedido is not null then
    select status, fornecedor_id, fazenda_id into v_ped
      from pedidos_compra where id = v_pedido and tenant_id = p_tenant_id for update;
    if not found then
      raise exception 'Pedido de compra não encontrado nesta empresa.';
    end if;
    if v_ped.status not in ('ordered', 'partial') then
      raise exception 'PEDIDO_INVALIDO: o pedido está "%" — só pedido liberado, com recebimento em aberto, pode ser vinculado à nota.', v_ped.status;
    end if;
    if v_ped.fornecedor_id is distinct from v_forn then
      raise exception 'O fornecedor da nota é diferente do fornecedor do pedido.';
    end if;
    -- PCT-05 (COM-11): nota lançada contra pedido pertence à fazenda do pedido
    if v_ped.fazenda_id is not null then
      v_fazenda := v_ped.fazenda_id;
    end if;
  end if;
  perform auth_helpers.exige_fazenda(v_fazenda);
  -- EST-06: com recebimento físico, o estoque entra pelo que o conferente contou.
  if v_receb is not null then
    perform public.fn_recebimento_reservar(p_tenant_id, v_receb, v_pedido);
  end if;
  if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) = 0 then
    raise exception 'Adicione pelo menos um item à nota.';
  end if;

  if exists (
    select 1 from notas_entrada
     where tenant_id = p_tenant_id and fornecedor_id = v_forn
       and numero_nota = v_numero and coalesce(serie, '') = v_serie
       and coalesce(modelo_fiscal, '') = v_modelo
  ) then
    raise exception 'NOTA_DUPLICADA: já existe a nota % (série %, modelo %) deste fornecedor.',
      v_numero, coalesce(nullif(v_serie, ''), 's/n'), v_modelo;
  end if;

  -- PCT-25 (COM-16): chave de acesso com 44 dígitos e sem repetição na empresa
  if v_chave is not null then
    if v_chave !~ '^[0-9]{44}$' then
      raise exception 'CHAVE_INVALIDA: a chave de acesso deve ter 44 dígitos.';
    end if;
    if exists (select 1 from notas_entrada where tenant_id = p_tenant_id and chave_xml = v_chave) then
      raise exception 'NOTA_DUPLICADA: a chave de acesso % já foi lançada.', v_chave;
    end if;
  end if;

  -- Passo 1: valida os itens e soma a base do rateio.
  for v_item in select * from jsonb_array_elements(p_itens) loop
    v_q := coalesce(nullif(v_item->>'quantidade', '')::numeric, 0);
    v_preco := coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(v_item->>'embalagem_fator', '')::numeric, 1);
    if nullif(v_item->>'produto_id', '') is null then
      raise exception 'Há item sem produto. Escolha o produto ou remova a linha.';
    end if;
    if v_q <= 0 then
      raise exception 'Quantidade deve ser maior que zero em todos os itens.';
    end if;
    if v_preco < 0 then
      raise exception 'Preço unitário não pode ser negativo.';
    end if;
    if v_fator <= 0 then
      raise exception 'Fator de embalagem inválido (deve ser maior que zero).';
    end if;
    v_base := v_base + greatest(
      v_q * v_preco
        + coalesce(nullif(v_item->>'despesa_adicional', '')::numeric, 0)
        - coalesce(nullif(v_item->>'desconto', '')::numeric, 0), 0);
  end loop;
  -- frete e outras despesas somam ao custo; o desconto da nota o reduz (tudo rateado por item)
  v_extras := v_frete + v_outras - v_desc_nota;

  -- Nota sem pedido (PCT-06 / COM-01): acima do limite definido pela empresa na Central de Aprovações,
  -- só quem pode aprovar compras lança a nota avulsa. Sem limite definido, nada muda. O valor conferido é o
  -- maior entre o total informado e a soma dos itens + frete e despesas (o total vem do navegador).
  if v_pedido is null then
    v_limite := public.fn_compras_nota_sem_pedido_ate(p_tenant_id);
    if v_limite is not null and greatest(v_total, v_base + v_extras) > v_limite and not fn_pode_modulo('compras', 'approve') then
      raise exception 'NOTA_SEM_PEDIDO: notas acima de R$ % precisam de pedido aprovado.',
        replace(trim(to_char(v_limite, 'FM999999999990.00')), '.', ',');
    end if;
  end if;

  -- PCT-25 (COM-05): com pedido vinculado, a nota é conferida contra ele (preço, quantidade, produto
  -- fora do pedido, frete). Divergência só passa com 'aceitar_divergencias' e a ação aprovar de compras.
  if v_pedido is not null then
    v_div := public.fn_conferir_nota_pedido(p_tenant_id, v_pedido, p_itens, v_frete, null);
    if jsonb_array_length(v_div) > 0 then
      if not (v_aceita and fn_pode_modulo('compras', 'approve')) then
        raise exception 'DIVERGENCIA_PEDIDO: %', public.fn_divergencias_texto(v_div);
      end if;
    end if;
  end if;

  -- PCT-25 (COM-17): pessoa física não retém tributo federal na contratação de serviço
  if coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0) + coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0)
     + coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0) + coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0)
     + coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0) > 0 then
    select tipo_pessoa into v_tipo_comprador from tenant_config_fiscal where tenant_id = p_tenant_id;
    if coalesce(v_tipo_comprador, '') = 'PF' then
      raise exception 'RETENCAO_PF: pessoa física não retém tributos federais na contratação de serviço.';
    end if;
  end if;

  -- Funrural/SENAR: o comprador (pessoa jurídica) retém do produtor rural PESSOA FÍSICA e recolhe
  -- à Receita. A retenção sai do valor pago ao fornecedor; o custo do estoque segue o valor bruto.
  if v_aliq > 0 then
    if v_aliq > 5 then
      raise exception 'FUNRURAL_ALIQUOTA: a alíquota de Funrural/SENAR deve estar entre 0 e 5%%.';
    end if;
    select produtor_rural, tipo_pessoa into v_pf
      from parceiros where id = v_forn and tenant_id = p_tenant_id;
    if not coalesce(v_pf.produtor_rural, false) or coalesce(v_pf.tipo_pessoa, '') <> 'PF' then
      raise exception 'FUNRURAL_FORNECEDOR: a retenção de Funrural só vale para fornecedor marcado como produtor rural pessoa física.';
    end if;
    -- PCT-25 (COM-18): sub-rogação é do adquirente pessoa jurídica; comprador PF ou sem configuração não retém
    select tipo_pessoa into v_tipo_comprador from tenant_config_fiscal where tenant_id = p_tenant_id;
    if coalesce(v_tipo_comprador, '') <> 'PJ' then
      raise exception 'FUNRURAL_COMPRADOR_PF: a retenção do Funrural é obrigação do adquirente pessoa jurídica. Confira o tipo de pessoa em Administração > Configuração fiscal.';
    end if;
    v_funrural := round(v_total * v_aliq / 100, 2);
    if jsonb_typeof(p_contas) = 'array' then
      select coalesce(sum((c->>'valor_total')::numeric), 0) into v_soma_contas from jsonb_array_elements(p_contas) c;
    end if;
    if v_soma_contas > v_total - v_funrural + 0.01 then
      raise exception 'FUNRURAL_PARCELAS: as parcelas do fornecedor (R$ %) passam do valor da nota menos o Funrural retido (R$ %).',
        v_soma_contas, v_total - v_funrural;
    end if;
  end if;

  -- PCT-16: a categoria financeira escolhida precisa ser desta empresa
  if nullif(p_nota->>'categoria_id', '') is not null and not exists (
    select 1 from categorias_sistema c where c.id = (p_nota->>'categoria_id')::uuid and c.tenant_id = p_tenant_id and c.modulo = 'financeiro'
  ) then
    raise exception 'Categoria financeira inválida para esta empresa.';
  end if;

  insert into notas_entrada (
    id, tenant_id, fazenda_id, numero_nota, serie, fornecedor_id, data_emissao, data_entrada,
    valor_total, chave_xml, observacoes, modelo_fiscal, frete, outras_despesas, desconto, pedido_id, centro_custo,
    iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido, valor_liquido,
    funrural_aliquota, funrural_retido, categoria_id, impostos_xml, divergencias, divergencia_aceita_por
  ) values (
    v_nota_id, p_tenant_id, v_fazenda, v_numero, nullif(v_serie, ''), v_forn, v_emissao, v_entrada,
    v_total, v_chave, nullif(p_nota->>'observacoes', ''), v_modelo,
    v_frete, v_outras, v_desc_nota, v_pedido, nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''),
    coalesce(nullif(p_nota->>'iss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'valor_liquido', '')::numeric, v_total) - v_funrural,
    case when v_funrural > 0 then v_aliq else 0 end, v_funrural, nullif(p_nota->>'categoria_id', '')::uuid,
    -- Impostos destacados no XML (só valores numéricos conhecidos; ausente em nota lançada à mão).
    case when jsonb_typeof(p_nota->'impostos_xml') = 'object' then jsonb_strip_nulls(jsonb_build_object(
      'vICMS', nullif(p_nota->'impostos_xml'->>'vICMS', '')::numeric,
      'vST', nullif(p_nota->'impostos_xml'->>'vST', '')::numeric,
      'vIPI', nullif(p_nota->'impostos_xml'->>'vIPI', '')::numeric,
      'vPIS', nullif(p_nota->'impostos_xml'->>'vPIS', '')::numeric,
      'vCOFINS', nullif(p_nota->'impostos_xml'->>'vCOFINS', '')::numeric,
      'vCBS', nullif(p_nota->'impostos_xml'->>'vCBS', '')::numeric,
      'vIBS', nullif(p_nota->'impostos_xml'->>'vIBS', '')::numeric
    )) end,
    case when jsonb_array_length(v_div) > 0 then v_div end,
    case when jsonb_array_length(v_div) > 0 then auth.uid() end
  );

  v_origem := 'Nota Fiscal ' || v_numero || ' #' || left(v_nota_id::text, 8);

  -- Passo 2: itens, estoque e custo.
  for v_item in select * from jsonb_array_elements(p_itens) loop
    v_q := (v_item->>'quantidade')::numeric;
    v_preco := coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(v_item->>'embalagem_fator', '')::numeric, 1);
    v_desp := coalesce(nullif(v_item->>'despesa_adicional', '')::numeric, 0);
    v_desc := coalesce(nullif(v_item->>'desconto', '')::numeric, 0);
    v_vt := greatest(v_q * v_preco + v_desp - v_desc, 0);
    v_qe := v_q * v_fator;
    v_dep := nullif(v_item->>'deposito_id', '')::uuid;
    v_lote := nullif(btrim(coalesce(v_item->>'lote', '')), '');
    v_validade := nullif(v_item->>'data_validade', '')::date;

    select p.id, p.nome, coalesce(p.is_storable, true) as is_storable,
           coalesce(p.controla_lote, false) as controla_lote
      into v_prod
      from produtos p
     where p.id = (v_item->>'produto_id')::uuid and p.tenant_id = p_tenant_id and p.deleted_at is null;
    if not found then
      raise exception 'Produto do item não encontrado nesta empresa.';
    end if;

    if v_receb is not null then
      -- depósito, lote e validade são os da conferência
      select r.deposito_id, r.lote, r.data_validade into v_rl
        from recebimentos_compra_itens r
       where r.recebimento_id = v_receb and r.produto_id = v_prod.id and r.quantidade > 0
       order by r.id limit 1;
      v_dep := case when found then v_rl.deposito_id else v_dep end;
      v_lote := case when found then v_rl.lote else v_lote end;
      v_validade := case when found then v_rl.data_validade else v_validade end;
    elsif v_prod.is_storable then
      if v_dep is null then
        raise exception 'DEPOSITO_OBRIGATORIO: informe o depósito de destino de "%".', v_prod.nome;
      end if;
      -- PCT-05 (COM-11): o depósito do item é da fazenda da nota e de uma fazenda permitida
      select d.fazenda_id into v_dep_faz from depositos d where d.id = v_dep and d.tenant_id = p_tenant_id;
      if not found then
        raise exception 'Depósito de "%" não encontrado nesta empresa.', v_prod.nome;
      end if;
      if v_fazenda is not null and v_dep_faz is distinct from v_fazenda then
        raise exception 'DEPOSITO_OUTRA_FAZENDA: o depósito de "%" é de outra fazenda.', v_prod.nome;
      end if;
      perform auth_helpers.exige_fazenda(v_dep_faz);
      if v_prod.controla_lote and v_lote is null then
        raise exception 'LOTE_OBRIGATORIO: informe o lote de "%" (produto com controle de lote).', v_prod.nome;
      end if;
      if v_validade is not null and v_validade < v_entrada then
        raise exception 'Validade de "%" é anterior à data de entrada: produto vencido não entra no estoque.', v_prod.nome;
      end if;
    end if;

    -- Frete e outras despesas da nota entram no custo na proporção do valor de cada item.
    v_rateio := case when v_base > 0 then v_extras * v_vt / v_base else 0 end;
    v_custo := round((v_vt + v_rateio) / v_qe, 6);

    insert into notas_entrada_itens (
      tenant_id, nota_id, produto_id, descricao, quantidade, unidade, embalagem_fator,
      quantidade_estoque, preco_unitario, despesa_adicional, desconto, valor_total,
      custo_unitario_estoque, deposito_id, lote, data_validade, is_storable, impostos_xml
    ) values (
      p_tenant_id, v_nota_id, v_prod.id, coalesce(v_item->>'descricao', v_prod.nome), v_q,
      nullif(v_item->>'unidade', ''), v_fator, v_qe, v_preco, v_desp, v_desc, v_vt, v_custo,
      v_dep, v_lote, v_validade, v_prod.is_storable,
      case when jsonb_typeof(v_item->'impostos_xml') = 'object' then v_item->'impostos_xml' end
    );

    if v_prod.is_storable and v_receb is null then
      insert into movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, tipo, quantidade, data_movimentacao, origem_destino,
        responsavel, deposito_id, custo_unitario, origem, lote, data_validade
      ) values (
        p_tenant_id, v_fazenda, v_prod.id, 'ENTRADA', v_qe, v_entrada, v_origem,
        'Sistema', v_dep, v_custo, 'COMPRA', v_lote, v_validade
      );
    end if;

    if v_preco > 0 then
      update produtos
         set custo_ultima_compra = v_custo,
             -- EST-31: o custo padrão é o que o cliente definiu; a compra só o preenche se estiver vazio
             custo_padrao = case when coalesce(custo_padrao, 0) = 0 then v_custo else custo_padrao end
       where id = v_prod.id and tenant_id = p_tenant_id;
    end if;
    v_n := v_n + 1;
  end loop;

  if v_receb is not null then
    if exists (
      select 1 from recebimentos_compra_itens r
       where r.recebimento_id = v_receb and r.quantidade > 0
         and not exists (select 1 from notas_entrada_itens i where i.nota_id = v_nota_id and i.produto_id = r.produto_id)
    ) then
      raise exception 'RECEBIMENTO_PRODUTO_FORA_DA_NOTA: há produto recebido que não está na nota. Inclua o item na nota.';
    end if;
    for v_rl in
      select r.produto_id, r.deposito_id, r.quantidade, r.lote, r.data_validade,
             (select round(sum(i.custo_unitario_estoque * i.quantidade_estoque) / sum(i.quantidade_estoque), 6)
                from notas_entrada_itens i where i.nota_id = v_nota_id and i.produto_id = r.produto_id) as custo
        from recebimentos_compra_itens r
       where r.recebimento_id = v_receb and r.quantidade > 0
       order by r.id
    loop
      insert into movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, tipo, quantidade, data_movimentacao, origem_destino,
        responsavel, deposito_id, custo_unitario, origem, lote, data_validade
      ) values (
        p_tenant_id, v_fazenda, v_rl.produto_id, 'ENTRADA', v_rl.quantidade, v_entrada, v_origem,
        'Sistema', v_rl.deposito_id, v_rl.custo, 'COMPRA', v_rl.lote, v_rl.data_validade
      );
    end loop;
    v_falta := public.fn_recebimento_concluir(p_tenant_id, v_receb, v_nota_id);
  end if;

  -- Passo 3: contas a pagar ligadas à nota.
  if jsonb_typeof(p_contas) = 'array' then
    for v_conta in select * from jsonb_array_elements(p_contas) loop
      if coalesce(nullif(v_conta->>'valor_total', '')::numeric, 0) <= 0 then
        raise exception 'Parcela com valor inválido: deve ser maior que zero.';
      end if;
      if nullif(v_conta->>'data_vencimento', '') is null then
        raise exception 'Parcela sem data de vencimento.';
      end if;
      perform public.fn_nota_entrada_gerar_titulo(
        p_tenant_id, v_nota_id, v_fazenda, v_forn, v_conta->>'descricao',
        (v_conta->>'valor_total')::numeric, (v_conta->>'data_vencimento')::date,
        nullif(v_conta->>'metodo_pagamento', ''),
        nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), null
      );
    end loop;
  end if;

  -- PCT-38/INT-30: confere a soma das parcelas do fornecedor com o valor líquido da nota (total menos retenções de
  -- serviço e Funrural). Só avisa: a tela mostra o aviso depois de lançar, nada é bloqueado.
  if jsonb_typeof(p_contas) = 'array' and jsonb_array_length(p_contas) > 0 then
    select coalesce(sum(nullif(c->>'valor_total', '')::numeric), 0) into v_soma_parc from jsonb_array_elements(p_contas) c;
    v_esperado := coalesce(nullif(p_nota->>'valor_liquido', '')::numeric, v_total) - v_funrural;
    if abs(v_soma_parc - v_esperado) > 0.05 then
      v_aviso_parc := jsonb_build_object('soma', round(v_soma_parc, 2), 'esperado', round(v_esperado, 2),
                                         'diferenca', round(v_soma_parc - v_esperado, 2));
    end if;
  end if;

  -- Títulos da retenção (obrigação do comprador com a Receita; vence dia 20 do mês seguinte).
  -- O valor retido é repartido na proporção legal 1,2 (INSS) : 0,1 (RAT) : 0,2 (SENAR); o último
  -- título absorve o arredondamento, então a soma é sempre exatamente v_funrural.
  if v_funrural > 0 then
    -- PCT-25 (COM-18): o SENAR é 0,2% da nota (ou toda a alíquota quando ela é menor); o resto divide em 12 : 1
    v_f_senar := least(round(v_total * least(v_aliq, 0.2) / 100, 2), v_funrural);
    v_f_inss := round((v_funrural - v_f_senar) * 12 / 13, 2);
    v_f_rat := v_funrural - v_f_senar - v_f_inss;
    for v_conta in
      select to_jsonb(t) from (values
        ('FUNRURAL_INSS', 'Funrural INSS', v_f_inss),
        ('FUNRURAL_RAT', 'Funrural RAT', v_f_rat),
        ('FUNRURAL_SENAR', 'SENAR', v_f_senar)
      ) as t(tipo, rotulo, valor)
      where t.valor > 0
    loop
      perform public.fn_nota_entrada_gerar_titulo(
        p_tenant_id, v_nota_id, v_fazenda, null,
        (v_conta->>'rotulo') || ' retido - NF ' || v_numero || ' (recolher à Receita)',
        (v_conta->>'valor')::numeric,
        (date_trunc('month', v_entrada) + interval '1 month' + interval '19 days')::date,
        'Guia (DARF/GPS)', nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), v_conta->>'tipo'
      );
    end loop;
  end if;

  -- PCT-25 (COM-17): cada retenção de serviço vira título a recolher (mesmo sem "gerar financeiro").
  -- IRRF, CSRF (PIS + COFINS + CSLL) e INSS vencem dia 20 do mês seguinte; o ISS, no dia configurado (padrão 10).
  for v_ret in
    select t.tipo, t.rotulo, t.valor, t.dia from (values
      ('ISS', 'ISS', coalesce(nullif(p_nota->>'iss_retido', '')::numeric, 0),
         coalesce((select (settings->>'iss_dia_vencimento')::int from tenants where id = p_tenant_id), 10)),
      ('IRRF', 'IRRF', coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0), 20),
      ('CSRF', 'CSRF (PIS/COFINS/CSLL)',
         coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0) + coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0)
           + coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0), 20),
      ('INSS', 'INSS', coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0), 20)
    ) as t(tipo, rotulo, valor, dia) where t.valor > 0
  loop
    v_venc_ret := (date_trunc('month', v_entrada) + interval '1 month' + make_interval(days => least(greatest(v_ret.dia, 1), 28) - 1))::date;
    perform public.fn_nota_entrada_gerar_titulo(
      p_tenant_id, v_nota_id, v_fazenda, null,
      v_ret.rotulo || ' retido - NF ' || v_numero || ' (recolher)', v_ret.valor, v_venc_ret,
      'Guia (DARF/GPS)', nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), v_ret.tipo
    );
  end loop;

  -- Nota lançada contra o pedido: recebido (tudo chegou) ou recebido parcial (falta quantidade).
  if v_pedido is not null then
    v_status_pedido := public.fn_pedido_recalcula_status(p_tenant_id, v_pedido);
  end if;

  return jsonb_build_object(
    'nota_id', v_nota_id,
    'pedido_status', v_status_pedido,
    'funrural_retido', v_funrural,
    'divergencias', v_div,
    'divergencias_recebimento', v_falta,
    'itens', v_n,
    -- diferença entre o total da nota e a soma dos itens + frete/despesas (impostos como IPI/ST
    -- do XML podem justificar); a tela avisa, não bloqueia.
    'divergencia', round(v_base + v_extras - v_total, 2),
    -- soma das parcelas x valor líquido da nota (null quando confere ou não há parcelas)
    'aviso_parcelas', v_aviso_parc
  );
end;
$function$;
