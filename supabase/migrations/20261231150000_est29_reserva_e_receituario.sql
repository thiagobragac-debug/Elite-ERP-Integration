-- EST-29 (PCT-34 adiado) — reserva de estoque para manejo sanitário planejado + receituário veterinário.
-- (a) reservas_estoque: reserva quantidade (e lote) de um produto para protocolo/campanha/manejo SEM baixar o saldo;
--     a saída do manejo consome a reserva; a saída que invadiria o reservado de outro manejo é recusada.
-- (b) receitas_veterinarias: produto com "exige receita" só baixa com receita cadastrada, válida e com saldo.
-- Faixa PCT-21 (20261231…). Aplicar só com autorização: npx supabase db query --linked -f <arquivo>.

-- ── 1. Tabelas ─────────────────────────────────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.receitas_veterinarias (
    id                    uuid        NOT NULL DEFAULT gen_random_uuid(),
    tenant_id             uuid        NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id            uuid        REFERENCES public.fazendas(id),
    numero                text        NOT NULL,
    produto_id            uuid        NOT NULL REFERENCES public.produtos(id),
    veterinario           text        NOT NULL,
    crmv                  text,
    data_emissao          date        NOT NULL DEFAULT CURRENT_DATE,
    validade              date        NOT NULL,
    quantidade_autorizada numeric,
    quantidade_utilizada  numeric     NOT NULL DEFAULT 0,
    status                text        NOT NULL DEFAULT 'ATIVA',
    observacao            text,
    created_by            uuid        DEFAULT auth.uid(),
    created_at            timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT receitas_veterinarias_pkey PRIMARY KEY (id),
    CONSTRAINT receitas_vet_status_check CHECK (status IN ('ATIVA', 'CANCELADA')),
    CONSTRAINT receitas_vet_validade_check CHECK (validade >= data_emissao),
    CONSTRAINT receitas_vet_qtd_check CHECK (quantidade_autorizada IS NULL OR quantidade_autorizada > 0),
    CONSTRAINT receitas_vet_uso_check CHECK (quantidade_utilizada >= 0)
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_receitas_vet_numero ON public.receitas_veterinarias (tenant_id, lower(btrim(numero)), produto_id);
CREATE INDEX IF NOT EXISTS idx_receitas_vet_produto ON public.receitas_veterinarias (tenant_id, produto_id, status);

CREATE TABLE IF NOT EXISTS public.reservas_estoque (
    id                   uuid        NOT NULL DEFAULT gen_random_uuid(),
    tenant_id            uuid        NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id           uuid        NOT NULL REFERENCES public.fazendas(id),
    produto_id           uuid        NOT NULL REFERENCES public.produtos(id),
    deposito_id          uuid        NOT NULL REFERENCES public.depositos(id),
    lote                 text,
    quantidade           numeric     NOT NULL,
    quantidade_consumida numeric     NOT NULL DEFAULT 0,
    origem               text        NOT NULL DEFAULT 'MANEJO',
    origem_id            uuid,
    descricao            text,
    data_prevista        date,
    status               text        NOT NULL DEFAULT 'ATIVA',
    consumida_em         timestamptz,
    created_by           uuid        DEFAULT auth.uid(),
    created_at           timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT reservas_estoque_pkey PRIMARY KEY (id),
    CONSTRAINT reservas_estoque_qtd_check CHECK (quantidade > 0 AND quantidade_consumida >= 0 AND quantidade_consumida <= quantidade),
    CONSTRAINT reservas_estoque_origem_check CHECK (origem IN ('PROTOCOLO', 'CAMPANHA', 'MANEJO', 'OUTRO')),
    CONSTRAINT reservas_estoque_status_check CHECK (status IN ('ATIVA', 'CONSUMIDA', 'LIBERADA'))
);
CREATE INDEX IF NOT EXISTS idx_reservas_estoque_ativas ON public.reservas_estoque (tenant_id, produto_id, deposito_id) WHERE status = 'ATIVA';

ALTER TABLE public.sanidade ADD COLUMN IF NOT EXISTS receita_id uuid REFERENCES public.receitas_veterinarias(id);
ALTER TABLE public.sanidade ADD COLUMN IF NOT EXISTS receita_qtd numeric;
ALTER TABLE public.sanidade ADD COLUMN IF NOT EXISTS reserva_id uuid REFERENCES public.reservas_estoque(id);
ALTER TABLE public.sanidade ADD COLUMN IF NOT EXISTS reserva_consumo_qtd numeric;

-- Só leitura direta; escrita passa pelas RPCs (que checam perfil, fazenda e saldo).
ALTER TABLE public.receitas_veterinarias ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reservas_estoque ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.receitas_veterinarias, public.reservas_estoque TO authenticated;
GRANT ALL ON public.receitas_veterinarias, public.reservas_estoque TO service_role;

DROP POLICY IF EXISTS receitas_vet_select ON public.receitas_veterinarias;
CREATE POLICY receitas_vet_select ON public.receitas_veterinarias FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS reservas_estoque_select ON public.reservas_estoque;
CREATE POLICY reservas_estoque_select ON public.reservas_estoque FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS restricao_fazenda ON public.receitas_veterinarias;
CREATE POLICY restricao_fazenda ON public.receitas_veterinarias AS RESTRICTIVE FOR ALL TO authenticated
    USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
DROP POLICY IF EXISTS restricao_fazenda ON public.reservas_estoque;
CREATE POLICY restricao_fazenda ON public.reservas_estoque AS RESTRICTIVE FOR ALL TO authenticated
    USING ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));

-- ── 2. Saldo disponível = físico − reservado ────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.fn_estoque_saldo_deposito(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid)
RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $f$
    SELECT COALESCE(SUM(s.quantidade), 0) FROM public.fn_simula_lotes(p_tenant_id, p_produto_id, p_deposito_id) s WHERE s.papel = 'SALDO';
