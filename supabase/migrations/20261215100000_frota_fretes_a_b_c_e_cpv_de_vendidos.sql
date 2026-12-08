-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — FRETES (A compra/venda de animais · B caminhão próprio · C serviço a terceiros)
--         e CUSTO DOS ANIMAIS VENDIDOS (CPV do maquinário e do frete)
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Um único cadastro de frete, quatro tipos:
--   COMPRA    (A) frete dos animais comprados            -> custo do animal (lote)
--   VENDA     (A) frete dos animais vendidos             -> despesa de venda (não vai para o rebanho que fica)
--   INTERNO   (B) caminhão próprio movimentando animais/insumos dentro da operação -> custo do lote
--   PRESTACAO (C) caminhão próprio prestando serviço a terceiro -> receita (conta a receber) x custo = margem
--
-- De onde vem o custo de cada frete (os dois podem coexistir):
--   * Caminhão próprio (maquina_id + uso em km/h): vira um apontamento de uso com o custo da
--     máquina congelado no dia — o mesmo que já alimenta o rateio por cabeça-dia. Não há soma dupla:
--     o apontamento é o único lugar onde esse custo existe.
--   * Transportadora de fora (valor_terceiro): custo em dinheiro. Se houver vencimento, gera a
--     conta a pagar (categoria "Frete"). Rateado entre os animais do lote presentes na data
--     (COMPRA e INTERNO). VENDA fica fora do custo do rebanho.
--   * PRESTACAO tem receita (valor_cobrado + cliente); com vencimento, gera a conta a receber.
--
-- CPV dos vendidos (regra aprovada): animal que sai por venda ou abate leva consigo o que
-- consumiu de maquinário e frete; esse custo fica CONGELADO no mês da baixa (vw_frota_cpv_vendidos)
-- e não pesa no custo por @ do rebanho que continua.
--
-- Escrita só pelas funções frota_frete_salvar / frota_frete_excluir (uma transação: frete,
-- apontamento e títulos). Idempotente. Não apaga dados.

-- ── 1. Tabela ────────────────────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.frota_fretes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid REFERENCES public.fazendas(id),
    tipo text NOT NULL CHECK (tipo IN ('COMPRA', 'VENDA', 'INTERNO', 'PRESTACAO')),
    data date NOT NULL DEFAULT ((timezone('America/Sao_Paulo', now()))::date),
    origem text,
    destino text,
    lote_id uuid REFERENCES public.lotes(id) ON DELETE SET NULL,
    cabecas integer CHECK (cabecas IS NULL OR cabecas > 0),
    peso_kg numeric CHECK (peso_kg IS NULL OR peso_kg > 0),
    -- caminhão próprio
    maquina_id uuid REFERENCES public.maquinas(id) ON DELETE SET NULL,
    uso numeric CHECK (uso IS NULL OR uso > 0),
    operador text,
    apontamento_id uuid REFERENCES public.frota_apontamentos(id) ON DELETE SET NULL,
    -- transportadora de fora (custo)
    transportadora_id uuid REFERENCES public.parceiros(id) ON DELETE SET NULL,
    valor_terceiro numeric NOT NULL DEFAULT 0 CHECK (valor_terceiro >= 0),
    conta_pagar_id uuid REFERENCES public.contas_pagar(id) ON DELETE SET NULL,
    -- prestação de serviço (receita)
    cliente_id uuid REFERENCES public.parceiros(id) ON DELETE SET NULL,
    valor_cobrado numeric NOT NULL DEFAULT 0 CHECK (valor_cobrado >= 0),
    conta_receber_id uuid REFERENCES public.contas_receber(id) ON DELETE SET NULL,
    observacao text,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);

CREATE INDEX IF NOT EXISTS idx_frota_fretes_tenant_data ON public.frota_fretes (tenant_id, data DESC);
CREATE INDEX IF NOT EXISTS idx_frota_fretes_lote ON public.frota_fretes (lote_id) WHERE lote_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_frota_fretes_apontamento ON public.frota_fretes (apontamento_id) WHERE apontamento_id IS NOT NULL;

