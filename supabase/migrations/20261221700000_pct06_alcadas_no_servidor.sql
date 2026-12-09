-- PCT-06 / ADM-02, COM-01, COM-02: as alçadas de aprovação passam a ser decididas e impostas no servidor.
--
-- Antes: o navegador decidia se um pedido precisava de aprovação (e, se a leitura da regra falhasse, liberava o
-- pedido); quem tem "compras gravar" gravava status = 'ordered' pela API; a mesma pessoa clicava três vezes e
-- vencia os três níveis; o servidor pedia "admin_config gravar" (e não a ação aprovar do módulo) e ignorava o
-- aprovador indicado na regra; a nota de entrada sem pedido passava por qualquer valor; a triagem da solicitação
-- era pulada abrindo uma cotação a partir dela.
--
-- Agora:
--  1. fn_alcada_regra / fn_pedido_alcada_exigida: regra ativa do módulo cuja faixa cobre o valor (maior número de
--     etapas; empate: a faixa mais específica). Sem regra, nada muda (ninguém é travado por não ter configurado).
--  2. Pedido de compra (COM-01): gatilhos decidem a situação. INSERT nasce 'pending_approval' (com regra) ou
--     'ordered' (sem regra), seja qual for o status enviado; editar pedido liberado que muda itens, valor ou
--     fornecedor volta a aguardar; pedido recebido, parcial ou cancelado não muda itens/valor/fornecedor; só
--     'ordered/pending_approval → cancelled' é aceito pela API (o resto é a Central e as notas). Quem enfileira
--     é o servidor (gatilho AFTER); editar o pedido aguardando atualiza o item da fila.
--  3. Nota de entrada sem pedido (COM-01): parâmetro tenants.settings.compras_nota_sem_pedido_ate (nulo = sem
--     limite). Acima dele, a nota avulsa exige compras:approve. RPC salvar_compras_nota_sem_pedido_ate grava.
--  4. Decisão só pela RPC aprovacao_decidir (ADM-02): exige a ação approve do módulo do item (financeiro,
--     compras), o aprovador indicado na regra para a etapa atual (usuário ou cargo), recusa quem lançou
--     (inclusive administrador; só com a regra marcada "permite_autoaprovacao" ou empresa com um único usuário) e
--     recusa quem já aprovou uma etapa anterior no mesmo ciclo. Cada decisão fica em approval_decisions.
--     approval_queue deixa de aceitar UPDATE/INSERT/DELETE de cliente.
--  5. Solicitação de compra (COM-02): o gatilho deixa de liberar 'approved' sem a permissão só porque já existe
--     mapa de cotação; decidido_por/decidido_em são sempre do usuário que decidiu; mapa de cotação ligado a
--     solicitação só se ela estiver aprovada na triagem.
--
-- Mantidos: alçada do contas a pagar do PCT-04 (fn_conta_pagar_enfileira_aprovacao etc., inalterada; títulos de
-- nota de entrada, compra de animais, financiamento e Frota continuam fora, por decisão do dono); contrato de
-- venda segue pela alçada própria (vendas_config.contrato_alcada_valor + decidir_contrato); guardas
-- fn_pode_modulo (inclusive approve) e de sessão de suporte (auth_helpers.pode_acessar_tenant).

----------------------------------------------------------------------------------------------------------------
-- 1. Estrutura
----------------------------------------------------------------------------------------------------------------
ALTER TABLE public.approval_rules ADD COLUMN IF NOT EXISTS permite_autoaprovacao boolean NOT NULL DEFAULT false;

ALTER TABLE public.approval_rules DROP CONSTRAINT IF EXISTS approval_rules_stages_chk;
ALTER TABLE public.approval_rules ADD CONSTRAINT approval_rules_stages_chk CHECK (stages IS NULL OR stages BETWEEN 1 AND 3);
ALTER TABLE public.approval_rules DROP CONSTRAINT IF EXISTS approval_rules_faixa_chk;
ALTER TABLE public.approval_rules ADD CONSTRAINT approval_rules_faixa_chk
    CHECK (max_amount IS NULL OR max_amount >= coalesce(min_amount, 0));

ALTER TABLE public.approval_queue ADD COLUMN IF NOT EXISTS rule_id uuid REFERENCES public.approval_rules(id) ON DELETE SET NULL;
ALTER TABLE public.approval_queue ADD COLUMN IF NOT EXISTS solicitante_id uuid;
ALTER TABLE public.approval_queue ADD COLUMN IF NOT EXISTS ciclo integer NOT NULL DEFAULT 1;

CREATE TABLE IF NOT EXISTS public.approval_decisions (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    queue_id    uuid NOT NULL REFERENCES public.approval_queue(id) ON DELETE CASCADE,
    ciclo       integer NOT NULL DEFAULT 1,
    stage       integer NOT NULL,
    decision    text NOT NULL CHECK (decision IN ('approved', 'rejected', 'reverted')),
    decided_by  uuid REFERENCES auth.users(id) ON DELETE SET NULL,
    decided_at  timestamptz NOT NULL DEFAULT now(),
    reason      text
);
CREATE INDEX IF NOT EXISTS approval_decisions_queue_idx ON public.approval_decisions (queue_id, ciclo);
CREATE INDEX IF NOT EXISTS approval_decisions_tenant_idx ON public.approval_decisions (tenant_id);

ALTER TABLE public.approval_decisions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.approval_decisions FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.approval_decisions TO authenticated;
GRANT ALL ON TABLE public.approval_decisions TO service_role;

DROP POLICY IF EXISTS approval_decisions_select ON public.approval_decisions;
CREATE POLICY approval_decisions_select ON public.approval_decisions
    FOR SELECT TO authenticated
    USING (auth_helpers.is_saas_admin()
           OR (tenant_id = auth_helpers.get_auth_tenant()
               AND EXISTS (SELECT 1 FROM public.approval_queue q WHERE q.id = approval_decisions.queue_id)));

DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.approval_decisions;
CREATE POLICY suporte_restringe_super_admin ON public.approval_decisions
    AS RESTRICTIVE FOR ALL TO authenticated
    USING ((NOT (SELECT auth_helpers.is_saas_admin()))
           OR (tenant_id IS NULL)
           OR (tenant_id = (SELECT auth_helpers.get_auth_tenant()))
           OR (tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])))
    WITH CHECK ((NOT (SELECT auth_helpers.is_saas_admin()))
           OR (tenant_id IS NULL)
           OR (tenant_id = (SELECT auth_helpers.get_auth_tenant()))
           OR (tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])));

