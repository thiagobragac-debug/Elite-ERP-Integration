-- PCT-36c (FRO-17): historico de eventos do pneu (instalacao, rodizio, troca de maquina, recapagem, remocao,
-- descarte) e a funcao que registra o evento e ajusta o pneu na mesma transacao.
-- Recapagem soma o custo ao pneu e reinicia a contagem de vida (nova leitura de instalacao e nova vida util).
CREATE TABLE IF NOT EXISTS public.frota_pneu_eventos (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    pneu_id uuid NOT NULL REFERENCES public.frota_pneus(id) ON DELETE CASCADE,
    maquina_id uuid REFERENCES public.maquinas(id) ON DELETE SET NULL,
    tipo text NOT NULL CHECK (tipo IN ('INSTALACAO', 'RODIZIO', 'TROCA_MAQUINA', 'RECAPAGEM', 'REMOCAO', 'DESCARTE')),
    data date NOT NULL DEFAULT (timezone('America/Sao_Paulo', now()))::date,
    medidor numeric CHECK (medidor IS NULL OR medidor >= 0),
    posicao text,
    custo numeric NOT NULL DEFAULT 0 CHECK (custo >= 0),
    observacao text,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);
CREATE INDEX IF NOT EXISTS idx_frota_pneu_eventos_pneu ON public.frota_pneu_eventos (pneu_id, data DESC);
ALTER TABLE public.frota_pneu_eventos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS frota_pneu_eventos_select ON public.frota_pneu_eventos;
CREATE POLICY frota_pneu_eventos_select ON public.frota_pneu_eventos FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS frota_pneu_eventos_insert ON public.frota_pneu_eventos;
CREATE POLICY frota_pneu_eventos_insert ON public.frota_pneu_eventos FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));
GRANT SELECT, INSERT ON public.frota_pneu_eventos TO authenticated;
GRANT ALL ON public.frota_pneu_eventos TO service_role;
DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_pneu_eventos;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_pneu_eventos
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- SECURITY INVOKER: as politicas de linha (cliente e permissao de escrita da Frota) valem para o pneu e o evento.
CREATE OR REPLACE FUNCTION public.frota_pneu_evento(
    p_pneu uuid, p_tipo text, p_data date DEFAULT NULL, p_medidor numeric DEFAULT NULL,
    p_posicao text DEFAULT NULL, p_maquina_destino uuid DEFAULT NULL, p_custo numeric DEFAULT 0,
    p_vida_util numeric DEFAULT NULL, p_observacao text DEFAULT NULL)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_p public.frota_pneus%ROWTYPE;
    v_id uuid;
    v_data date := COALESCE(p_data, (timezone('America/Sao_Paulo', now()))::date);
    v_maq uuid;
BEGIN
    SELECT * INTO v_p FROM public.frota_pneus WHERE id = p_pneu FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Pneu não encontrado.' USING ERRCODE = '23503';
    END IF;
    IF v_p.status = 'DESCARTADO' THEN
        RAISE EXCEPTION 'Este pneu já foi descartado.' USING ERRCODE = '22023';
    END IF;
    IF p_tipo NOT IN ('INSTALACAO', 'RODIZIO', 'TROCA_MAQUINA', 'RECAPAGEM', 'REMOCAO', 'DESCARTE') THEN
        RAISE EXCEPTION 'Tipo de evento inválido.' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(p_custo, 0) < 0 THEN
        RAISE EXCEPTION 'O custo não pode ser negativo.' USING ERRCODE = '22023';
    END IF;
    IF v_data > (timezone('America/Sao_Paulo', now()))::date + 1 THEN
        RAISE EXCEPTION 'A data do evento está no futuro.' USING ERRCODE = '22023';
    END IF;
    v_maq := COALESCE(p_maquina_destino, v_p.maquina_id);

    IF p_tipo IN ('INSTALACAO', 'RODIZIO', 'TROCA_MAQUINA') AND NULLIF(btrim(COALESCE(p_posicao, '')), '') IS NULL THEN
        RAISE EXCEPTION 'Informe a posição do pneu na máquina.' USING ERRCODE = '22023';
    END IF;
    IF p_tipo = 'RODIZIO' AND v_p.status <> 'EM_USO' THEN
        RAISE EXCEPTION 'Só se faz rodízio de pneu em uso.' USING ERRCODE = '22023';
    END IF;
    IF p_tipo = 'TROCA_MAQUINA' AND v_maq = v_p.maquina_id THEN
        RAISE EXCEPTION 'Escolha outra máquina para a troca.' USING ERRCODE = '22023';
    END IF;

    IF p_tipo = 'RODIZIO' THEN
        UPDATE public.frota_pneus SET posicao = btrim(p_posicao) WHERE id = p_pneu;
    ELSIF p_tipo IN ('INSTALACAO', 'TROCA_MAQUINA') THEN
        -- na outra maquina a contagem parte da leitura dela: a leitura e obrigatoria
        IF p_medidor IS NULL THEN
            RAISE EXCEPTION 'Informe a leitura do horímetro/odômetro da máquina na instalação.' USING ERRCODE = '22023';
        END IF;
        UPDATE public.frota_pneus SET maquina_id = v_maq, posicao = btrim(p_posicao), status = 'EM_USO',
               data_instalacao = v_data, medidor_instalacao = p_medidor WHERE id = p_pneu;
    ELSIF p_tipo = 'RECAPAGEM' THEN
        UPDATE public.frota_pneus SET status = 'RECAPADO', custo = COALESCE(custo, 0) + COALESCE(p_custo, 0),
               vida_util_prevista = COALESCE(p_vida_util, vida_util_prevista), medidor_instalacao = NULL WHERE id = p_pneu;
    ELSIF p_tipo = 'REMOCAO' THEN
        UPDATE public.frota_pneus SET status = 'ESTOQUE', medidor_instalacao = NULL WHERE id = p_pneu;
    ELSE
        UPDATE public.frota_pneus SET status = 'DESCARTADO' WHERE id = p_pneu;
    END IF;

    INSERT INTO public.frota_pneu_eventos (tenant_id, pneu_id, maquina_id, tipo, data, medidor, posicao, custo, observacao)
    VALUES (v_p.tenant_id, p_pneu, v_maq, p_tipo, v_data, p_medidor, NULLIF(btrim(COALESCE(p_posicao, '')), ''),
            COALESCE(p_custo, 0), NULLIF(btrim(COALESCE(p_observacao, '')), ''))
    RETURNING id INTO v_id;
    RETURN v_id;
END;
$function$;
REVOKE ALL ON FUNCTION public.frota_pneu_evento(uuid, text, date, numeric, text, uuid, numeric, numeric, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.frota_pneu_evento(uuid, text, date, numeric, text, uuid, numeric, numeric, text) TO authenticated;
