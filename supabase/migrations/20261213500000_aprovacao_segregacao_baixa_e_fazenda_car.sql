-- 1) Segregação de funções na Central de Aprovações (no servidor, não só na tela):
--    quem solicitou não aprova o próprio item — exceto em organização com um único usuário,
--    onde a trava impediria qualquer aprovação.
-- 2) Conta a pagar com aprovação pendente ou rejeitada não pode ser baixada (PAGO).
-- 3) Fazenda: colunas que o formulário já mostrava e nunca gravava (CAR, situação ambiental,
--    área útil, observações).
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>

-- (1) autoaprovação ---------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_aprovacao_sem_autoaprovacao() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE v_email text; v_usuarios int;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN RETURN NEW; END IF;
  IF NEW.status IS NOT DISTINCT FROM OLD.status
     AND NEW.current_stage IS NOT DISTINCT FROM OLD.current_stage THEN
    RETURN NEW;
  END IF;
  IF NEW.status NOT IN ('approved', 'rejected') AND NEW.current_stage IS NOT DISTINCT FROM OLD.current_stage THEN
    RETURN NEW;
  END IF;
  v_email := lower(coalesce(auth.jwt() ->> 'email', ''));
  IF v_email <> '' AND lower(coalesce(OLD.requester, '')) = v_email THEN
    SELECT count(*) INTO v_usuarios FROM public.profiles
     WHERE tenant_id = OLD.tenant_id;
    IF v_usuarios > 1 THEN
      RAISE EXCEPTION 'Quem solicitou não pode aprovar o próprio item. Peça a outro aprovador.'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_aprovacao_sem_autoaprovacao ON public.approval_queue;
CREATE TRIGGER trg_aprovacao_sem_autoaprovacao BEFORE UPDATE ON public.approval_queue
  FOR EACH ROW EXECUTE FUNCTION public.fn_aprovacao_sem_autoaprovacao();

-- (2) baixa de título aguardando aprovação ----------------------------------
CREATE OR REPLACE FUNCTION public.fn_conta_pagar_exige_aprovacao() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
BEGIN
  IF upper(coalesce(NEW.status, '')) = 'PAGO' AND upper(coalesce(OLD.status, '')) <> 'PAGO' THEN
    IF EXISTS (
      SELECT 1 FROM public.approval_queue q
       WHERE q.tenant_id = NEW.tenant_id
         AND q.reference_table = 'contas_pagar'
         AND q.reference_id = NEW.id::text
         AND q.status IN ('pending', 'rejected')
    ) THEN
      RAISE EXCEPTION 'Este título aguarda aprovação (ou foi rejeitado) e não pode ser baixado.'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS trg_conta_pagar_exige_aprovacao ON public.contas_pagar;
CREATE TRIGGER trg_conta_pagar_exige_aprovacao BEFORE UPDATE ON public.contas_pagar
  FOR EACH ROW EXECUTE FUNCTION public.fn_conta_pagar_exige_aprovacao();

-- (3) fazenda ----------------------------------------------------------------
ALTER TABLE public.fazendas
  ADD COLUMN IF NOT EXISTS car text,
  ADD COLUMN IF NOT EXISTS situacao_ambiental text,
  ADD COLUMN IF NOT EXISTS area_util numeric,
  ADD COLUMN IF NOT EXISTS observacoes text;
