-- ADM-12: importação de parceiros, produtos, pastos e títulos em aberto, com relatório por linha e desfazer.
-- As funções de gravação/desfazer são SECURITY INVOKER: valem a RLS e os gatilhos (permissão, fazenda,
-- limite do plano, período fechado) como se o usuário digitasse cada registro.

CREATE TABLE IF NOT EXISTS public.importacoes_cadastro (
    id uuid PRIMARY KEY,
    tenant_id uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    user_id uuid NOT NULL DEFAULT auth.uid(),
    tipo text NOT NULL CHECK (tipo IN ('parceiros', 'produtos', 'pastos', 'pagar', 'receber')),
    arquivo text,
    ids uuid[] NOT NULL DEFAULT '{}',
    created_at timestamptz NOT NULL DEFAULT now(),
    desfeita_em timestamptz
);
CREATE INDEX IF NOT EXISTS importacoes_cadastro_tenant_idx ON public.importacoes_cadastro (tenant_id, created_at DESC);
ALTER TABLE public.importacoes_cadastro ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.importacoes_cadastro FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON public.importacoes_cadastro TO authenticated;
CREATE POLICY importacoes_cadastro_select ON public.importacoes_cadastro FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant());
CREATE POLICY importacoes_cadastro_insert ON public.importacoes_cadastro FOR INSERT TO authenticated
    WITH CHECK (tenant_id = auth_helpers.get_auth_tenant() AND user_id = auth.uid());
CREATE POLICY importacoes_cadastro_update ON public.importacoes_cadastro FOR UPDATE TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant()) WITH CHECK (tenant_id = auth_helpers.get_auth_tenant());

