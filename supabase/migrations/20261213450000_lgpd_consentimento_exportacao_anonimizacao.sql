-- =============================================================================
-- LGPD operacional: consentimento/base legal, exportação e anonimização do titular (2026-12-13)
--
-- Escopo: o cadastro de PARCEIROS (fornecedores/clientes: pessoa física tem CPF, telefone, e-mail, endereço,
-- dados bancários). Tudo passa por funções (SECURITY DEFINER) restritas a ADMIN/SAAS_ADMIN do próprio tenant;
-- as tabelas novas não têm acesso direto.
--
--  1. lgpd_consentimentos: registro append-only de finalidade + base legal (art. 7º) + se foi concedido.
--  2. lgpd_exportar_parceiro: devolve em JSON o cadastro, os consentimentos e os vínculos (para atender o
--     pedido de acesso do titular, art. 18).
--  3. lgpd_anonimizar_parceiro: apaga os dados pessoais do cadastro e deixa o registro (o id) para as contas,
--     pedidos e notas continuarem íntegros. NÃO apaga nem altera documentos fiscais (guarda legal), e RECUSA
--     se houver conta a pagar/receber em aberto. Idempotente e auditada (lgpd_anonimizacoes).
--
-- Limites assumidos (dizer ao titular): documentos fiscais já emitidos mantêm nome/CPF/CNPJ do momento
-- (obrigação legal de guarda); backups e logs do provedor seguem a política de retenção deles.
--
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

ALTER TABLE public.parceiros ADD COLUMN IF NOT EXISTS anonimizado_em timestamptz;

CREATE TABLE IF NOT EXISTS public.lgpd_consentimentos (
    id             uuid        NOT NULL DEFAULT gen_random_uuid(),
    tenant_id      uuid        NOT NULL,
    parceiro_id    uuid        NOT NULL,
    finalidade     text        NOT NULL,
    base_legal     text        NOT NULL,
    concedido      boolean     NOT NULL,
    observacao     text,
    registrado_por uuid        DEFAULT auth.uid(),
    created_at     timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT lgpd_consentimentos_pkey PRIMARY KEY (id),
    CONSTRAINT lgpd_consentimentos_tenant_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE,
    CONSTRAINT lgpd_consentimentos_parceiro_fkey FOREIGN KEY (parceiro_id) REFERENCES public.parceiros(id) ON DELETE CASCADE,
    CONSTRAINT lgpd_consentimentos_finalidade_check CHECK (length(btrim(finalidade)) > 2),
    CONSTRAINT lgpd_consentimentos_base_check CHECK (base_legal IN (
        'CONSENTIMENTO', 'EXECUCAO_CONTRATO', 'OBRIGACAO_LEGAL', 'LEGITIMO_INTERESSE', 'PROTECAO_CREDITO'))
);
CREATE INDEX IF NOT EXISTS idx_lgpd_consentimentos_parceiro ON public.lgpd_consentimentos (tenant_id, parceiro_id, created_at DESC);
ALTER TABLE public.lgpd_consentimentos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lgpd_consentimentos FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.lgpd_consentimentos TO service_role;

CREATE TABLE IF NOT EXISTS public.lgpd_anonimizacoes (
    id          uuid        NOT NULL DEFAULT gen_random_uuid(),
    tenant_id   uuid        NOT NULL,
    parceiro_id uuid        NOT NULL,
    motivo      text        NOT NULL,
    feito_por   uuid        DEFAULT auth.uid(),
    feito_em    timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT lgpd_anonimizacoes_pkey PRIMARY KEY (id),
    CONSTRAINT lgpd_anonimizacoes_tenant_fkey FOREIGN KEY (tenant_id) REFERENCES public.tenants(id) ON DELETE CASCADE
);
ALTER TABLE public.lgpd_anonimizacoes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.lgpd_anonimizacoes FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.lgpd_anonimizacoes TO service_role;

-- ─── Autorização comum: ADMIN/SAAS_ADMIN, no tenant da sessão ────────────────────
CREATE OR REPLACE FUNCTION public.fn_lgpd_exige_admin() RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid := auth_helpers.get_auth_tenant(); v_role text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT p.role::text INTO v_role FROM profiles p WHERE p.id = auth.uid();
    IF upper(COALESCE(v_role, '')) NOT IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN') THEN
        RAISE EXCEPTION 'Acesso Negado: só o administrador pode tratar dados pessoais de titulares.' USING ERRCODE = '42501';
    END IF;
    RETURN v_tenant;
END $$;
REVOKE ALL ON FUNCTION public.fn_lgpd_exige_admin() FROM PUBLIC, anon;

-- ─── 1. Registrar consentimento / base legal ─────────────────────────────────────
CREATE OR REPLACE FUNCTION public.lgpd_registrar_consentimento(
    p_parceiro_id uuid, p_finalidade text, p_base_legal text, p_concedido boolean, p_observacao text DEFAULT NULL
) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid := public.fn_lgpd_exige_admin(); v_id uuid;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM parceiros WHERE id = p_parceiro_id AND tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Titular não encontrado.';
    END IF;
    IF EXISTS (SELECT 1 FROM parceiros WHERE id = p_parceiro_id AND anonimizado_em IS NOT NULL) THEN
        RAISE EXCEPTION 'Titular já anonimizado: não há mais dados pessoais para registrar.';
    END IF;
    INSERT INTO lgpd_consentimentos (tenant_id, parceiro_id, finalidade, base_legal, concedido, observacao)
    VALUES (v_tenant, p_parceiro_id, btrim(p_finalidade), upper(p_base_legal), p_concedido, NULLIF(btrim(p_observacao), ''))
    RETURNING id INTO v_id;
    RETURN v_id;
