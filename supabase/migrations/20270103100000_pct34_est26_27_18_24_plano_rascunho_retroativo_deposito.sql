-- PCT-34 (Estoque P2/P3): EST-26 plano no servidor, EST-27 rascunho por usuário, EST-18 data retroativa,
-- EST-24 depósito com histórico não troca de fazenda, parâmetros novos do estoque.

-- ============================== EST-27 ==============================
-- A chave do rascunho era única na tabela inteira: só o primeiro usuário da plataforma conseguia gravar.
ALTER TABLE public.user_drafts DROP CONSTRAINT IF EXISTS user_drafts_draft_key_key;
ALTER TABLE public.user_drafts DROP CONSTRAINT IF EXISTS user_drafts_user_id_draft_key_key;
ALTER TABLE public.user_drafts ADD CONSTRAINT user_drafts_user_id_draft_key_key UNIQUE (user_id, draft_key);

-- ============================== EST-26 ==============================
-- Escrita em Estoque e Compras exige o módulo no plano do cliente (antes só o menu escondia).
-- Plano sem lista de módulos (ex.: enterprise) ou não encontrado pelo nome: não restringe.
CREATE OR REPLACE FUNCTION public.fn_pode_modulo(p_modulo text, p_acao text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_role      TEXT;
    v_perfil    UUID;
    v_tenant    UUID;
    v_perm      JSONB;
    v_mod       TEXT := lower(p_modulo);
    v_pai       TEXT := split_part(lower(p_modulo), '_', 1);
    v_acao      TEXT := lower(p_acao);
    v_acoes     JSONB;
    v_plano     TEXT;
    v_fim_teste TIMESTAMPTZ;                                       -- PCT-02 (SAAS-05)
    v_status    TEXT;
    v_mods_plano JSONB;
    v_nomes     TEXT[];
BEGIN
    SELECT p.role::TEXT, p.perfil_id, p.tenant_id INTO v_role, v_perfil, v_tenant
      FROM profiles p WHERE p.id = auth.uid();
    IF NOT FOUND THEN RETURN FALSE; END IF;

    IF upper(v_role) = 'SAAS_ADMIN' THEN RETURN TRUE; END IF;

    -- Cliente em somente consulta / bloqueado / cancelado e teste vencido: só leitura. admin_* segue liberado.
    IF v_acao <> 'read' AND v_mod NOT LIKE 'admin\_%' AND v_tenant IS NOT NULL THEN
        SELECT t.plano, t.trial_ends_at, t.status INTO v_plano, v_fim_teste, v_status
          FROM tenants t WHERE t.id = v_tenant;
        IF v_status IN ('somente_leitura', 'suspenso', 'cancelado') THEN
            RETURN FALSE;
        END IF;
        IF v_plano ILIKE '%trial%' AND v_fim_teste IS NOT NULL AND now() >= v_fim_teste THEN
            RETURN FALSE;
        END IF;

        -- EST-26: módulo-pai fora do plano contratado.
        v_nomes := CASE v_pai
            WHEN 'logistica' THEN ARRAY['Estoque']
            WHEN 'compras'   THEN ARRAY['Compra & Cotação', 'Compras & Cotação']
            ELSE NULL END;
        IF v_nomes IS NOT NULL AND v_plano IS NOT NULL THEN
            SELECT s.modules INTO v_mods_plano FROM saas_plans s WHERE s.name = v_plano LIMIT 1;
            IF v_mods_plano IS NOT NULL AND jsonb_typeof(v_mods_plano) = 'array'
               AND jsonb_array_length(v_mods_plano) > 0
               AND NOT (v_mods_plano ?| v_nomes) THEN
                RETURN FALSE;
            END IF;
        END IF;
    END IF;

    IF upper(v_role) IN ('ADMIN', 'ADMINISTRADOR') THEN RETURN TRUE; END IF;

    IF v_perfil IS NULL THEN RETURN FALSE; END IF;
    SELECT u.permissoes INTO v_perm FROM perfis_usuario u WHERE u.id = v_perfil AND u.tenant_id = v_tenant;
    IF v_perm IS NULL THEN RETURN FALSE; END IF;

    IF jsonb_typeof(v_perm) = 'array' THEN
        RETURN EXISTS (
            SELECT 1 FROM jsonb_array_elements_text(v_perm) e(s)
             WHERE lower(e.s) = v_mod OR lower(e.s) = 'all' OR lower(e.s) = v_pai
                OR lower(e.s) = v_mod || '_' || v_acao
        );
    END IF;

    IF jsonb_typeof(v_perm) = 'object' THEN
        SELECT kv.value INTO v_acoes
          FROM jsonb_each(v_perm) kv
         WHERE lower(kv.key) = v_mod
            OR lower(kv.key) = v_pai
            OR (v_pai = 'bovinocultura' AND lower(kv.key) = 'pecuaria')
         ORDER BY (lower(kv.key) = v_mod) DESC
         LIMIT 1;
        IF v_acoes IS NULL OR jsonb_typeof(v_acoes) <> 'array' THEN RETURN FALSE; END IF;
        RETURN EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_acoes) e(s) WHERE lower(e.s) = v_acao);
    END IF;

    RETURN FALSE;