CREATE OR REPLACE FUNCTION public.rpc_importar_cadastro(p_lote uuid, p_tipo text, p_fazenda uuid, p_linhas jsonb, p_arquivo text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    l jsonb;
    v_id uuid;
    v_parc uuid;
    v_cat uuid;
    v_nome text;
    v_doc text;
    v_ids uuid[] := '{}';
    v_erros jsonb := '[]'::jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado.' USING ERRCODE = '42501';
    END IF;
    IF p_tipo NOT IN ('parceiros', 'produtos', 'pastos', 'pagar', 'receber') THEN
        RAISE EXCEPTION 'Tipo de importação inválido.' USING ERRCODE = '22023';
    END IF;
    IF jsonb_typeof(p_linhas) <> 'array' OR jsonb_array_length(p_linhas) > 500 THEN
        RAISE EXCEPTION 'Envie até 500 linhas por bloco.' USING ERRCODE = '22023';
    END IF;
    IF p_tipo IN ('pastos', 'pagar', 'receber')
       AND NOT EXISTS (SELECT 1 FROM public.fazendas WHERE id = p_fazenda AND tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Selecione uma fazenda.' USING ERRCODE = '22023';
    END IF;

    FOR l IN SELECT * FROM jsonb_array_elements(p_linhas) LOOP
        BEGIN
            v_nome := btrim(COALESCE(l->>'nome', l->>'descricao', ''));
            IF v_nome = '' THEN RAISE EXCEPTION 'Nome/descrição em branco.'; END IF;

            IF p_tipo = 'parceiros' THEN
                v_doc := regexp_replace(COALESCE(l->>'cnpj_cpf', ''), '[^0-9]', '', 'g');
                IF EXISTS (SELECT 1 FROM public.parceiros p WHERE p.tenant_id = v_tenant
                            AND (lower(btrim(p.nome)) = lower(v_nome)
                                 OR (v_doc <> '' AND regexp_replace(COALESCE(p.cnpj_cpf, ''), '[^0-9]', '', 'g') = v_doc))) THEN
                    RAISE EXCEPTION 'Já cadastrado (mesmo nome ou CNPJ/CPF).';
                END IF;
                INSERT INTO public.parceiros (tenant_id, nome, fantasia, cnpj_cpf, tipo_pessoa, is_customer, is_supplier,
                       telefone, email, inscricao_estadual, cep, logradouro, numero, bairro, cidade, estado)
                VALUES (v_tenant, v_nome, l->>'fantasia', l->>'cnpj_cpf', l->>'tipo_pessoa',
                        COALESCE((l->>'is_customer')::boolean, false), COALESCE((l->>'is_supplier')::boolean, false),
                        l->>'telefone', l->>'email', l->>'inscricao_estadual', l->>'cep', l->>'logradouro', l->>'numero',
                        l->>'bairro', l->>'cidade', l->>'estado')
                RETURNING id INTO v_id;

            ELSIF p_tipo = 'produtos' THEN
                IF EXISTS (SELECT 1 FROM public.produtos p WHERE p.tenant_id = v_tenant AND p.deleted_at IS NULL
                            AND (lower(btrim(p.nome)) = lower(v_nome)
                                 OR (COALESCE(l->>'codigo', '') <> '' AND p.codigo = l->>'codigo')
                                 OR (COALESCE(l->>'ean', '') <> '' AND p.ean = l->>'ean'))) THEN
                    RAISE EXCEPTION 'Produto já cadastrado (mesmo nome, código ou EAN).';
                END IF;
                v_cat := NULL;
                IF COALESCE(l->>'categoria', '') <> '' THEN
                    SELECT id INTO v_cat FROM public.categorias_sistema
                     WHERE tenant_id = v_tenant AND modulo = 'estoque' AND lower(btrim(nome)) = lower(btrim(l->>'categoria')) LIMIT 1;
                    IF v_cat IS NULL THEN RAISE EXCEPTION 'Categoria de estoque "%" não cadastrada.', l->>'categoria'; END IF;
                END IF;
                INSERT INTO public.produtos (tenant_id, nome, unidade, categoria_id, codigo, ean, ncm, marca, estoque_minimo, custo_padrao, tipo, is_storable)
                VALUES (v_tenant, v_nome, l->>'unidade', v_cat, NULLIF(l->>'codigo', ''), NULLIF(l->>'ean', ''), NULLIF(l->>'ncm', ''),
                        NULLIF(l->>'marca', ''), COALESCE((l->>'estoque_minimo')::numeric, 0), COALESCE((l->>'custo_padrao')::numeric, 0),
                        COALESCE(l->>'tipo', 'produto'), COALESCE(l->>'tipo', 'produto') <> 'servico')
                RETURNING id INTO v_id;

            ELSIF p_tipo = 'pastos' THEN
                IF EXISTS (SELECT 1 FROM public.pastos p WHERE p.tenant_id = v_tenant AND p.fazenda_id = p_fazenda
                            AND p.deleted_at IS NULL AND lower(btrim(p.nome)) = lower(v_nome)) THEN
                    RAISE EXCEPTION 'Já existe um pasto com este nome na fazenda.';
                END IF;
                INSERT INTO public.pastos (tenant_id, fazenda_id, nome, area, capacidade_ua, tipo_capim, observacoes, status)
                VALUES (v_tenant, p_fazenda, v_nome, (l->>'area')::numeric, (l->>'capacidade_ua')::numeric,
                        NULLIF(l->>'tipo_capim', ''), NULLIF(l->>'observacoes', ''), 'resting')
                RETURNING id INTO v_id;

            ELSE
                v_parc := NULL;
                IF COALESCE(l->>'parceiro', '') <> '' THEN
                    v_doc := regexp_replace(l->>'parceiro', '[^0-9]', '', 'g');
                    SELECT id INTO v_parc FROM public.parceiros p WHERE p.tenant_id = v_tenant
                       AND (lower(btrim(p.nome)) = lower(btrim(l->>'parceiro'))
                            OR (length(v_doc) IN (11, 14) AND regexp_replace(COALESCE(p.cnpj_cpf, ''), '[^0-9]', '', 'g') = v_doc))
                     LIMIT 1;
                    IF v_parc IS NULL THEN RAISE EXCEPTION 'Parceiro "%" não cadastrado (importe os parceiros antes).', l->>'parceiro'; END IF;
                END IF;
                v_cat := NULL;
                IF COALESCE(l->>'categoria', '') <> '' THEN
                    SELECT id INTO v_cat FROM public.categorias_sistema
                     WHERE tenant_id = v_tenant AND modulo = 'financeiro' AND lower(btrim(nome)) = lower(btrim(l->>'categoria')) LIMIT 1;
                    IF v_cat IS NULL THEN RAISE EXCEPTION 'Categoria financeira "%" não cadastrada.', l->>'categoria'; END IF;
                END IF;
                IF p_tipo = 'pagar' THEN
                    IF EXISTS (SELECT 1 FROM public.contas_pagar c WHERE c.tenant_id = v_tenant AND c.fazenda_id = p_fazenda
                                AND lower(c.descricao) = lower(v_nome) AND c.data_vencimento = (l->>'vencimento')::date
                                AND c.valor_total = (l->>'valor')::numeric AND c.fornecedor_id IS NOT DISTINCT FROM v_parc
                                AND c.documento IS NOT DISTINCT FROM NULLIF(l->>'documento', '')) THEN
                        RAISE EXCEPTION 'Título já lançado (mesma descrição, valor, vencimento e fornecedor).';
                    END IF;
                    INSERT INTO public.contas_pagar (tenant_id, fazenda_id, fornecedor_id, categoria_id, descricao, valor_total, data_vencimento, data_emissao, documento, status)
                    VALUES (v_tenant, p_fazenda, v_parc, v_cat, v_nome, (l->>'valor')::numeric, (l->>'vencimento')::date,
                            (l->>'data_emissao')::date, NULLIF(l->>'documento', ''), 'PENDENTE')
                    RETURNING id INTO v_id;
                ELSE
                    IF EXISTS (SELECT 1 FROM public.contas_receber c WHERE c.tenant_id = v_tenant AND c.fazenda_id = p_fazenda
                                AND lower(c.descricao) = lower(v_nome) AND c.data_vencimento = (l->>'vencimento')::date
                                AND c.valor_total = (l->>'valor')::numeric AND c.cliente_id IS NOT DISTINCT FROM v_parc
                                AND c.documento IS NOT DISTINCT FROM NULLIF(l->>'documento', '')) THEN
                        RAISE EXCEPTION 'Título já lançado (mesma descrição, valor, vencimento e cliente).';
                    END IF;
                    INSERT INTO public.contas_receber (tenant_id, fazenda_id, cliente_id, categoria_id, descricao, valor_total, data_vencimento, data_emissao, documento, status)
                    VALUES (v_tenant, p_fazenda, v_parc, v_cat, v_nome, (l->>'valor')::numeric, (l->>'vencimento')::date,
                            (l->>'data_emissao')::date, NULLIF(l->>'documento', ''), 'PENDENTE')
                    RETURNING id INTO v_id;
                END IF;
            END IF;
            v_ids := v_ids || v_id;
        EXCEPTION WHEN OTHERS THEN
            v_erros := v_erros || jsonb_build_object('linha', (l->>'linha')::int, 'erro', SQLERRM);
        END;
    END LOOP;

    IF cardinality(v_ids) > 0 THEN
        INSERT INTO public.importacoes_cadastro (id, tenant_id, tipo, arquivo, ids)
        VALUES (p_lote, v_tenant, p_tipo, left(p_arquivo, 200), v_ids)
        ON CONFLICT (id) DO UPDATE SET ids = public.importacoes_cadastro.ids || excluded.ids;
    END IF;
    RETURN jsonb_build_object('importados', cardinality(v_ids), 'erros', v_erros);
END $function$;
REVOKE ALL ON FUNCTION public.rpc_importar_cadastro(uuid, text, uuid, jsonb, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_importar_cadastro(uuid, text, uuid, jsonb, text) TO authenticated;

-- Algum outro registro já aponta para este cadastro? (várias FKs são SET NULL/CASCADE: excluir apagaria o vínculo)
-- SECURITY DEFINER para enxergar tudo; só responde sobre registros da própria organização.
CREATE OR REPLACE FUNCTION public.fn_importacao_em_uso(p_tabela text, p_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    r record;
    v_tem boolean;
BEGIN
    IF p_tabela NOT IN ('parceiros', 'produtos', 'pastos') THEN RETURN false; END IF;
    EXECUTE format('SELECT EXISTS (SELECT 1 FROM public.%I WHERE id = $1 AND tenant_id = $2)', p_tabela)
       INTO v_tem USING p_id, auth_helpers.get_auth_tenant();
    IF NOT v_tem THEN RETURN false; END IF;
    FOR r IN
        SELECT c.conrelid::regclass AS ref, a.attname AS col
          FROM pg_constraint c JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = c.conkey[1]
         WHERE c.contype = 'f' AND c.confrelid = ('public.' || p_tabela)::regclass AND array_length(c.conkey, 1) = 1
    LOOP
        EXECUTE format('SELECT EXISTS (SELECT 1 FROM %s WHERE %I = $1)', r.ref, r.col) INTO v_tem USING p_id;
        IF v_tem THEN RETURN true; END IF;
    END LOOP;
    RETURN false;
END $function$;
REVOKE ALL ON FUNCTION public.fn_importacao_em_uso(text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_importacao_em_uso(text, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.rpc_desfazer_importacao(p_lote uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY INVOKER
 SET search_path TO 'public'
AS $function$
DECLARE
    v public.importacoes_cadastro%ROWTYPE;
    v_tabela text;
    v_id uuid;
    v_n int;
    v_removidos int := 0;
    v_restam uuid[] := '{}';
    v_motivo text;
BEGIN
    SELECT * INTO v FROM public.importacoes_cadastro WHERE id = p_lote AND desfeita_em IS NULL FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Importação não encontrada ou já desfeita.' USING ERRCODE = '22023'; END IF;
    v_tabela := CASE v.tipo WHEN 'pagar' THEN 'contas_pagar' WHEN 'receber' THEN 'contas_receber' ELSE v.tipo END;
    FOREACH v_id IN ARRAY v.ids LOOP
        BEGIN
            IF public.fn_importacao_em_uso(v_tabela, v_id) THEN
                RAISE EXCEPTION 'já está em uso em outro lançamento';
            END IF;
            EXECUTE format('DELETE FROM public.%I WHERE id = $1', v_tabela) USING v_id;
            GET DIAGNOSTICS v_n = ROW_COUNT;
            IF v_n = 0 THEN
                EXECUTE format('SELECT count(*) FROM public.%I WHERE id = $1', v_tabela) INTO v_n USING v_id;
                IF v_n > 0 THEN RAISE EXCEPTION 'seu perfil não pode excluir este registro'; END IF;
            ELSE
                v_removidos := v_removidos + 1;
            END IF;
        EXCEPTION WHEN OTHERS THEN
            v_restam := v_restam || v_id;
            v_motivo := SQLERRM;
        END;
    END LOOP;
    UPDATE public.importacoes_cadastro
       SET ids = v_restam, desfeita_em = CASE WHEN cardinality(v_restam) = 0 THEN now() END
     WHERE id = p_lote;
    RETURN jsonb_build_object('removidos', v_removidos, 'mantidos', cardinality(v_restam), 'motivo', v_motivo);
END $function$;
REVOKE ALL ON FUNCTION public.rpc_desfazer_importacao(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_desfazer_importacao(uuid) TO authenticated;
