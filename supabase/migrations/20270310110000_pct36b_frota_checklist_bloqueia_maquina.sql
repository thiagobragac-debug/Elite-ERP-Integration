-- PCT-36b (FRO-14 itens 2 a 4) — checklist reprovado.
--  * Item crítico reprovado: além da OS (já feita no PCT-36), a máquina "Operacional" passa a
--    "Quebrada" (status broken) quando o parâmetro do cliente `frotaChecklistBloqueia` é 1 (padrão
--    1; 0 desliga). A OS corretiva concluída devolve a máquina a "Operacional" (gatilho existente).
--    Máquina que já está na oficina (maintenance) ou baixada não muda.
--  * Item NÃO crítico reprovado: vira linha de uma única OS corretiva aberta "Pendências do
--    checklist" por máquina (não bloqueia).
--  * Liberar a máquina sem concluir a OS: RPC `frota_liberar_maquina` (frota_manutencao:write),
--    com motivo obrigatório gravado em `frota_liberacoes` (mais a auditoria da tabela maquinas).
-- Partiu da definição viva de fn_frota_checklist_abre_os (PCT-36, aplicada).

CREATE TABLE IF NOT EXISTS public.frota_liberacoes (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid REFERENCES public.fazendas(id),
    maquina_id uuid NOT NULL REFERENCES public.maquinas(id) ON DELETE CASCADE,
    motivo text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    created_by uuid DEFAULT auth.uid()
);
CREATE INDEX IF NOT EXISTS idx_frota_liberacoes_maquina ON public.frota_liberacoes (maquina_id, created_at DESC);
COMMENT ON TABLE public.frota_liberacoes IS 'Máquina liberada com checklist reprovado, sem concluir a OS; só entra por frota_liberar_maquina.';
ALTER TABLE public.frota_liberacoes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS frota_liberacoes_select ON public.frota_liberacoes;
CREATE POLICY frota_liberacoes_select ON public.frota_liberacoes FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP TRIGGER IF EXISTS a00_restricao_fazenda ON public.frota_liberacoes;
CREATE TRIGGER a00_restricao_fazenda BEFORE INSERT OR DELETE OR UPDATE ON public.frota_liberacoes
    FOR EACH ROW EXECUTE FUNCTION public.fn_restricao_fazenda_gatilho();
DROP TRIGGER IF EXISTS tr_audit_elite ON public.frota_liberacoes;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.frota_liberacoes
    FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

CREATE OR REPLACE FUNCTION public.fn_frota_checklist_abre_os()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_status text;
    v_descricao text;
    v_criticos text;
    v_leves text;
    v_os uuid;
    v_linha text;