$f$;
REVOKE ALL ON FUNCTION public.fn_estoque_saldo_deposito(uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_estoque_saldo_deposito(uuid, uuid, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.fn_estoque_reservado(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid, p_exceto uuid DEFAULT NULL)
RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $f$
    SELECT COALESCE(SUM(quantidade - quantidade_consumida), 0) FROM public.reservas_estoque
     WHERE tenant_id = p_tenant_id AND produto_id = p_produto_id AND deposito_id = p_deposito_id
       AND status = 'ATIVA' AND id IS DISTINCT FROM p_exceto;
$f$;
REVOKE ALL ON FUNCTION public.fn_estoque_reservado(uuid, uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_estoque_reservado(uuid, uuid, uuid, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.rpc_estoque_disponivel(p_tenant_id uuid, p_produto_id uuid, p_deposito_id uuid)
RETURNS TABLE(saldo numeric, reservado numeric, disponivel numeric)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE v_s numeric; v_r numeric;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    v_s := public.fn_estoque_saldo_deposito(p_tenant_id, p_produto_id, p_deposito_id);
    v_r := public.fn_estoque_reservado(p_tenant_id, p_produto_id, p_deposito_id);
    RETURN QUERY SELECT v_s, v_r, GREATEST(v_s - v_r, 0);
END;
$f$;
REVOKE ALL ON FUNCTION public.rpc_estoque_disponivel(uuid, uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_estoque_disponivel(uuid, uuid, uuid) TO authenticated, service_role;

-- ── 3. Reservas: criar e liberar ────────────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.rpc_reservar_estoque(p_tenant_id uuid, p_fazenda_id uuid, p_payload jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE
    v_prod uuid := NULLIF(p_payload->>'produto_id', '')::uuid;
    v_dep uuid := NULLIF(p_payload->>'deposito_id', '')::uuid;
    v_lote text := NULLIF(btrim(p_payload->>'lote'), '');
    v_qtd numeric := NULLIF(p_payload->>'quantidade', '')::numeric;
    v_origem text := upper(COALESCE(NULLIF(btrim(p_payload->>'origem'), ''), 'MANEJO'));
    v_nome text; v_saldo numeric; v_res numeric; v_saldo_lote numeric; v_id uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para reservar estoque para manejos sanitários.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;
    IF v_qtd IS NULL OR v_qtd <= 0 THEN RAISE EXCEPTION 'Informe a quantidade a reservar (maior que zero).'; END IF;
    IF v_origem NOT IN ('PROTOCOLO', 'CAMPANHA', 'MANEJO', 'OUTRO') THEN RAISE EXCEPTION 'Origem da reserva inválida: %.', v_origem; END IF;
    SELECT nome INTO v_nome FROM produtos WHERE id = v_prod AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Produto não encontrado neste tenant.'; END IF;
    IF NOT EXISTS (SELECT 1 FROM depositos WHERE id = v_dep AND tenant_id = p_tenant_id AND fazenda_id = p_fazenda_id AND deleted_at IS NULL) THEN
        RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
    END IF;
    v_saldo := public.fn_estoque_saldo_deposito(p_tenant_id, v_prod, v_dep);
    v_res := public.fn_estoque_reservado(p_tenant_id, v_prod, v_dep);
    IF v_qtd > v_saldo - v_res THEN
        RAISE EXCEPTION 'Estoque insuficiente para reservar % de "%": saldo %, já reservado %, disponível %.',
            v_qtd, v_nome, v_saldo, v_res, GREATEST(v_saldo - v_res, 0) USING ERRCODE = 'P0001';
    END IF;
    IF v_lote IS NOT NULL THEN
        SELECT COALESCE(SUM(s.quantidade), 0) INTO v_saldo_lote
          FROM public.fn_simula_lotes(p_tenant_id, v_prod, v_dep) s WHERE s.papel = 'SALDO' AND s.lote = v_lote;
        IF v_saldo_lote <= 0 THEN
            RAISE EXCEPTION 'O lote "%" não tem saldo de "%" neste depósito.', v_lote, v_nome USING ERRCODE = 'P0001';
        END IF;
        IF v_qtd > v_saldo_lote - COALESCE((SELECT SUM(quantidade - quantidade_consumida) FROM reservas_estoque
                WHERE tenant_id = p_tenant_id AND produto_id = v_prod AND deposito_id = v_dep AND lote = v_lote AND status = 'ATIVA'), 0) THEN
            RAISE EXCEPTION 'O lote "%" não tem % disponíveis (saldo do lote %).', v_lote, v_qtd, v_saldo_lote USING ERRCODE = 'P0001';
        END IF;
    END IF;
    INSERT INTO reservas_estoque (tenant_id, fazenda_id, produto_id, deposito_id, lote, quantidade, origem, origem_id, descricao, data_prevista)
    VALUES (p_tenant_id, p_fazenda_id, v_prod, v_dep, v_lote, v_qtd, v_origem, NULLIF(p_payload->>'origem_id', '')::uuid,
            NULLIF(btrim(p_payload->>'descricao'), ''), NULLIF(p_payload->>'data_prevista', '')::date)
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$f$;
REVOKE ALL ON FUNCTION public.rpc_reservar_estoque(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_reservar_estoque(uuid, uuid, jsonb) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.rpc_liberar_reserva(p_id uuid, p_tenant_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE v_n int;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para liberar reservas de estoque.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    PERFORM auth_helpers.exige_fazenda((SELECT fazenda_id FROM reservas_estoque WHERE id = p_id AND tenant_id = p_tenant_id));
    UPDATE reservas_estoque SET status = 'LIBERADA' WHERE id = p_id AND tenant_id = p_tenant_id AND status = 'ATIVA';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 0 THEN RAISE EXCEPTION 'Reserva não encontrada ou já encerrada.'; END IF;
END;
$f$;
REVOKE ALL ON FUNCTION public.rpc_liberar_reserva(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_liberar_reserva(uuid, uuid) TO authenticated, service_role;

-- ── 4. Receitas: cadastrar e cancelar ───────────────────────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.rpc_registrar_receita(p_tenant_id uuid, p_fazenda_id uuid, p_payload jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE
    v_num text := NULLIF(btrim(p_payload->>'numero'), '');
    v_prod uuid := NULLIF(p_payload->>'produto_id', '')::uuid;
    v_vet text := NULLIF(btrim(p_payload->>'veterinario'), '');
    v_emi date := COALESCE(NULLIF(p_payload->>'data_emissao', '')::date, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
    v_val date := NULLIF(p_payload->>'validade', '')::date;
    v_qtd numeric := NULLIF(p_payload->>'quantidade_autorizada', '')::numeric;
    v_id uuid;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cadastrar receitas veterinárias.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF v_num IS NULL THEN RAISE EXCEPTION 'Informe o número da receita.'; END IF;
    IF v_vet IS NULL THEN RAISE EXCEPTION 'Informe o veterinário que emitiu a receita.'; END IF;
    IF v_val IS NULL THEN RAISE EXCEPTION 'Informe a validade da receita.'; END IF;
    IF v_val < v_emi THEN RAISE EXCEPTION 'A validade da receita não pode ser anterior à emissão.'; END IF;
    IF v_qtd IS NOT NULL AND v_qtd <= 0 THEN RAISE EXCEPTION 'A quantidade autorizada deve ser maior que zero.'; END IF;
    IF NOT EXISTS (SELECT 1 FROM produtos WHERE id = v_prod AND tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Produto não encontrado neste tenant.';
    END IF;
    IF EXISTS (SELECT 1 FROM receitas_veterinarias WHERE tenant_id = p_tenant_id AND produto_id = v_prod AND lower(btrim(numero)) = lower(v_num)) THEN
        RAISE EXCEPTION 'Já existe a receita % para este produto.', v_num USING ERRCODE = 'P0001';
    END IF;
    INSERT INTO receitas_veterinarias (tenant_id, fazenda_id, numero, produto_id, veterinario, crmv, data_emissao, validade, quantidade_autorizada, observacao)
    VALUES (p_tenant_id, p_fazenda_id, v_num, v_prod, v_vet, NULLIF(btrim(p_payload->>'crmv'), ''), v_emi, v_val, v_qtd,
            NULLIF(btrim(p_payload->>'observacao'), ''))
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$f$;
REVOKE ALL ON FUNCTION public.rpc_registrar_receita(uuid, uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_registrar_receita(uuid, uuid, jsonb) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.rpc_cancelar_receita(p_id uuid, p_tenant_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE v_n int;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar receitas veterinárias.';
    END IF;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    PERFORM auth_helpers.exige_fazenda((SELECT fazenda_id FROM receitas_veterinarias WHERE id = p_id AND tenant_id = p_tenant_id));
    UPDATE receitas_veterinarias SET status = 'CANCELADA' WHERE id = p_id AND tenant_id = p_tenant_id AND status = 'ATIVA';
    GET DIAGNOSTICS v_n = ROW_COUNT;
    IF v_n = 0 THEN RAISE EXCEPTION 'Receita não encontrada ou já cancelada.'; END IF;
END;
$f$;
REVOKE ALL ON FUNCTION public.rpc_cancelar_receita(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_cancelar_receita(uuid, uuid) TO authenticated, service_role;

-- ── 5. Controle único da saída sanitária (receita + reserva) e seu estorno ──────────────────────────────────
-- Chamado por register_health_event e rpc_confirm_health_event logo antes de gravar a SAIDA no razão.
CREATE OR REPLACE FUNCTION public.fn_sanidade_saida_controles(
    p_tenant_id uuid, p_sanidade_id uuid, p_produto_id uuid, p_deposito_id uuid, p_lote text, p_qtd numeric, p_data date)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE
    s record; p record; rc record; rs record;
    v_num text; v_saldo numeric; v_outras numeric; v_cons numeric;
BEGIN
    SELECT status, receituario, reserva_id INTO s FROM sanidade WHERE id = p_sanidade_id AND tenant_id = p_tenant_id;
    IF NOT FOUND OR p_produto_id IS NULL THEN RETURN; END IF;

    IF s.reserva_id IS NOT NULL THEN
        SELECT * INTO rs FROM reservas_estoque WHERE id = s.reserva_id AND tenant_id = p_tenant_id;
        IF NOT FOUND OR rs.produto_id <> p_produto_id THEN
            RAISE EXCEPTION 'A reserva informada não existe ou não é deste produto.' USING ERRCODE = 'P0001';
        END IF;
        IF rs.status <> 'ATIVA' AND s.status = 'REALIZADO' THEN
            RAISE EXCEPTION 'A reserva informada já foi % e não pode ser usada.', lower(rs.status) USING ERRCODE = 'P0001';
        END IF;
    END IF;
    IF s.status <> 'REALIZADO' THEN RETURN; END IF;

    -- Receituário veterinário: produto marcado "exige receita" só baixa com receita cadastrada, ativa, válida e com saldo.
    SELECT nome, COALESCE(exige_receita, FALSE) AS exige INTO p FROM produtos WHERE id = p_produto_id AND tenant_id = p_tenant_id;
    IF p.exige THEN
        v_num := NULLIF(btrim(s.receituario), '');
        IF v_num IS NULL THEN
            RAISE EXCEPTION 'O produto "%" exige receita veterinária: informe o número de uma receita cadastrada.', p.nome USING ERRCODE = 'P0001';
        END IF;
        SELECT * INTO rc FROM receitas_veterinarias
         WHERE tenant_id = p_tenant_id AND produto_id = p_produto_id AND lower(btrim(numero)) = lower(v_num);
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Receita "%" não cadastrada para "%". Cadastre a receita (número, veterinário, validade) antes de aplicar.', v_num, p.nome USING ERRCODE = 'P0001';
        END IF;
        IF rc.status <> 'ATIVA' THEN
            RAISE EXCEPTION 'A receita "%" está cancelada.', v_num USING ERRCODE = 'P0001';
        END IF;
        IF p_data < rc.data_emissao OR p_data > rc.validade THEN
            RAISE EXCEPTION 'A receita "%" não vale em % (emitida em %, válida até %).', v_num,
                to_char(p_data, 'DD/MM/YYYY'), to_char(rc.data_emissao, 'DD/MM/YYYY'), to_char(rc.validade, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;
        IF rc.quantidade_autorizada IS NOT NULL AND rc.quantidade_utilizada + COALESCE(p_qtd, 0) > rc.quantidade_autorizada THEN
            RAISE EXCEPTION 'A receita "%" autoriza % e já usou %: esta aplicação (%) excede o saldo da receita.', v_num,
                rc.quantidade_autorizada, rc.quantidade_utilizada, COALESCE(p_qtd, 0) USING ERRCODE = 'P0001';
        END IF;
        UPDATE receitas_veterinarias SET quantidade_utilizada = quantidade_utilizada + COALESCE(p_qtd, 0) WHERE id = rc.id;
        UPDATE sanidade SET receita_id = rc.id, receita_qtd = COALESCE(p_qtd, 0) WHERE id = p_sanidade_id AND tenant_id = p_tenant_id;
    END IF;

    -- Reserva: a saída não pode invadir o que está reservado para OUTRO manejo; a reserva apontada é consumida.
    IF p_deposito_id IS NOT NULL AND COALESCE(p_qtd, 0) > 0 THEN
        v_saldo := public.fn_estoque_saldo_deposito(p_tenant_id, p_produto_id, p_deposito_id);
        v_outras := public.fn_estoque_reservado(p_tenant_id, p_produto_id, p_deposito_id, s.reserva_id);
        IF v_outras > 0 AND p_qtd > v_saldo - v_outras THEN
            RAISE EXCEPTION 'Estoque reservado: "%" tem % disponíveis (saldo %, % reservados para outros manejos). Use a reserva correspondente ou libere a reserva.',
                p.nome, GREATEST(v_saldo - v_outras, 0), v_saldo, v_outras USING ERRCODE = 'P0001';
        END IF;
        IF s.reserva_id IS NOT NULL THEN
            v_cons := LEAST(p_qtd, rs.quantidade - rs.quantidade_consumida);
            UPDATE reservas_estoque
               SET quantidade_consumida = quantidade_consumida + v_cons,
                   status = CASE WHEN quantidade_consumida + v_cons >= quantidade THEN 'CONSUMIDA' ELSE status END,
                   consumida_em = CASE WHEN quantidade_consumida + v_cons >= quantidade THEN now() ELSE consumida_em END
             WHERE id = s.reserva_id;
            UPDATE sanidade SET reserva_consumo_qtd = v_cons WHERE id = p_sanidade_id AND tenant_id = p_tenant_id;
        END IF;
    END IF;
END;
$f$;
REVOKE ALL ON FUNCTION public.fn_sanidade_saida_controles(uuid, uuid, uuid, uuid, text, numeric, date) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_sanidade_saida_controles(uuid, uuid, uuid, uuid, text, numeric, date) TO service_role;

CREATE OR REPLACE FUNCTION public.fn_sanidade_saida_estornar(p_tenant_id uuid, p_sanidade_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $f$
DECLARE s record;
BEGIN
    SELECT receita_id, receita_qtd, reserva_id, reserva_consumo_qtd INTO s FROM sanidade WHERE id = p_sanidade_id AND tenant_id = p_tenant_id;
    IF NOT FOUND THEN RETURN; END IF;
    IF s.receita_id IS NOT NULL AND COALESCE(s.receita_qtd, 0) > 0 THEN
        UPDATE receitas_veterinarias SET quantidade_utilizada = GREATEST(quantidade_utilizada - s.receita_qtd, 0) WHERE id = s.receita_id;
    END IF;
    IF s.reserva_id IS NOT NULL AND COALESCE(s.reserva_consumo_qtd, 0) > 0 THEN
        UPDATE reservas_estoque
           SET quantidade_consumida = GREATEST(quantidade_consumida - s.reserva_consumo_qtd, 0),
               status = CASE WHEN status = 'CONSUMIDA' THEN 'ATIVA' ELSE status END,
               consumida_em = CASE WHEN status = 'CONSUMIDA' THEN NULL ELSE consumida_em END
         WHERE id = s.reserva_id;
    END IF;
    UPDATE sanidade SET receita_qtd = NULL, reserva_consumo_qtd = NULL WHERE id = p_sanidade_id AND tenant_id = p_tenant_id;
END;
$f$;
REVOKE ALL ON FUNCTION public.fn_sanidade_saida_estornar(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_sanidade_saida_estornar(uuid, uuid) TO service_role;

-- ── 6. Funções do manejo sanitário com os controles ───────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.register_health_event(p_payload json, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    item JSON;
    v_sanidade_id UUID;
    v_produto_id UUID;
    v_produto_nome TEXT;
    v_unidade TEXT;
    v_custo_medio NUMERIC;
    v_is_storable BOOLEAN;
    v_deposito_id UUID;
    v_animal RECORD;
    v_fase TEXT;
    v_dose NUMERIC;
    v_total_qty NUMERIC;
    v_status TEXT;
    v_data DATE;
    v_animal_id UUID;
    v_lote_id UUID;
    v_carencia_abate INT;
    v_carencia_leite INT;
    v_prod_abate INT;
    v_prod_leite INT;
    v_deposito_req UUID;
    v_validade DATE;
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN;
    v_tipo TEXT;
    v_origem TEXT;
    v_proto_id UUID;
    v_cal_id UUID;
    v_caso_id UUID;
    v_caso_novo UUID;
    v_lote_prod TEXT;
    v_lote_ok BOOLEAN;
    v_tem_lotes BOOLEAN;
    v_sem_baixa BOOLEAN;
    v_caso JSON;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL
          AND current_setting('tauze.origem_reproducao', true) IS DISTINCT FROM '1'
          AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    FOR item IN SELECT * FROM json_array_elements(p_payload)
    LOOP
        v_status    := COALESCE(NULLIF(item->>'status', ''), 'REALIZADO');
        v_data      := (item->>'data_manejo')::DATE;
        v_animal_id := NULLIF(item->>'animal_id', '')::UUID;
        v_lote_id   := NULLIF(item->>'lote_id', '')::UUID;

        IF v_status NOT IN ('REALIZADO', 'PENDENTE') THEN
            RAISE EXCEPTION 'Status sanitário inválido: %. Use REALIZADO ou PENDENTE.', v_status;
        END IF;
        IF v_data IS NULL THEN
            RAISE EXCEPTION 'Informe a data do manejo sanitário.';
        END IF;
        IF v_status = 'REALIZADO' AND v_data > CURRENT_DATE THEN
            RAISE EXCEPTION 'Data futura não permitida para manejo REALIZADO (%). Use o status PENDENTE para agendar.', v_data;
        END IF;
        IF v_animal_id IS NULL AND v_lote_id IS NULL THEN
            RAISE EXCEPTION 'Informe o animal ou o lote alvo do manejo sanitário.';
        END IF;
        IF v_animal_id IS NOT NULL AND v_lote_id IS NOT NULL THEN
            RAISE EXCEPTION 'Informe apenas um alvo: animal OU lote.';
        END IF;
        IF v_animal_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL
        ) THEN
            RAISE EXCEPTION 'Animal não encontrado neste tenant.';
        END IF;
        IF v_lote_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM lotes WHERE id = v_lote_id AND tenant_id = v_auth_tenant
        ) THEN
            RAISE EXCEPTION 'Lote não encontrado neste tenant.';
        END IF;

        v_produto_id := NULLIF(item->>'produto_id', '')::UUID;
        v_produto_nome := item->>'produto';

        -- PCT-21 (SAN-05): "tipo" é a NATUREZA do manejo (vacina, vermífugo...); a origem vai em coluna própria.
        v_tipo := item->>'tipo';
        v_origem := upper(COALESCE(NULLIF(btrim(item->>'origem'), ''), ''));
        IF v_origem = '' THEN
            v_origem := CASE
                WHEN COALESCE(item->>'observacao', item->>'observacoes', '') LIKE '%[PROTOCOLO:%' THEN 'PROTOCOLO_REPRODUTIVO'
                WHEN COALESCE(item->>'observacao', item->>'observacoes', '') LIKE '%[REF:%' THEN 'EVENTO_REPRODUTIVO'
                WHEN upper(COALESCE(v_tipo, '')) = 'PROTOCOLO' THEN 'PROTOCOLO_SANITARIO'
                ELSE 'MANUAL' END;
        END IF;
        IF v_origem NOT IN ('MANUAL', 'PROTOCOLO_SANITARIO', 'PROTOCOLO_REPRODUTIVO', 'EVENTO_REPRODUTIVO', 'CALENDARIO') THEN
            RAISE EXCEPTION 'Origem do manejo inválida: %.', v_origem;
        END IF;
        IF upper(COALESCE(v_tipo, '')) = 'PROTOCOLO' THEN
            v_tipo := CASE WHEN lower(COALESCE(item->>'titulo', '') || ' ' || COALESCE(item->>'produto', '')) LIKE '%vacin%'
                           THEN 'vacina' ELSE 'medicamento' END;
        END IF;
        v_proto_id := NULLIF(item->>'protocolo_sanitario_id', '')::UUID;
        IF v_proto_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM protocolo_sanitario_templates WHERE id = v_proto_id AND (is_sistema OR tenant_id = v_auth_tenant)
        ) THEN
            RAISE EXCEPTION 'Protocolo sanitário não encontrado neste tenant.';
        END IF;
        v_cal_id := NULLIF(item->>'calendario_item_id', '')::UUID;
        IF v_cal_id IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM calendario_sanitario WHERE id = v_cal_id AND tenant_id = v_auth_tenant
        ) THEN
            RAISE EXCEPTION 'Item do calendário sanitário não encontrado neste tenant.';
        END IF;
        v_unidade := NULL;
        v_custo_medio := 0;
        v_is_storable := FALSE;
        v_deposito_id := NULL;
        v_prod_abate := 0;
        v_prod_leite := 0;

        IF v_produto_id IS NULL AND COALESCE(item->>'produto', '') <> '' THEN
            SELECT id INTO v_produto_id FROM produtos
            WHERE nome = (item->>'produto') AND tenant_id = v_auth_tenant AND deleted_at IS NULL
            ORDER BY created_at LIMIT 1;
        END IF;

        -- PCT-21 (SAN-04): etapa de protocolo sem produto do estoque só passa com "sem baixa de estoque" marcado e
        -- a carência de abate informada: do contrário o animal ficaria liberado para o embarque no dia seguinte.
        IF v_origem = 'PROTOCOLO_SANITARIO' AND v_produto_id IS NULL THEN
            v_sem_baixa := lower(COALESCE(item->>'sem_baixa', 'false')) IN ('true', 't', '1');
            IF NOT v_sem_baixa OR COALESCE(item->>'carencia_abate_dias', '') !~ '^[0-9]+$' THEN
                RAISE EXCEPTION 'A etapa "%" do protocolo não tem produto do estoque: escolha o produto ou marque "sem baixa de estoque" e informe a carência de abate em dias.',
                    COALESCE(NULLIF(item->>'produto', ''), item->>'titulo', '—') USING ERRCODE = 'P0001';
            END IF;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            SELECT nome, custo_medio, is_storable,
                   COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un'),
                   COALESCE(GREATEST(carencia_abate_dias, carencia_dias), carencia_abate_dias, carencia_dias, 0),
                   COALESCE(carencia_leite_dias, 0)
            INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade, v_prod_abate, v_prod_leite
            FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'Produto não encontrado neste tenant.';
            END IF;
            v_custo_medio := COALESCE(v_custo_medio, 0);
        END IF;

        -- Produto do estoque sem dose: a conversão devolvia "1 unidade" e baixava 1 frasco/litro/kg
        -- POR ANIMAL (300 cabeças = 300 frascos). Só vale para manejo realizado: o agendado pode
        -- ser completado na confirmação.
        IF v_status = 'REALIZADO' AND v_produto_id IS NOT NULL
           AND COALESCE(item->>'dose', '') !~ '[0-9]' THEN
            RAISE EXCEPTION 'Informe a dose do produto "%": sem ela o sistema baixaria 1 unidade do estoque por animal.',
                COALESCE(v_produto_nome, item->>'produto', '—') USING ERRCODE = 'P0001';
        END IF;

        -- Frasco vencido não pode ser aplicado: rastreabilidade do produto (lote e validade).
        v_validade := NULLIF(item->>'validade_produto', '')::DATE;
        IF v_status = 'REALIZADO' AND v_validade IS NOT NULL AND v_validade < v_data THEN
            RAISE EXCEPTION 'Frasco vencido: a validade informada (%) é anterior à data do manejo (%).',
                to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;

        v_carencia_abate := GREATEST(COALESCE(NULLIF(item->>'carencia_abate_dias', '')::INT, 0), v_prod_abate, 0);
        v_carencia_leite := GREATEST(COALESCE(NULLIF(item->>'carencia_leite_dias', '')::INT, 0), v_prod_leite, 0);

        v_deposito_req := NULLIF(item->>'deposito_id', '')::UUID;
        IF v_deposito_req IS NOT NULL AND NOT EXISTS (
            SELECT 1 FROM depositos
             WHERE id = v_deposito_req AND tenant_id = v_auth_tenant AND deleted_at IS NULL
               AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ) THEN
            RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
        END IF;

        -- PCT-21 (SAN-08): caso clínico. "caso_id" continua um caso aberto do animal; "caso_novo" abre um (uma vez por
        -- chamada, mesmo com vários fármacos) na mesma transação do manejo.
        v_caso_id := NULLIF(item->>'caso_id', '')::UUID;
        v_caso := item->'caso_novo';
        IF v_caso_id IS NOT NULL OR (v_caso IS NOT NULL AND v_caso::text NOT IN ('null', '{}')) THEN
            IF v_animal_id IS NULL THEN
                RAISE EXCEPTION 'Caso clínico é por animal: escolha um animal (não um lote) para tratar um caso.';
            END IF;
        END IF;
        IF v_caso_id IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM sanidade_casos WHERE id = v_caso_id AND tenant_id = v_auth_tenant
                              AND animal_id = v_animal_id AND status IN ('ABERTO', 'CRONICO')) THEN
                RAISE EXCEPTION 'O caso clínico informado não está aberto para este animal.';
            END IF;
        ELSIF v_caso IS NOT NULL AND v_caso::text NOT IN ('null', '{}') THEN
            IF v_caso_novo IS NULL THEN
                INSERT INTO sanidade_casos (tenant_id, fazenda_id, animal_id, lote_id_na_abertura, doenca_id,
                                            descricao, data_inicio, gravidade, status, created_by)
                VALUES (v_auth_tenant, p_fazenda_id, v_animal_id,
                        (SELECT lote_id FROM animais WHERE id = v_animal_id),
                        NULLIF(v_caso->>'doenca_id', '')::UUID,
                        NULLIF(btrim(COALESCE(v_caso->>'descricao', '')), ''),
                        v_data, COALESCE(NULLIF(v_caso->>'gravidade', '')::SMALLINT, 1), 'ABERTO', auth.uid())
                RETURNING id INTO v_caso_novo;
            END IF;
            v_caso_id := v_caso_novo;
        END IF;

        INSERT INTO sanidade (
            tenant_id, fazenda_id, lote_id, animal_id, data_manejo,
            titulo, produto, produto_id, dose,
            tipo, status, veterinario, observacao,
            via_aplicacao, local_aplicacao, aplicador, receituario,
            data_revisao, temperatura_aplicacao, custo,
            carencia_dias, carencia_abate_dias, carencia_leite_dias,
            deposito_id, lote_produto, validade_produto, created_at, updated_at,
            origem, protocolo_sanitario_id, calendario_item_id, caso_id
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_lote_id, v_animal_id, v_data,
            item->>'titulo', item->>'produto', v_produto_id, item->>'dose',
            v_tipo, v_status,
            COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', '')),
            COALESCE(item->>'observacao', item->>'observacoes'),
            NULLIF(item->>'via_aplicacao', ''), NULLIF(item->>'local_aplicacao', ''),
            NULLIF(item->>'aplicador', ''), NULLIF(item->>'receituario', ''),
            NULLIF(item->>'data_revisao', '')::DATE, NULLIF(item->>'temperatura_aplicacao', ''),
            COALESCE(NULLIF(item->>'custo', '')::NUMERIC, 0),
            v_carencia_abate, v_carencia_abate, v_carencia_leite,
            v_deposito_req, NULLIF(btrim(item->>'lote_produto'), ''), v_validade, NOW(), NOW(),
            v_origem, v_proto_id, v_cal_id, v_caso_id
        ) RETURNING id INTO v_sanidade_id;

        IF v_status <> 'REALIZADO' THEN
            -- Agendado: já valida a conversão de unidade p/ o erro aparecer no agendamento,
            -- não só quando o manejo for confirmado.
            -- (peso fictício de 1 kg: aqui só interessa se a UNIDADE converte.)
            IF v_produto_id IS NOT NULL THEN
                PERFORM public.fn_dose_para_estoque(item->>'dose', v_unidade, 1, v_produto_nome);
            END IF;
            CONTINUE;
        END IF;

        IF v_produto_id IS NOT NULL THEN
            v_deposito_req := NULLIF(item->>'deposito_id', '')::UUID;
            IF v_deposito_req IS NOT NULL THEN
                SELECT id INTO v_deposito_id
                FROM depositos
                WHERE id = v_deposito_req
                  AND tenant_id = v_auth_tenant
                  AND deleted_at IS NULL
                  AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL);
                IF v_deposito_id IS NULL THEN
                    RAISE EXCEPTION 'Depósito inválido para esta fazenda.';
                END IF;
            ELSE
            SELECT id INTO v_deposito_id
            FROM depositos
            WHERE tenant_id = v_auth_tenant
              AND deleted_at IS NULL
              AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
            ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
            LIMIT 1;
            END IF;
        END IF;

        -- Custo pelo custo médio do produto NA DATA do manejo (lançamento retroativo). Sem histórico de
        -- entradas até a data, vale o custo atual (nunca recalcula com zero).
        v_retro := FALSE;
        IF v_produto_id IS NOT NULL AND v_data < v_hoje THEN
            SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
              FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_id, v_deposito_id, v_data) i;
            IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
                v_custo_medio := v_cm_data;
                v_retro := TRUE;
            END IF;
        END IF;

        v_total_qty := 0;
        -- Fase do custo pela DATA do manejo, não pelo dia em que foi digitado (PCT-14): CONFINAMENTO se o lote tinha
        -- confinamento aberto naquele dia. Manejo de um animal só usa o lote em que ele está.
        v_fase := public.fn_fase_custo_em(v_auth_tenant,
                      COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = v_animal_id AND a.tenant_id = v_auth_tenant)),
                      v_data);
        IF v_lote_id IS NOT NULL THEN

            IF NOT EXISTS (SELECT 1 FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant
                          AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
            LOOP
                v_dose := CASE WHEN v_produto_id IS NOT NULL
                               THEN public.fn_dose_para_estoque(item->>'dose', v_unidade, v_animal.peso_atual, v_produto_nome)
                               ELSE public.parse_dose_numeric(item->>'dose') END;
                v_total_qty := v_total_qty + v_dose;
                INSERT INTO sanidade_animais (
                    tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                    quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
                ) VALUES (
                    v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal.id, v_produto_id,
                    v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
                );
            END LOOP;
        ELSE
            SELECT peso_atual INTO v_dose FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque(item->>'dose', v_unidade, v_dose, v_produto_nome)
                           ELSE public.parse_dose_numeric(item->>'dose') END;
            v_total_qty := v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_sanidade_id, v_animal_id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data, v_fase
            );
        END IF;

        -- O gatilho do INSERT em sanidade_animais grava o custo ATUAL do saldo: corrige para o custo da data
        -- (UPDATE só das colunas valor_* não dispara aquele gatilho) e pede à saída para manter o custo informado.
        IF v_retro THEN
            UPDATE sanidade_animais
               SET valor_unitario_aplicado = v_custo_medio,
                   valor_total_aplicado = COALESCE(quantidade_dose, 0) * v_custo_medio
             WHERE sanidade_id = v_sanidade_id AND tenant_id = v_auth_tenant;
            PERFORM set_config('tauze.manter_custo', '1', true);
        END IF;

        -- PCT-21 (SAN-07 / VIVO-05): o lote do frasco é o lote do ESTOQUE de onde a saída baixa, e a validade vem do
        -- razão. Produto sem lote controlado mantém o texto digitado (só rastreio no manejo).
        v_lote_prod := NULLIF(btrim(item->>'lote_produto'), '');
        v_lote_ok := FALSE;
        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL THEN
            SELECT COALESCE(bool_or(s.lote IS NOT NULL), FALSE) INTO v_tem_lotes
              FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, v_deposito_id) s WHERE s.papel = 'SALDO';
            IF v_lote_prod IS NOT NULL AND v_tem_lotes THEN
                SELECT s.validade INTO v_validade
                  FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, v_deposito_id) s
                 WHERE s.papel = 'SALDO' AND s.lote = v_lote_prod LIMIT 1;
                IF NOT FOUND THEN
                    RAISE EXCEPTION 'O lote "%" não existe no estoque de "%" neste depósito. Escolha um lote da lista.',
                        v_lote_prod, COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
                END IF;
                v_lote_ok := TRUE;
                IF v_validade IS NOT NULL AND v_validade < v_data THEN
                    RAISE EXCEPTION 'Frasco vencido: o lote % venceu em % (manejo em %).',
                        v_lote_prod, to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
                END IF;
                UPDATE sanidade SET validade_produto = v_validade WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
            END IF;
        END IF;

        -- EST-29: reserva de estoque e receituário veterinário (vale para manejo agendado e realizado).
        IF v_produto_id IS NOT NULL THEN
            UPDATE sanidade SET reserva_id = NULLIF(item->>'reserva_id', '')::uuid WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
            PERFORM public.fn_sanidade_saida_controles(v_auth_tenant, v_sanidade_id, v_produto_id, v_deposito_id,
                CASE WHEN v_lote_ok THEN v_lote_prod END, v_total_qty, v_data);
        END IF;

        IF v_is_storable AND v_produto_id IS NOT NULL AND v_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo,
                quantidade, custo_unitario, data_movimentacao,
                origem_destino, responsavel, lote, data_validade
            ) VALUES (
                v_auth_tenant, p_fazenda_id, v_produto_id, v_deposito_id, 'SAIDA',
                v_total_qty, v_custo_medio, v_data,
                'Manejo Sanitário [REF:' || v_sanidade_id || ']: ' || COALESCE(item->>'titulo', item->>'produto', 'Aplicação'),
                COALESCE(NULLIF(item->>'veterinario', ''), NULLIF(item->>'tecnico_resp', ''), 'Sistema Automático'),
                CASE WHEN v_lote_ok THEN v_lote_prod END, CASE WHEN v_lote_ok THEN v_validade END
            );
        END IF;

        PERFORM set_config('tauze.manter_custo', '', true);

        -- Custo TOTAL do manejo (soma dos animais atendidos); antes era o de um animal só.
        IF v_produto_id IS NOT NULL THEN
            UPDATE sanidade
               SET custo = COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                      WHERE sanidade_id = v_sanidade_id), custo)
             WHERE id = v_sanidade_id AND tenant_id = v_auth_tenant;
        END IF;
    END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_confirm_health_event(p_id uuid, p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_animal_id UUID;
    v_lote_id UUID;
    v_data_manejo DATE;
    v_produto_id UUID;
    v_dose_txt TEXT;
    v_produto_nome TEXT;
    v_unidade TEXT;
    v_dose NUMERIC;
    v_total_qty NUMERIC := 0;
    v_custo_medio NUMERIC := 0;
    v_is_storable BOOLEAN := FALSE;
    v_animal RECORD;
    p_deposito_id UUID;
    v_deposito_sel UUID;
    v_validade DATE;
    v_fase TEXT := 'RECRIA';
    v_hoje DATE := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_car_abate INT;
    v_car_leite INT;
    v_prod_abate INT := 0;
    v_prod_leite INT := 0;
    v_cm_data NUMERIC;
    v_tem_hist BOOLEAN;
    v_retro BOOLEAN := FALSE;
    v_lote_prod TEXT;
    v_lote_ok BOOLEAN := FALSE;
    v_tem_lotes BOOLEAN := FALSE;
BEGIN /*pct05-fazenda*/ PERFORM auth_helpers.exige_fazenda(p_fazenda_id);

    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para confirmar manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;
    IF p_fazenda_id IS NULL OR NOT EXISTS (
        SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = v_auth_tenant
    ) THEN
        RAISE EXCEPTION 'Fazenda não encontrada neste tenant.';
    END IF;

    SELECT animal_id, lote_id, data_manejo, produto_id, dose, deposito_id, validade_produto,
           GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
           coalesce(carencia_leite_dias, 0), NULLIF(btrim(lote_produto), '')
    INTO v_animal_id, v_lote_id, v_data_manejo, v_produto_id, v_dose_txt, v_deposito_sel, v_validade,
         v_car_abate, v_car_leite, v_lote_prod
    FROM sanidade
    WHERE id = p_id AND tenant_id = v_auth_tenant AND status = 'PENDENTE' AND deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou não está mais PENDENTE.';
    END IF;
    IF v_data_manejo > v_hoje THEN
        RAISE EXCEPTION 'Não é possível confirmar como REALIZADO um manejo com data futura (%).', v_data_manejo;
    END IF;

    IF v_produto_id IS NOT NULL THEN
        SELECT nome, custo_medio, is_storable,
               COALESCE(NULLIF(btrim(unidade), ''), NULLIF(btrim(unidade_medida), ''), 'un'),
               GREATEST(coalesce(carencia_abate_dias, 0), coalesce(carencia_dias, 0)),
               coalesce(carencia_leite_dias, 0)
        INTO v_produto_nome, v_custo_medio, v_is_storable, v_unidade, v_prod_abate, v_prod_leite
        FROM produtos WHERE id = v_produto_id AND tenant_id = v_auth_tenant;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Produto não encontrado neste tenant.';
        END IF;
        v_custo_medio := COALESCE(v_custo_medio, 0);

        -- Mesmas travas do lançamento novo (register_health_event): sem dose a conversão devolve
        -- 1 unidade e baixaria 1 frasco por animal; frasco vencido não pode ser aplicado.
        IF coalesce(v_dose_txt, '') !~ '[0-9]' THEN
            RAISE EXCEPTION 'Informe a dose do produto antes de confirmar: sem ela o sistema baixaria 1 unidade do estoque por animal.'
                USING ERRCODE = 'P0001';
        END IF;
        IF v_validade IS NOT NULL AND v_validade < v_data_manejo THEN
            RAISE EXCEPTION 'Frasco vencido: a validade informada (%) é anterior à data do manejo (%).',
                to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data_manejo, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
        END IF;
        -- Carência: vale a maior entre a da linha e a do cadastro atual do produto.
        v_car_abate := GREATEST(v_car_abate, v_prod_abate);
        v_car_leite := GREATEST(v_car_leite, v_prod_leite);

        IF v_deposito_sel IS NOT NULL THEN
            SELECT id INTO p_deposito_id
            FROM depositos
            WHERE id = v_deposito_sel AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
        END IF;
        IF p_deposito_id IS NULL THEN
        SELECT id INTO p_deposito_id
        FROM depositos
        WHERE tenant_id = v_auth_tenant
          AND deleted_at IS NULL
          AND (fazenda_id = p_fazenda_id OR fazenda_id IS NULL)
        ORDER BY (fazenda_id IS NOT DISTINCT FROM p_fazenda_id) DESC, created_at, id
        LIMIT 1;
        END IF;
    END IF;

    -- Custo pelo custo médio do produto NA DATA do manejo (confirmação de manejo agendado com data passada).
    IF v_produto_id IS NOT NULL AND v_data_manejo < v_hoje THEN
        SELECT i.custo_medio, i.tem_historico INTO v_cm_data, v_tem_hist
          FROM public.fn_custo_medio_em_info(v_auth_tenant, v_produto_id, p_deposito_id, v_data_manejo) i;
        IF COALESCE(v_tem_hist, FALSE) AND COALESCE(v_cm_data, 0) > 0 THEN
            v_custo_medio := v_cm_data;
            v_retro := TRUE;
        END IF;
    END IF;

    -- A conversão roda ANTES de gravar REALIZADO: se falhar, nada é alterado.
    -- Fase do custo pela DATA do manejo, não pelo dia da confirmação (PCT-14).
    v_fase := public.fn_fase_custo_em(v_auth_tenant,
                  COALESCE(v_lote_id, (SELECT a.lote_id FROM animais a WHERE a.id = v_animal_id AND a.tenant_id = v_auth_tenant)),
                  v_data_manejo);
    IF v_lote_id IS NOT NULL THEN
        IF NOT EXISTS (SELECT 1 FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant
                          AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL) THEN
            RAISE EXCEPTION 'O lote não tem animais ativos para receber o manejo sanitário.';
        END IF;
        FOR v_animal IN (SELECT id, peso_atual FROM animais WHERE lote_id = v_lote_id AND tenant_id = v_auth_tenant AND status IN ('ATIVO', 'QUARENTENA') AND deleted_at IS NULL)
        LOOP
            v_dose := CASE WHEN v_produto_id IS NOT NULL
                           THEN public.fn_dose_para_estoque(v_dose_txt, v_unidade, v_animal.peso_atual, v_produto_nome)
                           ELSE public.parse_dose_numeric(v_dose_txt) END;
            v_total_qty := v_total_qty + v_dose;
            INSERT INTO sanidade_animais (
                tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
                quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
            ) VALUES (
                v_auth_tenant, p_fazenda_id, p_id, v_animal.id, v_produto_id,
                v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo, v_fase
            );
        END LOOP;
    ELSIF v_animal_id IS NOT NULL THEN
        SELECT peso_atual INTO v_dose FROM animais WHERE id = v_animal_id AND tenant_id = v_auth_tenant;
        v_dose := CASE WHEN v_produto_id IS NOT NULL
                       THEN public.fn_dose_para_estoque(v_dose_txt, v_unidade, v_dose, v_produto_nome)
                       ELSE public.parse_dose_numeric(v_dose_txt) END;
        v_total_qty := v_dose;
        INSERT INTO sanidade_animais (
            tenant_id, fazenda_id, sanidade_id, animal_id, produto_id,
            quantidade_dose, valor_unitario_aplicado, valor_total_aplicado, data_aplicacao, fase
        ) VALUES (
            v_auth_tenant, p_fazenda_id, p_id, v_animal_id, v_produto_id,
            v_dose, v_custo_medio, v_dose * v_custo_medio, v_data_manejo, v_fase
        );
    END IF;

    -- O gatilho do INSERT em sanidade_animais grava o custo ATUAL do saldo: corrige para o custo da data
    -- (UPDATE só das colunas valor_* não dispara aquele gatilho).
    IF v_retro THEN
        UPDATE sanidade_animais
           SET valor_unitario_aplicado = v_custo_medio,
               valor_total_aplicado = COALESCE(quantidade_dose, 0) * v_custo_medio
         WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
    END IF;

    UPDATE sanidade
       SET status = 'REALIZADO',
           carencia_abate_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_abate_dias END,
           carencia_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_abate ELSE carencia_dias END,
           carencia_leite_dias = CASE WHEN v_produto_id IS NOT NULL THEN v_car_leite ELSE carencia_leite_dias END,
           custo = CASE WHEN v_produto_id IS NOT NULL
                        THEN COALESCE((SELECT SUM(valor_total_aplicado) FROM sanidade_animais
                                        WHERE sanidade_id = p_id), custo)
                        ELSE custo END,
           updated_at = NOW()
     WHERE id = p_id AND tenant_id = v_auth_tenant;

    IF v_retro THEN
        PERFORM set_config('tauze.manter_custo', '1', true);
    END IF;
    -- PCT-21 (SAN-07 / VIVO-05): a saída baixa o lote do frasco informado e a validade vem do estoque.
    IF v_is_storable AND v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND v_lote_prod IS NOT NULL THEN
        SELECT COALESCE(bool_or(s.lote IS NOT NULL), FALSE) INTO v_tem_lotes
          FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, p_deposito_id) s WHERE s.papel = 'SALDO';
        IF v_tem_lotes THEN
            SELECT s.validade INTO v_validade
              FROM public.fn_simula_lotes(v_auth_tenant, v_produto_id, p_deposito_id) s
             WHERE s.papel = 'SALDO' AND s.lote = v_lote_prod LIMIT 1;
            IF NOT FOUND THEN
                RAISE EXCEPTION 'O lote "%" não existe no estoque de "%" neste depósito. Escolha um lote da lista.',
                    v_lote_prod, COALESCE(v_produto_nome, '—') USING ERRCODE = 'P0001';
            END IF;
            v_lote_ok := TRUE;
            IF v_validade IS NOT NULL AND v_validade < v_data_manejo THEN
                RAISE EXCEPTION 'Frasco vencido: o lote % venceu em % (manejo em %).',
                    v_lote_prod, to_char(v_validade, 'DD/MM/YYYY'), to_char(v_data_manejo, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
            END IF;
            UPDATE sanidade SET validade_produto = v_validade WHERE id = p_id AND tenant_id = v_auth_tenant;
        END IF;
    END IF;
    -- EST-29: reserva de estoque e receituário veterinário.
    IF v_produto_id IS NOT NULL THEN
        PERFORM public.fn_sanidade_saida_controles(v_auth_tenant, p_id, v_produto_id, p_deposito_id,
            CASE WHEN v_lote_ok THEN v_lote_prod END, v_total_qty, v_data_manejo);
    END IF;
    IF v_is_storable AND v_produto_id IS NOT NULL AND p_deposito_id IS NOT NULL AND v_total_qty > 0 THEN
        INSERT INTO movimentacoes_estoque (
            tenant_id, fazenda_id, produto_id, deposito_id, tipo,
            quantidade, custo_unitario, data_movimentacao,
            origem_destino, responsavel, lote, data_validade
        ) VALUES (
            v_auth_tenant, p_fazenda_id, v_produto_id, p_deposito_id, 'SAIDA',
            v_total_qty, v_custo_medio, v_data_manejo,
            'Manejo Sanitário confirmado [REF:' || p_id || ']', 'Sistema Automático',
            CASE WHEN v_lote_ok THEN v_lote_prod END, CASE WHEN v_lote_ok THEN v_validade END
        );
    END IF;
    PERFORM set_config('tauze.manter_custo', '', true);
END;
$function$;

CREATE OR REPLACE FUNCTION public.rpc_delete_health_event(p_id uuid, p_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_auth_tenant UUID;
    v_count INT;
BEGIN
    -- Matriz de perfis também no servidor (só para usuário logado).
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir manejos sanitários.';
    END IF;
    v_auth_tenant := p_tenant_id;
    IF auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.';
    END IF;

    UPDATE sanidade
    SET deleted_at = NOW(), status = 'CANCELADO', updated_at = NOW()
    WHERE id = p_id AND tenant_id = v_auth_tenant AND deleted_at IS NULL;
    GET DIAGNOSTICS v_count = ROW_COUNT;
    IF v_count = 0 THEN
        RAISE EXCEPTION 'Registro sanitário não encontrado ou já excluído.';
    END IF;

    INSERT INTO movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, deposito_id, tipo,
        quantidade, custo_unitario, data_movimentacao,
        origem_destino, responsavel, created_at, lote, data_validade
    )
    SELECT
        m.tenant_id, m.fazenda_id, m.produto_id, m.deposito_id, 'ENTRADA',
        m.quantidade, m.custo_unitario, CURRENT_DATE,
        '[ESTORNO EXCLUSÃO] [REF:' || p_id || '] ' || m.origem_destino, m.responsavel, NOW(),
        m.lote, CASE WHEN m.data_validade >= CURRENT_DATE THEN m.data_validade END
    FROM movimentacoes_estoque m
    WHERE m.tenant_id = v_auth_tenant
      AND m.tipo = 'SAIDA'
      AND m.origem_destino LIKE '%[REF:' || p_id || ']%'
      AND m.origem_destino NOT LIKE '[ESTORNO%'
      AND NOT EXISTS (SELECT 1 FROM movimentacoes_estoque x
                       WHERE x.tenant_id = v_auth_tenant AND x.observacao = 'estorno_de:' || m.id::text)
      AND NOT EXISTS (
          SELECT 1 FROM movimentacoes_estoque e
          WHERE e.tenant_id = v_auth_tenant
            AND e.tipo = 'ENTRADA'
            AND e.origem_destino LIKE '[ESTORNO EXCLUSÃO] [REF:' || p_id || ']%'
      );

    PERFORM public.fn_sanidade_saida_estornar(v_auth_tenant, p_id);

    DELETE FROM sanidade_animais
    WHERE sanidade_id = p_id AND tenant_id = v_auth_tenant;
END;
$function$;

NOTIFY pgrst, 'reload schema';
