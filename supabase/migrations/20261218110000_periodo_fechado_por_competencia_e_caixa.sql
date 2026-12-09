-- PCT-08 / FIN-03 (= ADM-06, núcleo) + INT-12 — Fechamento de período pela data do FATO, em todos os módulos.
--
-- Antes: o gatilho de contas a pagar/receber olhava o VENCIMENTO em qualquer gravação. Fechado novembro, uma conta
-- vencida em novembro e ainda em aberto não podia ser paga em dezembro; e um título emitido em novembro com
-- vencimento em dezembro era aceito (mexia no DRE de novembro). Abastecimento, OS, frete, apontamento, compra de
-- gado, nota e romaneio de mês fechado não eram barrados; o extrato só olhava período "geral", sem o da fazenda.
--
-- Regra nova:
--   * Título (pagar/receber): vale a COMPETÊNCIA = emissão (sem emissão, o dia em que foi lançado).
--       - baixa, estorno e compensação (app.fin_baixa = '1') passam: a data do dinheiro é conferida no extrato;
--       - INSERT e DELETE conferem a competência;
--       - UPDATE só confere quando muda valor, emissão, categoria, cliente/fornecedor ou o título é CANCELADO
--         (mudar vencimento, centro de custo, lote, forma de pagamento ou anexo não é barrado).
--   * Extrato (movimento bancário): data do dinheiro, período da fazenda da conta e depois o geral.
--   * Frota, compra de gado, nota de entrada/saída e romaneio: gatilho genérico pela coluna de data.
--   * Período da fazenda vale antes do geral (ORDER BY fazenda_id NULLS LAST), igual nas duas funções.
-- A mensagem sai em português e mantém o início "PERIOD_CLOSED"/"AUTO_LOCKED" (o front já reconhece).
-- Idempotente. Não mexe em dados.

-- 1) Competência de um título (emissão; senão o dia do lançamento no fuso de Brasília).
CREATE OR REPLACE FUNCTION public.fn_titulo_competencia(p_emissao date, p_created_at timestamptz)
 RETURNS date
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE(p_emissao,
                  (p_created_at AT TIME ZONE 'America/Sao_Paulo')::date,
                  (now() AT TIME ZONE 'America/Sao_Paulo')::date)
$function$;

-- 2) Conferência única do período contábil: primeiro o da fazenda, depois o geral.
CREATE OR REPLACE FUNCTION public.fn_periodo_contabil_exigir(p_tenant uuid, p_fazenda uuid, p_data date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
    v_bloq   date;
    v_hoje   date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
    IF p_data IS NULL OR p_tenant IS NULL THEN
        RETURN;
    END IF;
    SELECT p.status, p.data_bloqueio_automatico INTO v_status, v_bloq
      FROM public.periodos_contabeis p
     WHERE p.tenant_id = p_tenant
       AND (p.fazenda_id IS NULL OR p.fazenda_id = p_fazenda)
       AND p.ano = extract(year FROM p_data)::int
       AND p.mes = extract(month FROM p_data)::int
     ORDER BY p.fazenda_id NULLS LAST
     LIMIT 1;
    IF v_status = 'FECHADO' THEN
        RAISE EXCEPTION 'PERIOD_CLOSED: o mês %/% está fechado. Reabra o período em Administração para alterar este lançamento.',
            lpad(extract(month FROM p_data)::int::text, 2, '0'), extract(year FROM p_data)::int
            USING HINT = 'PERIODO_FECHADO';
    END IF;
    IF v_bloq IS NOT NULL AND v_hoje >= v_bloq THEN
        RAISE EXCEPTION 'AUTO_LOCKED: o mês %/% foi bloqueado automaticamente em %. Reabra o período em Administração para alterar este lançamento.',
            lpad(extract(month FROM p_data)::int::text, 2, '0'), extract(year FROM p_data)::int, to_char(v_bloq, 'DD/MM/YYYY')
            USING HINT = 'PERIODO_FECHADO';
    END IF;
END $function$;

-- 3) Gatilho de estoque, nota fiscal e títulos (mesma função e mesmos gatilhos de antes).
CREATE OR REPLACE FUNCTION public.check_periodo_aberto_fn()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
AS $function$
DECLARE
    v_data    date;
    v_data2   date;
    v_tenant  uuid;
    v_fazenda uuid;
    v_mudou   boolean;
