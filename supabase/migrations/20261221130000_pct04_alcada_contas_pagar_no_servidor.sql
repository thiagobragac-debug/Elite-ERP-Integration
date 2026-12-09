-- PCT-04 / FIN-07: a alçada do contas a pagar é imposta no servidor.
--
-- Antes: quem colocava o título na fila de aprovação era o navegador, depois de gravar, e só na tela
-- Contas a Pagar. Ficavam de fora: lançamento pelo Fluxo de Caixa, "lançar direto" da conciliação, parcelado
-- (só a primeira parcela entrava), lançamento "já pago" e qualquer RPC que cria título.
--
-- Agora:
--  1. gatilho AFTER INSERT em contas_pagar (SECURITY DEFINER): se há regra ativa do módulo "Contas a Pagar"
--     cuja faixa cobre o valor, entra um item na approval_queue (uma vez por título; parcelado: UM item por
--     grupo, no valor do compromisso total = parcela × número de parcelas, ligado à 1ª parcela);
--  2. títulos que nascem de documento que já passou por aprovação/controle próprio NÃO entram: nota de
--     entrada (nota_entrada_id), compra de animais (compra_id), financiamento (financiamento_id) e Frota
--     (centro de custo "Frota…"). Decisão provisória — confirmar com o dono se frota e financiamento entram;
--  3. o gatilho que impede a baixa (fn_conta_pagar_exige_aprovacao) passa a olhar o grupo de parcelas:
--     item pendente/rejeitado em QUALQUER parcela do grupo bloqueia a baixa de todas;
--  4. excluir o título descarta o item pendente da fila (não deixa fantasma na Central).
-- O front deixa de gravar na fila (usePaymentMutation.ts), para não duplicar.

CREATE OR REPLACE FUNCTION public.fn_conta_pagar_enfileira_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_valor  numeric;
    v_stages int;
    v_email  text;
BEGIN
    -- Aumento de valor depois do lançamento também passa pela alçada (senão bastaria lançar pequeno e editar).
    IF TG_OP = 'UPDATE' AND (upper(coalesce(NEW.status, '')) = 'PAGO' OR coalesce(NEW.valor_total, 0) <= coalesce(OLD.valor_total, 0)) THEN
        RETURN NEW;
    END IF;
    -- Origem com aprovação/controle próprio: não passa pela alçada do contas a pagar.
    IF NEW.nota_entrada_id IS NOT NULL OR NEW.compra_id IS NOT NULL OR NEW.financiamento_id IS NOT NULL
       OR lower(coalesce(NEW.centro_custo, '')) LIKE 'frota%' THEN
        RETURN NEW;
    END IF;
    -- Parcelado: só a primeira parcela cria o item, no valor do compromisso inteiro.
    IF NEW.grupo_parcelas IS NOT NULL AND coalesce(NEW.parcela_num, 1) > 1 THEN
        RETURN NEW;
    END IF;

    v_valor := CASE WHEN TG_OP = 'UPDATE' THEN coalesce(NEW.valor_total, 0) ELSE coalesce(NEW.valor_original, NEW.valor_total, 0) END
               * CASE WHEN NEW.grupo_parcelas IS NOT NULL THEN greatest(coalesce(NEW.parcela_total, 1), 1) ELSE 1 END;

    SELECT max(r.stages) INTO v_stages
      FROM public.approval_rules r
     WHERE r.tenant_id = NEW.tenant_id
       AND r.module = 'Contas a Pagar'
       AND coalesce(r.active, false)
       AND coalesce(r.min_amount, 0) <= v_valor
       AND (r.max_amount IS NULL OR r.max_amount >= v_valor);
    IF v_stages IS NULL THEN
        RETURN NEW;
    END IF;

    IF EXISTS (SELECT 1 FROM public.approval_queue q
                WHERE q.tenant_id = NEW.tenant_id AND q.reference_table = 'contas_pagar'
                  AND q.reference_id = NEW.id::text) THEN
        -- Já há item: se o valor passou do que foi (ou está sendo) aprovado, o item volta a pendente no valor novo.
        UPDATE public.approval_queue q
           SET amount = v_valor, status = 'pending', current_stage = 1, total_stages = v_stages
         WHERE q.tenant_id = NEW.tenant_id AND q.reference_table = 'contas_pagar'
           AND q.reference_id = NEW.id::text AND coalesce(q.amount, 0) < v_valor;
        RETURN NEW;
    END IF;

    SELECT u.email INTO v_email FROM auth.users u WHERE u.id = auth.uid();

    INSERT INTO public.approval_queue
        (tenant_id, farm_id, type, reference_id, reference_table, description, requester, amount,
         status, current_stage, total_stages)
    VALUES
        (NEW.tenant_id, NEW.fazenda_id, 'Contas a Pagar', NEW.id::text, 'contas_pagar',
         coalesce(NEW.descricao, 'Nova Conta a Pagar'), coalesce(v_email, 'Sistema'), v_valor,
         'pending', 1, v_stages);
    RETURN NEW;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_conta_pagar_enfileira_aprovacao() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_conta_pagar_enfileira_aprovacao ON public.contas_pagar;
CREATE TRIGGER trg_conta_pagar_enfileira_aprovacao
    AFTER INSERT OR UPDATE OF valor_total ON public.contas_pagar
    FOR EACH ROW EXECUTE FUNCTION public.fn_conta_pagar_enfileira_aprovacao();

CREATE OR REPLACE FUNCTION public.fn_conta_pagar_limpa_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    DELETE FROM public.approval_queue q
     WHERE q.tenant_id = OLD.tenant_id AND q.reference_table = 'contas_pagar'
       AND q.reference_id = OLD.id::text AND q.status = 'pending';
    RETURN OLD;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_conta_pagar_limpa_aprovacao() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_conta_pagar_limpa_aprovacao ON public.contas_pagar;
CREATE TRIGGER trg_conta_pagar_limpa_aprovacao
    AFTER DELETE ON public.contas_pagar
    FOR EACH ROW EXECUTE FUNCTION public.fn_conta_pagar_limpa_aprovacao();

-- A baixa é barrada enquanto houver item pendente ou rejeitado no título ou em qualquer parcela do grupo.
CREATE OR REPLACE FUNCTION public.fn_conta_pagar_exige_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF upper(coalesce(NEW.status, '')) = 'PAGO' AND upper(coalesce(OLD.status, '')) <> 'PAGO' THEN
    IF EXISTS (
      SELECT 1 FROM public.approval_queue q
       WHERE q.tenant_id = NEW.tenant_id
         AND q.reference_table = 'contas_pagar'
         AND q.status IN ('pending', 'rejected')
         AND (q.reference_id = NEW.id::text
              OR (NEW.grupo_parcelas IS NOT NULL
                  AND q.reference_id IN (SELECT c.id::text FROM public.contas_pagar c
                                          WHERE c.tenant_id = NEW.tenant_id AND c.grupo_parcelas = NEW.grupo_parcelas)))
    ) THEN
      RAISE EXCEPTION 'Este título aguarda aprovação (ou foi rejeitado) e não pode ser baixado.'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END $function$;
