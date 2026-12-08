-- =============================================================================
-- LGPD x SISBOV: anonimização respeita a guarda mínima de 5 anos (2026-12-17)
--
-- Base: IN MAPA 51/2018, Anexo III, arts. 37, 39 II e 53 (documentos do rastreamento guardados por no mínimo
-- 5 anos, com confidencialidade; certificadora: 5 anos APÓS o desligamento do animal). Isso é obrigação legal
-- (LGPD art. 7º II e art. 16 I) e prevalece sobre o pedido de eliminação ENQUANTO durar.
--
-- Regra (decisão do dono): "reter por 5 anos e depois anonimizar", só para titulares ligados a animal rastreado
-- (brinco eletrônico) comprado deles (lotes_compra.fornecedor_id):
--   * há animal rastreado AINDA NO REBANHO (sem baixa)  -> recusa: o prazo só começa na baixa;
--   * todos baixados, última baixa + 5 anos > hoje       -> NÃO anonimiza agora: AGENDA (lgpd_anonimizacoes_agendadas)
--                                                           e devolve a data; o cadastro fica como está;
--   * sem vínculo rastreado ou prazo já vencido          -> anonimiza como antes.
-- lgpd_processar_anonimizacoes_agendadas() executa as agendadas vencidas do tenant (idempotente).
--
-- Fora do escopo: vínculo por cliente/comprador (romaneios guardam o comprador em texto, sem id de parceiro).
-- Atenção: NUNCA aplicar com `supabase db push`. Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.lgpd_anonimizacoes_agendadas (
    id          uuid        NOT NULL DEFAULT gen_random_uuid(),
    tenant_id   uuid        NOT NULL,
    parceiro_id uuid        NOT NULL,
    motivo      text        NOT NULL,
    liberar_em  date        NOT NULL,
    solicitado_por uuid     DEFAULT auth.uid(),
    solicitado_em  timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT lgpd_anon_agendadas_pkey PRIMARY KEY (id),
    CONSTRAINT lgpd_anon_agendadas_parceiro_key UNIQUE (parceiro_id),
    CONSTRAINT lgpd_anon_agendadas_tenant_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE,
    CONSTRAINT lgpd_anon_agendadas_parceiro_fkey FOREIGN KEY (parceiro_id) REFERENCES public.parceiros(id) ON DELETE CASCADE
);
ALTER TABLE public.lgpd_anonimizacoes_agendadas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lgpd_anonimizacoes_agendadas FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.lgpd_anonimizacoes_agendadas TO service_role;