BEGIN
    IF TG_TABLE_NAME = 'movimentacoes_estoque' THEN
        v_data := (CASE WHEN TG_OP = 'DELETE' THEN OLD.data_movimentacao ELSE NEW.data_movimentacao END)::date;
        v_tenant := CASE WHEN TG_OP = 'DELETE' THEN OLD.tenant_id ELSE NEW.tenant_id END;
        v_fazenda := CASE WHEN TG_OP = 'DELETE' THEN OLD.fazenda_id ELSE NEW.fazenda_id END;
    ELSIF TG_TABLE_NAME = 'notas_fiscais' THEN
        v_data := (CASE WHEN TG_OP = 'DELETE' THEN OLD.data_emissao ELSE NEW.data_emissao END);
        v_tenant := CASE WHEN TG_OP = 'DELETE' THEN OLD.tenant_id ELSE NEW.tenant_id END;
        v_fazenda := CASE WHEN TG_OP = 'DELETE' THEN OLD.company_id ELSE NEW.company_id END;
    ELSIF TG_TABLE_NAME IN ('contas_pagar', 'contas_receber') THEN
        -- Baixa, estorno e compensação: a data do dinheiro já é conferida no extrato.
        IF COALESCE(current_setting('app.fin_baixa', true), '') = '1' THEN
            RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
        END IF;
        IF TG_OP = 'INSERT' THEN
            v_data := public.fn_titulo_competencia(NEW.data_emissao, NEW.created_at);
            v_tenant := NEW.tenant_id; v_fazenda := NEW.fazenda_id;
        ELSIF TG_OP = 'DELETE' THEN
            v_data := public.fn_titulo_competencia(OLD.data_emissao, OLD.created_at);
            v_tenant := OLD.tenant_id; v_fazenda := OLD.fazenda_id;
        ELSE
            v_mudou := NEW.valor_total IS DISTINCT FROM OLD.valor_total
                    OR NEW.data_emissao IS DISTINCT FROM OLD.data_emissao
                    OR NEW.categoria_id IS DISTINCT FROM OLD.categoria_id
                    OR (upper(COALESCE(NEW.status, '')) = 'CANCELADO' AND upper(COALESCE(OLD.status, '')) <> 'CANCELADO');
            IF NOT v_mudou THEN
                IF TG_TABLE_NAME = 'contas_pagar' THEN
                    v_mudou := NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id;
                ELSE
                    v_mudou := (to_jsonb(NEW) -> 'cliente_id') IS DISTINCT FROM (to_jsonb(OLD) -> 'cliente_id');
                END IF;
            END IF;
            IF NOT v_mudou THEN
                RETURN NEW;
            END IF;
            -- Confere a competência de antes e a de depois (mudar a emissão de mês fechado para aberto não escapa).
            v_data := public.fn_titulo_competencia(OLD.data_emissao, OLD.created_at);
            v_data2 := public.fn_titulo_competencia(NEW.data_emissao, NEW.created_at);
            v_tenant := NEW.tenant_id; v_fazenda := NEW.fazenda_id;
        END IF;
    ELSE
        RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
    END IF;

    PERFORM public.fn_periodo_contabil_exigir(v_tenant, v_fazenda, v_data);
    IF v_data2 IS NOT NULL AND v_data2 IS DISTINCT FROM v_data THEN
        PERFORM public.fn_periodo_contabil_exigir(v_tenant, v_fazenda, v_data2);
    END IF;

    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END;
$function$;

-- 4) Extrato: data do dinheiro, período da fazenda da conta e depois o geral.
CREATE OR REPLACE FUNCTION public.fn_movimento_bancario_regras()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_fazenda uuid;
BEGIN
    SELECT cb.fazenda_id INTO v_fazenda FROM public.contas_bancarias cb WHERE cb.id = NEW.conta_bancaria_id;
    PERFORM public.fn_periodo_contabil_exigir(NEW.tenant_id, v_fazenda, NEW.data);
    RETURN NEW;
END $function$;

-- 5) Gatilho genérico pela coluna de data (frota, compra de gado, notas, romaneio).
--    TG_ARGV[0] = coluna de data; TG_ARGV[1..] = colunas de valor que também travam a edição.
--    INSERT e DELETE conferem a data; UPDATE só confere se a data ou um valor sensível mudou
--    (concluir um romaneio ou chegar uma compra depois do fechamento não é barrado).
CREATE OR REPLACE FUNCTION public.fn_periodo_contabil_por_coluna()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_col     text := TG_ARGV[0];
    v_old     jsonb;
    v_new     jsonb;
    v_mudou   boolean := false;
    v_i       int;
    v_data    date;
