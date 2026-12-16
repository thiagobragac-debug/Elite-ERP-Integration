-- PCT-36c (FRO-18, resto): documento do operador (CNH, toxicologico, treinamento), anexo do arquivo, conta a pagar do
-- documento e bloqueio por CNH vencida (parametro do cliente frotaBloqueiaCnhVencida, padrao desligado).
ALTER TABLE public.frota_documentos
    ADD COLUMN IF NOT EXISTS arquivo_path text,
    ADD COLUMN IF NOT EXISTS operador_id uuid REFERENCES public.frota_operadores(id),
    ADD COLUMN IF NOT EXISTS fornecedor_id uuid REFERENCES public.parceiros(id),
    ADD COLUMN IF NOT EXISTS conta_pagar_id uuid;
ALTER TABLE public.frota_documentos ALTER COLUMN maquina_id DROP NOT NULL;
ALTER TABLE public.frota_documentos DROP CONSTRAINT IF EXISTS frota_documentos_alvo_check;
ALTER TABLE public.frota_documentos ADD CONSTRAINT frota_documentos_alvo_check
    CHECK (maquina_id IS NOT NULL OR operador_id IS NOT NULL);

CREATE OR REPLACE FUNCTION public.fn_frota_documento_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF NEW.maquina_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Máquina inválida para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF NEW.operador_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.frota_operadores o WHERE o.id = NEW.operador_id AND o.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Operador inválido para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF NEW.maquina_id IS NULL AND NEW.operador_id IS NULL THEN
        RAISE EXCEPTION 'Informe a máquina ou o operador do documento.' USING ERRCODE = '23502';
    END IF;
    IF NEW.arquivo_path IS NOT NULL AND split_part(NEW.arquivo_path, '/', 1) <> NEW.tenant_id::text THEN
        RAISE EXCEPTION 'Arquivo fora da pasta deste cliente.' USING ERRCODE = '22023';
    END IF;
    NEW.numero := NULLIF(btrim(COALESCE(NEW.numero, '')), '');
    NEW.emissor := NULLIF(btrim(COALESCE(NEW.emissor, '')), '');
    IF NEW.validade < DATE '1990-01-01' THEN
        RAISE EXCEPTION 'A validade (%) não parece correta.', to_char(NEW.validade, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF NEW.data_emissao IS NOT NULL AND NEW.data_emissao > NEW.validade THEN
        RAISE EXCEPTION 'A emissão (%) não pode ser depois da validade (%).',
            to_char(NEW.data_emissao, 'DD/MM/YYYY'), to_char(NEW.validade, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$function$;

-- Excluir o documento remove a conta a pagar dele (recusa se ja houver pagamento).
CREATE OR REPLACE FUNCTION public.fn_frota_documento_exclui_titulo()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF OLD.conta_pagar_id IS NOT NULL THEN
        PERFORM public.fn_frota_titulo_remove(OLD.conta_pagar_id, OLD.tenant_id, 'excluir o documento', false);
    END IF;
    RETURN OLD;
END;
$function$;
DROP TRIGGER IF EXISTS tg_frota_documento_exclui_titulo ON public.frota_documentos;
CREATE TRIGGER tg_frota_documento_exclui_titulo BEFORE DELETE ON public.frota_documentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_documento_exclui_titulo();

CREATE OR REPLACE VIEW public.vw_frota_documentos
WITH (security_invoker = true) AS
SELECT d.id, d.tenant_id, d.maquina_id, d.tipo, d.numero, d.emissor, d.data_emissao, d.validade, d.valor, d.observacao,
       d.ativo, d.created_at, d.created_by,
       m.nome AS maquina_nome,
       m.placa AS maquina_placa,
       m.fazenda_id AS fazenda_id,
       m.status AS maquina_status,
       CASE WHEN d.validade < (timezone('America/Sao_Paulo', now()))::date THEN 'VENCIDO'
            WHEN d.validade <= (timezone('America/Sao_Paulo', now()))::date + 30 THEN 'VENCE_EM_BREVE'
            ELSE 'VALIDO' END AS situacao,
       d.validade - (timezone('America/Sao_Paulo', now()))::date AS dias,
       d.substitui_id, d.arquivo_path, d.operador_id, d.fornecedor_id, d.conta_pagar_id,
       o.nome AS operador_nome
  FROM public.frota_documentos d
  LEFT JOIN public.maquinas m ON m.id = d.maquina_id
  LEFT JOIN public.frota_operadores o ON o.id = d.operador_id;
GRANT SELECT ON public.vw_frota_documentos TO authenticated, service_role;

-- Renovar passa a copiar tambem o operador e nao copia a conta a pagar (o novo documento e outro pagamento).
CREATE OR REPLACE FUNCTION public.frota_documento_renovar(p_antigo uuid, p_validade date, p_numero text DEFAULT NULL,
    p_data_emissao date DEFAULT NULL, p_valor numeric DEFAULT NULL, p_observacao text DEFAULT NULL)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_old public.frota_documentos%ROWTYPE;
    v_new uuid;
BEGIN
    SELECT * INTO v_old FROM public.frota_documentos WHERE id = p_antigo FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Documento não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF NOT v_old.ativo THEN
        RAISE EXCEPTION 'Este documento já está arquivado: renove o documento ativo.' USING ERRCODE = '22023';
    END IF;
    IF p_validade IS NULL OR p_validade <= v_old.validade THEN
        RAISE EXCEPTION 'A nova validade tem de ser depois da validade atual (%).', to_char(v_old.validade, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.frota_documentos (tenant_id, maquina_id, operador_id, tipo, numero, emissor, data_emissao, validade, valor, observacao, ativo, substitui_id)
    VALUES (v_old.tenant_id, v_old.maquina_id, v_old.operador_id, v_old.tipo, COALESCE(NULLIF(btrim(p_numero), ''), v_old.numero), v_old.emissor,
            COALESCE(p_data_emissao, (timezone('America/Sao_Paulo', now()))::date), p_validade, COALESCE(p_valor, v_old.valor),
            COALESCE(NULLIF(btrim(p_observacao), ''), v_old.observacao), true, v_old.id)
    RETURNING id INTO v_new;
    UPDATE public.frota_documentos SET ativo = false WHERE id = v_old.id;
    RETURN v_new;
END;
$function$;

-- ── anexo: bucket privado, uma pasta por cliente ──
INSERT INTO storage.buckets (id, name, public) VALUES ('frota-documentos', 'frota-documentos', false) ON CONFLICT (id) DO NOTHING;
DROP POLICY IF EXISTS frota_docs_select ON storage.objects;
CREATE POLICY frota_docs_select ON storage.objects FOR SELECT TO authenticated
    USING (bucket_id = 'frota-documentos' AND (storage.foldername(name))[1] = (auth_helpers.get_auth_tenant())::text
           AND public.fn_pode_modulo('frota', 'read'));
DROP POLICY IF EXISTS frota_docs_insert ON storage.objects;
CREATE POLICY frota_docs_insert ON storage.objects FOR INSERT TO authenticated
    WITH CHECK (bucket_id = 'frota-documentos' AND (storage.foldername(name))[1] = (auth_helpers.get_auth_tenant())::text
                AND public.fn_pode_modulo('frota', 'write'));
DROP POLICY IF EXISTS frota_docs_delete ON storage.objects;
CREATE POLICY frota_docs_delete ON storage.objects FOR DELETE TO authenticated
    USING (bucket_id = 'frota-documentos' AND (storage.foldername(name))[1] = (auth_helpers.get_auth_tenant())::text
           AND public.fn_pode_modulo('frota', 'write'));

-- ── conta a pagar do documento (mesmo caminho do titulo da manutencao) ──
CREATE OR REPLACE FUNCTION public.gerar_conta_pagar_documento(p_id uuid, p_tenant_id uuid, p_fornecedor_id uuid,
    p_vencimento date, p_metodo text DEFAULT NULL, p_documento text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_d record;
    v_alvo text;
    v_fazenda uuid;
    v_conta uuid;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para gerar conta a pagar de documento da frota.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.' USING ERRCODE = '42501';
    END IF;
    SELECT d.* INTO v_d FROM public.frota_documentos d WHERE d.id = p_id AND d.tenant_id = p_tenant_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Documento não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF COALESCE(v_d.valor, 0) <= 0 THEN
        RAISE EXCEPTION 'Informe o valor do documento antes de gerar a conta a pagar.' USING ERRCODE = '22023';
    END IF;
    SELECT m.nome, m.fazenda_id INTO v_alvo, v_fazenda FROM public.maquinas m WHERE m.id = v_d.maquina_id;
    IF v_alvo IS NULL THEN
        SELECT o.nome INTO v_alvo FROM public.frota_operadores o WHERE o.id = v_d.operador_id;
    END IF;
    v_conta := public.fn_frota_titulo_grava(
        v_d.conta_pagar_id, p_tenant_id, v_fazenda, p_fornecedor_id,
        left(initcap(lower(v_d.tipo)) || ' — ' || COALESCE(v_alvo, 'frota'), 200),
        v_d.valor, p_vencimento, NULLIF(btrim(COALESCE(p_metodo, '')), ''),
        public.fn_frota_categoria_financeira(p_tenant_id, 'Documentos de Frota'),
        'Frota: ' || COALESCE(v_alvo, 'frota'), NULLIF(btrim(COALESCE(p_documento, '')), ''),
        COALESCE(v_d.data_emissao, (timezone('America/Sao_Paulo', now()))::date));
    UPDATE public.frota_documentos SET fornecedor_id = p_fornecedor_id, conta_pagar_id = v_conta WHERE id = p_id;
    RETURN jsonb_build_object('success', true, 'conta_pagar_id', v_conta, 'valor', round(v_d.valor, 2));
END;
$function$;
REVOKE ALL ON FUNCTION public.gerar_conta_pagar_documento(uuid, uuid, uuid, date, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.gerar_conta_pagar_documento(uuid, uuid, uuid, date, text, text) TO authenticated;

-- ── CNH vencida: bloqueio opcional (parametro do cliente; padrao 0 = so avisa) ──
CREATE OR REPLACE FUNCTION public.fn_frota_cnh_bloqueia()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_val date;
    v_nome text;
BEGIN
    IF NULLIF(btrim(COALESCE(NEW.operador, '')), '') IS NULL THEN
        RETURN NEW;
    END IF;
    IF public.fn_pecuaria_parametro(NEW.tenant_id, 'frotaBloqueiaCnhVencida', 0, 1, 0) < 1 THEN
        RETURN NEW;
    END IF;
    -- no apontamento so vale para maquina que roda por quilometragem (veiculo na estrada)
    IF TG_TABLE_NAME = 'frota_apontamentos' AND NOT EXISTS (
        SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND public.fn_maquina_usa_km(m.tipo_medidor)) THEN
        RETURN NEW;
    END IF;
    SELECT o.cnh_validade, o.nome INTO v_val, v_nome FROM public.frota_operadores o
     WHERE o.tenant_id = NEW.tenant_id AND o.ativo AND lower(btrim(o.nome)) = lower(btrim(NEW.operador))
     ORDER BY o.created_at DESC LIMIT 1;
    IF v_val IS NOT NULL AND v_val < (timezone('America/Sao_Paulo', now()))::date THEN
        RAISE EXCEPTION 'A CNH de % venceu em %. Renove a CNH no cadastro do operador para lançar este registro.',
            v_nome, to_char(v_val, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS tg_frota_apontamento_cnh ON public.frota_apontamentos;
CREATE TRIGGER tg_frota_apontamento_cnh BEFORE INSERT OR UPDATE OF operador, maquina_id ON public.frota_apontamentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_cnh_bloqueia();
DROP TRIGGER IF EXISTS tg_frota_frete_cnh ON public.frota_fretes;
CREATE TRIGGER tg_frota_frete_cnh BEFORE INSERT OR UPDATE OF operador ON public.frota_fretes
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_cnh_bloqueia();
