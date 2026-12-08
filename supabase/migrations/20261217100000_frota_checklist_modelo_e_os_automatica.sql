-- ════════════════════════════════════════════════════════════════════════════════════════════
-- FROTA — modelo de checklist por cliente + OS corretiva aberta sozinha no checklist reprovado
-- ════════════════════════════════════════════════════════════════════════════════════════════
-- Antes: a lista de itens do checklist era fixa no aplicativo (a mesma para todo cliente) e um
-- item crítico reprovado só gerava aviso; alguém precisava lembrar de abrir a OS.
--
-- Regras:
--   * frota_checklist_modelos: um modelo por (cliente, tipo de máquina); itens = lista não vazia de
--     { item, critico }. Sem modelo do cliente, o aplicativo usa o modelo padrão embutido.
--   * checklist com status BLOQUEIO abre sozinho uma OS corretiva (status 'open') para a máquina,
--     descrevendo os itens críticos reprovados, ligada ao checklist (manutencao_frota.checklist_id).
--   * uma OS por checklist (índice único) e nenhuma nova se a máquina já tem OS corretiva aberta
--     ligada a outro checklist: a falha repetida entra na OS existente, não cria duplicata.
--   * máquina baixada (inactive) não recebe OS. A criação roda como dono da função porque o
--     operador do celular pode ter só permissão de escrita no checklist, não na manutenção.
--   * o checklist não muda o status da máquina; quem decide é a manutenção.
-- Idempotente. Não apaga dados.

CREATE TABLE IF NOT EXISTS public.frota_checklist_modelos (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    tipo_maquina text NOT NULL,
    itens jsonb NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid(),
    UNIQUE (tenant_id, tipo_maquina)
);

COMMENT ON TABLE public.frota_checklist_modelos IS 'Lista de itens do checklist diário definida pelo cliente, por tipo de máquina.';

ALTER TABLE public.frota_checklist_modelos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS frota_checklist_modelos_select ON public.frota_checklist_modelos;
CREATE POLICY frota_checklist_modelos_select ON public.frota_checklist_modelos FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());

DROP POLICY IF EXISTS frota_checklist_modelos_insert ON public.frota_checklist_modelos;
CREATE POLICY frota_checklist_modelos_insert ON public.frota_checklist_modelos FOR INSERT TO authenticated
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_checklist_modelos_update ON public.frota_checklist_modelos;
CREATE POLICY frota_checklist_modelos_update ON public.frota_checklist_modelos FOR UPDATE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin()
                OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'write')));

DROP POLICY IF EXISTS frota_checklist_modelos_delete ON public.frota_checklist_modelos;
CREATE POLICY frota_checklist_modelos_delete ON public.frota_checklist_modelos FOR DELETE TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('frota', 'delete')));

GRANT SELECT, INSERT, UPDATE, DELETE ON public.frota_checklist_modelos TO authenticated;
GRANT ALL ON public.frota_checklist_modelos TO service_role;

CREATE OR REPLACE FUNCTION public.fn_frota_checklist_modelo_valida()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_item jsonb;
BEGIN
    NEW.tipo_maquina := btrim(COALESCE(NEW.tipo_maquina, ''));
    IF NEW.tipo_maquina = '' THEN
        RAISE EXCEPTION 'Informe o tipo de máquina do modelo.' USING ERRCODE = '22023';
    END IF;
    IF NEW.itens IS NULL OR jsonb_typeof(NEW.itens) <> 'array' OR jsonb_array_length(NEW.itens) = 0 THEN
        RAISE EXCEPTION 'O modelo precisa de pelo menos um item.' USING ERRCODE = '22023';
    END IF;
    FOR v_item IN SELECT * FROM jsonb_array_elements(NEW.itens) LOOP
        IF jsonb_typeof(v_item) <> 'object' OR NULLIF(btrim(COALESCE(v_item->>'item', '')), '') IS NULL THEN
            RAISE EXCEPTION 'Item de modelo inválido: informe o nome do item.' USING ERRCODE = '22023';
        END IF;
    END LOOP;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tg_frota_checklist_modelo_valida ON public.frota_checklist_modelos;
CREATE TRIGGER tg_frota_checklist_modelo_valida
    BEFORE INSERT OR UPDATE ON public.frota_checklist_modelos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_checklist_modelo_valida();

DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_checklist_modelos;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR UPDATE OR DELETE ON public.frota_checklist_modelos
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

-- ── OS ligada ao checklist ─────────────────────────────────────────────────────────────────
ALTER TABLE public.manutencao_frota
    ADD COLUMN IF NOT EXISTS checklist_id uuid REFERENCES public.frota_checklists(id) ON DELETE SET NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_manutencao_frota_checklist
    ON public.manutencao_frota (checklist_id) WHERE checklist_id IS NOT NULL;

COMMENT ON COLUMN public.manutencao_frota.checklist_id IS 'Checklist reprovado (item crítico) que originou a OS corretiva.';

CREATE OR REPLACE FUNCTION public.fn_frota_checklist_abre_os()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
    v_descricao text;
BEGIN
    IF NEW.status <> 'BLOQUEIO' THEN
        RETURN NEW;
    END IF;

    SELECT m.status INTO v_status FROM public.maquinas m WHERE m.id = NEW.maquina_id;
    IF v_status = 'inactive' THEN
        RETURN NEW;
    END IF;

    -- já existe OS corretiva aberta da máquina vinda de checklist: a falha entra nela
    IF EXISTS (
        SELECT 1 FROM public.manutencao_frota o
         WHERE o.maquina_id = NEW.maquina_id AND o.checklist_id IS NOT NULL
           AND o.tipo = 'corretiva' AND o.status IN ('open', 'in_progress')
    ) THEN
        RETURN NEW;
    END IF;

    SELECT 'Checklist reprovado: ' || string_agg(i->>'item', ', ')
           || COALESCE(' — ' || NULLIF(btrim(NEW.observacao), ''), '')
      INTO v_descricao
      FROM jsonb_array_elements(NEW.itens) i
     WHERE (i->>'ok')::boolean = false AND COALESCE((i->>'critico')::boolean, false);

    INSERT INTO public.manutencao_frota (
        tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status, valor_medidor, checklist_id
    ) VALUES (
        NEW.tenant_id, NEW.fazenda_id, NEW.maquina_id, 'corretiva', v_descricao, NEW.data, 'open',
        NEW.leitura_medidor, NEW.id
    );
    RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_frota_checklist_abre_os() FROM PUBLIC, anon;

DROP TRIGGER IF EXISTS tg_frota_checklist_abre_os ON public.frota_checklists;
CREATE TRIGGER tg_frota_checklist_abre_os
    AFTER INSERT ON public.frota_checklists
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_checklist_abre_os();

NOTIFY pgrst, 'reload schema';
