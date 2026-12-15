-- PCT-06c — fecha os limites que o PCT-06b deixou:
--   (1) escalonamento de verdade: passado o SLA da etapa sem decisão, a administração da empresa ASSUME a etapa
--       (decide no lugar do aprovador indicado; fica escrito na decisão). Quem lançou continua sem aprovar;
--   (2) o limite de nota sem pedido olha os ITENS da nota (não só o total informado), também na inserção
--       direta em notas_entrada_itens;
--   (3) aviso por push (Web Push, mesma infraestrutura do alerta de preço) ao aprovador quando o item chega à
--       sua etapa, e à administração quando o prazo vence (varredura do pg_cron a cada 15 minutos).
-- E-mail não entra: o projeto não tem provedor de e-mail para notificação (só o convite de usuário do Auth).
-- Não toca em fn_pode_modulo, nas funções de custo (PCT-14) nem na alçada do contas a pagar (PCT-04).
-- Aplicar: npx supabase db query --linked -f supabase/migrations/20261221720000_pct06c_escalonamento_itens_push.sql
-- Depois (uma vez): npx supabase functions deploy aprovacao-push-aviso

----------------------------------------------------------------------------------------------------------------
-- 1. Etapa, prazo e quem pode decidir (uma só fonte para decisão, pendências e aviso)
----------------------------------------------------------------------------------------------------------------
-- perfil indicado na regra para a etapa ('user_<id>', 'cargo_<id>' ou em branco = qualquer um com a ação aprovar)
CREATE OR REPLACE FUNCTION public.fn_aprovacao_aprovador_etapa(r public.approval_rules, p_etapa integer)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT nullif(btrim(coalesce(e ->> 'profile', '')), '')
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(r.approvers) = 'array' THEN r.approvers ELSE '[]'::jsonb END) e
     WHERE nullif(e ->> 'level', '')::int = coalesce(p_etapa, 1)
     LIMIT 1
$function$;

-- início da etapa atual: última decisão desta rodada; sem decisão, a entrada (ou a volta) na fila
CREATE OR REPLACE FUNCTION public.fn_aprovacao_etapa_desde(q public.approval_queue)
 RETURNS timestamptz
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT coalesce(
        (SELECT max(d.decided_at) FROM public.approval_decisions d WHERE d.queue_id = q.id AND d.ciclo = q.ciclo),
        CASE WHEN coalesce(q.ciclo, 1) > 1 THEN q.updated_at ELSE q.created_at END,
        q.created_at)
$function$;

-- SLA (horas) da etapa atual; nulo = sem prazo
CREATE OR REPLACE FUNCTION public.fn_aprovacao_sla_horas(r public.approval_rules, p_etapa integer)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE WHEN coalesce(e ->> 'slaHours', '') ~ '^[0-9]+$' AND (e ->> 'slaHours')::int > 0
                THEN (e ->> 'slaHours')::int END
      FROM jsonb_array_elements(CASE WHEN jsonb_typeof(r.approvers) = 'array' THEN r.approvers ELSE '[]'::jsonb END) e
     WHERE nullif(e ->> 'level', '')::int = coalesce(p_etapa, 1)
     LIMIT 1
$function$;

-- prazo da etapa atual (nulo = sem SLA)
CREATE OR REPLACE FUNCTION public.fn_aprovacao_prazo(q public.approval_queue, r public.approval_rules)
 RETURNS timestamptz
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
    SELECT public.fn_aprovacao_etapa_desde(q)
           + make_interval(hours => public.fn_aprovacao_sla_horas(r, q.current_stage))
     WHERE r.id IS NOT NULL AND public.fn_aprovacao_sla_horas(r, q.current_stage) IS NOT NULL
$function$;