BEGIN
    IF TG_OP IN ('UPDATE', 'DELETE') THEN v_old := to_jsonb(OLD); END IF;
    IF TG_OP IN ('INSERT', 'UPDATE') THEN v_new := to_jsonb(NEW); END IF;

    IF TG_OP = 'UPDATE' THEN
        v_mudou := (v_old ->> v_col) IS DISTINCT FROM (v_new ->> v_col);
        v_i := 1;
        WHILE NOT v_mudou AND v_i < TG_NARGS LOOP
            v_mudou := (v_old -> TG_ARGV[v_i]) IS DISTINCT FROM (v_new -> TG_ARGV[v_i]);
            v_i := v_i + 1;
        END LOOP;
        IF NOT v_mudou THEN
            RETURN NEW;
        END IF;
    END IF;

    IF v_old IS NOT NULL THEN
        v_data := NULLIF(v_old ->> v_col, '')::date;
        PERFORM public.fn_periodo_contabil_exigir((v_old ->> 'tenant_id')::uuid, NULLIF(v_old ->> 'fazenda_id', '')::uuid, v_data);
    END IF;
    IF v_new IS NOT NULL THEN
        v_data := NULLIF(v_new ->> v_col, '')::date;
        PERFORM public.fn_periodo_contabil_exigir((v_new ->> 'tenant_id')::uuid, NULLIF(v_new ->> 'fazenda_id', '')::uuid, v_data);
    END IF;

    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $function$;

DROP TRIGGER IF EXISTS trg_periodo_contabil_abastecimentos ON public.abastecimentos;
CREATE TRIGGER trg_periodo_contabil_abastecimentos BEFORE INSERT OR UPDATE OR DELETE ON public.abastecimentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_periodo_contabil_por_coluna('data', 'valor_total', 'litros');

DROP TRIGGER IF EXISTS trg_periodo_contabil_manutencao_frota ON public.manutencao_frota;
CREATE TRIGGER trg_periodo_contabil_manutencao_frota BEFORE INSERT OR UPDATE OR DELETE ON public.manutencao_frota
    FOR EACH ROW EXECUTE FUNCTION public.fn_periodo_contabil_por_coluna('data_inicio', 'custo', 'custo_pecas_externas', 'custo_mao_obra', 'custo_pecas_estoque');

DROP TRIGGER IF EXISTS trg_periodo_contabil_frota_apontamentos ON public.frota_apontamentos;
CREATE TRIGGER trg_periodo_contabil_frota_apontamentos BEFORE INSERT OR UPDATE OR DELETE ON public.frota_apontamentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_periodo_contabil_por_coluna('data', 'custo_total', 'uso', 'lote_id');

DROP TRIGGER IF EXISTS trg_periodo_contabil_frota_fretes ON public.frota_fretes;
CREATE TRIGGER trg_periodo_contabil_frota_fretes BEFORE INSERT OR UPDATE OR DELETE ON public.frota_fretes
    FOR EACH ROW EXECUTE FUNCTION public.fn_periodo_contabil_por_coluna('data', 'valor_terceiro', 'lote_id', 'cabecas');

DROP TRIGGER IF EXISTS trg_periodo_contabil_lotes_compra ON public.lotes_compra;
CREATE TRIGGER trg_periodo_contabil_lotes_compra BEFORE INSERT OR UPDATE OR DELETE ON public.lotes_compra
    FOR EACH ROW EXECUTE FUNCTION public.fn_periodo_contabil_por_coluna('data_compra', 'valor_total', 'quantidade_cabecas', 'valor_frete');

DROP TRIGGER IF EXISTS trg_periodo_contabil_notas_entrada ON public.notas_entrada;
CREATE TRIGGER trg_periodo_contabil_notas_entrada BEFORE INSERT OR UPDATE OR DELETE ON public.notas_entrada
    FOR EACH ROW EXECUTE FUNCTION public.fn_periodo_contabil_por_coluna('data_entrada', 'valor_total');

DROP TRIGGER IF EXISTS trg_periodo_contabil_notas_saida ON public.notas_saida;
CREATE TRIGGER trg_periodo_contabil_notas_saida BEFORE INSERT OR UPDATE OR DELETE ON public.notas_saida
    FOR EACH ROW EXECUTE FUNCTION public.fn_periodo_contabil_por_coluna('data_emissao', 'valor_total');

-- Romaneio: só a data (o acerto e a conclusão acontecem semanas depois do embarque).
DROP TRIGGER IF EXISTS trg_periodo_contabil_romaneios ON public.romaneios;
CREATE TRIGGER trg_periodo_contabil_romaneios BEFORE INSERT OR UPDATE OR DELETE ON public.romaneios
    FOR EACH ROW EXECUTE FUNCTION public.fn_periodo_contabil_por_coluna('data');