BEGIN
    IF NEW.status NOT IN ('BLOQUEIO', 'ATENCAO') THEN
        RETURN NEW;
    END IF;

    SELECT m.status INTO v_status FROM public.maquinas m WHERE m.id = NEW.maquina_id;
    IF v_status = 'inactive' THEN
        RETURN NEW;
    END IF;

    SELECT string_agg(i->>'item', ', ') FILTER (WHERE COALESCE((i->>'critico')::boolean, false)),
           string_agg(i->>'item', ', ') FILTER (WHERE NOT COALESCE((i->>'critico')::boolean, false))
      INTO v_criticos, v_leves
      FROM jsonb_array_elements(NEW.itens) i
     WHERE (i->>'ok')::boolean = false;

    -- ── item crítico: OS corretiva do checklist (a falha nova entra na OS existente) ──
    IF NEW.status = 'BLOQUEIO' AND v_criticos IS NOT NULL THEN
        SELECT o.id INTO v_os
          FROM public.manutencao_frota o
         WHERE o.maquina_id = NEW.maquina_id AND o.checklist_id IS NOT NULL
           AND o.tipo = 'corretiva' AND o.status IN ('open', 'in_progress', 'waiting_parts')
           AND o.descricao NOT LIKE 'Pendências do checklist%'
         ORDER BY o.data_inicio DESC, o.created_at DESC LIMIT 1;
        IF v_os IS NOT NULL THEN
            v_linha := to_char(NEW.data, 'DD/MM') || ': ' || v_criticos;
            UPDATE public.manutencao_frota o
               SET descricao = COALESCE(o.descricao, '') || E'\n' || v_linha
             WHERE o.id = v_os AND position(v_linha in COALESCE(o.descricao, '')) = 0;
        ELSE
            v_descricao := 'Checklist reprovado: ' || v_criticos
                           || COALESCE(' — ' || NULLIF(btrim(NEW.observacao), ''), '');
            INSERT INTO public.manutencao_frota (
                tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status, valor_medidor, checklist_id
            ) VALUES (
                NEW.tenant_id, NEW.fazenda_id, NEW.maquina_id, 'corretiva', v_descricao, NEW.data, 'open',
                NEW.leitura_medidor, NEW.id
            );
        END IF;

        -- máquina operacional passa a quebrada (parâmetro do cliente; 0 desliga)
        IF public.fn_pecuaria_parametro(NEW.tenant_id, 'frotaChecklistBloqueia', 0, 1, 1) >= 1 THEN
            UPDATE public.maquinas SET status = 'broken'
             WHERE id = NEW.maquina_id AND tenant_id = NEW.tenant_id AND status = 'active';
        END IF;
    END IF;

    -- ── item não crítico: uma OS "Pendências do checklist" aberta por máquina ──
    IF v_leves IS NOT NULL THEN
        SELECT o.id INTO v_os
          FROM public.manutencao_frota o
         WHERE o.maquina_id = NEW.maquina_id
           AND o.tipo = 'corretiva' AND o.status IN ('open', 'in_progress', 'waiting_parts')
           AND o.descricao LIKE 'Pendências do checklist%'
         ORDER BY o.data_inicio DESC, o.created_at DESC LIMIT 1;
        IF v_os IS NOT NULL THEN
            v_linha := to_char(NEW.data, 'DD/MM') || ': ' || v_leves;
            UPDATE public.manutencao_frota o
               SET descricao = COALESCE(o.descricao, '') || E'\n' || v_linha
             WHERE o.id = v_os AND position(v_linha in COALESCE(o.descricao, '')) = 0;
        ELSE
            INSERT INTO public.manutencao_frota (
                tenant_id, fazenda_id, maquina_id, tipo, descricao, data_inicio, status, valor_medidor, checklist_id
            ) VALUES (
                NEW.tenant_id, NEW.fazenda_id, NEW.maquina_id, 'corretiva',
                'Pendências do checklist: ' || v_leves, NEW.data, 'open', NEW.leitura_medidor, NULL
            );
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.frota_liberar_maquina(p_maquina uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_m record;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_manutencao', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode liberar máquina bloqueada.' USING ERRCODE = '42501';
    END IF;
    SELECT m.id, m.tenant_id, m.fazenda_id, m.nome, m.status INTO v_m
      FROM public.maquinas m WHERE m.id = p_maquina FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Máquina não encontrada.' USING ERRCODE = '23503';
    END IF;
    IF v_m.tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_m.tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: máquina de outro cliente.' USING ERRCODE = '42501';
    END IF;
    IF v_m.status <> 'broken' THEN
        RAISE EXCEPTION 'A máquina "%" não está bloqueada (situação atual: %).', v_m.nome, v_m.status USING ERRCODE = '22023';
    END IF;
    IF NULLIF(btrim(COALESCE(p_motivo, '')), '') IS NULL THEN
        RAISE EXCEPTION 'Informe o motivo da liberação (quem autorizou e por quê).' USING ERRCODE = '22023';
    END IF;
    INSERT INTO public.frota_liberacoes (tenant_id, fazenda_id, maquina_id, motivo)
    VALUES (v_m.tenant_id, v_m.fazenda_id, v_m.id, btrim(p_motivo));
    UPDATE public.maquinas SET status = 'active' WHERE id = v_m.id;
    RETURN jsonb_build_object('success', true);
END;
$function$;
REVOKE ALL ON FUNCTION public.frota_liberar_maquina(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.frota_liberar_maquina(uuid, text) TO authenticated;
