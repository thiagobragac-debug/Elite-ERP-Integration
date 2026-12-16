-- PCT-36c (FRO-18, parte): novos tipos de documento (IPVA, RNTRC/ANTT, inspecao, treinamento, toxicologico) e
-- "Renovar": cria o documento novo copiando tipo/emissor e arquiva o antigo na mesma transacao.
-- Anexo de arquivo, documento por operador, conta a pagar e bloqueio por CNH ficam para outro pacote.
ALTER TABLE public.frota_documentos ADD COLUMN IF NOT EXISTS substitui_id uuid REFERENCES public.frota_documentos(id) ON DELETE SET NULL;
ALTER TABLE public.frota_documentos DROP CONSTRAINT IF EXISTS frota_documentos_tipo_check;
ALTER TABLE public.frota_documentos ADD CONSTRAINT frota_documentos_tipo_check
    CHECK (tipo = ANY (ARRAY['LICENCIAMENTO','SEGURO','TACOGRAFO','GARANTIA','OUTRO','IPVA','RNTRC','INSPECAO','TREINAMENTO','TOXICOLOGICO']));

-- SECURITY INVOKER: as politicas de linha da tabela (cliente e permissao) valem para as duas gravacoes.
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
    INSERT INTO public.frota_documentos (tenant_id, maquina_id, tipo, numero, emissor, data_emissao, validade, valor, observacao, ativo, substitui_id)
    VALUES (v_old.tenant_id, v_old.maquina_id, v_old.tipo, COALESCE(NULLIF(btrim(p_numero), ''), v_old.numero), v_old.emissor,
            COALESCE(p_data_emissao, (timezone('America/Sao_Paulo', now()))::date), p_validade, COALESCE(p_valor, v_old.valor),
            COALESCE(NULLIF(btrim(p_observacao), ''), v_old.observacao), true, v_old.id)
    RETURNING id INTO v_new;
    UPDATE public.frota_documentos SET ativo = false WHERE id = v_old.id;
    RETURN v_new;
END;
$function$;
REVOKE ALL ON FUNCTION public.frota_documento_renovar(uuid, date, text, date, numeric, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.frota_documento_renovar(uuid, date, text, date, numeric, text) TO authenticated;
