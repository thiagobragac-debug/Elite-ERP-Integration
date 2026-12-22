-- EST-20: leitura fora da faixa põe o estoque do depósito "em análise"; só sai depois de liberado
-- (perda, vencimento, inventário, estorno e devolução ao fornecedor continuam permitidos).

CREATE TABLE IF NOT EXISTS public.estoque_lotes_analise (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id uuid REFERENCES public.fazendas(id),
    deposito_id uuid NOT NULL REFERENCES public.depositos(id) ON DELETE CASCADE,
    produto_id uuid NOT NULL REFERENCES public.produtos(id) ON DELETE CASCADE,
    lote text,
    temperatura numeric,
    aberto_em timestamptz NOT NULL DEFAULT now(),
    liberado_em timestamptz,
    liberado_por uuid,
    parecer text
);
CREATE UNIQUE INDEX IF NOT EXISTS estoque_lotes_analise_aberto_uniq
    ON public.estoque_lotes_analise (deposito_id, produto_id, coalesce(lote, '')) WHERE liberado_em IS NULL;
ALTER TABLE public.estoque_lotes_analise ENABLE ROW LEVEL SECURITY;
CREATE POLICY estoque_lotes_analise_select ON public.estoque_lotes_analise FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('logistica', 'read'));
CREATE POLICY restricao_fazenda ON public.estoque_lotes_analise AS RESTRICTIVE FOR ALL TO authenticated
    USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
        OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
REVOKE ALL ON public.estoque_lotes_analise FROM anon, authenticated;
GRANT SELECT ON public.estoque_lotes_analise TO authenticated;

CREATE OR REPLACE FUNCTION public.fn_temperatura_abre_analise()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_dep record;
BEGIN
    SELECT temp_min, temp_max, fazenda_id INTO v_dep FROM depositos WHERE id = NEW.deposito_id AND tenant_id = NEW.tenant_id;
    IF NOT FOUND OR NOT (NEW.temperatura < coalesce(v_dep.temp_min, NEW.temperatura)
                      OR NEW.temperatura > coalesce(v_dep.temp_max, NEW.temperatura)) THEN
        RETURN NEW;
    END IF;
    INSERT INTO estoque_lotes_analise (tenant_id, fazenda_id, deposito_id, produto_id, lote, temperatura)
    SELECT NEW.tenant_id, v_dep.fazenda_id, NEW.deposito_id, s.produto_id, l.lote, NEW.temperatura
      FROM saldos_estoque s
     CROSS JOIN LATERAL public.fn_simula_lotes(NEW.tenant_id, s.produto_id, NEW.deposito_id) l
     WHERE s.tenant_id = NEW.tenant_id AND s.deposito_id = NEW.deposito_id AND s.quantidade > 0
       AND l.papel IN ('SALDO', 'SEM_LOTE') AND l.quantidade > 0
    ON CONFLICT DO NOTHING;
    RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_temperatura_abre_analise ON public.depositos_temperaturas;
CREATE TRIGGER trg_temperatura_abre_analise AFTER INSERT ON public.depositos_temperaturas
    FOR EACH ROW EXECUTE FUNCTION public.fn_temperatura_abre_analise();

CREATE OR REPLACE FUNCTION public.fn_movimentacao_lote_em_analise()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_lote text := nullif(nullif(btrim(coalesce(NEW.lote, '')), ''), 'GERAL');
BEGIN
    IF NEW.deposito_id IS NULL OR NEW.tipo NOT IN ('SAIDA', 'CONSUMO')
       OR coalesce(NEW.observacao, '') LIKE 'estorno_de:%'
       OR coalesce(NEW.origem, '') IN ('INVENTARIO', 'DEVOLUCAO_COMPRA')
       OR public.fn_saida_e_descarte(NEW.origem_destino, NEW.motivo)
       OR NOT EXISTS (SELECT 1 FROM estoque_lotes_analise a
                       WHERE a.tenant_id = NEW.tenant_id AND a.deposito_id = NEW.deposito_id
                         AND a.produto_id = NEW.produto_id AND a.liberado_em IS NULL) THEN
        RETURN NEW;
    END IF;

    IF v_lote IS NOT NULL AND EXISTS (
        SELECT 1 FROM estoque_lotes_analise a
         WHERE a.tenant_id = NEW.tenant_id AND a.deposito_id = NEW.deposito_id AND a.produto_id = NEW.produto_id
           AND a.liberado_em IS NULL AND a.lote = v_lote) THEN
        RAISE EXCEPTION 'LOTE_EM_ANALISE: o lote "%" está em análise por temperatura fora da faixa e não pode ser consumido até ser liberado.', v_lote;
    END IF;

    -- Lote liberado e informado passa. Sem lote, a baixa automática poderia pegar o que está em análise.
    IF v_lote IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.fn_simula_lotes(NEW.tenant_id, NEW.produto_id, NEW.deposito_id) s
         WHERE s.papel = 'SALDO' AND s.lote = v_lote) THEN
        RETURN NEW;
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.fn_simula_lotes(NEW.tenant_id, NEW.produto_id, NEW.deposito_id) s
          JOIN estoque_lotes_analise a
            ON a.lote IS NOT DISTINCT FROM s.lote AND a.tenant_id = NEW.tenant_id AND a.deposito_id = NEW.deposito_id
           AND a.produto_id = NEW.produto_id AND a.liberado_em IS NULL
         WHERE s.papel IN ('SALDO', 'SEM_LOTE') AND s.quantidade > 0) THEN
        RAISE EXCEPTION 'LOTE_EM_ANALISE: há estoque deste item em análise no depósito. Informe um lote liberado ou peça a liberação.';
    END IF;
    RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_02c_lote_em_analise ON public.movimentacoes_estoque;
CREATE TRIGGER trg_02c_lote_em_analise BEFORE INSERT ON public.movimentacoes_estoque
    FOR EACH ROW EXECUTE FUNCTION public.fn_movimentacao_lote_em_analise();

CREATE OR REPLACE FUNCTION public.rpc_liberar_analise(p_ids uuid[], p_parecer text)
 RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_faz uuid;
    v_n integer;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('logistica', 'approve') THEN
        RAISE EXCEPTION 'Acesso Negado: liberar estoque em análise exige permissão de aprovação no Estoque.' USING ERRCODE = '42501';
    END IF;
    IF length(btrim(coalesce(p_parecer, ''))) < 10 THEN
        RAISE EXCEPTION 'Informe o parecer da liberação (mínimo de 10 caracteres).';
    END IF;
    FOR v_faz IN SELECT DISTINCT fazenda_id FROM estoque_lotes_analise WHERE id = ANY (p_ids) AND tenant_id = v_tenant LOOP
        PERFORM auth_helpers.exige_fazenda(v_faz);
    END LOOP;
    UPDATE estoque_lotes_analise SET liberado_em = now(), liberado_por = auth.uid(), parecer = btrim(p_parecer)
     WHERE id = ANY (p_ids) AND tenant_id = v_tenant AND liberado_em IS NULL;
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END $function$;

REVOKE ALL ON FUNCTION public.fn_temperatura_abre_analise(), public.fn_movimentacao_lote_em_analise(),
    public.rpc_liberar_analise(uuid[], text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_liberar_analise(uuid[], text) TO authenticated;