-- 'aprovador' (é o indicado ou a etapa é aberta), 'escalonada' (prazo vencido e é a administração) ou nulo,
-- para o usuário da sessão. Mesmas regras da aprovacao_decidir.
CREATE OR REPLACE FUNCTION public.fn_aprovacao_avalia(q public.approval_queue, r public.approval_rules, p_unico boolean)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_uid   uuid := auth.uid();
    v_email text := lower(coalesce(auth.jwt() ->> 'email', ''));
    v_perm  text;
    v_prof  text;
    v_ok    boolean := true;
BEGIN
    IF v_uid IS NULL THEN RETURN NULL; END IF;

    v_perm := public.fn_aprovacao_modulo_perm(q.type);
    IF NOT public.fn_pode_modulo(v_perm, CASE WHEN v_perm = 'admin_config' THEN 'write' ELSE 'approve' END) THEN
        RETURN NULL;
    END IF;
    -- quem lançou não aprova (salvo regra com autoaprovação ou empresa de uma pessoa)
    IF NOT (coalesce(r.permite_autoaprovacao, false) OR p_unico) THEN
        IF (q.solicitante_id IS NOT NULL AND q.solicitante_id = v_uid)
           OR (q.solicitante_id IS NULL AND v_email <> '' AND lower(coalesce(q.requester, '')) = v_email) THEN
            RETURN NULL;
        END IF;
    END IF;
    -- quem já aprovou uma etapa desta rodada não aprova a seguinte
    IF NOT p_unico AND EXISTS (SELECT 1 FROM public.approval_decisions d
                                WHERE d.queue_id = q.id AND d.ciclo = q.ciclo
                                  AND d.decision = 'approved' AND d.decided_by = v_uid) THEN
        RETURN NULL;
    END IF;

    v_prof := public.fn_aprovacao_aprovador_etapa(r, q.current_stage);
    IF v_prof LIKE 'user\_%' THEN
        v_ok := substr(v_prof, 6) = v_uid::text;
    ELSIF v_prof LIKE 'cargo\_%' THEN
        v_ok := EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = v_uid AND p.cargo_id::text = substr(v_prof, 7));
    END IF;
    IF v_ok THEN RETURN 'aprovador'; END IF;

    IF public.fn_aprovacao_prazo(q, r) < now() AND public.fn_pode_modulo('admin_config', 'write') THEN
        RETURN 'escalonada';
    END IF;
    RETURN NULL;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_aprovacao_aprovador_etapa(public.approval_rules, integer) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fn_aprovacao_etapa_desde(public.approval_queue) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fn_aprovacao_sla_horas(public.approval_rules, integer) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fn_aprovacao_prazo(public.approval_queue, public.approval_rules) FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.fn_aprovacao_avalia(public.approval_queue, public.approval_rules, boolean) FROM PUBLIC, anon, authenticated;

