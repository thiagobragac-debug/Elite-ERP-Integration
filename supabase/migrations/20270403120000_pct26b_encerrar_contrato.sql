-- PCT-26 (pendências) · Encerrar contrato e `completed` automático.
--
-- Regra de negócio (a mesma que o frontend mostra):
--   mínimo do contrato = contratado × (1 − tolerância%/100); "dentro da tolerância" = |contratado − entregue| ≤ contratado × tolerância%.
--   Exemplo: 300 @ com 5% → banda de 285 a 315 @. 290 @ entregues = dentro (faltam 10 ≤ 15); 280 @ = fora (faltam 20 > 15).
--   O contrato (venda, aprovado) fica "completed" sozinho, motivo ENTREGA, quando entregue ≥ mínimo.
--   Contrato com preço a fixar (to_fix) ou referência de bolsa (exchange) só fecha quando o fixado cobre o entregue.
--   Se uma nota é cancelada e o entregue cai abaixo do mínimo, um contrato fechado por ENTREGA reabre sozinho.
--   Encerrar à mão (RPC contrato_encerrar) exige motivo e vale mesmo com saldo; só a ação "Reabrir" volta o contrato.
--   Contrato encerrado à mão não recebe novas notas até ser reaberto.
--
-- Partiu das definições VIVAS (pg_get_functiondef) de fn_contrato_recalcular_entrega em 16/12/2026.
-- Guardas das RPCs: auth.uid, pode_acessar_tenant, exige_fazenda (/*pct05-fazenda*/), fn_pode_modulo, search_path.

-- 1) Auditoria do encerramento ------------------------------------------------------------------------------
ALTER TABLE public.contratos
    ADD COLUMN IF NOT EXISTS encerrado_em timestamptz,
    ADD COLUMN IF NOT EXISTS encerrado_por uuid,
    ADD COLUMN IF NOT EXISTS encerramento_motivo text,
    ADD COLUMN IF NOT EXISTS encerramento_obs text;

ALTER TABLE public.contratos DROP CONSTRAINT IF EXISTS contratos_encerramento_chk;
ALTER TABLE public.contratos ADD CONSTRAINT contratos_encerramento_chk CHECK (
    encerramento_motivo IS NULL
    OR (encerramento_motivo IN ('ENTREGA', 'MANUAL') AND status = 'completed')
);

-- 2) Só a função muda o status para completed (e de volta) ---------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_contratos_encerramento()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF current_setting('app.contrato_encerramento', true) = 'on' THEN
        RETURN NEW;
    END IF;
    IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF NEW.status = 'completed' THEN
            RAISE EXCEPTION 'Para encerrar o contrato use a ação "Encerrar contrato" (com o motivo).' USING ERRCODE = 'P0001';
        ELSIF OLD.status = 'completed' THEN
            RAISE EXCEPTION 'Para reabrir o contrato use a ação "Reabrir contrato".' USING ERRCODE = 'P0001';
        END IF;
    END IF;
    RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION public.trg_contratos_encerramento() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_contratos_encerramento ON public.contratos;
CREATE TRIGGER trg_contratos_encerramento BEFORE UPDATE OF status ON public.contratos
    FOR EACH ROW EXECUTE FUNCTION public.trg_contratos_encerramento();