-- A fila só se altera por gatilho do servidor e pela RPC aprovacao_decidir (funções do dono do banco).
-- (Antes: INSERT/UPDATE/DELETE por quem tinha admin_config gravar: dava para criar, decidir ou apagar item.)
DROP POLICY IF EXISTS approval_queue_insert ON public.approval_queue;
CREATE POLICY approval_queue_insert ON public.approval_queue
    FOR INSERT TO authenticated WITH CHECK (auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS approval_queue_update ON public.approval_queue;
CREATE POLICY approval_queue_update ON public.approval_queue
    FOR UPDATE TO authenticated USING (auth_helpers.is_saas_admin()) WITH CHECK (auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS approval_queue_delete ON public.approval_queue;
CREATE POLICY approval_queue_delete ON public.approval_queue
    FOR DELETE TO authenticated USING (auth_helpers.is_saas_admin());

----------------------------------------------------------------------------------------------------------------
-- 2. Regra de alçada
----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_alcada_regra(p_tenant uuid, p_modulo text, p_valor numeric)
 RETURNS public.approval_rules
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE r public.approval_rules;
BEGIN
    SELECT a.* INTO r
      FROM public.approval_rules a
     WHERE a.tenant_id = p_tenant
       AND a.module = p_modulo
       AND coalesce(a.active, false)
       AND coalesce(a.min_amount, 0) <= coalesce(p_valor, 0)
       AND (a.max_amount IS NULL OR a.max_amount >= coalesce(p_valor, 0))
     ORDER BY coalesce(a.stages, 1) DESC, coalesce(a.min_amount, 0) DESC, a.created_at
     LIMIT 1;
    RETURN r;   -- sem regra: registro com todos os campos nulos (r.id IS NULL)
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_pedido_alcada_exigida(p_tenant uuid, p_valor numeric)
 RETURNS integer
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE r public.approval_rules;
BEGIN
    r := public.fn_alcada_regra(p_tenant, 'Pedidos de Compra', p_valor);
    IF r.id IS NULL THEN RETURN 0; END IF;
    RETURN greatest(coalesce(r.stages, 1), 1);
END
$function$;

-- módulo de permissão cuja ação "aprovar" decide cada tipo de item da fila
CREATE OR REPLACE FUNCTION public.fn_aprovacao_modulo_perm(p_type text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE coalesce(p_type, '')
             WHEN 'Contas a Pagar'    THEN 'financeiro'
             WHEN 'Pedidos de Compra' THEN 'compras'
             WHEN 'Contratos de Venda' THEN 'comercial_pedidos'
             ELSE 'admin_config'
           END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_alcada_regra(uuid, text, numeric) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fn_pedido_alcada_exigida(uuid, numeric) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fn_aprovacao_modulo_perm(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_alcada_regra(uuid, text, numeric) TO service_role;
GRANT EXECUTE ON FUNCTION public.fn_pedido_alcada_exigida(uuid, numeric) TO service_role;

----------------------------------------------------------------------------------------------------------------
-- 3. Fila: solicitante, regra e ciclo gravados pelo servidor
----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_approval_queue_prepara()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE r public.approval_rules;
BEGIN
    IF TG_OP = 'INSERT' THEN
        NEW.ciclo := 1;
        IF auth.uid() IS NOT NULL THEN NEW.solicitante_id := auth.uid(); END IF;
        IF NEW.rule_id IS NULL THEN
            r := public.fn_alcada_regra(NEW.tenant_id, NEW.type, NEW.amount);
            NEW.rule_id := r.id;
        END IF;
        RETURN NEW;
    END IF;

    -- UPDATE: o que muda por aqui é do servidor; o solicitante nunca muda.
    NEW.solicitante_id := OLD.solicitante_id;
    IF NEW.amount IS DISTINCT FROM OLD.amount THEN
        r := public.fn_alcada_regra(NEW.tenant_id, NEW.type, NEW.amount);
        NEW.rule_id := r.id;
    END IF;
    -- Volta ao início (valor mudou, pedido editado, decisão revertida): nova rodada de aprovações; quem aprovou
    -- na rodada anterior pode aprovar de novo.
    IF lower(coalesce(NEW.status, '')) = 'pending' AND coalesce(NEW.current_stage, 1) = 1
       AND (lower(coalesce(OLD.status, '')) <> 'pending' OR coalesce(OLD.current_stage, 1) <> 1) THEN
        NEW.ciclo := coalesce(OLD.ciclo, 1) + 1;
    END IF;
    RETURN NEW;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_approval_queue_prepara() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_approval_queue_prepara ON public.approval_queue;
CREATE TRIGGER trg_approval_queue_prepara
    BEFORE INSERT OR UPDATE ON public.approval_queue
    FOR EACH ROW EXECUTE FUNCTION public.fn_approval_queue_prepara();

----------------------------------------------------------------------------------------------------------------
-- 4. Decisão pela RPC
----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.aprovacao_decidir(p_queue_id uuid, p_decisao text, p_motivo text DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    q         public.approval_queue%ROWTYPE;
    v_regra   public.approval_rules;
    v_dec     text := lower(btrim(coalesce(p_decisao, '')));
    v_motivo  text := nullif(btrim(coalesce(p_motivo, '')), '');
    v_perm    text;
    v_uid     uuid := auth.uid();
    v_email   text := lower(coalesce(auth.jwt() ->> 'email', ''));
    v_membro  boolean;
    v_unico   boolean;
    v_auto_ok boolean;
    v_solic   boolean;
    v_ap      jsonb;
    v_prof    text;
    v_ok      boolean := true;
    v_nome    text;
    v_novo_st text;
    v_novo_et int;
BEGIN
    IF v_uid IS NULL THEN
        RAISE EXCEPTION 'Acesso negado: entre no sistema para decidir aprovações.' USING ERRCODE = '42501';
    END IF;
    IF v_dec NOT IN ('approved', 'rejected', 'reverted') THEN
        RAISE EXCEPTION 'Decisão inválida: use aprovar, recusar ou reverter.';
    END IF;

    SELECT * INTO q FROM public.approval_queue WHERE id = p_queue_id FOR UPDATE;
    IF NOT FOUND OR NOT auth_helpers.pode_acessar_tenant(q.tenant_id) THEN
        RAISE EXCEPTION 'Item de aprovação não encontrado.';
    END IF;

    -- Quem decide é gente da própria empresa: o acesso de suporte vê, mas não decide o dinheiro do cliente.
    SELECT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = v_uid AND p.tenant_id = q.tenant_id) INTO v_membro;
    IF NOT v_membro THEN
        RAISE EXCEPTION 'Acesso negado: as aprovações são decididas pelos aprovadores da própria empresa.' USING ERRCODE = '42501';
    END IF;

    v_perm := public.fn_aprovacao_modulo_perm(q.type);
    IF NOT public.fn_pode_modulo(v_perm, CASE WHEN v_perm = 'admin_config' THEN 'write' ELSE 'approve' END) THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não tem permissão para aprovar este tipo de item (%).', q.type
            USING ERRCODE = '42501';
    END IF;

    IF v_dec IN ('approved', 'rejected') AND lower(coalesce(q.status, '')) <> 'pending' THEN
        RAISE EXCEPTION 'Este item já foi decidido. Atualize a lista.';
    END IF;
    IF v_dec = 'reverted' AND lower(coalesce(q.status, '')) NOT IN ('approved', 'rejected') THEN
        RAISE EXCEPTION 'Só dá para reverter um item já aprovado ou recusado.';
    END IF;
    IF v_dec = 'reverted' THEN
        -- Documento que já andou (pedido recebido, título pago) não volta para a fila: a reversão não teria efeito.
        IF q.reference_table = 'pedidos_compra' AND q.reference_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           AND EXISTS (SELECT 1 FROM public.pedidos_compra p WHERE p.id = q.reference_id::uuid AND p.status IN ('partial', 'received')) THEN
            RAISE EXCEPTION 'O pedido já foi recebido (nota lançada): a aprovação não pode mais ser revertida.';
        END IF;
        IF q.reference_table = 'contas_pagar' AND q.reference_id ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
           AND EXISTS (SELECT 1 FROM public.contas_pagar c WHERE c.id = q.reference_id::uuid AND upper(coalesce(c.status, '')) = 'PAGO') THEN
            RAISE EXCEPTION 'O título já foi pago: a aprovação não pode mais ser revertida.';
        END IF;
    END IF;
    IF v_dec IN ('rejected', 'reverted') AND (v_motivo IS NULL OR length(v_motivo) < 3) THEN
        RAISE EXCEPTION 'Informe o motivo (mínimo de 3 caracteres).';
    END IF;

    -- regra que vale para o item (a gravada na fila; se ela foi apagada, a que cobre o valor hoje)
    IF q.rule_id IS NOT NULL THEN
        SELECT a.* INTO v_regra FROM public.approval_rules a WHERE a.id = q.rule_id AND a.tenant_id = q.tenant_id;
    END IF;
    IF v_regra.id IS NULL THEN
        v_regra := public.fn_alcada_regra(q.tenant_id, q.type, q.amount);
    END IF;

    -- Quem lançou não aprova (nem o administrador). Exceções explícitas: a regra permite a autoaprovação, ou a
    -- empresa tem uma única pessoa (senão ninguém conseguiria aprovar).
    SELECT count(*) <= 1 INTO v_unico FROM public.profiles WHERE tenant_id = q.tenant_id;
    v_auto_ok := coalesce(v_regra.permite_autoaprovacao, false) OR v_unico;
    v_solic := (q.solicitante_id IS NOT NULL AND q.solicitante_id = v_uid)
            OR (q.solicitante_id IS NULL AND v_email <> '' AND lower(coalesce(q.requester, '')) = v_email);
    IF v_solic AND NOT v_auto_ok THEN
        RAISE EXCEPTION 'Quem lançou o documento não pode aprovar, recusar ou reverter a própria alçada. Peça a outro aprovador.'
            USING ERRCODE = '42501';
    END IF;

    IF v_dec = 'approved' THEN
        -- Quem já aprovou uma etapa anterior nesta rodada não aprova a seguinte.
        IF NOT v_unico AND EXISTS (SELECT 1 FROM public.approval_decisions d
                                    WHERE d.queue_id = q.id AND d.ciclo = q.ciclo
                                      AND d.decision = 'approved' AND d.decided_by = v_uid) THEN
            RAISE EXCEPTION 'Você já aprovou uma etapa anterior deste item. A próxima etapa precisa de outra pessoa.'
                USING ERRCODE = '42501';
        END IF;
    END IF;

    -- Aprovador indicado na regra para a etapa atual (usuário ou cargo); em branco = qualquer um com a ação aprovar.
    IF v_dec IN ('approved', 'rejected') AND v_regra.id IS NOT NULL AND jsonb_typeof(v_regra.approvers) = 'array' THEN
        SELECT e INTO v_ap
          FROM jsonb_array_elements(v_regra.approvers) e
         WHERE nullif(e ->> 'level', '')::int = coalesce(q.current_stage, 1)
         LIMIT 1;
        v_prof := nullif(btrim(coalesce(v_ap ->> 'profile', '')), '');
        IF v_prof LIKE 'user\_%' THEN
            v_ok := substr(v_prof, 6) = v_uid::text;
            IF NOT v_ok THEN
                SELECT coalesce(p.full_name, p.email) INTO v_nome FROM public.profiles p
                 WHERE p.id::text = substr(v_prof, 6) AND p.tenant_id = q.tenant_id;
            END IF;
        ELSIF v_prof LIKE 'cargo\_%' THEN
            v_ok := EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = v_uid AND p.cargo_id::text = substr(v_prof, 7));
            IF NOT v_ok THEN
                SELECT c.nome INTO v_nome FROM public.cargos c
                 WHERE c.id::text = substr(v_prof, 7) AND c.tenant_id = q.tenant_id;
            END IF;
        END IF;
        IF NOT v_ok THEN
            RAISE EXCEPTION 'Esta etapa (% de %) é do aprovador definido na regra: %.',
                coalesce(q.current_stage, 1), coalesce(q.total_stages, 1), coalesce(v_nome, 'outra pessoa ou cargo')
                USING ERRCODE = '42501';
        END IF;
    END IF;

    INSERT INTO public.approval_decisions (tenant_id, queue_id, ciclo, stage, decision, decided_by, reason)
    VALUES (q.tenant_id, q.id, q.ciclo, coalesce(q.current_stage, 1), v_dec, v_uid, v_motivo);

    IF v_dec = 'approved' THEN
        IF coalesce(q.current_stage, 1) < coalesce(q.total_stages, 1) THEN
            v_novo_st := 'pending';
            v_novo_et := coalesce(q.current_stage, 1) + 1;
            UPDATE public.approval_queue SET current_stage = v_novo_et, approved_by = v_uid WHERE id = q.id;
        ELSE
            v_novo_st := 'approved';
            v_novo_et := coalesce(q.current_stage, 1);
            UPDATE public.approval_queue SET status = 'approved', approved_by = v_uid, approved_at = now() WHERE id = q.id;
        END IF;
    ELSIF v_dec = 'rejected' THEN
        v_novo_st := 'rejected';
        v_novo_et := coalesce(q.current_stage, 1);
        UPDATE public.approval_queue SET status = 'rejected', rejected_reason = v_motivo WHERE id = q.id;
    ELSE
        v_novo_st := 'pending';
        v_novo_et := 1;
        UPDATE public.approval_queue
           SET status = 'pending', current_stage = 1, approved_by = NULL, approved_at = NULL, rejected_reason = NULL
         WHERE id = q.id;
    END IF;

    RETURN jsonb_build_object('id', q.id, 'status', v_novo_st, 'etapa', v_novo_et, 'total_etapas', coalesce(q.total_stages, 1));
END
$function$;

REVOKE EXECUTE ON FUNCTION public.aprovacao_decidir(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.aprovacao_decidir(uuid, text, text) TO authenticated, service_role;

----------------------------------------------------------------------------------------------------------------
-- 5. Pedido de compra (COM-01)
----------------------------------------------------------------------------------------------------------------
-- A decisão da fila muda a situação do pedido (aprovado → liberado; recusado → cancelado; revertido → aguardando).
-- Marca a mudança como interna para o gatilho de alçada deixar passar.
CREATE OR REPLACE FUNCTION public.fn_aprovacao_atualiza_pedido()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_id uuid;
begin
  if new.reference_table is distinct from 'pedidos_compra'
     or new.status is not distinct from old.status
     or new.reference_id is null
     or new.reference_id !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    return new;
  end if;
  v_id := new.reference_id::uuid;

  perform set_config('tauze.pedido_status_interno', '1', true);
  if lower(new.status) = 'approved' then
    update pedidos_compra set status = 'ordered'
     where id = v_id and tenant_id = new.tenant_id and status = 'pending_approval';
  elsif lower(new.status) = 'rejected' then
    update pedidos_compra set status = 'cancelled'
     where id = v_id and tenant_id = new.tenant_id and status in ('pending_approval', 'ordered');
  elsif lower(new.status) = 'pending' then
    -- aprovação revertida: o pedido volta a aguardar (se ainda não foi recebido)
    update pedidos_compra set status = 'pending_approval'
     where id = v_id and tenant_id = new.tenant_id and status in ('ordered', 'cancelled');
  end if;
  perform set_config('tauze.pedido_status_interno', '', true);
  return new;
end;
$function$;

-- Recebimento (notas) recalcula ordered/partial/received: também é mudança interna.
CREATE OR REPLACE FUNCTION public.fn_pedido_recalcula_status(p_tenant uuid, p_pedido uuid)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_ped record;
  v_novo text;
  r record;
  v_rec numeric;
begin
  select status, itens into v_ped
    from pedidos_compra where id = p_pedido and tenant_id = p_tenant for update;
  if not found or v_ped.status not in ('ordered', 'partial', 'received') then
    return null;
  end if;

  if not exists (select 1 from notas_entrada where pedido_id = p_pedido and tenant_id = p_tenant) then
    v_novo := 'ordered';
  else
    v_novo := 'received';
    -- Pedido sem itens gravados (antigo): qualquer nota o dá por recebido.
    if jsonb_typeof(v_ped.itens) = 'array' and jsonb_array_length(v_ped.itens) > 0 then
      for r in
        select (e->>'produto_id')::uuid as pid,
               sum(coalesce(nullif(e->>'quantidade', '')::numeric, 0)
                   * greatest(coalesce(nullif(e->>'embalagem_fator', '')::numeric, 1), 0.000001)) as qtd_base
          from jsonb_array_elements(v_ped.itens) e
         where nullif(e->>'produto_id', '') is not null
         group by 1
      loop
        select coalesce(sum(coalesce(i.quantidade_estoque, i.quantidade * coalesce(i.embalagem_fator, 1))), 0)
          into v_rec
          from notas_entrada_itens i
          join notas_entrada n on n.id = i.nota_id
         where n.pedido_id = p_pedido and n.tenant_id = p_tenant and i.produto_id = r.pid;
        if v_rec + 0.0001 < r.qtd_base then
          v_novo := 'partial';
        end if;
      end loop;
    end if;
  end if;

  perform set_config('tauze.pedido_status_interno', '1', true);
  update pedidos_compra set status = v_novo
   where id = p_pedido and tenant_id = p_tenant and status is distinct from v_novo;
  perform set_config('tauze.pedido_status_interno', '', true);
  return v_novo;
end;
$function$;

-- Valor que a alçada do pedido considera: o maior entre o total gravado e a soma dos itens
-- (quantidade x preço + despesa - desconto). O total vem do navegador; os itens não deixam baixá-lo.
CREATE OR REPLACE FUNCTION public.fn_pedido_valor_alcada(p_valor numeric, p_itens jsonb)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT greatest(coalesce(p_valor, 0), coalesce((
        SELECT sum(greatest(
                 coalesce(nullif(e ->> 'quantidade', '')::numeric, 0) * coalesce(nullif(e ->> 'preco_unitario', '')::numeric, 0)
                 + coalesce(nullif(e ->> 'despesa_adicional', '')::numeric, 0)
                 - coalesce(nullif(e ->> 'desconto', '')::numeric, 0), 0))
          FROM jsonb_array_elements(CASE WHEN jsonb_typeof(p_itens) = 'array' THEN p_itens ELSE '[]'::jsonb END) e
         WHERE jsonb_typeof(e) = 'object'), 0))
$function$;

CREATE OR REPLACE FUNCTION public.fn_pedido_compra_alcada()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_interno boolean := coalesce(current_setting('tauze.pedido_status_interno', true), '') = '1';
    v_exige   integer;
    v_conteudo boolean;
BEGIN
    -- Mudança feita pela Central/notas (interna) ou sem usuário (manutenção, serviço): não passa pela alçada.
    IF v_interno OR auth.uid() IS NULL THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'INSERT' THEN
        -- O status que veio do navegador é ignorado: quem decide é a regra.
        v_exige := public.fn_pedido_alcada_exigida(NEW.tenant_id, public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens));
        NEW.status := CASE WHEN v_exige > 0 THEN 'pending_approval' ELSE 'ordered' END;
        RETURN NEW;
    END IF;

    IF OLD.status IN ('partial', 'received', 'cancelled', 'canceled')
       AND (NEW.itens IS DISTINCT FROM OLD.itens
            OR NEW.valor_total IS DISTINCT FROM OLD.valor_total
            OR NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id
            OR NEW.frete_valor IS DISTINCT FROM OLD.frete_valor
            OR NEW.desconto IS DISTINCT FROM OLD.desconto) THEN
        RAISE EXCEPTION 'PEDIDO_TRAVADO: pedido recebido ou cancelado não pode ser alterado.';
    END IF;

    v_conteudo := NEW.itens IS DISTINCT FROM OLD.itens
               OR NEW.valor_total IS DISTINCT FROM OLD.valor_total
               OR NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id;

    -- Pedido liberado que muda o que foi aprovado (itens, valor, fornecedor) volta a aguardar quando há alçada.
    IF OLD.status = 'ordered' AND v_conteudo AND NEW.status IS DISTINCT FROM 'cancelled'
       AND public.fn_pedido_alcada_exigida(NEW.tenant_id, public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens)) > 0 THEN
        NEW.status := 'pending_approval';
        RETURN NEW;
    END IF;

    -- Situação só muda pela Central de Aprovações e pelas notas; a API aceita apenas cancelar.
    IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF OLD.status IN ('ordered', 'pending_approval') AND NEW.status = 'cancelled' THEN
            RETURN NEW;
        END IF;
        RAISE EXCEPTION 'ALCADA: a situação do pedido é definida pela Central de Aprovações e pelas notas de entrada.';
    END IF;
    RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_pedido_compra_enfileira()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_stages integer;
    v_email  text;
    v_q      record;
BEGIN
    -- Pedido cancelado: o item que aguardava decisão sai da fila.
    IF TG_OP = 'UPDATE' AND NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
        FOR v_q IN SELECT id, current_stage, ciclo FROM public.approval_queue
                    WHERE tenant_id = NEW.tenant_id AND reference_table = 'pedidos_compra'
                      AND reference_id = NEW.id::text AND status = 'pending'
        LOOP
            INSERT INTO public.approval_decisions (tenant_id, queue_id, ciclo, stage, decision, decided_by, reason)
            VALUES (NEW.tenant_id, v_q.id, v_q.ciclo, coalesce(v_q.current_stage, 1), 'rejected', auth.uid(), 'Pedido cancelado.');
            UPDATE public.approval_queue SET status = 'rejected', rejected_reason = 'Pedido cancelado.' WHERE id = v_q.id;
        END LOOP;
        RETURN NEW;
    END IF;

    IF NEW.status IS DISTINCT FROM 'pending_approval' THEN
        RETURN NEW;
    END IF;
    v_stages := public.fn_pedido_alcada_exigida(NEW.tenant_id, public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens));
    IF v_stages <= 0 THEN
        RETURN NEW;
    END IF;

    SELECT id, amount INTO v_q FROM public.approval_queue
     WHERE tenant_id = NEW.tenant_id AND reference_table = 'pedidos_compra'
       AND reference_id = NEW.id::text AND status = 'pending'
     LIMIT 1;
    IF FOUND THEN
        -- Pedido aguardando que foi editado: o aprovador passa a ver o valor atual e a aprovação recomeça.
        IF TG_OP = 'UPDATE' AND (NEW.valor_total IS DISTINCT FROM OLD.valor_total
                                 OR NEW.itens IS DISTINCT FROM OLD.itens
                                 OR NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id
                                 OR coalesce(v_q.amount, 0) IS DISTINCT FROM public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens)) THEN
            UPDATE public.approval_queue
               SET amount = public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens), current_stage = 1, total_stages = v_stages,
                   description = 'Pedido ' || coalesce(NEW.numero_pedido, '')
             WHERE id = v_q.id;
        END IF;
        RETURN NEW;
    END IF;

    SELECT u.email INTO v_email FROM auth.users u WHERE u.id = auth.uid();
    INSERT INTO public.approval_queue
        (tenant_id, farm_id, type, reference_id, reference_table, description, requester, amount,
         status, current_stage, total_stages)
    VALUES
        (NEW.tenant_id, NEW.fazenda_id, 'Pedidos de Compra', NEW.id::text, 'pedidos_compra',
         'Pedido ' || coalesce(NEW.numero_pedido, ''), coalesce(lower(v_email), 'Sistema'),
         public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens), 'pending', 1, v_stages);
    RETURN NEW;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_pedido_compra_limpa_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    DELETE FROM public.approval_queue q
     WHERE q.tenant_id = OLD.tenant_id AND q.reference_table = 'pedidos_compra'
       AND q.reference_id = OLD.id::text AND q.status = 'pending';
    RETURN OLD;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_pedido_compra_alcada() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fn_pedido_compra_enfileira() FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fn_pedido_compra_limpa_aprovacao() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_pedido_compra_alcada ON public.pedidos_compra;
