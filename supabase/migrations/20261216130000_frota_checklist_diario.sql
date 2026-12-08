-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — checklist diário da máquina (pré-operação), feito pelo operador no celular
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: a inspeção de rotina (óleo, água, freios, luzes, vazamentos) não era registrada; quebra
-- que o operador viu na saída do pátio só virava OS depois da pane.
--
-- Regras:
--   * o checklist é um registro único por inspeção (várias por dia são aceitas: turnos).
--   * o id é gerado no aparelho: reenviar o mesmo checklist (fila offline, sem sinal no curral) não
--     duplica; o servidor recusa a chave repetida e o aplicativo conta como entregue.
--   * itens: lista não vazia de { item, ok, critico, obs }; o servidor define o status:
--       BLOQUEIO  — algum item CRÍTICO reprovado (máquina não deveria sair);
--       ATENCAO   — algum item não crítico reprovado;
--       OK        — tudo aprovado.
--   * a máquina é do mesmo cliente; data não passa de amanhã; leitura do medidor >= 0.
--   * o checklist não altera o status da máquina (quem decide é a manutenção); ele alimenta os
--     avisos e o histórico. Escrita exige 'frota' write; exclusão exige 'frota' delete.
-- Idempotente. Não apaga dados.

CREATE TABLE IF NOT EXISTS public.frota_checklists (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid REFERENCES public.fazendas(id),
    maquina_id uuid NOT NULL REFERENCES public.maquinas(id) ON DELETE CASCADE,
    data date NOT NULL DEFAULT ((timezone('America/Sao_Paulo', now()))::date),
    operador text,
    leitura_medidor numeric CHECK (leitura_medidor IS NULL OR leitura_medidor >= 0),
    itens jsonb NOT NULL,
    status text NOT NULL DEFAULT 'OK' CHECK (status IN ('OK', 'ATENCAO', 'BLOQUEIO')),
    observacao text,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);

CREATE INDEX IF NOT EXISTS idx_frota_checklists_tenant ON public.frota_checklists (tenant_id, data DESC);
CREATE INDEX IF NOT EXISTS idx_frota_checklists_maquina ON public.frota_checklists (maquina_id, data DESC);

COMMENT ON TABLE public.frota_checklists IS 'Inspeção diária da máquina; o status é calculado dos itens reprovados.';

ALTER TABLE public.frota_checklists ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS frota_checklists_select ON public.frota_checklists;
CREATE POLICY frota_checklists_select ON public.frota_checklists FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP POLICY IF EXISTS frota_checklists_insert ON public.frota_checklists;
CREATE POLICY frota_checklists_insert ON public.frota_checklists FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_checklists_update ON public.frota_checklists;
CREATE POLICY frota_checklists_update ON public.frota_checklists FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_checklists_delete ON public.frota_checklists;
CREATE POLICY frota_checklists_delete ON public.frota_checklists FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'delete')));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.frota_checklists TO authenticated;
GRANT ALL ON public.frota_checklists TO service_role;

CREATE OR REPLACE FUNCTION public.fn_frota_checklist_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_item jsonb;
    v_falha_critica boolean := false;
    v_falha boolean := false;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.tenant_id = NEW.tenant_id) THEN
        RAISE EXCEPTION 'Máquina inválida para este cliente.' USING ERRCODE = '23503';
    END IF;
    IF NEW.data > (timezone('America/Sao_Paulo', now()))::date + 1 THEN
        RAISE EXCEPTION 'A data do checklist (%) está no futuro.', to_char(NEW.data, 'DD/MM/YYYY') USING ERRCODE = '22023';
    END IF;
    IF NEW.itens IS NULL OR jsonb_typeof(NEW.itens) <> 'array' OR jsonb_array_length(NEW.itens) = 0 THEN
        RAISE EXCEPTION 'O checklist precisa de pelo menos um item.' USING ERRCODE = '22023';
    END IF;
    FOR v_item IN SELECT * FROM jsonb_array_elements(NEW.itens) LOOP
        IF jsonb_typeof(v_item) <> 'object'
           OR NULLIF(btrim(COALESCE(v_item->>'item', '')), '') IS NULL
           OR jsonb_typeof(v_item->'ok') IS DISTINCT FROM 'boolean' THEN
            RAISE EXCEPTION 'Item de checklist inválido: informe o nome do item e se está OK.' USING ERRCODE = '22023';
        END IF;
        IF (v_item->>'ok')::boolean = false THEN
            v_falha := true;
            IF COALESCE((v_item->>'critico')::boolean, false) THEN
                v_falha_critica := true;
            END IF;
        END IF;
    END LOOP;
    NEW.status := CASE WHEN v_falha_critica THEN 'BLOQUEIO' WHEN v_falha THEN 'ATENCAO' ELSE 'OK' END;
    NEW.operador := NULLIF(btrim(COALESCE(NEW.operador, '')), '');
    NEW.observacao := NULLIF(btrim(COALESCE(NEW.observacao, '')), '');
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_checklist_valida ON public.frota_checklists;
CREATE TRIGGER tg_frota_checklist_valida
    BEFORE INSERT OR UPDATE ON public.frota_checklists
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_checklist_valida();

DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_checklists;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_checklists
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

CREATE OR REPLACE VIEW public.vw_frota_checklists
WITH (security_invoker = true) AS
SELECT c.*,
       m.nome AS maquina_nome,
       m.placa AS maquina_placa,
       (SELECT count(*) FROM jsonb_array_elements(c.itens) i WHERE (i->>'ok')::boolean = false) AS qtd_reprovados
  FROM public.frota_checklists c
  JOIN public.maquinas m ON m.id = c.maquina_id;

GRANT SELECT ON public.vw_frota_checklists TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
