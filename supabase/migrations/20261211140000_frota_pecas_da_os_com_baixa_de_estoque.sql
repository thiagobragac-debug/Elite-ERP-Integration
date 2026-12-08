-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — peças da ordem de serviço com baixa de estoque e custo composto
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: a OS tinha um carrinho de peças que não era gravado nem baixava estoque, e guardava só
-- um custo total (ao editar, "peças" e "mão de obra" se misturavam).
--
-- Regras desta migration:
--   * manutencao_frota_itens: cada linha é uma peça/insumo do almoxarifado aplicada na OS.
--     Lançar a linha BAIXA o estoque na hora (SAIDA no razão, ao custo médio do depósito);
--     remover a linha DEVOLVE (contra-lançamento). A linha não é alterável: corrige-se
--     removendo e lançando de novo, para o razão contar a história inteira.
--   * cancelar a OS devolve todas as peças; excluir a OS também (cascata).
--   * custo da OS = peças do estoque (custo real das saídas) + peças/serviços de fora + mão de obra.
--     As três parcelas ficam gravadas; "custo" é a soma, mantida pelo servidor.
--   * quem lança/remover peça precisa de permissão de escrita em Manutenção (frota_manutencao);
--     a devolução ao estoque é consequência do documento e não exige permissão de Estoque.
--   * a saída de uma peça de OS não pode ser estornada direto pelo Estoque: remove-se na OS.
--   * salvar_manutencao_frota(payload): grava OS + peças numa transação só (tudo ou nada).
-- Idempotente. Não apaga dados.

-- ── 1. Parcelas do custo ────────────────────────────────────────────────────────────────────
ALTER TABLE public.manutencao_frota
    ADD COLUMN IF NOT EXISTS custo_pecas_externas numeric,
    ADD COLUMN IF NOT EXISTS custo_mao_obra numeric,
    ADD COLUMN IF NOT EXISTS custo_pecas_estoque numeric NOT NULL DEFAULT 0;

COMMENT ON COLUMN public.manutencao_frota.custo_pecas_externas IS 'Peças, materiais e serviços comprados fora (R$).';
COMMENT ON COLUMN public.manutencao_frota.custo_mao_obra IS 'Mão de obra (R$).';
COMMENT ON COLUMN public.manutencao_frota.custo_pecas_estoque IS 'Custo real das peças do almoxarifado aplicadas na OS (soma de manutencao_frota_itens); só o servidor grava.';
COMMENT ON COLUMN public.manutencao_frota.custo IS 'Custo total da OS = custo_pecas_estoque + custo_pecas_externas + custo_mao_obra (mantido pelo servidor).';

-- histórico: o que havia em "custo" passa a ser a parcela de fora
UPDATE public.manutencao_frota
   SET custo_pecas_externas = COALESCE(custo, 0), custo_mao_obra = 0
 WHERE custo_pecas_externas IS NULL AND custo_mao_obra IS NULL;

-- ── 2. Tabela de peças da OS ────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.manutencao_frota_itens (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid REFERENCES public.fazendas(id),
    manutencao_id uuid NOT NULL REFERENCES public.manutencao_frota(id) ON DELETE CASCADE,
    produto_id uuid NOT NULL REFERENCES public.produtos(id),
    deposito_id uuid NOT NULL REFERENCES public.depositos(id),
    quantidade numeric NOT NULL CHECK (quantidade > 0),
    custo_unitario numeric NOT NULL DEFAULT 0,
    custo_total numeric GENERATED ALWAYS AS (round(quantidade * custo_unitario, 2)) STORED,
    movimentacao_id uuid,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);

CREATE INDEX IF NOT EXISTS idx_manutencao_frota_itens_os ON public.manutencao_frota_itens (manutencao_id);
CREATE INDEX IF NOT EXISTS idx_manutencao_frota_itens_tenant ON public.manutencao_frota_itens (tenant_id);

COMMENT ON TABLE public.manutencao_frota_itens IS
    'Peças/insumos do almoxarifado aplicados em uma ordem de serviço. Inserir baixa o estoque; excluir devolve.';