-- 3) Recalcula a entrega e decide o encerramento automático --------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_contrato_recalcular_entrega(p_contrato_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v     numeric;
    ct    public.contratos%ROWTYPE;
    v_min numeric;
    v_fix numeric;
    v_ok  boolean;
BEGIN
    IF p_contrato_id IS NULL THEN
        RETURN;
    END IF;
    SELECT COALESCE(round(SUM(public.fn_contrato_converte(i.quantidade, i.unidade, i.base_peso, k.unidade)), 3), 0)
      INTO v
      FROM public.contratos k
      LEFT JOIN public.notas_saida n ON n.contrato_id = k.id AND n.status IS DISTINCT FROM 'canceled'
      LEFT JOIN public.notas_saida_itens i ON i.nota_id = n.id
     WHERE k.id = p_contrato_id;
    UPDATE public.contratos SET volume_entregue = COALESCE(v, 0)
     WHERE id = p_contrato_id AND volume_entregue IS DISTINCT FROM COALESCE(v, 0);

    SELECT * INTO ct FROM public.contratos WHERE id = p_contrato_id;
    IF NOT FOUND OR ct.quantidade IS NULL OR ct.quantidade <= 0 OR ct.aprovacao IS DISTINCT FROM 'APROVADO' THEN
        RETURN;
    END IF;

    v_min := round(ct.quantidade * (1 - COALESCE(ct.tolerancia_pct, 0) / 100), 3);
    v_ok := ct.volume_entregue > 0 AND ct.volume_entregue >= v_min;
    IF v_ok AND ct.mecanismo_preco IN ('to_fix', 'exchange') THEN
        SELECT COALESCE(SUM(quantidade), 0) INTO v_fix FROM public.contratos_fixacoes WHERE contrato_id = ct.id;
        v_ok := v_fix >= ct.volume_entregue - 0.001;
    END IF;

    PERFORM set_config('app.contrato_encerramento', 'on', true);
    IF ct.status = 'active' AND v_ok THEN
        UPDATE public.contratos
           SET status = 'completed', encerramento_motivo = 'ENTREGA', encerrado_em = now(), encerrado_por = NULL, encerramento_obs = NULL
         WHERE id = ct.id;
    ELSIF ct.status = 'completed' AND ct.encerramento_motivo = 'ENTREGA' AND NOT v_ok THEN
        UPDATE public.contratos
           SET status = 'active', encerramento_motivo = NULL, encerrado_em = NULL, encerrado_por = NULL, encerramento_obs = NULL
         WHERE id = ct.id;
    END IF;
    PERFORM set_config('app.contrato_encerramento', '', true);
END
$function$;
REVOKE ALL ON FUNCTION public.fn_contrato_recalcular_entrega(uuid) FROM PUBLIC, anon, authenticated;

-- Fixar/remover fixação também decide o encerramento dos contratos a fixar.
CREATE OR REPLACE FUNCTION public.trg_contrato_fixacao_recalcula()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP IN ('INSERT', 'UPDATE') THEN
        PERFORM public.fn_contrato_recalcular_entrega(NEW.contrato_id);
    END IF;
    IF TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND OLD.contrato_id IS DISTINCT FROM NEW.contrato_id) THEN
        PERFORM public.fn_contrato_recalcular_entrega(OLD.contrato_id);
    END IF;
    RETURN NULL;
END
$function$;
REVOKE ALL ON FUNCTION public.trg_contrato_fixacao_recalcula() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_contrato_fixacao_recalcula ON public.contratos_fixacoes;
CREATE TRIGGER trg_contrato_fixacao_recalcula AFTER INSERT OR UPDATE OR DELETE ON public.contratos_fixacoes
    FOR EACH ROW EXECUTE FUNCTION public.trg_contrato_fixacao_recalcula();

-- 4) Contrato encerrado à mão não recebe nota nova ------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_nota_contrato_nao_encerrado()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE k public.contratos%ROWTYPE;
BEGIN
    IF NEW.contrato_id IS NULL OR (TG_OP = 'UPDATE' AND NEW.contrato_id IS NOT DISTINCT FROM OLD.contrato_id) THEN
        RETURN NEW;
    END IF;
    SELECT * INTO k FROM public.contratos WHERE id = NEW.contrato_id;
    IF FOUND AND k.status = 'completed' AND k.encerramento_motivo IS DISTINCT FROM 'ENTREGA' THEN
        RAISE EXCEPTION 'O contrato % foi encerrado: reabra-o para vincular novas notas.', COALESCE(k.numero_contrato, '') USING ERRCODE = 'P0001';
    END IF;
    RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION public.trg_nota_contrato_nao_encerrado() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_nota_contrato_nao_encerrado ON public.notas_saida;
