-- Lote 15 (G10). Contrato de venda com preço a fixar (ou referência de bolsa) grava valor zero e nunca caía na aprovação
-- por valor. Regra: compara o corte com o volume vezes o preço de referência gravado no contrato; sem valor nenhum e com
-- corte definido, pede aprovação. Mudar o mecanismo de preço também reabre a decisão. Contrato existente não muda até
-- alguém editar os termos dele. Sem corte definido, nada pede aprovação, como antes.

CREATE OR REPLACE FUNCTION public.trg_contratos_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_corte numeric;
    v_exige boolean := false;
    v_valor numeric;
BEGIN
    -- A decisão (aprovar/rejeitar) passa pela RPC, que liga esta marca só na transação.
    IF TG_OP = 'UPDATE' AND current_setting('app.decisao_contrato', true) = 'on' THEN
        RETURN NEW;
    END IF;

    IF NEW.cliente_id IS NOT NULL THEN
        SELECT contrato_alcada_valor INTO v_corte FROM public.vendas_config WHERE tenant_id = NEW.tenant_id;
        -- Preço a fixar ou de bolsa grava valor_total zero: vale o volume vezes o preço de referência. Sem valor nenhum
        -- não dá para saber se passa do corte: pede aprovação.
        v_valor := GREATEST(COALESCE(NEW.valor_total, 0),
                            CASE WHEN COALESCE(NEW.mecanismo_preco, 'to_fix') <> 'fixed'
                                 THEN COALESCE(NEW.quantidade, 0) * COALESCE(NEW.preco_unitario, 0) ELSE 0 END);
        v_exige := COALESCE(v_corte, 0) > 0
                   AND (v_valor <= 0 OR GREATEST(v_valor, COALESCE(NEW.valor_fixado, 0)) >= v_corte);
    END IF;

    IF TG_OP = 'INSERT' THEN
        NEW.aprovado_por := NULL; NEW.aprovado_em := NULL; NEW.aprovacao_motivo := NULL;
        IF v_exige THEN
            NEW.aprovacao := 'PENDENTE';
            NEW.aprovacao_solicitada_por := auth.uid();
            NEW.aprovacao_solicitada_em := now();
        ELSE
            NEW.aprovacao := 'APROVADO';
            NEW.aprovacao_solicitada_por := NULL; NEW.aprovacao_solicitada_em := NULL;
        END IF;
        RETURN NEW;
    END IF;

    -- UPDATE comum: os campos de aprovação não mudam por aqui.
    NEW.aprovacao := OLD.aprovacao;
    NEW.aprovacao_solicitada_por := OLD.aprovacao_solicitada_por;
    NEW.aprovacao_solicitada_em  := OLD.aprovacao_solicitada_em;
    NEW.aprovado_por := OLD.aprovado_por;
    NEW.aprovado_em  := OLD.aprovado_em;
    NEW.aprovacao_motivo := OLD.aprovacao_motivo;

    -- Mudou o que se aprova (valor, volume, preço, cliente e, desde o PCT-26, os termos de entrega e de preço): recalcula a situação.
    IF NEW.valor_total IS DISTINCT FROM OLD.valor_total
       OR NEW.mecanismo_preco IS DISTINCT FROM OLD.mecanismo_preco
       OR NEW.quantidade IS DISTINCT FROM OLD.quantidade
       OR NEW.preco_unitario IS DISTINCT FROM OLD.preco_unitario
       OR NEW.unidade IS DISTINCT FROM OLD.unidade
       OR NEW.produto_nome IS DISTINCT FROM OLD.produto_nome
       OR NEW.moeda IS DISTINCT FROM OLD.moeda
       OR NEW.cliente_id IS DISTINCT FROM OLD.cliente_id
       OR NEW.entrega_inicio IS DISTINCT FROM OLD.entrega_inicio
       OR NEW.entrega_fim IS DISTINCT FROM OLD.entrega_fim
       OR NEW.tolerancia_pct IS DISTINCT FROM OLD.tolerancia_pct
       OR NEW.multa_pct IS DISTINCT FROM OLD.multa_pct
       OR NEW.base_preco IS DISTINCT FROM OLD.base_preco
       OR NEW.rendimento_minimo_pct IS DISTINCT FROM OLD.rendimento_minimo_pct
       OR NEW.praca IS DISTINCT FROM OLD.praca
       OR NEW.indexador IS DISTINCT FROM OLD.indexador
       OR NEW.indexador_vencimento IS DISTINCT FROM OLD.indexador_vencimento
       OR NEW.diferencial_base IS DISTINCT FROM OLD.diferencial_base
       OR NEW.prazo_pagamento_dias IS DISTINCT FROM OLD.prazo_pagamento_dias
       OR NEW.categoria_animal IS DISTINCT FROM OLD.categoria_animal THEN
        IF v_exige THEN
            NEW.aprovacao := 'PENDENTE';
            NEW.aprovacao_solicitada_por := auth.uid();
            NEW.aprovacao_solicitada_em := now();
            NEW.aprovado_por := NULL; NEW.aprovado_em := NULL; NEW.aprovacao_motivo := NULL;
        ELSE
            NEW.aprovacao := 'APROVADO';
            NEW.aprovacao_solicitada_por := NULL; NEW.aprovacao_solicitada_em := NULL;
            NEW.aprovado_por := NULL; NEW.aprovado_em := NULL; NEW.aprovacao_motivo := NULL;
        END IF;
    END IF;
    RETURN NEW;
END
$function$;
