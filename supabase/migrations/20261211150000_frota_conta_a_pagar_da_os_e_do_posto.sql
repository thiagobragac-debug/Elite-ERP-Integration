-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — conta a pagar da ordem de serviço e do abastecimento em posto
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: a oficina terceirizada e o posto apareciam só como custo na Frota. Nada chegava ao
-- Contas a Pagar; o financeiro tinha de redigitar o valor, o fornecedor e o vencimento.
--
-- Regras desta migration:
--   * OS: ao concluir (ou depois), gera-se UM título com o que é devido a terceiros — peças e
--     serviços de fora + mão de obra. As peças do almoxarifado NÃO entram: já foram pagas na
--     compra. O título leva fornecedor, vencimento, categoria "Manutenção de Frota" e o centro
--     de custo "Frota: <máquina>".
--   * Abastecimento em posto "a prazo": gera um título com o valor do abastecimento, categoria
--     "Combustível" e o mesmo centro de custo. "Pago na hora" não gera título.
--   * O documento manda no título enquanto ele estiver em aberto: mudar o valor de fora da OS
--     atualiza o título; cancelar ou excluir a OS (ou excluir o abastecimento) apaga o título.
--   * Título PAGO trava o documento: para alterar valor, cancelar ou excluir, primeiro estorna-se
--     o pagamento no Financeiro.
--   * Quem gera o título é quem tem permissão no documento (Manutenção / Abastecimento). Não é
--     preciso permissão de escrita no Financeiro: o título nasce do documento, como na nota de entrada.
-- Idempotente. Não apaga dados.