ALTER TABLE public.manutencao_frota_itens ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS manutencao_frota_itens_select ON public.manutencao_frota_itens;
CREATE POLICY manutencao_frota_itens_select ON public.manutencao_frota_itens
    FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP POLICY IF EXISTS manutencao_frota_itens_insert ON public.manutencao_frota_itens;
CREATE POLICY manutencao_frota_itens_insert ON public.manutencao_frota_itens
    FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota_manutencao', 'write')));

DROP POLICY IF EXISTS manutencao_frota_itens_delete ON public.manutencao_frota_itens;
CREATE POLICY manutencao_frota_itens_delete ON public.manutencao_frota_itens
    FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota_manutencao', 'write')));
-- sem policy de UPDATE: a linha não é alterável

GRANT SELECT, INSERT, DELETE ON public.manutencao_frota_itens TO authenticated;
GRANT ALL ON public.manutencao_frota_itens TO service_role;

-- ── 3. Estorno "pelo documento" ─────────────────────────────────────────────────────────────
-- estornar_movimentacao exige permissão de Estoque (logistica/delete). Quando a devolução é
-- consequência de um documento (peça removida de uma OS), quem decide é a permissão do
-- documento. O servidor sinaliza isso com uma configuração local da transação, que só funções
-- do próprio banco conseguem ligar. O ajuste é feito sobre a definição VIVA da função (não uma
-- cópia), para não desfazer mudanças que o Estoque tenha feito nela.
DO $ajuste$
DECLARE
    v_def text;
    v_antes text := $t$IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('logistica', 'delete') THEN$t$;
    v_depois text := $t$IF auth.uid() IS NOT NULL AND COALESCE(current_setting('tauze.estorno_pelo_documento', true), '') <> '1' AND NOT public.fn_pode_modulo('logistica', 'delete') THEN$t$;
BEGIN
    SELECT pg_get_functiondef('public.estornar_movimentacao(uuid, uuid)'::regprocedure) INTO v_def;
    IF position('tauze.estorno_pelo_documento' IN v_def) > 0 THEN
        RETURN;  -- já ajustada
    END IF;
    IF position(v_antes IN v_def) = 0 THEN
        RAISE EXCEPTION 'estornar_movimentacao mudou: não achei a checagem de permissão para ajustar. Revise esta migration.';
    END IF;
    EXECUTE replace(v_def, v_antes, v_depois);
END
$ajuste$;