CREATE TRIGGER trg_pedido_compra_alcada
    BEFORE INSERT OR UPDATE ON public.pedidos_compra
    FOR EACH ROW EXECUTE FUNCTION public.fn_pedido_compra_alcada();

DROP TRIGGER IF EXISTS trg_pedido_compra_enfileira ON public.pedidos_compra;
CREATE TRIGGER trg_pedido_compra_enfileira
    AFTER INSERT OR UPDATE ON public.pedidos_compra
    FOR EACH ROW EXECUTE FUNCTION public.fn_pedido_compra_enfileira();

DROP TRIGGER IF EXISTS trg_pedido_compra_limpa_aprovacao ON public.pedidos_compra;
CREATE TRIGGER trg_pedido_compra_limpa_aprovacao
    AFTER DELETE ON public.pedidos_compra
    FOR EACH ROW EXECUTE FUNCTION public.fn_pedido_compra_limpa_aprovacao();

----------------------------------------------------------------------------------------------------------------
-- 6. Nota de entrada sem pedido (COM-01)
----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_compras_nota_sem_pedido_ate(p_tenant_id uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT CASE WHEN auth_helpers.pode_acessar_tenant(p_tenant_id)
                THEN nullif(btrim(coalesce(t.settings ->> 'compras_nota_sem_pedido_ate', '')), '')::numeric
           END
      FROM public.tenants t WHERE t.id = p_tenant_id
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_compras_nota_sem_pedido_ate(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_compras_nota_sem_pedido_ate(uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.salvar_compras_nota_sem_pedido_ate(p_tenant_id uuid, p_valor numeric)
 RETURNS numeric
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF NOT (
        auth_helpers.suporte_sessao_vigente(p_tenant_id)
        OR (p_tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('admin_config', 'write'))
    ) THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não pode alterar as regras de compra.' USING ERRCODE = '42501';
    END IF;
    IF p_valor IS NOT NULL AND p_valor < 0 THEN
        RAISE EXCEPTION 'O valor limite não pode ser negativo.';
    END IF;
    UPDATE public.tenants
       SET settings = CASE WHEN p_valor IS NULL
                           THEN coalesce(settings, '{}'::jsonb) - 'compras_nota_sem_pedido_ate'
                           ELSE jsonb_set(coalesce(settings, '{}'::jsonb), '{compras_nota_sem_pedido_ate}', to_jsonb(p_valor), true) END
     WHERE id = p_tenant_id;
    RETURN p_valor;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.salvar_compras_nota_sem_pedido_ate(uuid, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_compras_nota_sem_pedido_ate(uuid, numeric) TO authenticated, service_role;

-- rpc_registrar_nota_entrada: definição VIVA + o bloco "nota sem pedido" (marcado abaixo).
CREATE OR REPLACE FUNCTION public.rpc_registrar_nota_entrada(p_tenant_id uuid, p_nota jsonb, p_itens jsonb, p_contas jsonb DEFAULT '[]'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_nota_id uuid := nullif(p_nota->>'id', '')::uuid;
  v_fazenda uuid := nullif(p_nota->>'fazenda_id', '')::uuid;
  v_numero text := btrim(coalesce(p_nota->>'numero_nota', ''));
  v_serie text := coalesce(p_nota->>'serie', '');
  v_modelo text := coalesce(nullif(p_nota->>'modelo_fiscal', ''), '55');
  v_forn uuid := nullif(p_nota->>'fornecedor_id', '')::uuid;
  v_emissao date := nullif(p_nota->>'data_emissao', '')::date;
  v_entrada date;
  v_total numeric := coalesce(nullif(p_nota->>'valor_total', '')::numeric, 0);
  v_frete numeric := greatest(coalesce(nullif(p_nota->>'frete', '')::numeric, 0), 0);
  v_outras numeric := greatest(coalesce(nullif(p_nota->>'outras_despesas', '')::numeric, 0), 0);
  v_desc_nota numeric := greatest(coalesce(nullif(p_nota->>'desconto', '')::numeric, 0), 0);
  v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
  v_item jsonb;
  v_conta jsonb;
  v_prod record;
  v_q numeric;
  v_fator numeric;
  v_preco numeric;
  v_desp numeric;
  v_desc numeric;
  v_vt numeric;
  v_qe numeric;
  v_base numeric := 0;
  v_extras numeric;
  v_rateio numeric;
  v_custo numeric;
  v_lote text;
  v_validade date;
  v_dep uuid;
  v_n int := 0;
  v_origem text;
  v_pedido uuid := nullif(p_nota->>'pedido_id', '')::uuid;
  v_ped record;
  v_status_pedido text;
  v_aliq numeric := greatest(coalesce(nullif(p_nota->>'funrural_aliquota', '')::numeric, 0), 0);
  v_funrural numeric := 0;
  v_f_inss numeric := 0;
  v_f_rat numeric := 0;
  v_f_senar numeric := 0;
  v_soma_contas numeric := 0;
  v_pf record;
  v_limite numeric;
begin
  if not (
    auth_helpers.suporte_sessao_vigente(p_tenant_id)
    or (p_tenant_id = auth_helpers.get_auth_tenant() and fn_pode_modulo('compras', 'write'))
  ) then
    raise exception 'Acesso negado: seu perfil não pode lançar notas fiscais de entrada.';
  end if;

  if v_nota_id is null then
    v_nota_id := gen_random_uuid();
  end if;
  v_entrada := coalesce(nullif(p_nota->>'data_entrada', '')::date, v_emissao, v_hoje);

  if v_numero = '' then
    raise exception 'Informe o número da nota fiscal.';
  end if;
  if v_forn is null then
    raise exception 'Selecione o fornecedor emissor da nota.';
  end if;
  if v_emissao is null then
    raise exception 'Informe a data de emissão.';
  end if;
  if v_emissao > v_hoje then
    raise exception 'A data de emissão não pode ser futura.';
  end if;
  if not exists (select 1 from parceiros where id = v_forn and tenant_id = p_tenant_id) then
    raise exception 'Fornecedor não encontrado nesta empresa.';
  end if;
  if v_pedido is not null then
    select status, fornecedor_id into v_ped
      from pedidos_compra where id = v_pedido and tenant_id = p_tenant_id for update;
    if not found then
      raise exception 'Pedido de compra não encontrado nesta empresa.';
    end if;
    if v_ped.status not in ('ordered', 'partial') then
      raise exception 'PEDIDO_INVALIDO: o pedido está "%" — só pedido liberado, com recebimento em aberto, pode ser vinculado à nota.', v_ped.status;
    end if;
    if v_ped.fornecedor_id is distinct from v_forn then
      raise exception 'O fornecedor da nota é diferente do fornecedor do pedido.';
    end if;
  end if;
  if jsonb_typeof(p_itens) is distinct from 'array' or jsonb_array_length(p_itens) = 0 then
    raise exception 'Adicione pelo menos um item à nota.';
  end if;

  if exists (
    select 1 from notas_entrada
     where tenant_id = p_tenant_id and fornecedor_id = v_forn
       and numero_nota = v_numero and coalesce(serie, '') = v_serie
       and coalesce(modelo_fiscal, '') = v_modelo
  ) then
    raise exception 'NOTA_DUPLICADA: já existe a nota % (série %, modelo %) deste fornecedor.',
      v_numero, coalesce(nullif(v_serie, ''), 's/n'), v_modelo;
  end if;

  -- Passo 1: valida os itens e soma a base do rateio.
  for v_item in select * from jsonb_array_elements(p_itens) loop
    v_q := coalesce(nullif(v_item->>'quantidade', '')::numeric, 0);
    v_preco := coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(v_item->>'embalagem_fator', '')::numeric, 1);
    if nullif(v_item->>'produto_id', '') is null then
      raise exception 'Há item sem produto. Escolha o produto ou remova a linha.';
    end if;
    if v_q <= 0 then
      raise exception 'Quantidade deve ser maior que zero em todos os itens.';
    end if;
    if v_preco < 0 then
      raise exception 'Preço unitário não pode ser negativo.';
    end if;
    if v_fator <= 0 then
      raise exception 'Fator de embalagem inválido (deve ser maior que zero).';
    end if;
    v_base := v_base + greatest(
      v_q * v_preco
        + coalesce(nullif(v_item->>'despesa_adicional', '')::numeric, 0)
        - coalesce(nullif(v_item->>'desconto', '')::numeric, 0), 0);
  end loop;
  -- frete e outras despesas somam ao custo; o desconto da nota o reduz (tudo rateado por item)
  v_extras := v_frete + v_outras - v_desc_nota;

  -- Nota sem pedido (PCT-06 / COM-01): acima do limite definido pela empresa na Central de Aprovações,
  -- só quem pode aprovar compras lança a nota avulsa. Sem limite definido, nada muda. O valor conferido é o
  -- maior entre o total informado e a soma dos itens + frete e despesas (o total vem do navegador).
  if v_pedido is null then
    v_limite := public.fn_compras_nota_sem_pedido_ate(p_tenant_id);
    if v_limite is not null and greatest(v_total, v_base + v_extras) > v_limite and not fn_pode_modulo('compras', 'approve') then
      raise exception 'NOTA_SEM_PEDIDO: notas acima de R$ % precisam de pedido aprovado.',
        replace(trim(to_char(v_limite, 'FM999999999990.00')), '.', ',');
    end if;
  end if;

  -- Funrural/SENAR: o comprador (pessoa jurídica) retém do produtor rural PESSOA FÍSICA e recolhe
  -- à Receita. A retenção sai do valor pago ao fornecedor; o custo do estoque segue o valor bruto.
  if v_aliq > 0 then
    if v_aliq > 5 then
      raise exception 'FUNRURAL_ALIQUOTA: a alíquota de Funrural/SENAR deve estar entre 0 e 5%%.';
    end if;
    select produtor_rural, tipo_pessoa into v_pf
      from parceiros where id = v_forn and tenant_id = p_tenant_id;
    if not coalesce(v_pf.produtor_rural, false) or coalesce(v_pf.tipo_pessoa, '') <> 'PF' then
      raise exception 'FUNRURAL_FORNECEDOR: a retenção de Funrural só vale para fornecedor marcado como produtor rural pessoa física.';
    end if;
    v_funrural := round(v_total * v_aliq / 100, 2);
    if jsonb_typeof(p_contas) = 'array' then
      select coalesce(sum((c->>'valor_total')::numeric), 0) into v_soma_contas from jsonb_array_elements(p_contas) c;
    end if;
    if v_soma_contas > v_total - v_funrural + 0.01 then
      raise exception 'FUNRURAL_PARCELAS: as parcelas do fornecedor (R$ %) passam do valor da nota menos o Funrural retido (R$ %).',
        v_soma_contas, v_total - v_funrural;
    end if;
  end if;

  insert into notas_entrada (
    id, tenant_id, fazenda_id, numero_nota, serie, fornecedor_id, data_emissao, data_entrada,
    valor_total, chave_xml, observacoes, modelo_fiscal, frete, outras_despesas, desconto, pedido_id, centro_custo,
    iss_retido, irrf_retido, csll_retido, pis_retido, cofins_retido, inss_retido, valor_liquido,
    funrural_aliquota, funrural_retido, impostos_xml
  ) values (
    v_nota_id, p_tenant_id, v_fazenda, v_numero, nullif(v_serie, ''), v_forn, v_emissao, v_entrada,
    v_total, nullif(p_nota->>'chave_xml', ''), nullif(p_nota->>'observacoes', ''), v_modelo,
    v_frete, v_outras, v_desc_nota, v_pedido, nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''),
    coalesce(nullif(p_nota->>'iss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'irrf_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'csll_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'pis_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'cofins_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'inss_retido', '')::numeric, 0),
    coalesce(nullif(p_nota->>'valor_liquido', '')::numeric, v_total) - v_funrural,
    case when v_funrural > 0 then v_aliq else 0 end, v_funrural,
    -- Impostos destacados no XML (só valores numéricos conhecidos; ausente em nota lançada à mão).
    case when jsonb_typeof(p_nota->'impostos_xml') = 'object' then jsonb_strip_nulls(jsonb_build_object(
      'vICMS', nullif(p_nota->'impostos_xml'->>'vICMS', '')::numeric,
      'vST', nullif(p_nota->'impostos_xml'->>'vST', '')::numeric,
      'vIPI', nullif(p_nota->'impostos_xml'->>'vIPI', '')::numeric,
      'vPIS', nullif(p_nota->'impostos_xml'->>'vPIS', '')::numeric,
      'vCOFINS', nullif(p_nota->'impostos_xml'->>'vCOFINS', '')::numeric,
      'vCBS', nullif(p_nota->'impostos_xml'->>'vCBS', '')::numeric,
      'vIBS', nullif(p_nota->'impostos_xml'->>'vIBS', '')::numeric
    )) end
  );

  v_origem := 'Nota Fiscal ' || v_numero || ' #' || left(v_nota_id::text, 8);

  -- Passo 2: itens, estoque e custo.
  for v_item in select * from jsonb_array_elements(p_itens) loop
    v_q := (v_item->>'quantidade')::numeric;
    v_preco := coalesce(nullif(v_item->>'preco_unitario', '')::numeric, 0);
    v_fator := coalesce(nullif(v_item->>'embalagem_fator', '')::numeric, 1);
    v_desp := coalesce(nullif(v_item->>'despesa_adicional', '')::numeric, 0);
    v_desc := coalesce(nullif(v_item->>'desconto', '')::numeric, 0);
    v_vt := greatest(v_q * v_preco + v_desp - v_desc, 0);
    v_qe := v_q * v_fator;
    v_dep := nullif(v_item->>'deposito_id', '')::uuid;
    v_lote := nullif(btrim(coalesce(v_item->>'lote', '')), '');
    v_validade := nullif(v_item->>'data_validade', '')::date;

    select p.id, p.nome, coalesce(p.is_storable, true) as is_storable,
           coalesce(p.controla_lote, false) as controla_lote
      into v_prod
      from produtos p
     where p.id = (v_item->>'produto_id')::uuid and p.tenant_id = p_tenant_id and p.deleted_at is null;
    if not found then
      raise exception 'Produto do item não encontrado nesta empresa.';
    end if;

    if v_prod.is_storable then
      if v_dep is null then
        raise exception 'DEPOSITO_OBRIGATORIO: informe o depósito de destino de "%".', v_prod.nome;
      end if;
      if v_prod.controla_lote and v_lote is null then
        raise exception 'LOTE_OBRIGATORIO: informe o lote de "%" (produto com controle de lote).', v_prod.nome;
      end if;
      if v_validade is not null and v_validade < v_entrada then
        raise exception 'Validade de "%" é anterior à data de entrada: produto vencido não entra no estoque.', v_prod.nome;
      end if;
    end if;

    -- Frete e outras despesas da nota entram no custo na proporção do valor de cada item.
    v_rateio := case when v_base > 0 then v_extras * v_vt / v_base else 0 end;
    v_custo := round((v_vt + v_rateio) / v_qe, 6);

    insert into notas_entrada_itens (
      tenant_id, nota_id, produto_id, descricao, quantidade, unidade, embalagem_fator,
      quantidade_estoque, preco_unitario, despesa_adicional, desconto, valor_total,
      custo_unitario_estoque, deposito_id, lote, data_validade, is_storable, impostos_xml
    ) values (
      p_tenant_id, v_nota_id, v_prod.id, coalesce(v_item->>'descricao', v_prod.nome), v_q,
      nullif(v_item->>'unidade', ''), v_fator, v_qe, v_preco, v_desp, v_desc, v_vt, v_custo,
      v_dep, v_lote, v_validade, v_prod.is_storable,
      case when jsonb_typeof(v_item->'impostos_xml') = 'object' then v_item->'impostos_xml' end
    );

    if v_prod.is_storable then
      insert into movimentacoes_estoque (
        tenant_id, fazenda_id, produto_id, tipo, quantidade, data_movimentacao, origem_destino,
        responsavel, deposito_id, custo_unitario, origem, lote, data_validade
      ) values (
        p_tenant_id, v_fazenda, v_prod.id, 'ENTRADA', v_qe, v_entrada, v_origem,
        'Sistema', v_dep, v_custo, 'COMPRA', v_lote, v_validade
      );
    end if;

    if v_preco > 0 then
      update produtos
         set custo_ultima_compra = v_custo, custo_padrao = v_custo
       where id = v_prod.id and tenant_id = p_tenant_id;
    end if;
    v_n := v_n + 1;
  end loop;

  -- Passo 3: contas a pagar ligadas à nota.
  if jsonb_typeof(p_contas) = 'array' then
    for v_conta in select * from jsonb_array_elements(p_contas) loop
      if coalesce(nullif(v_conta->>'valor_total', '')::numeric, 0) <= 0 then
        raise exception 'Parcela com valor inválido: deve ser maior que zero.';
      end if;
      if nullif(v_conta->>'data_vencimento', '') is null then
        raise exception 'Parcela sem data de vencimento.';
      end if;
      perform public.fn_nota_entrada_gerar_titulo(
        p_tenant_id, v_nota_id, v_fazenda, v_forn, v_conta->>'descricao',
        (v_conta->>'valor_total')::numeric, (v_conta->>'data_vencimento')::date,
        nullif(v_conta->>'metodo_pagamento', ''),
        nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), null
      );
    end loop;
  end if;

  -- Títulos da retenção (obrigação do comprador com a Receita; vence dia 20 do mês seguinte).
  -- O valor retido é repartido na proporção legal 1,2 (INSS) : 0,1 (RAT) : 0,2 (SENAR); o último
  -- título absorve o arredondamento, então a soma é sempre exatamente v_funrural.
  if v_funrural > 0 then
    v_f_inss := round(v_funrural * 12 / 15, 2);
    v_f_rat := round(v_funrural * 1 / 15, 2);
    v_f_senar := v_funrural - v_f_inss - v_f_rat;
    for v_conta in
      select to_jsonb(t) from (values
        ('FUNRURAL_INSS', 'Funrural INSS', v_f_inss),
        ('FUNRURAL_RAT', 'Funrural RAT', v_f_rat),
        ('FUNRURAL_SENAR', 'SENAR', v_f_senar)
      ) as t(tipo, rotulo, valor)
      where t.valor > 0
    loop
      perform public.fn_nota_entrada_gerar_titulo(
        p_tenant_id, v_nota_id, v_fazenda, null,
        (v_conta->>'rotulo') || ' retido - NF ' || v_numero || ' (recolher à Receita)',
        (v_conta->>'valor')::numeric,
        (date_trunc('month', v_entrada) + interval '1 month' + interval '19 days')::date,
        'Guia (DARF/GPS)', nullif(btrim(coalesce(p_nota->>'centro_custo', '')), ''), v_conta->>'tipo'
      );
    end loop;
  end if;

  -- Nota lançada contra o pedido: recebido (tudo chegou) ou recebido parcial (falta quantidade).
  if v_pedido is not null then
    v_status_pedido := public.fn_pedido_recalcula_status(p_tenant_id, v_pedido);
  end if;

  return jsonb_build_object(
    'nota_id', v_nota_id,
    'pedido_status', v_status_pedido,
    'funrural_retido', v_funrural,
    'itens', v_n,
    -- diferença entre o total da nota e a soma dos itens + frete/despesas (impostos como IPI/ST
    -- do XML podem justificar); a tela avisa, não bloqueia.
    'divergencia', round(v_base + v_extras - v_total, 2)
  );
end;
$function$;

----------------------------------------------------------------------------------------------------------------
-- 7. Solicitação de compra e cotação (COM-02)
----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_solicitacao_compra_exige_approve()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_decide boolean;
begin
  if auth.uid() is null then
    return new;
  end if;
  v_decide := new.status in ('approved', 'rejected')
              and new.status is distinct from (case when tg_op = 'UPDATE' then old.status else 'pending' end);
  if not v_decide then
    -- Sem decisão: quem decidiu e quando não se grava pela API.
    if tg_op = 'UPDATE' then
      new.decidido_por := old.decidido_por;
      new.decidido_em := old.decidido_em;
    else
      new.decidido_por := null;
      new.decidido_em := null;
    end if;
    return new;
  end if;
  if not (auth_helpers.is_saas_admin() or fn_pode_modulo('compras', 'approve')) then
    raise exception 'Acesso negado: seu perfil não tem permissão para aprovar ou recusar solicitações de compra.';
  end if;
  -- A autoria da decisão é de quem decidiu, não do que o navegador mandou.
  new.decidido_por := auth.uid();
  new.decidido_em := now();
  return new;
end;
$function$;

-- O gatilho olhava só "UPDATE OF status": agora olha qualquer UPDATE, para a autoria da decisão não ser regravável.
DROP TRIGGER IF EXISTS trg_solicitacao_compra_exige_approve ON public.solicitacoes_compra;
CREATE TRIGGER trg_solicitacao_compra_exige_approve
    BEFORE INSERT OR UPDATE ON public.solicitacoes_compra
    FOR EACH ROW EXECUTE FUNCTION public.fn_solicitacao_compra_exige_approve();

CREATE OR REPLACE FUNCTION public.fn_mapa_exige_solicitacao_aprovada()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if auth.uid() is null or new.solicitacao_id is null then
    return new;
  end if;
  if tg_op = 'UPDATE' and new.solicitacao_id is not distinct from old.solicitacao_id then
    return new;
  end if;
  if not exists (
    select 1 from solicitacoes_compra s
     where s.id = new.solicitacao_id and s.tenant_id = new.tenant_id and s.status = 'approved'
  ) then
    raise exception 'SOLICITACAO_NAO_APROVADA: a solicitação precisa ser aprovada na triagem antes da cotação.';
  end if;
  return new;
end;
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_mapa_exige_solicitacao_aprovada() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_mapa_exige_solicitacao_aprovada ON public.mapas_cotacao;
CREATE TRIGGER trg_mapa_exige_solicitacao_aprovada
    BEFORE INSERT OR UPDATE OF solicitacao_id ON public.mapas_cotacao
    FOR EACH ROW EXECUTE FUNCTION public.fn_mapa_exige_solicitacao_aprovada();