END;
$function$;

-- ============================== EST-24 ==============================
-- Depósito com lançamentos no razão não muda de fazenda (os lançamentos antigos ficariam na fazenda anterior).
CREATE OR REPLACE FUNCTION public.fn_deposito_bloqueia_troca_fazenda()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.fazenda_id IS DISTINCT FROM OLD.fazenda_id
       AND EXISTS (SELECT 1 FROM movimentacoes_estoque m WHERE m.deposito_id = OLD.id) THEN
        RAISE EXCEPTION 'DEPOSITO_COM_HISTORICO: o depósito já tem movimentações e não pode mudar de fazenda. Crie outro depósito na fazenda de destino e transfira o saldo.';
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_deposito_bloqueia_troca_fazenda ON public.depositos;
CREATE TRIGGER trg_deposito_bloqueia_troca_fazenda
    BEFORE UPDATE OF fazenda_id ON public.depositos
    FOR EACH ROW EXECUTE FUNCTION public.fn_deposito_bloqueia_troca_fazenda();

-- ============================== EST-18 ==============================
-- Lançamento manual de entrada com mais de N dias de atraso exige aprovador (estoque_dias_retroativos, padrão 5).
-- Isentos: estorno, transferência, inventário e nota fiscal (origem COMPRA), que seguem só o período fechado.
CREATE OR REPLACE FUNCTION public.fn_movimentacao_prepara()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tipo     TEXT;
    v_storable BOOLEAN;
    v_controla BOOLEAN;
    v_nome     TEXT;
    v_hoje     DATE := (timezone('America/Sao_Paulo', now()))::DATE;
    v_custo    NUMERIC;
    v_dias_retro INTEGER;