----------------------------------------------------------------------------------------------------------------
-- 2. aprovacao_decidir: a administração assume a etapa vencida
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
    v_assumida boolean := false;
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
        -- Escalonamento: passado o SLA da etapa sem decisão, a administração da empresa assume a etapa.
        IF NOT v_ok AND public.fn_aprovacao_prazo(q, v_regra) < now() AND public.fn_pode_modulo('admin_config', 'write') THEN
            v_ok := true;
            v_assumida := true;
        END IF;
        IF NOT v_ok THEN
            RAISE EXCEPTION 'Esta etapa (% de %) é do aprovador definido na regra: %.',
                coalesce(q.current_stage, 1), coalesce(q.total_stages, 1), coalesce(v_nome, 'outra pessoa ou cargo')
                USING ERRCODE = '42501';
        END IF;
    END IF;

    INSERT INTO public.approval_decisions (tenant_id, queue_id, ciclo, stage, decision, decided_by, reason)
    VALUES (q.tenant_id, q.id, q.ciclo, coalesce(q.current_stage, 1), v_dec, v_uid,
            CASE WHEN v_assumida
                 THEN btrim(coalesce(v_motivo || ' ', '') || '[etapa assumida pela administração: prazo do aprovador vencido]')
                 ELSE v_motivo END);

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
-- 3. Pendências (mesma avaliação) e destinatários do aviso
----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.aprovacao_pendencias()
 RETURNS TABLE (queue_id uuid, tipo text, valor numeric, descricao text, etapa integer, total_etapas integer,
                desde timestamptz, sla_horas integer, prazo_ate timestamptz, vencida boolean, papel text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_uid    uuid := auth.uid();
    v_tenant uuid;
    v_unico  boolean;
    q        public.approval_queue%ROWTYPE;
    r        public.approval_rules;
    v_papel  text;
BEGIN
    IF v_uid IS NULL THEN
        RETURN;
    END IF;
    SELECT p.tenant_id INTO v_tenant FROM public.profiles p WHERE p.id = v_uid;
    IF v_tenant IS NULL THEN
        RETURN;
    END IF;
    SELECT count(*) <= 1 INTO v_unico FROM public.profiles WHERE tenant_id = v_tenant;

    FOR q IN SELECT * FROM public.approval_queue a
              WHERE a.tenant_id = v_tenant AND lower(coalesce(a.status, '')) = 'pending'
              ORDER BY a.created_at LOOP
        r := NULL;
        IF q.rule_id IS NOT NULL THEN
            SELECT a.* INTO r FROM public.approval_rules a WHERE a.id = q.rule_id AND a.tenant_id = q.tenant_id;
        END IF;
        IF r.id IS NULL THEN
            r := public.fn_alcada_regra(q.tenant_id, q.type, q.amount);
        END IF;

        v_papel := public.fn_aprovacao_avalia(q, r, v_unico);
        IF v_papel IS NULL THEN
            CONTINUE;
        END IF;

        queue_id := q.id; tipo := q.type; valor := q.amount; descricao := q.description;
        etapa := coalesce(q.current_stage, 1); total_etapas := coalesce(q.total_stages, 1);
        desde := public.fn_aprovacao_etapa_desde(q);
        sla_horas := public.fn_aprovacao_sla_horas(r, q.current_stage);
        prazo_ate := public.fn_aprovacao_prazo(q, r);
        vencida := prazo_ate IS NOT NULL AND prazo_ate < now();
        papel := v_papel;
        RETURN NEXT;
    END LOOP;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.aprovacao_pendencias() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.aprovacao_pendencias() TO authenticated, service_role;

-- Quem pode decidir o item agora (para o aviso por push). Só o serviço chama: avalia cada pessoa da empresa
-- trocando, dentro da chamada, a identidade da sessão — e restaura ao sair.
CREATE OR REPLACE FUNCTION public.fn_aprovacao_destinatarios(p_queue uuid)
 RETURNS TABLE (user_id uuid, papel text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    q        public.approval_queue%ROWTYPE;
    r        public.approval_rules;
    p        record;
    v_unico  boolean;
    v_antes  text := coalesce(current_setting('request.jwt.claims', true), '');
    v_papel  text;
BEGIN
    SELECT * INTO q FROM public.approval_queue a WHERE a.id = p_queue AND lower(coalesce(a.status, '')) = 'pending';
    IF NOT FOUND THEN
        RETURN;
    END IF;
    IF q.rule_id IS NOT NULL THEN
        SELECT a.* INTO r FROM public.approval_rules a WHERE a.id = q.rule_id AND a.tenant_id = q.tenant_id;
    END IF;
    IF r.id IS NULL THEN
        r := public.fn_alcada_regra(q.tenant_id, q.type, q.amount);
    END IF;
    SELECT count(*) <= 1 INTO v_unico FROM public.profiles WHERE tenant_id = q.tenant_id;

    BEGIN
        FOR p IN SELECT pr.id, pr.email FROM public.profiles pr WHERE pr.tenant_id = q.tenant_id LOOP
            PERFORM set_config('request.jwt.claims',
                json_build_object('sub', p.id, 'role', 'authenticated', 'email', coalesce(p.email, ''))::text, true);
            v_papel := public.fn_aprovacao_avalia(q, r, v_unico);
            IF v_papel IS NOT NULL THEN
                user_id := p.id; papel := v_papel;
                RETURN NEXT;
            END IF;
        END LOOP;
    EXCEPTION WHEN OTHERS THEN
        PERFORM set_config('request.jwt.claims', v_antes, true);
        RAISE;
    END;
    PERFORM set_config('request.jwt.claims', v_antes, true);
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_aprovacao_destinatarios(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_aprovacao_destinatarios(uuid) TO service_role;

----------------------------------------------------------------------------------------------------------------
-- 4. Nota de entrada: o limite olha os itens
----------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_notas_entrada_itens_alcada()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_nota   public.notas_entrada%ROWTYPE;
    v_limite numeric;
    v_soma   numeric;
BEGIN
    IF auth.uid() IS NULL THEN
        RETURN NEW;
    END IF;
    SELECT * INTO v_nota FROM public.notas_entrada n WHERE n.id = NEW.nota_id;
    IF NOT FOUND OR v_nota.pedido_id IS NOT NULL THEN
        RETURN NEW;   -- nota contra pedido: a alçada é a do pedido
    END IF;
    v_limite := nullif(btrim(coalesce((SELECT t.settings ->> 'compras_nota_sem_pedido_ate'
                                         FROM public.tenants t WHERE t.id = v_nota.tenant_id), '')), '')::numeric;
    IF v_limite IS NULL THEN
        RETURN NEW;
    END IF;
    -- soma dos itens (o maior entre o total gravado na linha e quantidade x preço + despesa - desconto)
    SELECT coalesce(sum(greatest(coalesce(i.valor_total, 0),
                                 coalesce(i.quantidade, 0) * coalesce(i.preco_unitario, 0)
                                 + coalesce(i.despesa_adicional, 0) - coalesce(i.desconto, 0))), 0)
      INTO v_soma FROM public.notas_entrada_itens i WHERE i.nota_id = NEW.nota_id;
    IF v_soma > v_limite
       AND NOT public.fn_pode_modulo('compras', 'approve')
       AND NOT public.fn_pode_modulo('bovinocultura_compras', 'approve') THEN
        RAISE EXCEPTION 'NOTA_SEM_PEDIDO: notas acima de R$ % precisam de pedido aprovado.',
            replace(trim(to_char(v_limite, 'FM999999999990.00')), '.', ',');
    END IF;
    RETURN NEW;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_notas_entrada_itens_alcada() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_notas_entrada_itens_alcada ON public.notas_entrada_itens;
CREATE TRIGGER trg_notas_entrada_itens_alcada
    AFTER INSERT OR UPDATE OF quantidade, preco_unitario, despesa_adicional, desconto, valor_total, nota_id
    ON public.notas_entrada_itens
    FOR EACH ROW EXECUTE FUNCTION public.fn_notas_entrada_itens_alcada();

----------------------------------------------------------------------------------------------------------------
-- 5. Aviso por push: chegada à etapa e prazo vencido
----------------------------------------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.approval_aviso_log (
    id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id  uuid NOT NULL,
    queue_id   uuid NOT NULL REFERENCES public.approval_queue(id) ON DELETE CASCADE,
    ciclo      integer NOT NULL,
    etapa      integer NOT NULL,
    tipo       text NOT NULL CHECK (tipo IN ('etapa', 'vencida')),
    enviado_em timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT approval_aviso_log_unico UNIQUE (queue_id, ciclo, etapa, tipo)
);
ALTER TABLE public.approval_aviso_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.approval_aviso_log FROM anon, authenticated;
GRANT ALL ON public.approval_aviso_log TO service_role;

-- chama a função de envio (pg_net, assíncrono); nunca derruba a gravação: qualquer falha vira WARNING
CREATE OR REPLACE FUNCTION public.fn_aprovacao_avisa(p_queue uuid, p_tipo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_chave text;
BEGIN
    BEGIN
        SELECT decrypted_secret INTO v_chave FROM vault.decrypted_secrets WHERE name = 'cepea_cron_key';
        IF v_chave IS NOT NULL THEN
            PERFORM net.http_post(
                url     := 'https://nmirpozhgcoabcjwgvqk.supabase.co/functions/v1/aprovacao-push-aviso',
                headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-key', v_chave),
                body    := jsonb_build_object('queue_id', p_queue, 'tipo', p_tipo));
        END IF;
    EXCEPTION WHEN OTHERS THEN
        RAISE WARNING 'aviso de aprovação % falhou: %', p_queue, SQLERRM;
    END;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_aprovacao_avisa(uuid, text) FROM PUBLIC, anon, authenticated;

-- item entrou na fila, avançou de etapa ou voltou para aguardando: avisa quem decide a etapa
CREATE OR REPLACE FUNCTION public.fn_approval_queue_aviso()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    IF lower(coalesce(NEW.status, '')) = 'pending'
       AND (TG_OP = 'INSERT'
            OR coalesce(NEW.current_stage, 1) IS DISTINCT FROM coalesce(OLD.current_stage, 1)
            OR lower(coalesce(OLD.status, '')) <> 'pending') THEN
        INSERT INTO public.approval_aviso_log (tenant_id, queue_id, ciclo, etapa, tipo)
        VALUES (NEW.tenant_id, NEW.id, coalesce(NEW.ciclo, 1), coalesce(NEW.current_stage, 1), 'etapa')
        ON CONFLICT (queue_id, ciclo, etapa, tipo) DO NOTHING;
        IF FOUND THEN
            PERFORM public.fn_aprovacao_avisa(NEW.id, 'etapa');
        END IF;
    END IF;
    RETURN NULL;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_approval_queue_aviso() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_approval_queue_aviso ON public.approval_queue;
CREATE TRIGGER trg_approval_queue_aviso
    AFTER INSERT OR UPDATE OF status, current_stage ON public.approval_queue
    FOR EACH ROW EXECUTE FUNCTION public.fn_approval_queue_aviso();

-- varredura: etapa com prazo vencido e ainda sem aviso de vencimento
CREATE OR REPLACE FUNCTION public.fn_aprovacao_avisa_vencidas()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    q   public.approval_queue%ROWTYPE;
    r   public.approval_rules;
    n   integer := 0;
BEGIN
    FOR q IN SELECT * FROM public.approval_queue a WHERE lower(coalesce(a.status, '')) = 'pending' LOOP
        r := NULL;
        IF q.rule_id IS NOT NULL THEN
            SELECT a.* INTO r FROM public.approval_rules a WHERE a.id = q.rule_id AND a.tenant_id = q.tenant_id;
        END IF;
        IF r.id IS NULL THEN CONTINUE; END IF;
        IF public.fn_aprovacao_prazo(q, r) < now() THEN
            INSERT INTO public.approval_aviso_log (tenant_id, queue_id, ciclo, etapa, tipo)
            VALUES (q.tenant_id, q.id, coalesce(q.ciclo, 1), coalesce(q.current_stage, 1), 'vencida')
            ON CONFLICT (queue_id, ciclo, etapa, tipo) DO NOTHING;
            IF FOUND THEN
                PERFORM public.fn_aprovacao_avisa(q.id, 'vencida');
                n := n + 1;
            END IF;
        END IF;
    END LOOP;
    RETURN n;
END
$function$;

REVOKE EXECUTE ON FUNCTION public.fn_aprovacao_avisa_vencidas() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_aprovacao_avisa_vencidas() TO service_role;

-- a cada 15 minutos
DO $cron$
BEGIN
    PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'aprovacao-avisa-vencidas';
    PERFORM cron.schedule('aprovacao-avisa-vencidas', '*/15 * * * *', 'SELECT public.fn_aprovacao_avisa_vencidas()');
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'agendamento do aviso de prazo vencido não criado: %', SQLERRM;
END
$cron$;