-- Retenção SISBOV do titular: quantos animais rastreados ainda ativos e quando a guarda termina.
CREATE OR REPLACE FUNCTION public.fn_lgpd_retencao_sisbov(p_tenant uuid, p_parceiro uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
    SELECT jsonb_build_object(
        'rastreados', count(*),
        'ativos',     count(*) FILTER (WHERE a.baixa_data IS NULL),
        'liberar_em', CASE WHEN count(*) FILTER (WHERE a.baixa_data IS NULL) > 0 THEN NULL
                           ELSE (max(a.baixa_data) + interval '5 years')::date END)
      FROM animais a
      JOIN lotes_compra lc ON lc.id = a.lote_compra_id
     WHERE lc.fornecedor_id = p_parceiro
       AND lc.tenant_id = p_tenant AND a.tenant_id = p_tenant
       AND NULLIF(btrim(a.brinco_eletronico), '') IS NOT NULL
$$;
REVOKE ALL ON FUNCTION public.fn_lgpd_retencao_sisbov(uuid, uuid) FROM PUBLIC, anon, authenticated;

-- Núcleo da anonimização (sem checagem de papel; só chamado pelas funções abaixo).
CREATE OR REPLACE FUNCTION public.fn_lgpd_anonimizar_core(p_tenant uuid, p_parceiro uuid, p_motivo text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
    UPDATE parceiros SET
        nome = 'Titular anonimizado (LGPD)', fantasia = NULL, cnpj_cpf = NULL, inscricao_estadual = NULL,
        inscricao_municipal = NULL, telefone = NULL, email = NULL, contato = NULL, cep = NULL, tipo_logradouro = NULL,
        logradouro = NULL, numero = NULL, complemento = NULL, bairro = NULL, car = NULL, banco = NULL, agencia = NULL,
        conta = NULL, chave_pix = NULL, status = 'INATIVO', motivo_status = 'Anonimizado (LGPD)',
        status_alterado_em = now(), anonimizado_em = now(), updated_at = now()
     WHERE id = p_parceiro AND tenant_id = p_tenant;
    DELETE FROM lgpd_consentimentos WHERE parceiro_id = p_parceiro AND tenant_id = p_tenant;
    DELETE FROM lgpd_anonimizacoes_agendadas WHERE parceiro_id = p_parceiro AND tenant_id = p_tenant;
    INSERT INTO lgpd_anonimizacoes (tenant_id, parceiro_id, motivo) VALUES (p_tenant, p_parceiro, btrim(p_motivo));
END $$;
REVOKE ALL ON FUNCTION public.fn_lgpd_anonimizar_core(uuid, uuid, text) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.fn_lgpd_contas_abertas(p_tenant uuid, p_parceiro uuid) RETURNS int
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
    SELECT ((SELECT count(*) FROM contas_pagar   WHERE fornecedor_id = p_parceiro AND tenant_id = p_tenant
                AND COALESCE(status, 'PENDENTE') NOT IN ('PAGO', 'CANCELADO'))
          + (SELECT count(*) FROM contas_receber WHERE cliente_id    = p_parceiro AND tenant_id = p_tenant
                AND COALESCE(status, 'PENDENTE') NOT IN ('RECEBIDO', 'CANCELADO')))::int
$$;
REVOKE ALL ON FUNCTION public.fn_lgpd_contas_abertas(uuid, uuid) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.lgpd_anonimizar_parceiro(p_parceiro_id uuid, p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid := public.fn_lgpd_exige_admin(); v_p parceiros%ROWTYPE; v_abertas int; v_ret jsonb; v_liberar date;
BEGIN
    IF p_motivo IS NULL OR length(btrim(p_motivo)) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo (mínimo 5 caracteres).';
    END IF;
    SELECT * INTO v_p FROM parceiros WHERE id = p_parceiro_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Titular não encontrado.';
    END IF;
    IF v_p.anonimizado_em IS NOT NULL THEN
        RETURN jsonb_build_object('ok', true, 'ja_anonimizado', true);
    END IF;

    v_abertas := public.fn_lgpd_contas_abertas(v_tenant, p_parceiro_id);
    IF v_abertas > 0 THEN
        RAISE EXCEPTION 'Não é possível anonimizar: há % conta(s) a pagar/receber em aberto com este titular. Quite ou cancele antes.', v_abertas;
    END IF;

    -- Guarda mínima de 5 anos do rastreamento (SISBOV, IN MAPA 51/2018, Anexo III arts. 37/39/53).
    v_ret := public.fn_lgpd_retencao_sisbov(v_tenant, p_parceiro_id);
    IF (v_ret->>'ativos')::int > 0 THEN
        RAISE EXCEPTION 'Não é possível anonimizar agora: % animal(is) rastreado(s) deste titular ainda estão no rebanho. A guarda de 5 anos do SISBOV só começa na baixa do animal.', (v_ret->>'ativos')::int;
    END IF;
    v_liberar := NULLIF(v_ret->>'liberar_em', '')::date;
    IF v_liberar IS NOT NULL AND v_liberar > current_date THEN
        INSERT INTO lgpd_anonimizacoes_agendadas (tenant_id, parceiro_id, motivo, liberar_em)
        VALUES (v_tenant, p_parceiro_id, btrim(p_motivo), v_liberar)
        ON CONFLICT (parceiro_id) DO UPDATE SET motivo = EXCLUDED.motivo, liberar_em = EXCLUDED.liberar_em;
        RETURN jsonb_build_object('ok', true, 'agendado', true, 'liberar_em', v_liberar);
    END IF;

    PERFORM public.fn_lgpd_anonimizar_core(v_tenant, p_parceiro_id, p_motivo);
    RETURN jsonb_build_object('ok', true, 'ja_anonimizado', false);
END $$;

-- Executa as anonimizações agendadas já vencidas do tenant (chamada por um administrador, ou rotina futura).
CREATE OR REPLACE FUNCTION public.lgpd_processar_anonimizacoes_agendadas() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid := public.fn_lgpd_exige_admin(); r record; v_feitas int := 0; v_puladas int := 0; v_ret jsonb;
BEGIN
    FOR r IN SELECT * FROM lgpd_anonimizacoes_agendadas WHERE tenant_id = v_tenant AND liberar_em <= current_date FOR UPDATE LOOP
        v_ret := public.fn_lgpd_retencao_sisbov(v_tenant, r.parceiro_id);
        IF public.fn_lgpd_contas_abertas(v_tenant, r.parceiro_id) > 0
           OR (v_ret->>'ativos')::int > 0
           OR COALESCE(NULLIF(v_ret->>'liberar_em', '')::date, current_date) > current_date THEN
            v_puladas := v_puladas + 1;   -- surgiu pendência nova: continua agendada
        ELSE
            PERFORM public.fn_lgpd_anonimizar_core(v_tenant, r.parceiro_id, r.motivo);
            v_feitas := v_feitas + 1;
        END IF;
    END LOOP;
    RETURN jsonb_build_object('anonimizados', v_feitas, 'adiados', v_puladas);
END $$;

-- Estado de retenção do titular para a tela (ativos / data de liberação / agendamento).
CREATE OR REPLACE FUNCTION public.lgpd_retencao_parceiro(p_parceiro_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid := public.fn_lgpd_exige_admin(); v_ag date;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM parceiros WHERE id = p_parceiro_id AND tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Titular não encontrado.';
    END IF;
    SELECT liberar_em INTO v_ag FROM lgpd_anonimizacoes_agendadas WHERE parceiro_id = p_parceiro_id AND tenant_id = v_tenant;
    RETURN public.fn_lgpd_retencao_sisbov(v_tenant, p_parceiro_id) || jsonb_build_object('agendado_para', v_ag);
END $$;

REVOKE ALL ON FUNCTION public.lgpd_anonimizar_parceiro(uuid, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.lgpd_processar_anonimizacoes_agendadas() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.lgpd_retencao_parceiro(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lgpd_anonimizar_parceiro(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.lgpd_processar_anonimizacoes_agendadas() TO authenticated;
GRANT EXECUTE ON FUNCTION public.lgpd_retencao_parceiro(uuid) TO authenticated;

NOTIFY pgrst, 'reload schema';