-- ── 4. Gatilhos das peças ───────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_os_item_baixa_estoque()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_os record;
    v_maquina text;
    v_mov uuid;
    v_custo numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_manutencao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para lançar peças em ordens de serviço.' USING ERRCODE = '42501';
    END IF;

    SELECT o.id, o.tenant_id, o.fazenda_id, o.maquina_id, o.status, o.responsavel INTO v_os
      FROM public.manutencao_frota o WHERE o.id = NEW.manutencao_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF auth.uid() IS NOT NULL AND v_os.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: a ordem de serviço é de outro cliente.' USING ERRCODE = '42501';
    END IF;
    IF v_os.status = 'cancelled' THEN
        RAISE EXCEPTION 'Esta ordem de serviço está cancelada: reabra a OS antes de lançar peças.' USING ERRCODE = '22023';
    END IF;

    NEW.id := COALESCE(NEW.id, gen_random_uuid());
    NEW.tenant_id := v_os.tenant_id;
    NEW.fazenda_id := v_os.fazenda_id;

    IF NOT EXISTS (SELECT 1 FROM public.produtos p
                    WHERE p.id = NEW.produto_id AND p.tenant_id = NEW.tenant_id AND p.deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Peça inválida ou excluída do cadastro de produtos.' USING ERRCODE = '23503';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.depositos d
                    WHERE d.id = NEW.deposito_id AND d.tenant_id = NEW.tenant_id AND d.deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Informe o depósito (almoxarifado) de onde a peça sai.' USING ERRCODE = '23503';
    END IF;

    SELECT m.nome INTO v_maquina FROM public.maquinas m WHERE m.id = v_os.maquina_id;

    -- A saída é registrada no dia em que a peça é lançada (é quando ela deixa o almoxarifado).
    -- A data segue a mesma base do estorno do Estoque (CURRENT_DATE do banco): o kardex ordena
    -- por data e depois por horário, e saída + devolução + nova saída precisam cair na mesma data.
    INSERT INTO public.movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao,
        origem_destino, responsavel, observacao, created_at
    ) VALUES (
        NEW.tenant_id, NEW.fazenda_id, NEW.produto_id, NEW.deposito_id, 'SAIDA', NEW.quantidade,
        CURRENT_DATE,
        'Manutenção: ' || COALESCE(v_maquina, 'máquina'),
        COALESCE(NULLIF(btrim(COALESCE(v_os.responsavel, '')), ''), 'Sistema'),
        'manutencao_item:' || NEW.id::text,
        -- horário real (não o do início da transação): ao trocar a quantidade de uma peça, a
        -- devolução e a nova saída acontecem na mesma gravação e o kardex ordena por este campo
        clock_timestamp()
    ) RETURNING id, custo_unitario INTO v_mov, v_custo;

    NEW.movimentacao_id := v_mov;
    NEW.custo_unitario := COALESCE(v_custo, 0);
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_os_item_devolve_estoque()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_res jsonb;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_manutencao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para remover peças de ordens de serviço.' USING ERRCODE = '42501';
    END IF;

    IF OLD.movimentacao_id IS NOT NULL
       AND NOT EXISTS (SELECT 1 FROM public.movimentacoes_estoque e
                        WHERE e.tenant_id = OLD.tenant_id AND e.observacao = 'estorno_de:' || OLD.movimentacao_id::text) THEN
        PERFORM set_config('tauze.estorno_pelo_documento', '1', true);
        v_res := public.estornar_movimentacao(OLD.movimentacao_id, OLD.tenant_id);
        PERFORM set_config('tauze.estorno_pelo_documento', '', true);
        IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN
            RAISE EXCEPTION 'Não foi possível devolver a peça ao estoque: %', COALESCE(v_res->>'error', 'erro desconhecido')
                USING ERRCODE = 'P0001';
        END IF;
    END IF;
    RETURN OLD;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_os_item_imutavel()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    RAISE EXCEPTION 'A peça lançada na OS não pode ser alterada: remova a linha e lance de novo (o estoque acompanha).'
        USING ERRCODE = '22023';
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_os_item_recalcula_custo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_os uuid := COALESCE(NEW.manutencao_id, OLD.manutencao_id);
BEGIN
    UPDATE public.manutencao_frota o
       SET custo_pecas_estoque = COALESCE((SELECT sum(i.custo_total) FROM public.manutencao_frota_itens i
                                            WHERE i.manutencao_id = v_os), 0)
     WHERE o.id = v_os;
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS tg_os_item_baixa_estoque ON public.manutencao_frota_itens;
CREATE TRIGGER tg_os_item_baixa_estoque
    BEFORE INSERT ON public.manutencao_frota_itens
    FOR EACH ROW EXECUTE FUNCTION public.fn_os_item_baixa_estoque();

DROP TRIGGER IF EXISTS tg_os_item_devolve_estoque ON public.manutencao_frota_itens;
CREATE TRIGGER tg_os_item_devolve_estoque
    BEFORE DELETE ON public.manutencao_frota_itens
    FOR EACH ROW EXECUTE FUNCTION public.fn_os_item_devolve_estoque();

DROP TRIGGER IF EXISTS tg_os_item_imutavel ON public.manutencao_frota_itens;
CREATE TRIGGER tg_os_item_imutavel
    BEFORE UPDATE ON public.manutencao_frota_itens
    FOR EACH ROW EXECUTE FUNCTION public.fn_os_item_imutavel();