COMMENT ON TABLE public.frota_fretes IS 'Fretes da frota: COMPRA/VENDA de animais, INTERNO (caminhão próprio) e PRESTACAO a terceiros. Escrita só por frota_frete_salvar/excluir.';

ALTER TABLE public.frota_fretes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS frota_fretes_select ON public.frota_fretes;
CREATE POLICY frota_fretes_select ON public.frota_fretes FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

REVOKE INSERT, UPDATE, DELETE ON public.frota_fretes FROM authenticated, anon;
GRANT SELECT ON public.frota_fretes TO authenticated;
GRANT ALL ON public.frota_fretes TO service_role;

DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_fretes;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_fretes
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- ── 2. Conta a receber (só o servidor chama) ────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_frota_recebivel_grava(
    p_conta_id uuid, p_tenant uuid, p_fazenda uuid, p_cliente uuid, p_descricao text,
    p_valor numeric, p_vencimento date, p_categoria uuid, p_centro text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
    v_id uuid;
    v_cli record;
BEGIN
    IF COALESCE(p_valor, 0) <= 0 THEN
        RAISE EXCEPTION 'Não há valor a receber neste frete.' USING ERRCODE = '22023';
    END IF;
    IF p_vencimento IS NULL THEN
        RAISE EXCEPTION 'Informe a data de vencimento da conta a receber.' USING ERRCODE = '22023';
    END IF;
    SELECT c.status, COALESCE(NULLIF(btrim(c.fantasia), ''), c.nome) AS nome INTO v_cli
      FROM public.parceiros c WHERE c.id = p_cliente AND c.tenant_id = p_tenant;
    IF p_cliente IS NULL OR NOT FOUND THEN
        RAISE EXCEPTION 'Informe o cliente do frete.' USING ERRCODE = '22023';
    END IF;
    IF upper(COALESCE(v_cli.status, 'ATIVO')) <> 'ATIVO' THEN
        RAISE EXCEPTION 'O cliente "%" está % no cadastro e não pode receber cobrança nova.', v_cli.nome, lower(v_cli.status)
            USING ERRCODE = '22023';
    END IF;

    IF p_conta_id IS NOT NULL THEN
        SELECT c.status INTO v_status FROM public.contas_receber c
         WHERE c.id = p_conta_id AND c.tenant_id = p_tenant FOR UPDATE;
        IF FOUND THEN
            IF upper(COALESCE(v_status, '')) = 'RECEBIDO' THEN
                RAISE EXCEPTION 'A conta a receber deste frete já foi recebida. Estorne o recebimento no Financeiro para alterá-la.'
                    USING ERRCODE = '22023';
            END IF;
            UPDATE public.contas_receber
               SET cliente_id = p_cliente, descricao = p_descricao, valor_total = round(p_valor, 2),
                   data_vencimento = p_vencimento, categoria_id = COALESCE(p_categoria, categoria_id), centro_custo = p_centro
             WHERE id = p_conta_id AND tenant_id = p_tenant;
            RETURN p_conta_id;
        END IF;
    END IF;

    INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, descricao, valor_total, data_vencimento, status, categoria_id, centro_custo)
    VALUES (p_tenant, p_fazenda, p_cliente, p_descricao, round(p_valor, 2), p_vencimento, 'PENDENTE', p_categoria, p_centro)
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_frota_recebivel_remove(p_conta_id uuid, p_tenant uuid, p_acao text)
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
    SELECT c.status INTO v_status FROM public.contas_receber c WHERE c.id = p_conta_id AND c.tenant_id = p_tenant;
    IF NOT FOUND THEN
        RETURN;
    END IF;
    IF upper(COALESCE(v_status, '')) = 'RECEBIDO' THEN
        RAISE EXCEPTION 'A conta a receber deste frete já foi recebida: estorne o recebimento no Financeiro antes de %.', p_acao
            USING ERRCODE = '22023';
    END IF;
    DELETE FROM public.contas_receber WHERE id = p_conta_id AND tenant_id = p_tenant;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_frota_recebivel_grava(uuid, uuid, uuid, uuid, text, numeric, date, uuid, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.fn_frota_recebivel_remove(uuid, uuid, text) FROM PUBLIC, anon, authenticated;

-- ── 3. Salvar / excluir (uma transação) ─────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.frota_frete_salvar(p jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_auth_tenant();
    v_id uuid := NULLIF(p->>'id', '')::uuid;
    v_old public.frota_fretes%ROWTYPE;
    v_tipo text := upper(btrim(COALESCE(p->>'tipo', '')));
    v_data date := COALESCE(NULLIF(p->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
    v_origem text := NULLIF(btrim(COALESCE(p->>'origem', '')), '');
    v_destino text := NULLIF(btrim(COALESCE(p->>'destino', '')), '');
    v_lote uuid := NULLIF(p->>'lote_id', '')::uuid;
    v_cabecas integer := NULLIF(p->>'cabecas', '')::integer;
    v_peso numeric := NULLIF(p->>'peso_kg', '')::numeric;
    v_maq uuid := NULLIF(p->>'maquina_id', '')::uuid;
    v_uso numeric := NULLIF(p->>'uso', '')::numeric;
    v_oper text := NULLIF(btrim(COALESCE(p->>'operador', '')), '');
    v_transp uuid := NULLIF(p->>'transportadora_id', '')::uuid;
    v_terc numeric := COALESCE(NULLIF(p->>'valor_terceiro', '')::numeric, 0);
    v_venc_pag date := NULLIF(p->>'vencimento_pagar', '')::date;
    v_metodo text := NULLIF(btrim(COALESCE(p->>'metodo_pagamento', '')), '');
    v_cli uuid := NULLIF(p->>'cliente_id', '')::uuid;
    v_cobr numeric := COALESCE(NULLIF(p->>'valor_cobrado', '')::numeric, 0);
    v_venc_rec date := NULLIF(p->>'vencimento_receber', '')::date;
    v_obs text := NULLIF(btrim(COALESCE(p->>'observacao', '')), '');
    v_fazenda uuid;
    v_apont uuid;
    v_conta_pag uuid;
    v_conta_rec uuid;
    v_rotulo text;
    v_desc text;
    v_centro text;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
BEGIN
    IF v_t IS NULL OR NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Seu perfil não tem permissão para lançar fretes.' USING ERRCODE = '42501';
    END IF;
    IF v_tipo NOT IN ('COMPRA', 'VENDA', 'INTERNO', 'PRESTACAO') THEN
        RAISE EXCEPTION 'Escolha o tipo do frete (compra, venda, interno ou prestação a terceiros).' USING ERRCODE = '22023';
    END IF;
    IF v_data > v_hoje + 1 THEN
        RAISE EXCEPTION 'A data do frete (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF v_origem IS NULL OR v_destino IS NULL THEN
        RAISE EXCEPTION 'Informe a origem e o destino do frete.' USING ERRCODE = '22023';
    END IF;
    IF v_terc < 0 OR v_cobr < 0 THEN
        RAISE EXCEPTION 'Valores do frete não podem ser negativos.' USING ERRCODE = '22023';
    END IF;

    IF v_id IS NOT NULL THEN
        SELECT * INTO v_old FROM public.frota_fretes WHERE id = v_id AND tenant_id = v_t FOR UPDATE;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Frete não encontrado.' USING ERRCODE = 'P0002';
        END IF;
        IF v_old.tipo <> v_tipo THEN
            RAISE EXCEPTION 'O frete não muda de tipo: exclua e lance de novo.' USING ERRCODE = '22023';
        END IF;
    END IF;

    -- fonte de custo / receita por tipo
    IF v_maq IS NULL AND v_terc <= 0 THEN
        RAISE EXCEPTION 'Informe o custo do frete: caminhão próprio (máquina e uso) ou valor da transportadora.' USING ERRCODE = '22023';
    END IF;
    IF v_maq IS NOT NULL AND COALESCE(v_uso, 0) <= 0 THEN
        RAISE EXCEPTION 'Informe o uso do caminhão (km ou horas) neste frete.' USING ERRCODE = '22023';
    END IF;
    IF v_maq IS NULL AND v_uso IS NOT NULL THEN
        RAISE EXCEPTION 'Selecione o caminhão do uso informado.' USING ERRCODE = '22023';
    END IF;
    IF v_terc > 0 AND v_transp IS NULL AND v_venc_pag IS NOT NULL THEN
        RAISE EXCEPTION 'Informe a transportadora para gerar a conta a pagar.' USING ERRCODE = '22023';
    END IF;
    IF v_tipo = 'PRESTACAO' THEN
        IF v_maq IS NULL THEN
            RAISE EXCEPTION 'Prestação de serviço usa caminhão próprio: selecione a máquina.' USING ERRCODE = '22023';
        END IF;
        IF v_cobr <= 0 OR v_cli IS NULL THEN
            RAISE EXCEPTION 'Informe o cliente e o valor cobrado pelo frete.' USING ERRCODE = '22023';
        END IF;
        v_lote := NULL;
    ELSE
        IF v_cobr > 0 OR v_cli IS NOT NULL THEN
            RAISE EXCEPTION 'Só a prestação de serviço a terceiros tem valor cobrado e cliente.' USING ERRCODE = '22023';
        END IF;
    END IF;
    IF v_lote IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.lotes l WHERE l.id = v_lote AND l.tenant_id = v_t) THEN
        RAISE EXCEPTION 'Lote inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF v_transp IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.parceiros x WHERE x.id = v_transp AND x.tenant_id = v_t) THEN
        RAISE EXCEPTION 'Transportadora inválida para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF v_maq IS NOT NULL THEN
        SELECT m.fazenda_id INTO v_fazenda FROM public.maquinas m WHERE m.id = v_maq AND m.tenant_id = v_t;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Caminhão inválido para este cliente.' USING ERRCODE = '23503';
        END IF;
    END IF;
    IF v_fazenda IS NULL AND v_lote IS NOT NULL THEN
        SELECT l.fazenda_id INTO v_fazenda FROM public.lotes l WHERE l.id = v_lote;
    END IF;

    v_rotulo := CASE v_tipo WHEN 'COMPRA' THEN 'compra de animais' WHEN 'VENDA' THEN 'venda de animais'
                            WHEN 'INTERNO' THEN 'interno' ELSE 'prestação a terceiros' END;
    v_desc := 'Frete (' || v_rotulo || '): ' || v_origem || ' → ' || v_destino;
    v_centro := 'Frota: frete';

    -- apontamento do caminhão próprio (custo congelado no dia, rateado por cabeça-dia)
    IF v_maq IS NOT NULL THEN
        IF v_id IS NOT NULL AND v_old.apontamento_id IS NOT NULL
           AND EXISTS (SELECT 1 FROM public.frota_apontamentos a WHERE a.id = v_old.apontamento_id) THEN
            IF v_old.maquina_id IS DISTINCT FROM v_maq THEN
                PERFORM set_config('frota.frete_apagando', 'on', true);
                DELETE FROM public.frota_apontamentos WHERE id = v_old.apontamento_id;
                v_apont := NULL;
            ELSE
                UPDATE public.frota_apontamentos
                   SET data = v_data, uso = v_uso, atividade = v_desc, lote_id = v_lote, operador = v_oper
                 WHERE id = v_old.apontamento_id;
                v_apont := v_old.apontamento_id;
            END IF;
        END IF;
        IF v_apont IS NULL THEN
            INSERT INTO public.frota_apontamentos (tenant_id, maquina_id, data, uso, atividade, lote_id, operador, observacao)
            VALUES (v_t, v_maq, v_data, v_uso, v_desc, v_lote, v_oper, 'Gerado pelo frete')
            RETURNING id INTO v_apont;
        END IF;
    ELSIF v_id IS NOT NULL AND v_old.apontamento_id IS NOT NULL THEN
        PERFORM set_config('frota.frete_apagando', 'on', true);
        DELETE FROM public.frota_apontamentos WHERE id = v_old.apontamento_id;
    END IF;

    -- conta a pagar da transportadora
    v_conta_pag := CASE WHEN v_id IS NOT NULL THEN v_old.conta_pagar_id END;
    IF v_terc > 0 AND v_venc_pag IS NOT NULL THEN
        v_conta_pag := public.fn_frota_titulo_grava(v_conta_pag, v_t, v_fazenda, v_transp, v_desc, v_terc, v_venc_pag,
                                                    v_metodo, public.fn_frota_categoria_financeira(v_t, 'Frete'), v_centro);
    ELSIF v_conta_pag IS NOT NULL THEN
        PERFORM public.fn_frota_titulo_remove(v_conta_pag, v_t, 'tirar o valor de transportadora deste frete');
        v_conta_pag := NULL;
    END IF;

    -- conta a receber (prestação a terceiros)
    v_conta_rec := CASE WHEN v_id IS NOT NULL THEN v_old.conta_receber_id END;
    IF v_tipo = 'PRESTACAO' AND v_venc_rec IS NOT NULL THEN
        v_conta_rec := public.fn_frota_recebivel_grava(v_conta_rec, v_t, v_fazenda, v_cli, v_desc, v_cobr, v_venc_rec,
                                                       public.fn_frota_categoria_financeira(v_t, 'Frete'), v_centro);
    ELSIF v_conta_rec IS NOT NULL THEN
        PERFORM public.fn_frota_recebivel_remove(v_conta_rec, v_t, 'tirar a cobrança deste frete');
        v_conta_rec := NULL;
    END IF;

    IF v_id IS NULL THEN
        INSERT INTO public.frota_fretes (tenant_id, fazenda_id, tipo, data, origem, destino, lote_id, cabecas, peso_kg,
                                         maquina_id, uso, operador, apontamento_id, transportadora_id, valor_terceiro,
                                         conta_pagar_id, cliente_id, valor_cobrado, conta_receber_id, observacao)
        VALUES (v_t, v_fazenda, v_tipo, v_data, v_origem, v_destino, v_lote, v_cabecas, v_peso,
                v_maq, v_uso, v_oper, v_apont, v_transp, v_terc,
                v_conta_pag, v_cli, v_cobr, v_conta_rec, v_obs)
        RETURNING id INTO v_id;
    ELSE
        UPDATE public.frota_fretes
           SET fazenda_id = v_fazenda, data = v_data, origem = v_origem, destino = v_destino, lote_id = v_lote,
               cabecas = v_cabecas, peso_kg = v_peso, maquina_id = v_maq, uso = v_uso, operador = v_oper,
               apontamento_id = v_apont, transportadora_id = v_transp, valor_terceiro = v_terc,
               conta_pagar_id = v_conta_pag, cliente_id = v_cli, valor_cobrado = v_cobr,
               conta_receber_id = v_conta_rec, observacao = v_obs
         WHERE id = v_id AND tenant_id = v_t;
    END IF;
    RETURN v_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.frota_frete_excluir(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_auth_tenant();
    v_f public.frota_fretes%ROWTYPE;
BEGIN
    IF v_t IS NULL OR NOT public.fn_pode_modulo('frota', 'delete') THEN
        RAISE EXCEPTION 'Seu perfil não tem permissão para excluir fretes.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_f FROM public.frota_fretes WHERE id = p_id AND tenant_id = v_t FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Frete não encontrado.' USING ERRCODE = 'P0002';
    END IF;
    -- confere os dois títulos antes de apagar qualquer coisa (pago/recebido trava)
    PERFORM public.fn_frota_titulo_remove(v_f.conta_pagar_id, v_t, 'excluir este frete', true);
    IF v_f.conta_receber_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.contas_receber c WHERE c.id = v_f.conta_receber_id AND c.tenant_id = v_t AND upper(COALESCE(c.status, '')) = 'RECEBIDO') THEN
        RAISE EXCEPTION 'A conta a receber deste frete já foi recebida: estorne o recebimento no Financeiro antes de excluir este frete.'
            USING ERRCODE = '22023';
    END IF;
    DELETE FROM public.frota_fretes WHERE id = p_id AND tenant_id = v_t;
    PERFORM public.fn_frota_titulo_remove(v_f.conta_pagar_id, v_t, 'excluir este frete');
    PERFORM public.fn_frota_recebivel_remove(v_f.conta_receber_id, v_t, 'excluir este frete');
    IF v_f.apontamento_id IS NOT NULL THEN
        DELETE FROM public.frota_apontamentos WHERE id = v_f.apontamento_id AND tenant_id = v_t;
    END IF;
END;
$function$;

REVOKE ALL ON FUNCTION public.frota_frete_salvar(jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.frota_frete_excluir(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.frota_frete_salvar(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.frota_frete_excluir(uuid) TO authenticated;

-- Frete com título pago ou apontamento excluído por fora não fica órfão: o apontamento do frete
-- só se apaga pelo próprio frete.
CREATE OR REPLACE FUNCTION public.fn_frota_apontamento_do_frete_protege()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF EXISTS (SELECT 1 FROM public.frota_fretes f WHERE f.apontamento_id = OLD.id) THEN
        -- as funções de frete apagam o frete antes ou limpam o vínculo; aqui só barra a exclusão direta
        IF current_setting('frota.frete_apagando', true) IS DISTINCT FROM 'on' THEN
            RAISE EXCEPTION 'Este apontamento foi gerado por um frete. Altere ou exclua o frete.' USING ERRCODE = '23503';
        END IF;
    END IF;
    RETURN OLD;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_apontamento_do_frete_protege ON public.frota_apontamentos;
CREATE TRIGGER tg_frota_apontamento_do_frete_protege BEFORE DELETE ON public.frota_apontamentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_apontamento_do_frete_protege();

-- ── 4. Visões ────────────────────────────────────────────────────────────────────────────────
-- Lista com custo e margem
CREATE OR REPLACE VIEW public.vw_frota_fretes
WITH (security_invoker = true) AS
SELECT f.id, f.tenant_id, f.fazenda_id, f.tipo, f.data, f.origem, f.destino, f.lote_id, l.nome AS lote_nome,
       f.cabecas, f.peso_kg, f.maquina_id, m.nome AS maquina_nome, f.uso, f.operador,
       f.transportadora_id, COALESCE(NULLIF(btrim(t.fantasia), ''), t.nome) AS transportadora_nome,
       f.valor_terceiro,
       COALESCE(a.custo_total, 0) AS custo_proprio,
       f.valor_terceiro + COALESCE(a.custo_total, 0) AS custo_total,
       f.cliente_id, COALESCE(NULLIF(btrim(c.fantasia), ''), c.nome) AS cliente_nome,
       f.valor_cobrado,
       CASE WHEN f.tipo = 'PRESTACAO' THEN f.valor_cobrado - (f.valor_terceiro + COALESCE(a.custo_total, 0)) END AS margem,
       CASE WHEN f.cabecas > 0 THEN round((f.valor_terceiro + COALESCE(a.custo_total, 0)) / f.cabecas, 2) END AS custo_por_cabeca,
       f.conta_pagar_id, f.conta_receber_id, f.apontamento_id, f.observacao, f.created_at
  FROM public.frota_fretes f
  LEFT JOIN public.frota_apontamentos a ON a.id = f.apontamento_id
  LEFT JOIN public.maquinas m ON m.id = f.maquina_id
  LEFT JOIN public.lotes l ON l.id = f.lote_id
  LEFT JOIN public.parceiros t ON t.id = f.transportadora_id
  LEFT JOIN public.parceiros c ON c.id = f.cliente_id;
GRANT SELECT ON public.vw_frota_fretes TO authenticated, service_role;

-- Presença de cada animal em cada lote (mesma regra do rateio de maquinário)
CREATE OR REPLACE VIEW public.vw_frota_estadias_lote
WITH (security_invoker = true) AS
WITH ev_in AS (
    SELECT h.animal_id, h.lote_destino_id AS lote_id,
           (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS ini
      FROM public.historico_movimentacao_animal h WHERE h.lote_destino_id IS NOT NULL
),
ev_out AS (
    SELECT h.animal_id, h.lote_origem_id AS lote_id,
           (h.data_movimentacao AT TIME ZONE 'America/Sao_Paulo')::date AS d
      FROM public.historico_movimentacao_animal h WHERE h.lote_origem_id IS NOT NULL
)
SELECT a.tenant_id, a.id AS animal_id, e.lote_id, e.ini,
       COALESCE(
           (SELECT MIN(o.d) FROM ev_out o WHERE o.animal_id = e.animal_id AND o.lote_id = e.lote_id AND o.d >= e.ini),
           CASE WHEN a.lote_id = e.lote_id
                THEN COALESCE(a.baixa_data::date, (timezone('America/Sao_Paulo', now()))::date)
                ELSE COALESCE(a.baixa_data::date, e.ini) END
       ) AS fim
  FROM ev_in e JOIN public.animais a ON a.id = e.animal_id WHERE a.deleted_at IS NULL
UNION ALL
SELECT a.tenant_id, a.id, o.lote_id, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date, o.d
  FROM ev_out o JOIN public.animais a ON a.id = o.animal_id
 WHERE a.deleted_at IS NULL
   AND NOT EXISTS (SELECT 1 FROM ev_in e WHERE e.animal_id = o.animal_id AND e.lote_id = o.lote_id AND e.ini <= o.d)
UNION ALL
SELECT a.tenant_id, a.id, a.lote_id, (a.created_at AT TIME ZONE 'America/Sao_Paulo')::date,
       COALESCE(a.baixa_data::date, (timezone('America/Sao_Paulo', now()))::date)
  FROM public.animais a
 WHERE a.deleted_at IS NULL AND a.lote_id IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM ev_in e WHERE e.animal_id = a.id AND e.lote_id = a.lote_id);
GRANT SELECT ON public.vw_frota_estadias_lote TO authenticated, service_role;

-- Frete de transportadora (COMPRA e INTERNO) rateado por cabeça-dia entre os animais do lote.
-- O caminhão próprio NÃO entra aqui: já está em vw_frota_maquinario_animal (via apontamento).
CREATE OR REPLACE VIEW public.vw_frota_frete_animal
WITH (security_invoker = true) AS
WITH base AS (
    SELECT f.id AS frete_id, f.tenant_id, f.lote_id, f.valor_terceiro
      FROM public.frota_fretes f
     WHERE f.tipo IN ('COMPRA', 'INTERNO') AND f.lote_id IS NOT NULL AND f.valor_terceiro > 0
),
presenca AS (
    SELECT DISTINCT b.frete_id, b.tenant_id, b.lote_id, b.valor_terceiro, es.animal_id
      FROM base b
      JOIN public.frota_fretes f ON f.id = b.frete_id
      JOIN public.vw_frota_estadias_lote es ON es.lote_id = b.lote_id AND es.tenant_id = b.tenant_id
                                          AND f.data BETWEEN es.ini AND es.fim
)
SELECT p.tenant_id, p.animal_id, p.lote_id, p.frete_id,
       p.valor_terceiro / count(*) OVER (PARTITION BY p.frete_id) AS custo_rateado
  FROM presenca p
UNION ALL
SELECT b.tenant_id, a.id, b.lote_id, b.frete_id,
       b.valor_terceiro / count(*) OVER (PARTITION BY b.frete_id)
  FROM base b
  JOIN public.animais a ON a.lote_id = b.lote_id AND a.tenant_id = b.tenant_id
                       AND a.deleted_at IS NULL AND UPPER(a.status) IN ('ATIVO', 'QUARENTENA')
 WHERE NOT EXISTS (SELECT 1 FROM presenca p WHERE p.frete_id = b.frete_id);
GRANT SELECT ON public.vw_frota_frete_animal TO authenticated, service_role;

-- CPV do maquinário e do frete dos animais vendidos/abatidos, congelado no mês da baixa.
-- Frete de VENDA entra como despesa de venda no mês do frete.
CREATE OR REPLACE VIEW public.vw_frota_cpv_vendidos
WITH (security_invoker = true) AS
WITH baixados AS (
    SELECT a.id AS animal_id, a.tenant_id, date_trunc('month', a.baixa_data::date)::date AS mes
      FROM public.animais a
     WHERE a.deleted_at IS NULL AND a.baixa_data IS NOT NULL AND UPPER(a.status) IN ('VENDIDO', 'ABATIDO')
),
animais_mes AS (
    SELECT b.tenant_id, b.mes, count(*) AS animais,
           COALESCE(sum((SELECT sum(v.custo_rateado) FROM public.vw_frota_maquinario_animal v WHERE v.animal_id = b.animal_id)), 0) AS maquinario,
           COALESCE(sum((SELECT sum(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.animal_id = b.animal_id)), 0) AS frete_do_animal
      FROM baixados b GROUP BY b.tenant_id, b.mes
),
venda_mes AS (
    SELECT f.tenant_id, date_trunc('month', f.data)::date AS mes, sum(f.valor_terceiro) AS frete_venda_terceiro
      FROM public.frota_fretes f WHERE f.tipo = 'VENDA' GROUP BY 1, 2
)
SELECT COALESCE(a.tenant_id, v.tenant_id) AS tenant_id, COALESCE(a.mes, v.mes) AS mes,
       COALESCE(a.animais, 0) AS animais_baixados,
       round(COALESCE(a.maquinario, 0), 2) AS maquinario_vendidos,
       round(COALESCE(a.frete_do_animal, 0), 2) AS frete_compra_interno_vendidos,
       round(COALESCE(v.frete_venda_terceiro, 0), 2) AS despesa_frete_venda,
       round(COALESCE(a.maquinario, 0) + COALESCE(a.frete_do_animal, 0) + COALESCE(v.frete_venda_terceiro, 0), 2) AS cpv_total
  FROM animais_mes a
  FULL JOIN venda_mes v ON v.tenant_id = a.tenant_id AND v.mes = a.mes;
GRANT SELECT ON public.vw_frota_cpv_vendidos TO authenticated, service_role;

-- ── 5. Custeio: o frete de transportadora entra no custo por cabeça do rebanho ──────────────
DO $ajuste$
DECLARE
    v_def text;
    v_a1 text := E'    ),\n    animal_custo AS (';
    v_b1 text := E'    ),\n    frete_lote AS (\n        -- frete de transportadora (compra/interno) rateado por cabeça-dia\n        SELECT v.animal_id, SUM(v.custo_rateado) AS por_cabeca\n        FROM public.vw_frota_frete_animal v\n        WHERE v.tenant_id = v_auth_tenant\n        GROUP BY v.animal_id\n    ),\n    animal_custo AS (';
    v_a2 text := 'COALESCE((SELECT m.por_cabeca FROM maq_lote m WHERE m.animal_id = a.id), 0)';
    v_b2 text := 'COALESCE((SELECT m.por_cabeca FROM maq_lote m WHERE m.animal_id = a.id), 0)' || E'\n                 + COALESCE((SELECT f.por_cabeca FROM frete_lote f WHERE f.animal_id = a.id), 0)';
    v_a3 text := '''custo_maquinario_lotes'',';
    v_b3 text := '''custo_frete_lotes'', COALESCE((SELECT SUM(v.custo_rateado) FROM public.vw_frota_frete_animal v WHERE v.tenant_id = v_auth_tenant), 0),' || E'\n        ''custo_maquinario_lotes'',';
BEGIN
    SELECT pg_get_functiondef(p.oid) INTO v_def FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
     WHERE n.nspname = 'public' AND p.proname = 'get_dashboard_custeio';
    IF v_def IS NULL THEN
        RAISE EXCEPTION 'get_dashboard_custeio não existe.';
    END IF;
    IF position('vw_frota_frete_animal' IN v_def) > 0 THEN
        RETURN;  -- já ajustada
    END IF;
    IF position(v_a1 IN v_def) = 0 OR position(v_a2 IN v_def) = 0 OR position(v_a3 IN v_def) = 0 THEN
        RAISE EXCEPTION 'get_dashboard_custeio mudou: não achei os pontos para ajustar. Revise esta migration.';
    END IF;
    v_def := replace(replace(replace(v_def, v_a1, v_b1), v_a2, v_b2), v_a3, v_b3);
    EXECUTE v_def;
END
$ajuste$;

NOTIFY pgrst, 'reload schema';