BEGIN
    -- Tipo: normaliza legados e recusa o que o kardex não entende (antes era no-op silencioso).
    v_tipo := upper(btrim(COALESCE(NEW.tipo, '')));
    v_tipo := CASE v_tipo WHEN 'IN' THEN 'ENTRADA' WHEN 'OUT' THEN 'SAIDA' ELSE v_tipo END;
    IF v_tipo NOT IN ('ENTRADA', 'SAIDA', 'CONSUMO') THEN
        RAISE EXCEPTION 'TIPO_INVALIDO: tipo de movimentação "%" não é aceito (use entrada ou saída).', NEW.tipo;
    END IF;
    NEW.tipo := v_tipo;

    SELECT COALESCE(p.is_storable, TRUE), COALESCE(p.controla_lote, FALSE), p.nome
      INTO v_storable, v_controla, v_nome
      FROM produtos p
     WHERE p.id = NEW.produto_id AND p.tenant_id = NEW.tenant_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Produto inválido para este cliente.';
    END IF;

    IF v_storable AND NEW.deposito_id IS NULL THEN
        RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o depósito da movimentação.';
    END IF;
    IF NEW.deposito_id IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM depositos d WHERE d.id = NEW.deposito_id AND d.tenant_id = NEW.tenant_id
    ) THEN
        RAISE EXCEPTION 'Depósito inválido para este cliente.';
    END IF;

    -- Entrada com data futura inflaria o saldo de hoje (tolerância de 1 dia p/ fuso).
    IF v_tipo = 'ENTRADA' AND NEW.data_movimentacao > v_hoje + 1 THEN
        RAISE EXCEPTION 'DATA_FUTURA: a data da entrada (%) está no futuro.', NEW.data_movimentacao;
    END IF;

    -- EST-18: entrada manual retroativa além do limite exige aprovador.
    IF v_tipo = 'ENTRADA' AND auth.uid() IS NOT NULL
       AND COALESCE(NEW.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(NEW.observacao, '') NOT LIKE 'transfer_id:%'
       AND COALESCE(NEW.origem, '') NOT IN ('INVENTARIO', 'COMPRA') THEN
        SELECT COALESCE(
                 CASE WHEN (t.settings ->> 'estoque_dias_retroativos') ~ '^[0-9]+$'
                      THEN (t.settings ->> 'estoque_dias_retroativos')::INTEGER END, 5)
          INTO v_dias_retro FROM tenants t WHERE t.id = NEW.tenant_id;
        v_dias_retro := COALESCE(v_dias_retro, 5);
        IF NEW.data_movimentacao::DATE < v_hoje - v_dias_retro
           AND NOT public.fn_pode_modulo('logistica', 'approve') THEN
            RAISE EXCEPTION 'DATA_RETROATIVA: lançamentos com mais de % dias de atraso precisam de um aprovador.', v_dias_retro;
        END IF;
    END IF;

    -- EST-06: produto que controla lote só entra com lote e validade.
    IF v_tipo = 'ENTRADA' AND v_controla
       AND COALESCE(NEW.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(NEW.observacao, '') NOT LIKE 'transfer_id:%'
       AND COALESCE(NEW.origem, '') <> 'INVENTARIO'
       AND (NULLIF(NULLIF(btrim(COALESCE(NEW.lote, '')), ''), 'GERAL') IS NULL OR NEW.data_validade IS NULL) THEN
        RAISE EXCEPTION 'LOTE_OBRIGATORIO: informe o lote e a validade de "%" (o cadastro do item exige controle de lote).', v_nome;
    END IF;

    IF NEW.deposito_id IS NOT NULL THEN
        -- Serializa lançamentos do mesmo produto+depósito (checagem de saldo sem corrida).
        PERFORM pg_advisory_xact_lock(hashtextextended(NEW.produto_id::TEXT || ':' || NEW.deposito_id::TEXT, 0));
    END IF;

    -- Custo da saída = custo médio do DEPÓSITO (decidido aqui, no INSERT: o razão é imutável).
    -- Estornos mantêm o custo da linha original.
    IF v_tipo IN ('SAIDA', 'CONSUMO') AND COALESCE(NEW.observacao, '') NOT LIKE 'estorno_de:%'
       AND COALESCE(current_setting('tauze.manter_custo', true), '') <> '1' THEN
        SELECT NULLIF(s.custo_medio, 0) INTO v_custo
          FROM saldos_estoque s
         WHERE s.produto_id = NEW.produto_id AND s.deposito_id = NEW.deposito_id
         LIMIT 1;
        IF v_custo IS NULL THEN
            SELECT NULLIF(p.custo_medio, 0) INTO v_custo FROM produtos p WHERE p.id = NEW.produto_id;
        END IF;
        NEW.custo_unitario := COALESCE(v_custo, NEW.custo_unitario, 0);
    END IF;

    RETURN NEW;
END;
$function$;

-- Parâmetros novos aceitos pela tela de parâmetros do estoque.
CREATE OR REPLACE FUNCTION public.atualizar_parametros_estoque(p_settings jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_novo jsonb := '{}'::jsonb;
    v_chave text;
    v_val jsonb;
    v_min numeric;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('admin_config', 'write') THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não pode alterar os parâmetros do estoque.' USING ERRCODE = '42501';
    END IF;
    IF p_settings IS NULL OR jsonb_typeof(p_settings) <> 'object' THEN
        RAISE EXCEPTION 'Parâmetros inválidos.';
    END IF;
    FOR v_chave, v_val IN SELECT * FROM jsonb_each(p_settings) LOOP
        IF v_chave IN ('allow_negative_stock', 'permitir_consumo_vencido', 'transferencia_com_recebimento') THEN
            IF jsonb_typeof(v_val) <> 'boolean' THEN RAISE EXCEPTION 'O parâmetro "%" aceita só sim ou não.', v_chave; END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave IN ('dias_alerta_vencimento', 'estoque_dias_retroativos') THEN
            v_min := 1;
            IF v_chave = 'estoque_dias_retroativos' THEN v_min := 0; END IF;
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < v_min
               OR (v_val #>> '{}')::numeric > 365
               OR (v_val #>> '{}')::numeric <> trunc((v_val #>> '{}')::numeric) THEN
                RAISE EXCEPTION 'O parâmetro "%" deve ser um número inteiro de % a 365.', v_chave, v_min;
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave IN ('inventario_aprovacao_acima_de', 'perda_aprovacao_acima_de') THEN
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < 0 THEN
                RAISE EXCEPTION 'O limite de aprovação "%" deve ser um valor em reais, zero ou maior.', v_chave;
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSE
            RAISE EXCEPTION 'Parâmetro desconhecido: %', v_chave;
        END IF;
    END LOOP;
    UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || v_novo WHERE id = v_tenant;
    RETURN v_novo;
END;
$function$;