END $$;

-- ─── 2. Exportar os dados do titular ─────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.lgpd_exportar_parceiro(p_parceiro_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid := public.fn_lgpd_exige_admin(); v_cad jsonb; v_cons jsonb; v_vinc jsonb;
BEGIN
    SELECT to_jsonb(p) - 'tenant_id' - 'fazendas_vinculadas' - 'is_global' INTO v_cad
      FROM parceiros p WHERE p.id = p_parceiro_id AND p.tenant_id = v_tenant;
    IF v_cad IS NULL THEN
        RAISE EXCEPTION 'Titular não encontrado.';
    END IF;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('finalidade', c.finalidade, 'base_legal', c.base_legal,
                    'concedido', c.concedido, 'observacao', c.observacao, 'registrado_em', c.created_at)
                    ORDER BY c.created_at), '[]'::jsonb)
      INTO v_cons FROM lgpd_consentimentos c WHERE c.parceiro_id = p_parceiro_id AND c.tenant_id = v_tenant;
    v_vinc := jsonb_build_object(
        'contas_pagar',   (SELECT count(*) FROM contas_pagar   WHERE fornecedor_id = p_parceiro_id AND tenant_id = v_tenant),
        'contas_receber', (SELECT count(*) FROM contas_receber WHERE cliente_id    = p_parceiro_id AND tenant_id = v_tenant),
        'notas_fiscais',  (SELECT count(*) FROM notas_fiscais  WHERE parceiro_id   = p_parceiro_id AND tenant_id = v_tenant),
        'pedidos_compra', (SELECT count(*) FROM pedidos_compra WHERE fornecedor_id = p_parceiro_id AND tenant_id = v_tenant),
        'pedidos_venda',  (SELECT count(*) FROM pedidos_venda  WHERE cliente_id    = p_parceiro_id AND tenant_id = v_tenant));
    RETURN jsonb_build_object('gerado_em', now(), 'cadastro', v_cad, 'consentimentos', v_cons, 'vinculos', v_vinc);
END $$;

-- ─── 3. Anonimizar o cadastro ────────────────────────────────────────────────────
CREATE OR REPLACE FUNCTION public.lgpd_anonimizar_parceiro(p_parceiro_id uuid, p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE v_tenant uuid := public.fn_lgpd_exige_admin(); v_p parceiros%ROWTYPE; v_abertas int;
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

    SELECT (SELECT count(*) FROM contas_pagar   WHERE fornecedor_id = p_parceiro_id AND tenant_id = v_tenant
                AND COALESCE(status, 'PENDENTE') NOT IN ('PAGO', 'CANCELADO'))
         + (SELECT count(*) FROM contas_receber WHERE cliente_id    = p_parceiro_id AND tenant_id = v_tenant
                AND COALESCE(status, 'PENDENTE') NOT IN ('RECEBIDO', 'CANCELADO'))
      INTO v_abertas;
    IF v_abertas > 0 THEN
        RAISE EXCEPTION 'Não é possível anonimizar: há % conta(s) a pagar/receber em aberto com este titular. Quite ou cancele antes.', v_abertas;
    END IF;

    UPDATE parceiros SET
        nome = 'Titular anonimizado (LGPD)', fantasia = NULL, cnpj_cpf = NULL, inscricao_estadual = NULL,
        inscricao_municipal = NULL, telefone = NULL, email = NULL, contato = NULL, cep = NULL, tipo_logradouro = NULL,
        logradouro = NULL, numero = NULL, complemento = NULL, bairro = NULL, car = NULL, banco = NULL, agencia = NULL,
        conta = NULL, chave_pix = NULL, status = 'INATIVO', motivo_status = 'Anonimizado (LGPD)',
        status_alterado_em = now(), anonimizado_em = now(), updated_at = now()
     WHERE id = p_parceiro_id;
    DELETE FROM lgpd_consentimentos WHERE parceiro_id = p_parceiro_id AND tenant_id = v_tenant;
    INSERT INTO lgpd_anonimizacoes (tenant_id, parceiro_id, motivo) VALUES (v_tenant, p_parceiro_id, btrim(p_motivo));
    RETURN jsonb_build_object('ok', true, 'ja_anonimizado', false);
END $$;

REVOKE ALL ON FUNCTION public.lgpd_registrar_consentimento(uuid, text, text, boolean, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.lgpd_exportar_parceiro(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.lgpd_anonimizar_parceiro(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.lgpd_registrar_consentimento(uuid, text, text, boolean, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.lgpd_exportar_parceiro(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.lgpd_anonimizar_parceiro(uuid, text) TO authenticated;

NOTIFY pgrst, 'reload schema';