-- ── 1. Vínculos ─────────────────────────────────────────────────────────────────────────────
ALTER TABLE public.manutencao_frota
    ADD COLUMN IF NOT EXISTS fornecedor_id uuid REFERENCES public.parceiros(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS conta_pagar_id uuid REFERENCES public.contas_pagar(id) ON DELETE SET NULL;

ALTER TABLE public.abastecimentos
    ADD COLUMN IF NOT EXISTS conta_pagar_id uuid REFERENCES public.contas_pagar(id) ON DELETE SET NULL;

COMMENT ON COLUMN public.manutencao_frota.fornecedor_id IS 'Oficina/fornecedor a quem se deve o valor de fora da OS.';
COMMENT ON COLUMN public.manutencao_frota.conta_pagar_id IS 'Título gerado pela OS (peças e serviços de fora + mão de obra).';
COMMENT ON COLUMN public.abastecimentos.conta_pagar_id IS 'Título gerado pelo abastecimento em posto a prazo.';

CREATE INDEX IF NOT EXISTS idx_manutencao_frota_conta_pagar ON public.manutencao_frota (conta_pagar_id) WHERE conta_pagar_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_abastecimentos_conta_pagar ON public.abastecimentos (conta_pagar_id) WHERE conta_pagar_id IS NOT NULL;

-- ── 2. Apoio interno (só o servidor chama) ──────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_frota_categoria_financeira(p_tenant uuid, p_nome text)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
    SELECT c.id FROM public.categorias_sistema c
     WHERE c.tenant_id = p_tenant AND c.modulo = 'financeiro' AND lower(c.nome) = lower(p_nome)
     ORDER BY c.is_active DESC NULLS LAST, c.id
     LIMIT 1;
$function$;

-- Cria ou atualiza o título de um documento da frota. Título pago não é alterado.
CREATE OR REPLACE FUNCTION public.fn_frota_titulo_grava(
    p_conta_id uuid, p_tenant uuid, p_fazenda uuid, p_fornecedor uuid, p_descricao text,
    p_valor numeric, p_vencimento date, p_metodo text, p_categoria uuid, p_centro text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
    v_id uuid;
    v_forn record;
BEGIN
    IF COALESCE(p_valor, 0) <= 0 THEN
        RAISE EXCEPTION 'Não há valor a pagar a terceiros neste documento.' USING ERRCODE = '22023';
    END IF;
    IF p_vencimento IS NULL THEN
        RAISE EXCEPTION 'Informe a data de vencimento da conta a pagar.' USING ERRCODE = '22023';
    END IF;
    SELECT f.status, COALESCE(NULLIF(btrim(f.fantasia), ''), f.nome) AS nome INTO v_forn
      FROM public.parceiros f WHERE f.id = p_fornecedor AND f.tenant_id = p_tenant;
    IF p_fornecedor IS NULL OR NOT FOUND THEN
        RAISE EXCEPTION 'Informe o fornecedor (oficina ou posto) da conta a pagar.' USING ERRCODE = '22023';
    END IF;
    -- fornecedor bloqueado ou inativo no cadastro não recebe título novo
    IF upper(COALESCE(v_forn.status, 'ATIVO')) <> 'ATIVO' THEN
        RAISE EXCEPTION 'O fornecedor "%" está % no cadastro e não pode receber conta a pagar.', v_forn.nome, lower(v_forn.status)
            USING ERRCODE = '22023';
    END IF;

    IF p_conta_id IS NOT NULL THEN
        SELECT c.status INTO v_status FROM public.contas_pagar c
         WHERE c.id = p_conta_id AND c.tenant_id = p_tenant FOR UPDATE;
        IF FOUND THEN
            IF upper(COALESCE(v_status, '')) = 'PAGO' THEN
                RAISE EXCEPTION 'A conta a pagar deste documento já foi paga. Estorne o pagamento no Financeiro para alterá-la.'
                    USING ERRCODE = '22023';
            END IF;
            UPDATE public.contas_pagar
               SET fornecedor_id = p_fornecedor, descricao = p_descricao, valor_total = round(p_valor, 2),
                   data_vencimento = p_vencimento, metodo_pagamento = COALESCE(p_metodo, metodo_pagamento),
                   categoria_id = COALESCE(p_categoria, categoria_id), centro_custo = p_centro
             WHERE id = p_conta_id AND tenant_id = p_tenant;
            RETURN p_conta_id;
        END IF;
    END IF;

    INSERT INTO public.contas_pagar (
        tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status,
        metodo_pagamento, categoria_id, centro_custo
    ) VALUES (
        p_tenant, p_fazenda, p_fornecedor, p_descricao, round(p_valor, 2), p_vencimento, 'PENDENTE',
        p_metodo, p_categoria, p_centro
    ) RETURNING id INTO v_id;
    RETURN v_id;
END;
$function$;

-- Apaga o título em aberto de um documento; título pago bloqueia (p_acao descreve o que se tentava).
CREATE OR REPLACE FUNCTION public.fn_frota_titulo_remove(p_conta_id uuid, p_tenant uuid, p_acao text, p_so_conferir boolean DEFAULT false)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
BEGIN
    IF p_conta_id IS NULL THEN
        RETURN;
    END IF;
    SELECT c.status INTO v_status FROM public.contas_pagar c WHERE c.id = p_conta_id AND c.tenant_id = p_tenant;
    IF NOT FOUND THEN
        RETURN;
    END IF;
    IF upper(COALESCE(v_status, '')) = 'PAGO' THEN
        RAISE EXCEPTION 'A conta a pagar deste documento já foi paga: estorne o pagamento no Financeiro antes de %.', p_acao
            USING ERRCODE = '22023';
    END IF;
    IF NOT p_so_conferir THEN
        DELETE FROM public.contas_pagar WHERE id = p_conta_id AND tenant_id = p_tenant;
    END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_frota_categoria_financeira(uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_frota_titulo_grava(uuid, uuid, uuid, uuid, text, numeric, date, text, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_frota_titulo_remove(uuid, uuid, text, boolean) FROM PUBLIC, anon, authenticated;

-- ── 3. Ordem de serviço ─────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.gerar_conta_pagar_manutencao(
    p_id uuid, p_tenant_id uuid, p_fornecedor_id uuid, p_vencimento date, p_metodo text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_os record;
    v_maquina text;
    v_valor numeric;
    v_conta uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_manutencao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para gerar conta a pagar de ordem de serviço.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    SELECT o.* INTO v_os FROM public.manutencao_frota o
     WHERE o.id = p_id AND o.tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF v_os.status = 'cancelled' THEN
        RAISE EXCEPTION 'Ordem de serviço cancelada não gera conta a pagar.' USING ERRCODE = '22023';
    END IF;

    v_valor := COALESCE(v_os.custo_pecas_externas, 0) + COALESCE(v_os.custo_mao_obra, 0);
    IF v_valor <= 0 THEN
        RAISE EXCEPTION 'Esta OS não tem peças/serviços de fora nem mão de obra a pagar. (As peças do almoxarifado já foram pagas na compra.)'
            USING ERRCODE = '22023';
    END IF;
    SELECT m.nome INTO v_maquina FROM public.maquinas m WHERE m.id = v_os.maquina_id;

    v_conta := public.fn_frota_titulo_grava(
        v_os.conta_pagar_id, p_tenant_id, v_os.fazenda_id, p_fornecedor_id,
        left('Manutenção ' || v_os.tipo || ' — ' || COALESCE(v_maquina, 'máquina')
             || COALESCE(' — ' || NULLIF(btrim(v_os.descricao), ''), ''), 200),
        v_valor, p_vencimento, NULLIF(btrim(COALESCE(p_metodo, '')), ''),
        public.fn_frota_categoria_financeira(p_tenant_id, 'Manutenção de Frota'),
        'Frota: ' || COALESCE(v_maquina, 'máquina'));

    UPDATE public.manutencao_frota SET fornecedor_id = p_fornecedor_id, conta_pagar_id = v_conta
     WHERE id = p_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object('success', true, 'conta_pagar_id', v_conta, 'valor', round(v_valor, 2));
END;
$function$;

REVOKE ALL ON FUNCTION public.gerar_conta_pagar_manutencao(uuid, uuid, uuid, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.gerar_conta_pagar_manutencao(uuid, uuid, uuid, date, text) TO authenticated, service_role;

-- Concluir a OS e, se pedido, gerar o título — uma operação só.
-- payload: { id, tenant_id, custo_pecas_externas, custo_mao_obra, data_fim, valor_medidor?, responsavel?,
--            conta_pagar?: { fornecedor_id, vencimento, metodo? } }
CREATE OR REPLACE FUNCTION public.concluir_manutencao_frota(payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_id uuid := NULLIF(payload->>'id', '')::uuid;
    v_tenant uuid := NULLIF(payload->>'tenant_id', '')::uuid;
    v_res jsonb := '{}'::jsonb;
BEGIN
    IF v_id IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Ordem de serviço não informada.' USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NOT NULL AND v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    UPDATE public.manutencao_frota o
       SET status = 'completed',
           custo_pecas_externas = CASE WHEN payload ? 'custo_pecas_externas' THEN COALESCE(NULLIF(payload->>'custo_pecas_externas', '')::numeric, 0) ELSE o.custo_pecas_externas END,
           custo_mao_obra = CASE WHEN payload ? 'custo_mao_obra' THEN COALESCE(NULLIF(payload->>'custo_mao_obra', '')::numeric, 0) ELSE o.custo_mao_obra END,
           data_fim = COALESCE(NULLIF(payload->>'data_fim', '')::timestamptz, now()),
           valor_medidor = CASE WHEN payload ? 'valor_medidor' THEN NULLIF(payload->>'valor_medidor', '')::numeric ELSE o.valor_medidor END,
           responsavel = CASE WHEN payload ? 'responsavel' THEN NULLIF(btrim(COALESCE(payload->>'responsavel', '')), '') ELSE o.responsavel END
     WHERE o.id = v_id AND o.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Ordem de serviço não encontrada ou sem permissão para concluí-la.' USING ERRCODE = '42501';
    END IF;

    IF jsonb_typeof(payload->'conta_pagar') = 'object' THEN
        v_res := public.gerar_conta_pagar_manutencao(
            v_id, v_tenant,
            NULLIF(payload->'conta_pagar'->>'fornecedor_id', '')::uuid,
            NULLIF(payload->'conta_pagar'->>'vencimento', '')::date,
            payload->'conta_pagar'->>'metodo');
    END IF;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'conta_pagar_id', v_res->'conta_pagar_id');
END;
$function$;

REVOKE ALL ON FUNCTION public.concluir_manutencao_frota(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.concluir_manutencao_frota(jsonb) TO authenticated, service_role;

-- O documento manda no título em aberto: valor de fora mudou → título acompanha; OS cancelada → título sai.
CREATE OR REPLACE FUNCTION public.fn_manutencao_frota_sincroniza_titulo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_titulo record;
    v_valor numeric;
BEGIN
    IF NEW.conta_pagar_id IS NULL THEN
        RETURN NULL;
    END IF;
    SELECT c.status, c.valor_total INTO v_titulo FROM public.contas_pagar c
     WHERE c.id = NEW.conta_pagar_id AND c.tenant_id = NEW.tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;

    IF NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
        PERFORM public.fn_frota_titulo_remove(NEW.conta_pagar_id, NEW.tenant_id, 'cancelar a ordem de serviço');
        RETURN NULL;
    END IF;

    v_valor := round(COALESCE(NEW.custo_pecas_externas, 0) + COALESCE(NEW.custo_mao_obra, 0), 2);
    IF v_valor IS DISTINCT FROM round(COALESCE(v_titulo.valor_total, 0), 2) THEN
        IF upper(COALESCE(v_titulo.status, '')) = 'PAGO' THEN
            RAISE EXCEPTION 'A conta a pagar desta OS já foi paga (R$ %): estorne o pagamento no Financeiro antes de alterar os valores de fora ou a mão de obra.',
                replace(to_char(v_titulo.valor_total, 'FM9999999990.00'), '.', ',') USING ERRCODE = '22023';
        END IF;
        IF v_valor <= 0 THEN
            PERFORM public.fn_frota_titulo_remove(NEW.conta_pagar_id, NEW.tenant_id, 'zerar os valores da ordem de serviço');
        ELSE
            UPDATE public.contas_pagar SET valor_total = v_valor
             WHERE id = NEW.conta_pagar_id AND tenant_id = NEW.tenant_id;
        END IF;
    END IF;
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS tg_manutencao_frota_sincroniza_titulo ON public.manutencao_frota;
CREATE TRIGGER tg_manutencao_frota_sincroniza_titulo
    AFTER UPDATE OF custo_pecas_externas, custo_mao_obra, custo, status ON public.manutencao_frota
    FOR EACH ROW EXECUTE FUNCTION public.fn_manutencao_frota_sincroniza_titulo();

-- Excluir a OS: título pago bloqueia (antes); título em aberto sai junto (depois).
CREATE OR REPLACE FUNCTION public.fn_frota_documento_confere_titulo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM public.fn_frota_titulo_remove(OLD.conta_pagar_id, OLD.tenant_id, TG_ARGV[0], true);
    RETURN OLD;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_documento_apaga_titulo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM public.fn_frota_titulo_remove(OLD.conta_pagar_id, OLD.tenant_id, TG_ARGV[0], false);
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS tg_manutencao_frota_confere_titulo ON public.manutencao_frota;
CREATE TRIGGER tg_manutencao_frota_confere_titulo
    BEFORE DELETE ON public.manutencao_frota
    FOR EACH ROW WHEN (OLD.conta_pagar_id IS NOT NULL)
    EXECUTE FUNCTION public.fn_frota_documento_confere_titulo('excluir a ordem de serviço');

DROP TRIGGER IF EXISTS tg_manutencao_frota_apaga_titulo ON public.manutencao_frota;
CREATE TRIGGER tg_manutencao_frota_apaga_titulo
    AFTER DELETE ON public.manutencao_frota
    FOR EACH ROW WHEN (OLD.conta_pagar_id IS NOT NULL)
    EXECUTE FUNCTION public.fn_frota_documento_apaga_titulo('excluir a ordem de serviço');

-- ── 4. Abastecimento em posto ───────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.gerar_conta_pagar_abastecimento(
    p_id uuid, p_tenant_id uuid, p_vencimento date, p_metodo text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_ab record;
    v_maquina text;
    v_conta uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para gerar conta a pagar de abastecimento.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.is_saas_admin() THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;

    SELECT a.* INTO v_ab FROM public.abastecimentos a
     WHERE a.id = p_id AND a.tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Abastecimento não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF COALESCE(v_ab.is_interno, TRUE) THEN
        RAISE EXCEPTION 'Abastecimento na bomba interna não gera conta a pagar: o combustível já foi pago na compra.' USING ERRCODE = '22023';
    END IF;
    IF v_ab.fornecedor_id IS NULL THEN
        RAISE EXCEPTION 'Informe o posto (fornecedor) do abastecimento para gerar a conta a pagar.' USING ERRCODE = '22023';
    END IF;
    SELECT m.nome INTO v_maquina FROM public.maquinas m WHERE m.id = v_ab.maquina_id;

    v_conta := public.fn_frota_titulo_grava(
        v_ab.conta_pagar_id, p_tenant_id, v_ab.fazenda_id, v_ab.fornecedor_id,
        left('Abastecimento — ' || COALESCE(v_maquina, 'máquina') || ' — '
             || public.fn_frota_num(v_ab.litros) || ' L'
             || COALESCE(' de ' || NULLIF(btrim(v_ab.tipo_combustivel), ''), '')
             || COALESCE(' — recibo ' || NULLIF(btrim(v_ab.numero_recibo), ''), ''), 200),
        v_ab.valor_total, p_vencimento, NULLIF(btrim(COALESCE(p_metodo, '')), ''),
        public.fn_frota_categoria_financeira(p_tenant_id, 'Combustível'),
        'Frota: ' || COALESCE(v_maquina, 'máquina'));

    UPDATE public.abastecimentos SET conta_pagar_id = v_conta WHERE id = p_id AND tenant_id = p_tenant_id;

    RETURN jsonb_build_object('success', true, 'conta_pagar_id', v_conta, 'valor', round(COALESCE(v_ab.valor_total, 0), 2));
END;
$function$;

REVOKE ALL ON FUNCTION public.gerar_conta_pagar_abastecimento(uuid, uuid, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.gerar_conta_pagar_abastecimento(uuid, uuid, date, text) TO authenticated, service_role;

-- Abastecimento a prazo: registra (função do Estoque, intocada) e gera o título na mesma transação.
-- payload = o de registrar_abastecimento + conta_pagar: { vencimento, metodo? }
CREATE OR REPLACE FUNCTION public.registrar_abastecimento_com_titulo(payload jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_res jsonb;
    v_titulo jsonb;
BEGIN
    v_res := public.registrar_abastecimento(payload - 'conta_pagar');
    IF COALESCE((v_res->>'success')::boolean, false) IS NOT TRUE THEN
        RAISE EXCEPTION '%', COALESCE(v_res->>'error', 'Erro ao registrar abastecimento');
    END IF;
    IF jsonb_typeof(payload->'conta_pagar') = 'object' THEN
        v_titulo := public.gerar_conta_pagar_abastecimento(
            (v_res->>'id')::uuid, (payload->>'tenant_id')::uuid,
            NULLIF(payload->'conta_pagar'->>'vencimento', '')::date,
            payload->'conta_pagar'->>'metodo');
        v_res := v_res || jsonb_build_object('conta_pagar_id', v_titulo->'conta_pagar_id');
    END IF;
    RETURN v_res;
END;
$function$;

REVOKE ALL ON FUNCTION public.registrar_abastecimento_com_titulo(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_abastecimento_com_titulo(jsonb) TO authenticated, service_role;

-- Posto trocado na edição → o título em aberto acompanha.
CREATE OR REPLACE FUNCTION public.fn_abastecimento_sincroniza_titulo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
BEGIN
    IF NEW.conta_pagar_id IS NULL
       OR (NEW.fornecedor_id IS NOT DISTINCT FROM OLD.fornecedor_id AND NEW.valor_total IS NOT DISTINCT FROM OLD.valor_total) THEN
        RETURN NULL;
    END IF;
    SELECT c.status INTO v_status FROM public.contas_pagar c
     WHERE c.id = NEW.conta_pagar_id AND c.tenant_id = NEW.tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RETURN NULL;
    END IF;
    IF upper(COALESCE(v_status, '')) = 'PAGO' THEN
        RAISE EXCEPTION 'A conta a pagar deste abastecimento já foi paga: estorne o pagamento no Financeiro antes de trocar o posto ou o valor.'
            USING ERRCODE = '22023';
    END IF;
    IF NEW.fornecedor_id IS NULL THEN
        RAISE EXCEPTION 'Este abastecimento tem conta a pagar: o posto (fornecedor) não pode ficar em branco.' USING ERRCODE = '22023';
    END IF;
    UPDATE public.contas_pagar
       SET fornecedor_id = NEW.fornecedor_id, valor_total = round(COALESCE(NEW.valor_total, 0), 2)
     WHERE id = NEW.conta_pagar_id AND tenant_id = NEW.tenant_id;
    RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS tg_abastecimento_sincroniza_titulo ON public.abastecimentos;
CREATE TRIGGER tg_abastecimento_sincroniza_titulo
    AFTER UPDATE OF fornecedor_id, valor_total ON public.abastecimentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_abastecimento_sincroniza_titulo();

DROP TRIGGER IF EXISTS tg_abastecimento_confere_titulo ON public.abastecimentos;
CREATE TRIGGER tg_abastecimento_confere_titulo
    BEFORE DELETE ON public.abastecimentos
    FOR EACH ROW WHEN (OLD.conta_pagar_id IS NOT NULL)
    EXECUTE FUNCTION public.fn_frota_documento_confere_titulo('excluir o abastecimento');

DROP TRIGGER IF EXISTS tg_abastecimento_apaga_titulo ON public.abastecimentos;
CREATE TRIGGER tg_abastecimento_apaga_titulo
    AFTER DELETE ON public.abastecimentos
    FOR EACH ROW WHEN (OLD.conta_pagar_id IS NOT NULL)
    EXECUTE FUNCTION public.fn_frota_documento_apaga_titulo('excluir o abastecimento');

NOTIFY pgrst, 'reload schema';