CREATE TRIGGER trg_nota_contrato_nao_encerrado BEFORE INSERT OR UPDATE OF contrato_id ON public.notas_saida
    FOR EACH ROW EXECUTE FUNCTION public.trg_nota_contrato_nao_encerrado();

-- 5) Ações do usuário -----------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.contrato_encerrar(p_contrato_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE k public.contratos%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO k FROM public.contratos WHERE id = p_contrato_id FOR UPDATE;
    IF NOT FOUND OR NOT auth_helpers.pode_acessar_tenant(k.tenant_id) THEN
        RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '42501';
    END IF;
    IF k.fazenda_id IS NOT NULL THEN
        PERFORM auth_helpers.exige_fazenda(k.fazenda_id); /*pct05-fazenda*/
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode encerrar contrato.' USING ERRCODE = '42501';
    END IF;
    IF k.status <> 'active' THEN
        RAISE EXCEPTION 'O contrato já está encerrado.' USING ERRCODE = 'P0001';
    END IF;
    IF p_motivo IS NULL OR length(btrim(p_motivo)) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do encerramento (mínimo 5 caracteres).' USING ERRCODE = 'P0001';
    END IF;
    PERFORM set_config('app.contrato_encerramento', 'on', true);
    UPDATE public.contratos
       SET status = 'completed', encerramento_motivo = 'MANUAL', encerrado_em = now(), encerrado_por = auth.uid(),
           encerramento_obs = btrim(p_motivo)
     WHERE id = k.id;
    PERFORM set_config('app.contrato_encerramento', '', true);
    RETURN jsonb_build_object(
        'contratado', k.quantidade,
        'entregue', k.volume_entregue,
        'saldo', GREATEST(0, COALESCE(k.quantidade, 0) - k.volume_entregue)
    );
END
$function$;
REVOKE ALL ON FUNCTION public.contrato_encerrar(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.contrato_encerrar(uuid, text) TO authenticated;

CREATE OR REPLACE FUNCTION public.contrato_reabrir(p_contrato_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE k public.contratos%ROWTYPE;
BEGIN
    IF auth.uid() IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    SELECT * INTO k FROM public.contratos WHERE id = p_contrato_id FOR UPDATE;
    IF NOT FOUND OR NOT auth_helpers.pode_acessar_tenant(k.tenant_id) THEN
        RAISE EXCEPTION 'Contrato não encontrado.' USING ERRCODE = '42501';
    END IF;
    IF k.fazenda_id IS NOT NULL THEN
        PERFORM auth_helpers.exige_fazenda(k.fazenda_id); /*pct05-fazenda*/
    END IF;
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode reabrir contrato.' USING ERRCODE = '42501';
    END IF;
    IF k.status <> 'completed' THEN
        RAISE EXCEPTION 'O contrato já está vigente.' USING ERRCODE = 'P0001';
    END IF;
    PERFORM set_config('app.contrato_encerramento', 'on', true);
    UPDATE public.contratos
       SET status = 'active', encerramento_motivo = NULL, encerrado_em = NULL, encerrado_por = NULL, encerramento_obs = NULL
     WHERE id = k.id;
    PERFORM set_config('app.contrato_encerramento', '', true);
END
$function$;
REVOKE ALL ON FUNCTION public.contrato_reabrir(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.contrato_reabrir(uuid) TO authenticated;

-- 6) Contratos que já têm nota passam pela regra nova ----------------------------------------------------------
DO $$
DECLARE r record;
BEGIN
    FOR r IN SELECT DISTINCT contrato_id FROM public.notas_saida WHERE contrato_id IS NOT NULL LOOP
        PERFORM public.fn_contrato_recalcular_entrega(r.contrato_id);
    END LOOP;
END $$;