DROP TRIGGER IF EXISTS tg_os_item_recalcula_custo ON public.manutencao_frota_itens;
CREATE TRIGGER tg_os_item_recalcula_custo
    AFTER INSERT OR DELETE ON public.manutencao_frota_itens
    FOR EACH ROW EXECUTE FUNCTION public.fn_os_item_recalcula_custo();

-- A saída de uma peça de OS só é devolvida pela própria OS.
CREATE OR REPLACE FUNCTION public.fn_frota_protege_saida_da_os()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_origem text;
BEGIN
    IF NEW.observacao ~ '^estorno_de:[0-9a-fA-F-]{36}$'
       AND COALESCE(current_setting('tauze.estorno_pelo_documento', true), '') <> '1' THEN
        SELECT m.observacao INTO v_origem FROM public.movimentacoes_estoque m
         WHERE m.id = substr(NEW.observacao, 12)::uuid AND m.tenant_id = NEW.tenant_id;
        IF COALESCE(v_origem, '') LIKE 'manutencao_item:%' THEN
            RAISE EXCEPTION 'Esta saída é de uma peça lançada em ordem de serviço: remova a peça na OS (Frota > Manutenções) e o estoque volta sozinho.'
                USING ERRCODE = '22023';
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_03_frota_protege_saida_da_os ON public.movimentacoes_estoque;
CREATE TRIGGER trg_03_frota_protege_saida_da_os
    BEFORE INSERT ON public.movimentacoes_estoque
    FOR EACH ROW
    WHEN (NEW.observacao LIKE 'estorno_de:%')
    EXECUTE FUNCTION public.fn_frota_protege_saida_da_os();

-- ── 5. Custo composto e cancelamento na OS ──────────────────────────────────────────────────
-- (substitui a função da migration 20261211120000, acrescentando as parcelas do custo)
CREATE OR REPLACE FUNCTION public.fn_manutencao_frota_normaliza()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
BEGIN
    v_status := public.fn_os_status_canonico(NEW.status);
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Status de ordem de serviço desconhecido: "%". Use: aberta, na oficina, aguardando peças, concluída ou cancelada.', NEW.status
            USING ERRCODE = '22023';
    END IF;
    NEW.status := v_status;

    NEW.tipo := public.fn_os_tipo_canonico(COALESCE(NULLIF(btrim(NEW.tipo), ''), NEW.tipo_manutencao));
    NEW.tipo_manutencao := NEW.tipo;

    IF NEW.maquina_id IS NULL THEN
        RAISE EXCEPTION 'Selecione a máquina ou veículo da ordem de serviço.' USING ERRCODE = '23502';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'A máquina da ordem de serviço não pertence a este cliente.' USING ERRCODE = '23503';
    END IF;
    IF NEW.valor_medidor IS NOT NULL AND NEW.valor_medidor < 0 THEN
        RAISE EXCEPTION 'A leitura do medidor não pode ser negativa.' USING ERRCODE = '22023';
    END IF;

    -- ── custo: três parcelas; o total é sempre a soma ──
    IF TG_OP = 'INSERT' THEN
        NEW.custo_pecas_estoque := 0;   -- nasce sem peças; quem soma é o gatilho dos itens
        IF NEW.custo_pecas_externas IS NULL AND NEW.custo_mao_obra IS NULL THEN
            NEW.custo_pecas_externas := COALESCE(NEW.custo, 0);   -- quem informa só o total
        END IF;
    ELSE
        -- a parcela do estoque só muda pelo gatilho dos itens (comando interno)
        IF pg_trigger_depth() = 1 THEN
            NEW.custo_pecas_estoque := OLD.custo_pecas_estoque;
        END IF;
        -- quem altera só o total: a diferença vai para a parcela de fora
        IF NEW.custo IS DISTINCT FROM OLD.custo
           AND NEW.custo_pecas_externas IS NOT DISTINCT FROM OLD.custo_pecas_externas
           AND NEW.custo_mao_obra IS NOT DISTINCT FROM OLD.custo_mao_obra
           AND NEW.custo_pecas_estoque IS NOT DISTINCT FROM OLD.custo_pecas_estoque THEN
            NEW.custo_pecas_externas := GREATEST(
                COALESCE(NEW.custo, 0) - COALESCE(NEW.custo_mao_obra, 0) - COALESCE(NEW.custo_pecas_estoque, 0), 0);
        END IF;
    END IF;
    NEW.custo_pecas_externas := COALESCE(NEW.custo_pecas_externas, 0);
    NEW.custo_mao_obra := COALESCE(NEW.custo_mao_obra, 0);
    NEW.custo_pecas_estoque := COALESCE(NEW.custo_pecas_estoque, 0);
    IF NEW.custo_pecas_externas < 0 OR NEW.custo_mao_obra < 0 OR COALESCE(NEW.custo, 0) < 0 THEN
        RAISE EXCEPTION 'O custo da ordem de serviço não pode ser negativo.' USING ERRCODE = '22023';
    END IF;
    NEW.custo := NEW.custo_pecas_estoque + NEW.custo_pecas_externas + NEW.custo_mao_obra;

    IF NEW.status = 'completed' THEN
        NEW.data_fim := COALESCE(NEW.data_fim, now());
        IF NEW.data_fim::date < NEW.data_inicio THEN
            RAISE EXCEPTION 'A data de conclusão (%) não pode ser anterior à data de início (%).',
                to_char(NEW.data_fim, 'DD/MM/YYYY'), to_char(NEW.data_inicio, 'DD/MM/YYYY') USING ERRCODE = '22023';
        END IF;
    ELSE
        NEW.data_fim := NULL;   -- OS reaberta ou cancelada não tem data de conclusão
    END IF;
    RETURN NEW;
END;
$function$;

-- Cancelar a OS devolve as peças ao estoque.
CREATE OR REPLACE FUNCTION public.fn_manutencao_frota_cancelada_devolve_pecas()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
        DELETE FROM public.manutencao_frota_itens WHERE manutencao_id = NEW.id;
    END IF;
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS tg_manutencao_frota_cancelada_devolve_pecas ON public.manutencao_frota;
CREATE TRIGGER tg_manutencao_frota_cancelada_devolve_pecas
    AFTER UPDATE OF status ON public.manutencao_frota
    FOR EACH ROW EXECUTE FUNCTION public.fn_manutencao_frota_cancelada_devolve_pecas();

-- ── 6. Gravar OS + peças de uma vez ─────────────────────────────────────────────────────────
-- payload: { id?, tenant_id, fazenda_id?, maquina_id, tipo, descricao, data_inicio, responsavel,
--            status, valor_medidor?, custo_pecas_externas, custo_mao_obra,
--            itens?: [ { id } (peça já lançada que continua) | { produto_id, deposito_id, quantidade } (nova) ] }
-- Sem a chave "itens" as peças não são tocadas. Roda com a permissão de quem chama (RLS vale).
CREATE OR REPLACE FUNCTION public.salvar_manutencao_frota(payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_id uuid := NULLIF(payload->>'id', '')::uuid;
    v_tenant uuid := NULLIF(payload->>'tenant_id', '')::uuid;
    v_item jsonb;
    v_manter uuid[] := ARRAY[]::uuid[];
    v_qtd numeric;
    v_com_itens boolean;
BEGIN
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Cliente (tenant) não informado.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NOT NULL AND v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.manutencao_frota (
            tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, responsavel, status,
            valor_medidor, custo_pecas_externas, custo_mao_obra
        ) VALUES (
            v_tenant, NULLIF(payload->>'fazenda_id', '')::uuid, NULLIF(payload->>'maquina_id', '')::uuid,
            payload->>'tipo', NULLIF(btrim(COALESCE(payload->>'descricao', '')), ''),
            COALESCE(NULLIF(payload->>'data_inicio', '')::date, (timezone('America/Sao_Paulo', now()))::date),
            NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), COALESCE(payload->>'status', 'open'),
            NULLIF(payload->>'valor_medidor', '')::numeric,
            COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0),
            COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0)
        ) RETURNING id INTO v_id;
    ELSIF NOT EXISTS (SELECT 1 FROM public.manutencao_frota o WHERE o.id = v_id AND o.tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada.' USING ERRCODE = '23503';
    END IF;

    v_com_itens := payload ? 'itens' AND jsonb_typeof(payload->'itens') = 'array';

    -- 1º devolve as peças retiradas da lista
    IF v_com_itens THEN
        SELECT COALESCE(array_agg((e->>'id')::uuid), ARRAY[]::uuid[]) INTO v_manter
          FROM jsonb_array_elements(payload->'itens') e
         WHERE NULLIF(e->>'id', '') IS NOT NULL;

        DELETE FROM public.manutencao_frota_itens i
         WHERE i.manutencao_id = v_id AND i.tenant_id = v_tenant AND NOT (i.id = ANY (v_manter));
    END IF;

    -- 2º atualiza a OS (cancelar devolve o que ainda estiver lançado; reabrir libera novas peças)
    IF NULLIF(payload->>'id', '') IS NOT NULL THEN
        UPDATE public.manutencao_frota o
           SET maquina_id = COALESCE(NULLIF(payload->>'maquina_id', '')::uuid, o.maquina_id),
               tipo = COALESCE(payload->>'tipo', o.tipo),
               descricao = CASE WHEN payload ? 'descricao' THEN NULLIF(btrim(COALESCE(payload->>'descricao', '')), '') ELSE o.descricao END,
               data_inicio = COALESCE(NULLIF(payload->>'data_inicio', '')::date, o.data_inicio),
               responsavel = CASE WHEN payload ? 'responsavel' THEN NULLIF(btrim(COALESCE(payload->>'responsavel', '')), '') ELSE o.responsavel END,
               status = COALESCE(payload->>'status', o.status),
               valor_medidor = CASE WHEN payload ? 'valor_medidor' THEN NULLIF(payload->>'valor_medidor', '')::numeric ELSE o.valor_medidor END,
               custo_pecas_externas = CASE WHEN payload ? 'custo_pecas_externas' THEN COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0) ELSE o.custo_pecas_externas END,
               custo_mao_obra = CASE WHEN payload ? 'custo_mao_obra' THEN COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0) ELSE o.custo_mao_obra END
         WHERE o.id = v_id AND o.tenant_id = v_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Ordem de serviço não encontrada ou sem permissão para alterá-la.' USING ERRCODE = '42501';
        END IF;
    END IF;

    -- 3º baixa as peças novas (OS cancelada não recebe peça)
    IF v_com_itens
       AND (SELECT o.status FROM public.manutencao_frota o WHERE o.id = v_id) IS DISTINCT FROM 'cancelled' THEN
        FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'itens') LOOP
            CONTINUE WHEN NULLIF(v_item->>'id', '') IS NOT NULL;
            CONTINUE WHEN NULLIF(v_item->>'produto_id', '') IS NULL;
            v_qtd := NULLIF(v_item->>'quantidade', '')::numeric;
            IF v_qtd IS NULL OR v_qtd <= 0 THEN
                RAISE EXCEPTION 'Informe a quantidade de cada peça (maior que zero).' USING ERRCODE = '22023';
            END IF;
            IF NULLIF(v_item->>'deposito_id', '') IS NULL THEN
                RAISE EXCEPTION 'Informe o depósito (almoxarifado) de onde cada peça sai.' USING ERRCODE = '22023';
            END IF;
            INSERT INTO public.manutencao_frota_itens (tenant_id, manutencao_id, produto_id, deposito_id, quantidade)
            VALUES (v_tenant, v_id, (v_item->>'produto_id')::uuid, (v_item->>'deposito_id')::uuid, v_qtd);
        END LOOP;
    END IF;

    RETURN (SELECT jsonb_build_object('success', true, 'id', o.id, 'custo', o.custo,
                                      'custo_pecas_estoque', o.custo_pecas_estoque)
              FROM public.manutencao_frota o WHERE o.id = v_id);
END;
$function$;

REVOKE ALL ON FUNCTION public.salvar_manutencao_frota(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_manutencao_frota(jsonb) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
